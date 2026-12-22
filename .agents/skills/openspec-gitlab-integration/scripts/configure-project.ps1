<#
.SYNOPSIS
  Idempotent project configurator: brings the OpenSpec CLI up to the latest
  release and generates its workflow skills into THIS project for GitLab Duo.
  Safe to re-run at any time; the normal run needs no options.

.DESCRIPTION
  Phase 0 - GitLab MCP configuration (runs first)
    Makes sure GitLab Duo has a GitLab MCP server configured, so a session
    that starts with no GitLab MCP tools can reach them after one restart.
    It adds a `GitLab` entry under `mcpServers` in your Duo USER configuration
    file, which is outside this repository:
        $env:GLAB_CONFIG_DIR\duo\mcp.json         when GLAB_CONFIG_DIR is set
        $env:XDG_CONFIG_HOME\gitlab\duo\mcp.json  when XDG_CONFIG_HOME is set
        %APPDATA%\GitLab\duo\mcp.json             on Windows
        ~/.gitlab/duo/mcp.json                    otherwise (macOS, Linux)
    The endpoint is https://<host>/api/v4/mcp, with <host> read from this
    repository's git remote; it is never defaulted to gitlab.com. The merge is
    additive: other servers are kept, an existing GitLab entry is never
    rewritten, and a file that is not valid JSON is left untouched. Nothing is
    pre-approved, so you approve each tool per session. It only warns, never
    aborts, so the phases below still run. Skip it with -SkipMcp.
    A running client does not reload this file, so Duo must be restarted.

  Phase 1 - the CLI (npm)
    Runs `openspec --version`. If the command is missing, or the version it
    prints is older than the latest on npm, installs/updates it with:
        npm install -g @fission-ai/openspec@latest
    If OpenSpec is already installed by another method (Scoop, WinGet, the
    standalone installer), the script says so and leaves it alone rather than
    leaving two copies competing on PATH. It prints the update command for
    that method, and the npm command, so you can choose.

  Phase 2 - the project skills (openspec init/update)
    1. Generates the skills into this repository at `.agents\skills\`, using
       the vendor-neutral `agents` target that GitLab Duo reads. It passes
       `--scope project`, because OpenSpec 2 otherwise puts the skills for
       this target in your user profile when no scope is saved. A CLI that has
       no `--scope` option stops the run before generation. After generation,
       when `openspec/gitlabintegration.yml` exists, the installed OpenSpec
       version is recorded there as `openspec_version.generated`. The script
       never creates that file and never writes `openspec_version.setup`.
    2. Reconciles the project with the configured workflow set, so skills for
       workflows you have deselected are removed. Generated skill files are
       left exactly as the OpenSpec CLI wrote them.
    4. Merges two managed regions into `openspec\config.yaml` that make the
       GitLab binding a precondition: one in the `context` scalar, one in the
       `rules.proposal` sequence, which OpenSpec injects into the
       instructions for every artifact and for the propose step. Your own
       entries in those keys are kept, and an inline `context`, `rules` or
       `rules.proposal` is reported rather than rewritten.
    5. Creates or refreshes `.gitlab/issue_templates/Default.md` and
       `.gitlab/merge_request_templates/Default.md` from the issue-template and
       merge-request-template sources bundled with this skill. The merge
       request default holds only the OpenSpec explanation. Only the marked
       managed region is replaced; existing text outside it is preserved, and
       malformed markers are warned about without changing the file.
    6. Installs the skill's bundled `references/agent-config.yml` as
       `.gitlab/duo/agent-config.yml`, creating the parent directory when
       needed. The default target is an exact copy. An explicit -DuoImage
       changes only the first top-level image line. An existing target is moved
       to `.gitlab/duo/agent-config.bak`, replacing any older backup. The source
       is validated before either target or backup is changed. Duo reads this
       file only from the default branch.
    7. Warns if stale OpenSpec skills are left in your user profile from an
       older profile-based setup. It reports them; it never deletes them.

  Why the project and not your user profile: GitLab Duo serves project-level
  skills to the GitLab UI, editor extensions and the Duo CLI, but user-level
  skills only to the Duo CLI. Flows and CI therefore see committed project
  skills and nothing else. Commit the generated files.

  This script ships inside the openspec-gitlab-integration skill, in its
  scripts/ directory. It configures the project the skill is installed in; it
  does not place or update the skill, because it cannot run unless the skill
  is already there.

  Run it from anywhere inside the project you want to set up, once the skill
  has been placed in that project:

    .\.agents\skills\openspec-gitlab-integration\scripts\configure-project.ps1

  The target is the root of the git repository you run it from, not the
  directory the script lives in.

  Requirements: node and npm on PATH for phase 1. Phase 0 needs node (version
  20 or later at MCP launch time, for npx) and a git remote; without either it
  warns and moves on.

  Notes:
    - This script runs no OpenSpec config commands of its own and never saves
      or restores a setting. Generation calls `openspec init`, which does
      persist OpenSpec settings itself (profile, delivery, workflows); those
      writes are the CLI's and are left in place. What the script guarantees
      is that it writes no skills to your user profile. If your `delivery`
      setting excludes skills, the `agents` target generates nothing and the
      script stops and says how to fix it.
    - Restart Duo after running this so the skills load: in an IDE restart the
      Duo extension (reload the window); in the Duo CLI or web UI a new
      conversation is enough. The script prints this as its last output.

.PARAMETER Help
  Show usage and exit.

.PARAMETER SkipMcp
  Do not write GitLab MCP configuration (phase 0).

  .PARAMETER DuoImage
    Replace the first top-level image in the bundled configuration installed at
    .gitlab/duo/agent-config.yml. Without this option, the target is an exact
    copy of references/agent-config.yml (phase 2, step 6).
#>
# CmdletBinding is required: without it PowerShell silently collects unknown
# named arguments into $args instead of rejecting them, so a removed option
# such as -ForceNpm would run the script rather than report the mistake.
[CmdletBinding()]
param(
  [Alias('h')]
  [switch]$Help,
  [switch]$SkipMcp,
  [ValidateNotNullOrEmpty()]
  [string]$DuoImage
)

# Becomes the absolute path of an mcp.json this run wrote.
$McpWritten = ''

$OpenspecDuoVersion = '0.8.8'
# The published OpenSpec image for GitLab Duo flows (phase 2, step 6).
$DuoImageDefault = 'registry.gitlab.com/guided-explorations/ai/sdd/openspec-gitlab-integration:latest'
$DuoImageExplicit = $PSBoundParameters.ContainsKey('DuoImage')
if (-not $DuoImageExplicit) { $DuoImage = $DuoImageDefault }

$ErrorActionPreference = 'Stop'

$ScriptName = 'configure-project.ps1'

function Show-Usage {
  Write-Host @"
$ScriptName $OpenspecDuoVersion

Adds a GitLab MCP server entry to your GitLab Duo user configuration
(mcp.json) when none exists, installs or updates the OpenSpec CLI, generates
its workflow skills into the current project for GitLab Duo without modifying
the generated files, merges the GitLab gate into openspec/config.yaml, refreshes
the managed default issue and merge request templates, and installs the bundled
Duo flow configuration at .gitlab/duo/agent-config.yml. It does not place the
lifecycle skill: it ships inside it.

Usage:
  .\.agents\skills\openspec-gitlab-integration\scripts\$ScriptName [-SkipMcp] [-DuoImage <ref>] [-Help]

Options:
  -SkipMcp          Do not write GitLab MCP configuration. That configuration
                    lives in your user profile, outside this repository, at
                    GLAB_CONFIG_DIR/duo/mcp.json, XDG_CONFIG_HOME/gitlab/duo/mcp.json,
                    %APPDATA%\GitLab\duo\mcp.json on Windows or ~/.gitlab/duo/mcp.json.
                    Only a missing GitLab entry is added.
  -DuoImage <ref>   Replace the first top-level image in the bundled copy
                    installed at .gitlab/duo/agent-config.yml. Without this
                    option the target is byte-identical to the bundled source.
                    Use a version tag to pin the image, or a mirror that your
                    instance can pull. An existing target is moved to
                    .gitlab/duo/agent-config.bak, replacing an older backup.
  -Help, -h         Show this usage.

Issues no OpenSpec configuration commands of its own, and writes no skills to
your user profile. Generation through 'openspec init' may still change OpenSpec
settings. Also merges the lifecycle skill's gate into openspec/config.yaml,
making the GitLab binding a precondition for proposing a change. Commit the generated .agents/skills and openspec files
so Duo flows and CI can see them.
"@
}

function Write-Banner {
  Write-Host "OpenSpec GitLab Integration configure-project $OpenspecDuoVersion"
}

if ($Help) { Show-Usage; return }

$Pkg = '@fission-ai/openspec'
$ProjectRoot = $null
try { $ProjectRoot = (& git rev-parse --show-toplevel 2>$null) } catch { }
if (-not $ProjectRoot) { $ProjectRoot = (Get-Location).Path }
$ProjectSkills = Join-Path $ProjectRoot '.agents/skills'
$ProfileSkills = Join-Path $HOME '.agents/skills'

# The GitLab lifecycle skill is this project's own, not one OpenSpec
# generates. The gate text and the missing-binding advisory name it.
$GitlabSkill = 'openspec-gitlab-integration'

# ---------------------------------------------------------------------------
# Phase 0: provision the GitLab MCP server in GitLab Duo user configuration
# ---------------------------------------------------------------------------
# Runs first, so nothing after it can depend on a server that does not exist
# yet and a needed restart is announced before the slow phases. It only warns
# and returns, never throws: a missing node or remote must not stop the phases
# below from running and reporting their own diagnostics.

function Test-McpWindows { return ([Environment]::OSVersion.Platform -eq 'Win32NT') }
function Test-McpNode { return [bool](Get-Command node -ErrorAction SilentlyContinue) }

# The Duo user configuration file, in the order GitLab documents.
function Get-McpConfigPath {
  if ($env:GLAB_CONFIG_DIR) {
    return (Join-Path (Join-Path $env:GLAB_CONFIG_DIR 'duo') 'mcp.json')
  }
  if ($env:XDG_CONFIG_HOME) {
    return (Join-Path (Join-Path (Join-Path $env:XDG_CONFIG_HOME 'gitlab') 'duo') 'mcp.json')
  }
  if ((Test-McpWindows) -and $env:APPDATA) {
    return (Join-Path (Join-Path (Join-Path $env:APPDATA 'GitLab') 'duo') 'mcp.json')
  }
  return (Join-Path (Join-Path (Join-Path $HOME '.gitlab') 'duo') 'mcp.json')
}

# The remote that names the instance: origin, else the first remote listed.
function Get-McpRemoteUrl {
  $url = ''
  try {
    $got = @(& git -C $ProjectRoot remote get-url origin 2>$null)
    if ($LASTEXITCODE -eq 0 -and $got.Count -gt 0) { $url = [string]$got[0] }
  } catch { }
  if (-not $url) {
    try {
      $remotes = @(& git -C $ProjectRoot remote 2>$null)
      if ($LASTEXITCODE -eq 0 -and $remotes.Count -gt 0) {
        $got = @(& git -C $ProjectRoot remote get-url ([string]$remotes[0]) 2>$null)
        if ($LASTEXITCODE -eq 0 -and $got.Count -gt 0) { $url = [string]$got[0] }
      }
    } catch { }
  }
  return $url.Trim()
}

# The GitLab instance host from the remote, SSH or HTTPS, or an empty string.
# It never falls back to gitlab.com: a Self-Managed contributor pointed at the
# wrong instance would get an OAuth prompt with no obvious cause.
function Get-McpInstanceHost {
  $url = Get-McpRemoteUrl
  if (-not $url) { return '' }
  $auth = ''
  if ($url -match '^https?://([^/]*)') {
    # An HTTP(S) port is the web port, so it stays in the endpoint.
    $auth = $Matches[1] -replace '^.*@', ''
  } elseif ($url -match '^[A-Za-z][A-Za-z0-9+.-]*://([^/]*)') {
    # An ssh:// or git:// port is not the web port, so it is dropped.
    $auth = ($Matches[1] -replace '^.*@', '') -replace ':.*$', ''
  } elseif ($url -match '^[/.]' -or $url.Contains('\')) {
    return ''
  } elseif ($url -match '^([^:]+):') {
    $auth = $Matches[1] -replace '^.*@', ''
  } else {
    return ''
  }
  # A one-character "host" is a Windows drive letter, not a host.
  if ($auth.Length -le 1) { return '' }
  return $auth
}

# The merge program, emitted to a temp file and run with node, so the shell and
# PowerShell installers share one implementation of the JSON merge. Keep it
# byte-identical to mcp_merge_program in configure-project.sh.
# Usage: node merge.js <mcp.json> <host>. Prints three lines: a result
# (created, added, present, invalid or failed), the absolute path, and a detail.
function Get-McpMergeProgram {
  return @'
'use strict';
var fs = require('fs');
var path = require('path');

var file = process.argv[2];
var host = process.argv[3];

function finish(code, result, detail) {
  process.stdout.write(result + '\n' + (file ? path.resolve(file) : '') + '\n' + (detail || '') + '\n');
  process.exit(code);
}

if (!file || !host) finish(2, 'failed', 'usage: merge.js <mcp.json> <host>');

var doc = {};
var existed = false;
var raw = null;
try {
  raw = fs.readFileSync(file, 'utf8');
  existed = true;
} catch (e) {
  if (e.code !== 'ENOENT') finish(4, 'failed', e.message);
}

if (existed) {
  var text = raw.replace(/^\uFEFF/, '');
  if (text.trim() !== '') {
    try {
      doc = JSON.parse(text);
    } catch (e) {
      finish(3, 'invalid', e.message);
    }
  }
}

if (doc === null || typeof doc !== 'object' || Array.isArray(doc)) {
  finish(3, 'invalid', 'the top level is not a JSON object');
}

var servers = doc.mcpServers;
if (servers === undefined) {
  servers = {};
} else if (servers === null || typeof servers !== 'object' || Array.isArray(servers)) {
  finish(3, 'invalid', 'mcpServers is not a JSON object');
}

var existing = Object.keys(servers).filter(function (k) { return k.toLowerCase() === 'gitlab'; })[0];
if (existing !== undefined) finish(0, 'present', existing);

servers.GitLab = {
  type: 'stdio',
  command: 'npx',
  args: ['-y', 'mcp-remote', 'https://' + host + '/api/v4/mcp']
};
doc.mcpServers = servers;

try {
  fs.mkdirSync(path.dirname(path.resolve(file)), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(doc, null, 2) + '\n');
} catch (e) {
  finish(4, 'failed', e.message);
}
finish(0, existed ? 'added' : 'created', 'https://' + host + '/api/v4/mcp');
'@
}

function Set-GitlabMcpConfig {
  if ($SkipMcp) {
    Write-Host 'GitLab MCP configuration skipped (-SkipMcp).'
    return
  }
  Write-Host 'Checking GitLab MCP configuration for GitLab Duo ...'

  $mcpHost = Get-McpInstanceHost
  if (-not $mcpHost) {
    Write-Warning 'could not read a GitLab host from a git remote, so GitLab MCP configuration was skipped.'
    Write-Warning 'It is never defaulted to gitlab.com. Add the project''s remote and re-run, or configure the GitLab MCP server yourself.'
    return
  }
  if (-not (Test-McpNode)) {
    Write-Warning 'node was not found on PATH, so GitLab MCP configuration was skipped. Install Node.js 20 or later, then re-run.'
    return
  }

  $cfg = Get-McpConfigPath
  $dir = Join-Path ([IO.Path]::GetTempPath()) ('openspec-mcp-' + [guid]::NewGuid().ToString('N'))
  $lines = @()
  $rc = 1
  try {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $prog = Join-Path $dir 'merge.js'
    [IO.File]::WriteAllText($prog, (Get-McpMergeProgram), (New-Object Text.UTF8Encoding($false)))
    # Windows PowerShell 5.1 turns native stderr into a terminating error under
    # 'Stop', and the failure is reported below from the program's own output.
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      $lines = @(& node $prog $cfg $mcpHost 2>&1 | ForEach-Object { "$_" })
      $rc = $LASTEXITCODE
    } finally {
      $ErrorActionPreference = $prev
    }
  } catch {
    Write-Warning "GitLab MCP configuration was not written: $($_.Exception.Message)"
    return
  } finally {
    Remove-Item -Recurse -Force $dir -ErrorAction SilentlyContinue
  }

  $result  = if ($lines.Count -ge 1) { $lines[0] } else { '' }
  $mcpPath = if ($lines.Count -ge 2) { $lines[1] } else { $cfg }
  $detail  = if ($lines.Count -ge 3) { $lines[2] } else { '' }
  switch ($result) {
    'created' {
      Write-Host "  created: $mcpPath"
      Write-Host "  GitLab MCP server -> $detail"
      $script:McpWritten = $mcpPath
    }
    'added' {
      Write-Host "  updated: $mcpPath (added the GitLab entry; every other entry was left as it was)"
      Write-Host "  GitLab MCP server -> $detail"
      $script:McpWritten = $mcpPath
    }
    'present' {
      Write-Host "  GitLab entry already present in $mcpPath (`"$detail`"); left unchanged."
      Write-Host "  A new entry would have used https://$mcpHost/api/v4/mcp"
    }
    'invalid' {
      Write-Warning "$mcpPath is not usable JSON ($detail), so it was left unchanged and no GitLab MCP entry was added."
      Write-Warning 'Fix or remove that file, then re-run, or add the GitLab entry yourself.'
    }
    default {
      $why = if ($detail) { $detail } else { ($lines -join ' ') }
      Write-Warning "GitLab MCP configuration was not written (exit $rc): $why"
    }
  }
}

# ---------------------------------------------------------------------------
# Version helpers
# ---------------------------------------------------------------------------
# Keep the leading numeric part only, so "1.16.0-beta.1" compares as "1.16.0".
function ConvertTo-CleanVersion([string]$Value) {
  if (-not $Value) { return '' }
  $v = ($Value | Out-String).Trim() -replace '^v', ''
  if ($v -match '^[0-9]+(\.[0-9]+)*') { return $Matches[0] }
  return ''
}

function Test-VersionOlder([string]$A, [string]$B) {
  if ($A -eq $B) { return $false }
  try { return ([version]$A -lt [version]$B) } catch { return ($A -ne $B) }
}

function Get-OpenspecVersion {
  if (-not (Get-Command openspec -ErrorAction SilentlyContinue)) { return '' }
  try {
    $v = (& openspec --version 2>$null)
    if ($LASTEXITCODE -ne 0) { return '' }
    return (ConvertTo-CleanVersion $v)
  } catch { return '' }
}

function Get-LatestVersion {
  if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { return '' }
  try {
    $v = (& npm view $Pkg version 2>$null)
    if ($LASTEXITCODE -ne 0) { return '' }
    return (ConvertTo-CleanVersion $v)
  } catch { return '' }
}

# "npm, global", "scoop", and so on, from `openspec version --check`.
function Get-InstallMethod {
  try {
    $line = (& openspec version --check 2>$null | Select-Object -First 1)
    if ($line -match '\(([^)]*)\)') { return $Matches[1] }
  } catch { }
  return ''
}

function Install-LatestOpenspec {
  if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
    throw 'npm was not found on PATH. Install Node.js 22.12.0 or later from https://nodejs.org, then re-run.'
  }
  Write-Host "Running: npm install -g $Pkg@latest"
  & npm install -g "$Pkg@latest"
  if ($LASTEXITCODE -ne 0) {
    throw 'npm install failed. If it is a permissions error, fix your global npm prefix rather than running elevated.'
  }
}

# ---------------------------------------------------------------------------
# Phase 1: make sure the latest OpenSpec CLI is installed
# ---------------------------------------------------------------------------
function Install-OpenspecCli {
  $installed = Get-OpenspecVersion
  if (-not $installed) {
    Write-Host 'OpenSpec was not found on PATH.'
    Install-LatestOpenspec
    $installed = Get-OpenspecVersion
    if (-not $installed) {
      throw 'openspec is still not on PATH. Add your npm global bin directory to PATH, open a new terminal, then re-run.'
    }
    Write-Host "OpenSpec $installed installed."
    return
  }
  Write-Host "OpenSpec $installed is installed."

  $latest = Get-LatestVersion
  if (-not $latest) {
    Write-Warning "could not reach npm to look up the latest version; keeping OpenSpec $installed."
    return
  }
  if (-not (Test-VersionOlder $installed $latest)) {
    Write-Host "OpenSpec is up to date (latest on npm: $latest)."
    return
  }

  Write-Host "A newer OpenSpec is available: $installed -> $latest"
  $method = Get-InstallMethod
  if (-not $method -or $method -match 'npm') {
    Install-LatestOpenspec
    Write-Host "OpenSpec updated to $(Get-OpenspecVersion)."
  } else {
    Write-Warning "OpenSpec was installed via '$method', not npm, so it was left alone to avoid two copies on PATH."
    Write-Warning 'Update it the way it was installed, for example "scoop update openspec".'
    Write-Warning "To hand it to npm instead, uninstall that copy first, then: npm install -g $Pkg@latest"
  }
}

# ---------------------------------------------------------------------------
# Phase 2, steps 1 and 2: generate into the project, reconcile the workflow set
# ---------------------------------------------------------------------------
# OpenSpec 2 added `init --scope`. Without it the CLI cannot be told to keep
# the skills in the project, so stop before generation and say what to do.
function Assert-ScopeSupport {
  $help = (& openspec init --help 2>$null | Out-String)
  if ($help -notmatch '--scope') {
    $ver = Get-OpenspecVersion
    if (-not $ver) { $ver = 'of unknown version' }
    Write-Warning "OpenSpec $ver has no 'init --scope' option, so it cannot keep the skills in this project."
    Write-Warning 'Upgrade OpenSpec to a version with project skill scope, the way it was installed,'
    Write-Warning "for example 'scoop update openspec' or 'npm install -g $Pkg@latest', then re-run."
    throw "OpenSpec $ver does not support project skill scope."
  }
}

function New-ProjectSkills {
  Assert-ScopeSupport
  Write-Host "Generating OpenSpec skills into $ProjectRoot ..."

  # Regenerating skills in a project that already has them makes OpenSpec
  # rewrite its own machine-level settings, freezing `profile` to `custom`,
  # `delivery` to `skills` and the workflow list into explicit values. Both
  # `init` and `update` do this, so no ordering or choice of command avoids
  # it. Those writes are the CLI's; this script neither triggers them
  # deliberately nor tries to undo them.
  #
  # --scope project keeps the skills in the repository. Without it, OpenSpec 2
  # puts the skills for the `agents` target in the user profile when no scope
  # is saved, and Duo flows and CI see project skills only. The flag also
  # overrides OPENSPEC_SKILLS_SCOPE and the saved machine setting.
  Push-Location $ProjectRoot
  try {
    $null | & openspec init --tools agents --scope project --no-animation
    if ($LASTEXITCODE -ne 0) { throw 'openspec init failed (see output above)' }

    # `update` reconciles the project with the configured workflow set and
    # removes skills for deselected workflows. It takes no --no-animation flag.
    $null | & openspec update *> $null
    if ($LASTEXITCODE -ne 0) {
      Write-Warning "'openspec update' did not complete. Run it in $ProjectRoot to see why."
    }
  } finally {
    Pop-Location
  }

  $count = @(Get-ChildItem -Path $ProjectSkills -Directory -Filter 'openspec-*' -ErrorAction SilentlyContinue |
    Where-Object { Test-Path (Join-Path $_.FullName 'SKILL.md') }).Count
  if ($count -eq 0) {
    Write-Warning "No openspec-* skills were generated in $ProjectSkills."
    Write-Warning "The 'agents' target emits skills and no commands, so this usually means your"
    Write-Warning "OpenSpec delivery mode excludes skills. Check it with 'openspec config list'."
    throw "fix it with 'openspec config set delivery both', then re-run. This script does not change that setting for you."
  }
  Write-Host "Project now has $count OpenSpec skill(s) in .agents/skills/"
}

# ---------------------------------------------------------------------------
# Phase 2, step 1 (end): record the generating OpenSpec version
# ---------------------------------------------------------------------------
# Sets `generated:` under the top-level `openspec_version:` mapping of an
# existing openspec/gitlabintegration.yml, and changes no other line. Setup
# writes that file and both version values; this step only keeps `generated`
# current, so it never creates the file and never writes `setup`.
# Returns the new content, or $null when the mapping is written on one line.
function Get-VersionRecordEdit([string]$Text, [string]$Version) {
  $lines = @($Text -split "`n")
  if ($Text.EndsWith("`n")) { $lines = @($lines[0..($lines.Count - 2)]) }
  if ($Text.Length -eq 0) { $lines = @() }
  $n = $lines.Count
  $h = -1
  for ($i = 0; $i -lt $n; $i++) {
    if ($lines[$i] -cmatch '^openspec_version:[ \t]*(#.*)?$') { $h = $i; break }
    if ($lines[$i] -cmatch '^openspec_version:') { return $null }
  }
  $val = 'generated: "' + $Version + '"'
  $out = New-Object System.Collections.Generic.List[string]
  if ($h -lt 0) {
    foreach ($l in $lines) { $out.Add($l) }
    $out.Add('openspec_version:'); $out.Add("  $val")
    return (($out -join "`n") + "`n")
  }
  $ind = ''; $g = -1; $last = $h
  for ($j = $h + 1; $j -lt $n; $j++) {
    $l = $lines[$j]
    if ($l -cmatch '^[ \t]*$' -or $l -cmatch '^[ \t]+#') { continue }
    if ($l -cnotmatch '^[ \t]') { break }
    if ($ind -eq '') { $null = $l -cmatch '^[ \t]+'; $ind = $Matches[0] }
    if ($l.StartsWith($ind) -and $l.Substring($ind.Length) -cmatch '^generated:') { $g = $j }
    $last = $j
  }
  if ($ind -eq '') { $ind = '  ' }
  if ($g -ge 0) { $lines[$g] = "$ind$val" }
  for ($i = 0; $i -lt $n; $i++) {
    $out.Add($lines[$i])
    if ($g -lt 0 -and $i -eq $last) { $out.Add("$ind$val") }
  }
  return (($out -join "`n") + "`n")
}

function Set-OpenspecVersionRecord {
  $file = Join-Path (Join-Path $ProjectRoot 'openspec') 'gitlabintegration.yml'
  if (-not (Test-Path -LiteralPath $file)) { return }
  $ver = Get-OpenspecVersion
  if (-not $ver) {
    Write-Warning "Could not read the OpenSpec version, so openspec_version.generated in $file was not updated."
    return
  }
  $text = [IO.File]::ReadAllText($file)
  $new = Get-VersionRecordEdit $text $ver
  if ($null -eq $new) {
    Write-Warning "$file sets openspec_version on one line, so the script did not change it."
    Write-Warning "Write it as a mapping with a 'generated:' key to let the script keep it current."
    return
  }
  if ($new -ceq $text) {
    Write-Host "OpenSpec version $ver already recorded in openspec/gitlabintegration.yml"
  } else {
    [IO.File]::WriteAllText($file, $new, (New-Object Text.UTF8Encoding($false)))
    Write-Host "Recorded OpenSpec version $ver as openspec_version.generated in openspec/gitlabintegration.yml"
  }
}

# ---------------------------------------------------------------------------
# Phase 2, step 4: make the GitLab binding a precondition in config.yaml
# ---------------------------------------------------------------------------
# OpenSpec injects `context` into the instructions for every artifact and
# `rules.<artifact>` into that artifact's step only, so the pair turns the
# GitLab binding into a gate the propose step reads directly, rather than
# skill prose an agent can decline to load. `rules` is keyed by exact
# artifact id with no wildcard, which is why the instruction is repeated nowhere
# else and the project-wide statement lives in `context`.
#
# There are two managed regions, and each sits INSIDE the key it belongs to:
# one in the `context` block scalar, one in the `rules.proposal` sequence.
# Nothing between the keys is owned by the installer, so a project keeps its
# own context paragraphs and its own proposal rules in those same keys, and
# only the marked lines are rewritten. A region found in place is replaced
# where it stands, so surrounding entries keep their order.
#
# The context markers end up inside a block scalar, so they are literal text
# the agent reads rather than YAML comments. They are kept short for that
# reason; the rules markers are real comments and never reach the prompt.
$GateCtxBegin  = '# >>> openspec-gitlab-integration managed context >>>'
$GateCtxEnd    = '# <<< openspec-gitlab-integration managed context <<<'
$GateRuleBegin = '# >>> openspec-gitlab-integration managed proposal rules, rewritten on every install >>>'
$GateRuleEnd   = '# <<< openspec-gitlab-integration managed proposal rules <<<'

# `operations.<id>.guidance` is a sequence of strings under a nested mapping,
# and OpenSpec returns it as `operationGuidance` from `openspec instructions
# apply` and `openspec instructions archive`. It is advisory by construction,
# so the mandatory half of the archive behavior also lives in `context`. Like
# the rules markers these are real YAML comments and never reach the prompt.
# Each operation has its own region so a project keeps its own guidance
# entries in the same sequence.
$GateApplyBegin   = '# >>> openspec-gitlab-integration managed apply guidance, rewritten on every install >>>'
$GateApplyEnd     = '# <<< openspec-gitlab-integration managed apply guidance <<<'
$GateArchiveBegin = '# >>> openspec-gitlab-integration managed archive guidance, rewritten on every install >>>'
$GateArchiveEnd   = '# <<< openspec-gitlab-integration managed archive guidance <<<'

# Installer 0.3.0 wrote a single block spanning both keys. Its content is
# fully managed, so it is removed before merging; leaving it would survive as
# hand-written content and the text would be emitted twice.
$GateLegacyBegin = '# >>> openspec-gitlab-integration managed block, rewritten on every install >>>'
$GateLegacyEnd   = '# <<< openspec-gitlab-integration managed block <<<'

# A literal token, compared ordinally below. A control character would be
# wrong on both counts: PowerShell's -eq on strings is culture-sensitive, and
# .NET treats U+0001 as ignorable, so it compares equal to an empty line and
# every blank line in the key would expand into another copy of the region.
$GateSentinel = '__openspec-gitlab-managed-region__'

# Bodies are written unindented and indented to match the file on insertion.
function Get-GitlabContextBody {
  return @(
    'GitLab wiring is mandatory. openspec/gitlabintegration.yml is a required',
    'artifact for every OpenSpec change in this project, and it must exist and be',
    'valid before any other change artifact is written.',
    'If it is missing, creating it is a step for you to perform now, in this turn,',
    'and not a condition to report. Run the setup procedure in',
    '.agents/skills/openspec-gitlab-integration/references/setup.md, write',
    'openspec/gitlabintegration.yml, then continue with the request. The OpenSpec',
    'request that started this workflow already authorizes that setup, so do not ask',
    'permission to run it. Announcing the missing config and halting is a defect, not',
    'compliance.',
    'Setup may ask the project confirmation and the tracking questions, and nothing',
    'else.',
    'Stop and report only when setup genuinely cannot complete, naming the missing',
    'capability and the action that clears it. Never write a partial config. Never',
    'treat the GitLab binding as optional, and never write proposal.md to get started',
    'and wire GitLab up later.',
    'Transport. Use GitLab MCP tools, such as get_work_item and save_work_item,',
    'whenever one is reachable. Only when no GitLab MCP tool is reachable and glab is',
    'authenticated, run each of those capabilities through its glab form in',
    '.agents/skills/openspec-gitlab-integration/references/integration.md, and',
    'say once that glab is in use. An error from a reachable MCP tool never triggers',
    'the fallback. Never use curl, a REST or GraphQL call outside glab, or the web UI.',
    'Lifecycle, archive phase only. Once archive has succeeded, find the open merge',
    'request whose source branch is the current branch. On a working branch with no',
    'open merge request, offer to create one first. If an open merge request exists,',
    'do not close the bound GitLab issue, because the merge closes it. Make sure the',
    'merge request body has a closing reference to the issue, such as Closes #<iid>,',
    'and append one if it is missing. In status mode write no status, in labels mode',
    'swap the in_progress label for the done label, and send no closed state. Point',
    'the issue backlink, the merge request backlink and the spec links at the merge',
    'request target branch. If no open merge request will close the issue, moving the',
    'issue to the done position recorded in openspec/gitlabintegration.yml is',
    'mandatory, not optional advice. In status mode, call save_work_item with',
    'tracking.statuses.done.id as status_id and send no closed state, because a done',
    'status closes the issue itself. In labels mode, remove the in_progress label,',
    'add the done label when one is configured, and close the issue. Then re-read the',
    'issue with get_work_item, and the merge request when one exists, and report a',
    'write or check that did not take effect instead of reporting archive as',
    'complete. Write nothing if archive failed.'
  )
}

function Get-GitlabRulesBody {
  return @(
    '- Before writing proposal.md, confirm openspec/gitlabintegration.yml exists and records project.id, project.web_url, project.default_branch and a tracking block. If it is missing or incomplete, run the openspec-gitlab-integration setup procedure in .agents/skills/openspec-gitlab-integration/references/setup.md now, write openspec/gitlabintegration.yml, and then draft the proposal in the same turn. Do not report the missing config as a blocker and do not ask permission to run setup. Stop only if setup genuinely cannot complete.',
    '- Each proposal.md can be bound to a GitLab issue, with gitlab_issue_iid, gitlab_issue_url, gitlab_issue_title and gitlab_project filled in frontmatter. An unbound proposal is fine if the user wants it that way.',
    '- Name the change directory with the bound issue iid as its first segment, in the form iid-descriptive-slug, with the iid bare and no issue- prefix, so a change created from issue 2 is named 2-slug. Do not rename changes that already exist.',
    '- Record the iid in the change''s .openspec.yaml as x-gitlab_issue_iid. Use the x- prefix, because an unprefixed key makes openspec validate --strict warn. The entry is inert and proposal.md frontmatter stays the authoritative binding record.',
    '- If the bound issue has no assignee, assign the current user. Resolve the numeric user ID with get_user and pass it as assignee_ids to save_work_item. If the issue already has an assignee, leave the assignee list untouched.',
    '- When the change is created, move the bound issue to the in-progress position recorded in openspec/gitlabintegration.yml. Status mode calls save_work_item with tracking.statuses.in_progress.id as status_id and sends no closed state. Labels mode adds the in_progress label and removes the todo label, omitting any label configured as none. Do not write the todo position. Then re-read the issue with get_work_item to confirm the transition, and report a write that did not take effect.',
    '- When writing or refreshing the managed business block in the issue description, follow the Managed description block section of .agents/skills/openspec-gitlab-integration/references/integration.md exactly, including its visible start and end markers, because comment-style markers are stripped when GitLab stores the description. Build every repository link from the branch that is checked out, not from project.default_branch.',
    '- Default-branch advisory. Read the current branch with git rev-parse --abbrev-ref HEAD and compare it to project.default_branch from openspec/gitlabintegration.yml. If they are equal, warn before suggesting implementation that further development is better done on a branch with a merge request, naming the branch that is checked out, and strongly recommend both. Offer to create a branch named after the change with the same iid prefix, and to publish it and create its merge request in the same step. The contributor can accept the branch only. Always add that the contributor must be sure to branch from the correct parent branch, because the default branch is not necessarily the right parent. If the branches differ, raise no default-branch advisory. If the branch cannot be read, say nothing about branching. At propose the advisory never blocks the change, and after a decline it is not repeated during propose.',
    '- Missing merge request advisory. When work is on a branch other than the default, look for an open merge request with that branch as its source using list_merge_requests, matching sourceBranch in the results because the tool cannot filter by source branch. If one exists, offer nothing, name it with its link as the destination of this work, tell the contributor to switch branches if it is not the intended destination, and do not wait for an answer. If none exists, say so and offer to create one targeting the branch the work started from, publishing the branch with git push first when it has no remote counterpart. The body of a merge request you create must begin with the OpenSpec explanation, read from the managed content of references/merge-request-template.md in the lifecycle skill without its marker lines, ahead of every other part of the body. Never add the explanation to a merge request that already exists. A merge request you create must repeat the issue''s change spec backlink verbatim, declare the bound issue closed with the word Closes followed by the reference `#<iid>` or `<group>/<project>#<iid>` when the issue is in another project, and be assigned to the user creating it. It must also link every delta spec file in the change on the current content branch, with the exact sentence "The complete description and rationale for changes is stored in one or more delta specs including this one:" immediately before every linked item. Repeat that sentence before every link, not once for a shared list. With no delta-spec files, write no delta-spec link and no sentence. Add no empty template sections or copied specification, design, or task bodies; short notes are limited to implementation deviations, unverified behavior, or specific review risks. Preserve contributor-authored MR content outside integration-written links. Merge request assignment is unconditional while issue assignment only happens for an unassigned issue.',
    '- OpenSpec version advisory. At the start of propose, run openspec version --check --json and read openspec_version.setup and openspec_version.generated from openspec/gitlabintegration.yml. Raise the advisory when update.status is available, or when version differs from openspec_version.generated. When update.status is offline or disabled, or the command fails, compare version with openspec_version.generated only and report no error. The advisory states the installed version, update.latest when known, and the setup and generated values, with not recorded for a missing value, and recommends running sh .agents/skills/openspec-gitlab-integration/scripts/configure-project.sh, or configure-project.ps1 on Windows. Do not install or upgrade OpenSpec and do not run the script yourself. Raise it once per change, never block the work, and say nothing about versions when nothing differs.',
    '- Capability names such as get_work_item, save_work_item, list_merge_requests and get_user are GitLab MCP tool names. When no GitLab MCP tool is reachable and glab is authenticated, run each one through its glab form in the GitLab Tool Mapping of .agents/skills/openspec-gitlab-integration/references/integration.md, preferring a dedicated glab subcommand and using glab api only for work item status. Never use curl, a REST or GraphQL call outside glab, or the web UI.'
  )
}

function Get-GitlabApplyGuidanceBody {
  return @(
    '- Before implementing, read the bound issue with get_work_item using the gitlab_issue_iid in proposal.md. Never decide from gitlab_issue_status or gitlab_issue_labels in frontmatter, because they are stale caches.',
    '- The in-progress transition is an idempotent re-assert. If the issue is already in progress, write nothing and continue. If it is in any position other than in progress or done, the creation-time write was missed, so write the in-progress position recorded in openspec/gitlabintegration.yml, re-read the issue to confirm, and report the correction.',
    '- Branch and merge request advisories. Before the first code edit, read the current branch and look for an open merge request with that branch as its source, matching sourceBranch in the list_merge_requests results. On the default branch, raise the default-branch advisory again, even if it was declined at propose. On another branch with no open merge request, raise the missing merge request advisory again. In both cases wait for an explicit answer before you edit code. A no lets implementation continue on the current branch. If an open merge request exists, name it with its link as the destination of the work and do not wait. If the session cannot ask the contributor a question, as in CI or a GitLab Duo flow, never wait. On the default branch, edit no code, stop, and report the iid-slug branch that the contributor can create to continue. On a branch with no merge request, write the advisory to the output, continue, and state that the confirmation was skipped. If the branch cannot be read, raise nothing.',
    '- Refresh gitlab_issue_status and gitlab_issue_labels in proposal.md frontmatter to the values just read or written. Never close the issue during apply, and never copy design.md or tasks.md into GitLab.',
    '- OpenSpec version advisory. At the start of apply, run openspec version --check --json and read openspec_version.setup and openspec_version.generated from openspec/gitlabintegration.yml. Raise the advisory when update.status is available, or when version differs from openspec_version.generated. When update.status is offline or disabled, or the command fails, compare version with openspec_version.generated only and report no error. The advisory states the installed version, update.latest when known, and the setup and generated values, with not recorded for a missing value, and recommends running sh .agents/skills/openspec-gitlab-integration/scripts/configure-project.sh, or configure-project.ps1 on Windows. Do not install or upgrade OpenSpec and do not run the script yourself. Raise it once per change, never block the work, and say nothing about versions when nothing differs.',
    '- Capability names such as get_work_item, save_work_item, list_merge_requests and get_user are GitLab MCP tool names. When no GitLab MCP tool is reachable and glab is authenticated, run each one through its glab form in the GitLab Tool Mapping of .agents/skills/openspec-gitlab-integration/references/integration.md, preferring a dedicated glab subcommand and using glab api only for work item status. Never use curl, a REST or GraphQL call outside glab, or the web UI.'
  )
}

function Get-GitlabArchiveGuidanceBody {
  return @(
    '- Archive order is strict. Complete the OpenSpec archive first, including the delta spec sync when the user chooses it. If archive failed or was not run, write nothing to GitLab.',
    '- Then find the open merge request whose source branch is the current branch, matching sourceBranch in the list_merge_requests results. On the default branch there is none. On a working branch with none, say so and offer to create one with the closing reference. If the contributor accepts, create it and continue with it.',
    '- With an open merge request, defer the closure to it. Build the managed block backlink, the merge request body backlink and the spec links from the merge request target branch, and point the backlink at the archived change location. These links resolve once the merge completes. Rebuild every merge request delta-spec link as <project.web_url>/-/blob/<target-branch>/openspec/changes/archive/<archived-dir>/specs/<capability>/spec.md, keeping the exact sentence "The complete description and rationale for changes is stored in one or more delta specs including this one:" immediately before every linked item. With no delta-spec files, write no link and no sentence. Make sure the merge request body has a closing reference to the bound issue, with the word Closes followed by `#<iid>`, or by `<group>/<project>#<iid>` when the issue is in another project, and append one line if none exists, never a second copy. Post a short note linking each affected openspec/specs capability spec.md. Status mode writes no status. Labels mode removes the in_progress label, adds the done label when configured and omits any label configured as none. Neither mode sends a closed state. Re-read the issue and confirm that it is open in that position, and re-read the merge request and confirm the closing reference.',
    '- With no merge request, on the default branch or after the contributor declined the offer, the done transition is mandatory. Build the links from the branch that is checked out, not from project.default_branch, and post the spec link note. Status mode calls save_work_item with tracking.statuses.done.id as status_id and sends no closed state. Labels mode removes the in_progress label, adds the done label when configured, omits any label configured as none, and sets the state to closed. Re-read the issue with get_work_item and confirm both the done position and that the issue is closed. An issue already closed by an earlier merge gets the done position only if it is missing.',
    '- A write or check that did not take effect is reported to the user and archive is not reported as complete. If GitLab is unreachable, archive locally and report both skipped steps, the closing reference check and the done fallback, and the issue they apply to.',
    '- Capability names such as get_work_item, save_work_item, list_merge_requests and get_user are GitLab MCP tool names. When no GitLab MCP tool is reachable and glab is authenticated, run each one through its glab form in the GitLab Tool Mapping of .agents/skills/openspec-gitlab-integration/references/integration.md, preferring a dedicated glab subcommand and using glab api only for work item status. Never use curl, a REST or GraphQL call outside glab, or the web UI.'
  )
}

function Get-GitlabGateSnippet {
  $s = [System.Collections.Generic.List[string]]::new()
  $s.Add('context: |')
  foreach ($l in (Get-GitlabContextBody)) { $s.Add('  ' + $l) }
  $s.Add('')
  $s.Add('rules:')
  $s.Add('  proposal:')
  foreach ($l in (Get-GitlabRulesBody)) { $s.Add('    ' + $l) }
  $s.Add('')
  $s.Add('operations:')
  $s.Add('  apply:')
  $s.Add('    guidance:')
  foreach ($l in (Get-GitlabApplyGuidanceBody)) { $s.Add('      ' + $l) }
  $s.Add('  archive:')
  $s.Add('    guidance:')
  foreach ($l in (Get-GitlabArchiveGuidanceBody)) { $s.Add('      ' + $l) }
  return ($s -join [Environment]::NewLine)
}

function Expand-ManagedRegion([string]$Indent, [string]$Begin, [string]$End, [string[]]$Body) {
  $r = [System.Collections.Generic.List[string]]::new()
  $r.Add($Indent + $Begin)
  foreach ($b in $Body) { $r.Add($Indent + $b) }
  $r.Add($Indent + $End)
  return $r.ToArray()
}

# Replay a buffered key body: the sentinel marks where an existing region was
# found, so it is rebuilt in place. With no sentinel the region is appended,
# after the trailing blank lines are lifted past it so the separator before
# the next key survives.
function Resolve-ManagedBuffer {
  param(
    [System.Collections.Generic.List[string]]$Buffer,
    [bool]$Placed,
    [string]$Indent,
    [string]$Begin,
    [string]$End,
    [string[]]$Body
  )
  $region = Expand-ManagedRegion $Indent $Begin $End $Body
  $items = [System.Collections.Generic.List[string]]::new($Buffer)
  $trail = 0
  if (-not $Placed) {
    while ($items.Count -gt 0 -and [string]::IsNullOrWhiteSpace($items[$items.Count - 1])) {
      $items.RemoveAt($items.Count - 1); $trail++
    }
  }
  $outLines = [System.Collections.Generic.List[string]]::new()
  foreach ($l in $items) {
    if ([string]::Equals($l, $GateSentinel, [StringComparison]::Ordinal)) {
      $outLines.AddRange([string[]]$region)
    } else {
      $outLines.Add($l)
    }
  }
  if (-not $Placed) {
    $outLines.AddRange([string[]]$region)
    for ($i = 0; $i -lt $trail; $i++) { $outLines.Add('') }
  }
  return $outLines.ToArray()
}

function Merge-GitlabContext([string[]]$Lines) {
  $body = Get-GitlabContextBody
  $out = [System.Collections.Generic.List[string]]::new()
  $buf = [System.Collections.Generic.List[string]]::new()
  $state = 0; $indent = ''; $placed = $false; $skip = $false

  foreach ($line in $Lines) {
    if ($state -eq 0) {
      # A bare `context:` is a null value; normalize it to a block scalar.
      if ($line -match '^context:[ \t]*$')   { $out.Add('context: |'); $state = 1; continue }
      if ($line -match '^context:[ \t]*\|')  { $out.Add($line); $state = 1; continue }
      $out.Add($line); continue
    }
    if ($state -eq 1) {
      if ($line -match '^[^ \t]') {                                      # scalar ended
        $ind = if ($indent -ne '') { $indent } else { '  ' }
        $out.AddRange([string[]](Resolve-ManagedBuffer $buf $placed $ind $GateCtxBegin $GateCtxEnd $body))
        $buf.Clear(); $state = 2; $out.Add($line); continue
      }
      if ([string]::IsNullOrWhiteSpace($line)) { $buf.Add($line); continue }
      if ($indent -eq '') { $indent = ([regex]::Match($line, '^[ \t]+')).Value }
      if ($line.Contains($GateCtxBegin)) { $skip = $true; $buf.Add($GateSentinel); $placed = $true; continue }
      if ($line.Contains($GateCtxEnd))   { $skip = $false; continue }
      if ($skip) { continue }
      $buf.Add($line); continue
    }
    $out.Add($line)
  }

  if ($state -eq 1) {
    $ind = if ($indent -ne '') { $indent } else { '  ' }
    $out.AddRange([string[]](Resolve-ManagedBuffer $buf $placed $ind $GateCtxBegin $GateCtxEnd $body))
  } elseif ($state -eq 0) {
    $out.Add('')
    $out.Add('context: |')
    $out.AddRange([string[]](Expand-ManagedRegion '  ' $GateCtxBegin $GateCtxEnd $body))
  }
  return $out.ToArray()
}

function Merge-GitlabProposalRules([string[]]$Lines) {
  $body = Get-GitlabRulesBody
  $out = [System.Collections.Generic.List[string]]::new()
  $buf = [System.Collections.Generic.List[string]]::new()
  $pb  = [System.Collections.Generic.List[string]]::new()
  $state = 0; $pind = '  '; $itemind = ''; $placed = $false; $skip = $false

  foreach ($line in $Lines) {
    if ($state -eq 0) {
      if ($line -match '^rules:[ \t]*$') { $out.Add($line); $state = 1; continue }
      $out.Add($line); continue
    }
    if ($state -eq 1) {
      # Blank lines are held back so a created `proposal:` is inserted before
      # them rather than after, keeping the separator before the next key.
      if ([string]::IsNullOrWhiteSpace($line)) { $pb.Add($line); continue }
      if ($line -match '^[^ \t]') {                                      # mapping ended
        $out.Add($pind + 'proposal:')
        $out.AddRange([string[]](Expand-ManagedRegion ($pind + '  ') $GateRuleBegin $GateRuleEnd $body))
        $out.AddRange($pb); $pb.Clear()
        $state = 4; $out.Add($line); continue
      }
      $out.AddRange($pb); $pb.Clear()
      if ($line -match '^([ \t]+)proposal:[ \t]*$') {
        $pind = $Matches[1]; $out.Add($line); $state = 2; continue
      }
      $out.Add($line); continue
    }
    if ($state -eq 2) {
      if (-not [string]::IsNullOrWhiteSpace($line)) {
        $cur = ([regex]::Match($line, '^[ \t]*')).Value
        if ($cur.Length -le $pind.Length) {                              # sequence ended
          $ind = if ($itemind -ne '') { $itemind } else { $pind + '  ' }
          $out.AddRange([string[]](Resolve-ManagedBuffer $buf $placed $ind $GateRuleBegin $GateRuleEnd $body))
          $buf.Clear(); $state = 4; $out.Add($line); continue
        }
        if ($itemind -eq '') { $itemind = $cur }
      }
      if ($line.Contains($GateRuleBegin)) { $skip = $true; $buf.Add($GateSentinel); $placed = $true; continue }
      if ($line.Contains($GateRuleEnd))   { $skip = $false; continue }
      if ($skip) { continue }
      $buf.Add($line); continue
    }
    $out.Add($line)
  }

  if ($state -eq 2) {
    $ind = if ($itemind -ne '') { $itemind } else { $pind + '  ' }
    $out.AddRange([string[]](Resolve-ManagedBuffer $buf $placed $ind $GateRuleBegin $GateRuleEnd $body))
  } elseif ($state -eq 1) {
    $out.Add($pind + 'proposal:')
    $out.AddRange([string[]](Expand-ManagedRegion ($pind + '  ') $GateRuleBegin $GateRuleEnd $body))
    $out.AddRange($pb)
  } elseif ($state -eq 0) {
    $out.Add('')
    $out.Add('rules:')
    $out.Add('  proposal:')
    $out.AddRange([string[]](Expand-ManagedRegion '    ' $GateRuleBegin $GateRuleEnd $body))
  }
  return $out.ToArray()
}

# Merge a managed region into the sequence at a nested key path such as
# `operations/apply/guidance`, creating any key along the path that is
# absent and leaving sibling keys and hand-written entries untouched.
#
# Like the other merges it is line-based. It descends only through direct
# children of each mapping, so a same-named key nested deeper is never
# mistaken for one on the path. A mapping that ends before the path is
# complete gets the missing keys appended at its own child indent.
function Merge-GitlabPath([string[]]$Lines, [string]$Path, [string]$Begin, [string]$End, [string[]]$Body) {
  $keys = $Path -split '/'
  $n = $keys.Count
  $out = [System.Collections.Generic.List[string]]::new()
  $buf = [System.Collections.Generic.List[string]]::new()
  $pb  = [System.Collections.Generic.List[string]]::new()
  $mind = @{}; $cind = @{}
  $d = 0; $done = $false; $itemind = ''; $placed = $false; $skip = $false

  # The keys on the path from index $From on, then the region, at $Ind.
  $tail = {
    param([int]$From, [string]$Ind)
    $t = [System.Collections.Generic.List[string]]::new()
    for ($k = $From; $k -lt $n; $k++) { $t.Add($Ind + $keys[$k] + ':'); $Ind = $Ind + '  ' }
    $t.AddRange([string[]](Expand-ManagedRegion $Ind $Begin $End $Body))
    return , $t.ToArray()
  }
  $childInd = {
    param([int]$Depth)
    if ($cind.ContainsKey($Depth)) { return $cind[$Depth] }
    return (' ' * ($mind[$Depth] + 2))
  }

  foreach ($line in $Lines) {
    if ($done) { $out.Add($line); continue }
    if ($d -eq 0) {
      if ($line -match ('^' + [regex]::Escape($keys[0]) + ':[ \t]*$')) { $d = 1; $mind[1] = 0 }
      $out.Add($line); continue
    }
    if ($d -lt $n) {
      # Blank lines are held back so created keys are inserted before them
      # rather than after, keeping the separator before the next key.
      if ([string]::IsNullOrWhiteSpace($line)) { $pb.Add($line); continue }
      $len = ([regex]::Match($line, '^[ \t]*')).Length
      if ($len -le $mind[$d]) {                                          # mapping ended
        $out.AddRange([string[]](& $tail $d (& $childInd $d)))
        $out.AddRange($pb); $pb.Clear()
        $done = $true; $out.Add($line); continue
      }
      $out.AddRange($pb); $pb.Clear()
      if (-not $cind.ContainsKey($d) -and $line -notmatch '^[ \t]*#') { $cind[$d] = $line.Substring(0, $len) }
      if ($cind.ContainsKey($d) -and $len -eq $cind[$d].Length -and
          $line -match ('^[ \t]+' + [regex]::Escape($keys[$d]) + ':[ \t]*$')) {
        $d++; $mind[$d] = $len
      }
      $out.Add($line); continue
    }
    # $d -eq $n, inside the sequence
    if (-not [string]::IsNullOrWhiteSpace($line)) {
      $cur = ([regex]::Match($line, '^[ \t]*')).Value
      if ($cur.Length -le $mind[$n]) {                                   # sequence ended
        $ind = if ($itemind -ne '') { $itemind } else { ' ' * ($mind[$n] + 2) }
        $out.AddRange([string[]](Resolve-ManagedBuffer $buf $placed $ind $Begin $End $Body))
        $buf.Clear(); $done = $true; $out.Add($line); continue
      }
      if ($itemind -eq '' -and $line -notmatch '^[ \t]*#') { $itemind = $cur }
    }
    if ($line.Contains($Begin)) { $skip = $true; $buf.Add($GateSentinel); $placed = $true; continue }
    if ($line.Contains($End))   { $skip = $false; continue }
    if ($skip) { continue }
    $buf.Add($line)
  }

  if (-not $done) {
    if ($d -eq $n) {
      $ind = if ($itemind -ne '') { $itemind } else { ' ' * ($mind[$n] + 2) }
      $out.AddRange([string[]](Resolve-ManagedBuffer $buf $placed $ind $Begin $End $Body))
    } elseif ($d -eq 0) {
      $out.Add('')
      $out.AddRange([string[]](& $tail 0 ''))
    } else {
      $out.AddRange([string[]](& $tail $d (& $childInd $d)))
      $out.AddRange($pb)
    }
  }
  return $out.ToArray()
}

function Set-GitlabGate {
  $cfg = Join-Path $ProjectRoot 'openspec/config.yaml'
  Write-Host 'Applying the GitLab gate to openspec/config.yaml'

  if (-not (Test-Path $cfg)) {
    Write-Warning 'openspec/config.yaml does not exist, so the GitLab gate was not applied.'
    Write-Warning "'openspec init' normally creates it. Create it and re-run, or add this yourself:"
    Write-Host (Get-GitlabGateSnippet)
    return
  }

  $raw = [IO.File]::ReadAllText($cfg)
  $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
  $lines = [System.Collections.Generic.List[string]]::new([string[]]($raw -split "`r?`n"))
  if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }

  # Both merges are line-based, so they need the shapes they know how to edit:
  # `context:` as a block scalar, `rules:` and `proposal:` as nested mappings.
  # An inline or flow form is reported rather than guessed at.
  $inRules = $false; $bad = $false
  foreach ($line in $lines) {
    if ($line -match '^context:[ \t]*(\||$)') { continue }
    if ($line -match '^context:')             { $bad = $true; continue }
    if ($line -match '^rules:[ \t]*$')        { $inRules = $true; continue }
    if ($line -match '^rules:')               { $bad = $true; continue }
    if ($inRules -and $line -match '^[^ \t]') { $inRules = $false; continue }
    if ($inRules -and $line -match '^[ \t]+proposal:[ \t]*$') { continue }
    if ($inRules -and $line -match '^[ \t]+proposal:')        { $bad = $true }
  }
  # `operations` is read the same way. Only the apply and archive operations
  # are touched, so an inline `guidance` under another operation is none of
  # this installer's business.
  $inOps = $false; $opsIndent = -1; $inOpsKey = $false
  foreach ($line in $lines) {
    if ($line -match '^operations:[ \t]*$') { $inOps = $true; $opsIndent = -1; $inOpsKey = $false; continue }
    if ($line -match '^operations:')         { $bad = $true; continue }
    if ($inOps -and $line -match '^[^ \t]') { $inOps = $false; $inOpsKey = $false }
    if (-not $inOps -or $line -match '^[ \t]*($|#)') { continue }
    $len = ([regex]::Match($line, '^[ \t]*')).Length
    if ($opsIndent -lt 0) { $opsIndent = $len }
    if ($len -eq $opsIndent) {
      $inOpsKey = $false
      if ($line -match '^[ \t]+(apply|archive):[ \t]*$') { $inOpsKey = $true }
      elseif ($line -match '^[ \t]+(apply|archive):')    { $bad = $true }
    } elseif ($inOpsKey -and $line -match '^[ \t]+guidance:' -and $line -notmatch '^[ \t]+guidance:[ \t]*$') {
      $bad = $true
    }
  }
  if ($bad) {
    Write-Warning "openspec/config.yaml writes 'context', 'rules', 'rules.proposal' or 'operations' in an inline form."
    Write-Warning 'The gate merges line by line and will not rewrite that shape, so it was left alone.'
    Write-Warning 'Fold this in by hand:'
    Write-Host (Get-GitlabGateSnippet)
    return
  }

  $stripped = [System.Collections.Generic.List[string]]::new()
  $inLegacy = $false
  foreach ($line in $lines) {
    if ($line.Contains($GateLegacyBegin)) { $inLegacy = $true; continue }
    if ($line.Contains($GateLegacyEnd))   { $inLegacy = $false; continue }
    if (-not $inLegacy) { $stripped.Add($line) }
  }

  $merged = Merge-GitlabProposalRules (Merge-GitlabContext $stripped.ToArray())
  $merged = Merge-GitlabPath $merged 'operations/apply/guidance' $GateApplyBegin $GateApplyEnd (Get-GitlabApplyGuidanceBody)
  $merged = Merge-GitlabPath $merged 'operations/archive/guidance' $GateArchiveBegin $GateArchiveEnd (Get-GitlabArchiveGuidanceBody)
  $updated = ($merged -join $nl) + $nl

  if ($updated -eq $raw) {
    Write-Host "  already current: $cfg"
    return
  }
  [IO.File]::WriteAllText($cfg, $updated, (New-Object Text.UTF8Encoding($false)))
  Write-Host "  written: $cfg"
}

# ---------------------------------------------------------------------------
# Phase 2, step 4, follow-up: warn when the mandate has no binding behind it
# ---------------------------------------------------------------------------
# The gate above declares the binding mandatory, so a project that has the
# gate but no valid openspec/gitlabintegration.yml is about to meet the setup
# flow on its first OpenSpec request. Saying so now, at install time, means
# nobody learns it from an agent. Silent once a valid binding file exists.
function Test-BindingValid([string]$Path) {
  $t = [IO.File]::ReadAllText($Path)
  return ($t -match '(?m)^project:') -and ($t -match '(?m)^[ \t]+id:') -and
    ($t -match '(?m)^[ \t]+web_url:') -and ($t -match '(?m)^[ \t]+default_branch:') -and
    ($t -match '(?m)^tracking:')
}

function Write-MissingBindingWarning {
  $cfg = Join-Path $ProjectRoot 'openspec/config.yaml'
  $binding = Join-Path $ProjectRoot 'openspec/gitlabintegration.yml'
  if (-not (Test-Path $cfg)) { return }
  if (-not ([IO.File]::ReadAllText($cfg)).Contains($GateCtxBegin)) { return }
  if ((Test-Path $binding) -and (Test-BindingValid $binding)) { return }
  Write-Warning 'openspec/config.yaml declares the GitLab binding mandatory, but openspec/gitlabintegration.yml is missing or incomplete.'
  Write-Warning 'The first OpenSpec request in this project will run the setup flow to create it:'
  Write-Warning "  .agents/skills/$GitlabSkill/references/setup.md"
  Write-Warning 'It needs GitLab MCP tools or an authenticated glab, and asks only for a project confirmation and the tracking choices.'
}

# ---------------------------------------------------------------------------
# Phase 2, step 5: create or refresh the default issue and merge request templates
# ---------------------------------------------------------------------------
# The source travels with this skill. The merge runs in Node so the shell and
# PowerShell installers share byte-preservation and marker-validation behavior.
# Keep this program byte-identical to issue_template_merge_program in the shell
# installer. Usage: node merge.js <source.md> <target.md>.
function Get-IssueTemplateMergeProgram {
  return @'
'use strict';
var fs = require('fs');
var path = require('path');

var source = process.argv[2];
var target = process.argv[3];
var START = '<!-- >>> openspec-gitlab-integration managed description template >>> -->';
var END = '<!-- <<< openspec-gitlab-integration managed description template <<< -->';

function finish(code, result, detail) {
  process.stdout.write(result + '\n' + (target ? path.resolve(target) : '') + '\n' + (detail || '') + '\n');
  process.exit(code);
}

function markers(text) {
  var starts = [];
  var ends = [];
  var at = 0;
  while ((at = text.indexOf(START, at)) !== -1) { starts.push(at); at += START.length; }
  at = 0;
  while ((at = text.indexOf(END, at)) !== -1) { ends.push(at); at += END.length; }
  return { starts: starts, ends: ends };
}

function oneOrderedPair(info) {
  return info.starts.length === 1 && info.ends.length === 1 && info.starts[0] < info.ends[0];
}

if (!source || !target) finish(2, 'failed', 'usage: merge.js <source.md> <target.md>');

var sourceText;
try {
  sourceText = fs.readFileSync(source, 'utf8');
} catch (e) {
  finish(4, 'source-unavailable', e.message);
}
var sourceMarkers = markers(sourceText);
if (!oneOrderedPair(sourceMarkers)) {
  finish(3, 'source-unavailable', 'expected exactly one complete, ordered marker pair');
}
var sourceRegion = sourceText.slice(sourceMarkers.starts[0], sourceMarkers.ends[0] + END.length);

var targetText = '';
var existed = true;
try {
  targetText = fs.readFileSync(target, 'utf8');
} catch (e) {
  if (e.code === 'ENOENT') {
    existed = false;
  } else {
    finish(4, 'failed', e.message);
  }
}

function writeIfChanged(text) {
  var result = existed ? 'updated' : 'created';
  if (existed && text === targetText) finish(0, 'unchanged', 'managed content is current');
  try {
    fs.mkdirSync(path.dirname(path.resolve(target)), { recursive: true });
    fs.writeFileSync(target, text, { encoding: 'utf8' });
  } catch (e) {
    finish(4, 'failed', e.message);
  }
  finish(0, result, 'managed content written');
}

if (!existed) writeIfChanged(sourceText);

var targetMarkers = markers(targetText);
if (targetMarkers.starts.length === 0 && targetMarkers.ends.length === 0) {
  var separator = '';
  if (targetText.length > 0 && !targetText.endsWith('\n\n')) {
    separator = targetText.endsWith('\n') ? '\n' : '\n\n';
  }
  writeIfChanged(targetText + separator + sourceText);
}
if (!oneOrderedPair(targetMarkers)) {
  finish(3, 'malformed', 'expected zero markers or exactly one complete, ordered marker pair; target left unchanged');
}

var prefix = targetText.slice(0, targetMarkers.starts[0]);
var suffix = targetText.slice(targetMarkers.ends[0] + END.length);
writeIfChanged(prefix + sourceRegion + suffix);
'@
}

# Merges the managed region of the bundled source into the target and reports
# the outcome. Every outcome returns normally, so a failure for one template
# never stops the next one.
function Merge-ManagedTemplate {
  param([string]$Kind, [string]$What, [string]$Source, [string]$Target)
  Write-Host "Configuring the default $What in $Target"

  $dir = Join-Path ([IO.Path]::GetTempPath()) ('openspec-template-' + [guid]::NewGuid().ToString('N'))
  $lines = @()
  $rc = 1
  try {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $prog = Join-Path $dir 'merge.js'
    [IO.File]::WriteAllText($prog, (Get-IssueTemplateMergeProgram), (New-Object Text.UTF8Encoding($false)))
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      $lines = @(& node $prog $Source $Target 2>&1 | ForEach-Object { "$_" })
      $rc = $LASTEXITCODE
    } finally {
      $ErrorActionPreference = $prev
    }
  } catch {
    Write-Warning "Could not update ${Target}: $($_.Exception.Message)"
    return
  } finally {
    Remove-Item -Recurse -Force $dir -ErrorAction SilentlyContinue
  }

  $result = if ($lines.Count -ge 1) { $lines[0] } else { '' }
  $where = if ($lines.Count -ge 2) { $lines[1] } else { $Target }
  $detail = if ($lines.Count -ge 3) { $lines[2] } else { '' }
  switch ($result) {
    'created' { Write-Host "  created: $where" }
    'updated' { Write-Host "  updated: $where" }
    'unchanged' { Write-Host "  already current: $where" }
    'malformed' {
      Write-Warning "$where has incomplete, duplicated, or reversed managed markers ($detail)."
      Write-Warning 'The file was left unchanged. Fix the markers, then re-run.'
    }
    'source-unavailable' {
      Write-Warning "$Kind template source $Source is missing or invalid ($detail)."
      Write-Warning "$Target was left unchanged; other project configuration continues."
    }
    default {
      $why = if ($detail) { $detail } else { ($lines -join ' ') }
      Write-Warning "Could not update ${Target} (exit ${rc}): $why"
    }
  }
}

function Set-IssueTemplate {
  param([string]$Source)
  if (-not $Source) { $Source = Join-Path $PSScriptRoot '../references/issue-template.md' }
  $target = Join-Path (Join-Path (Join-Path $ProjectRoot '.gitlab') 'issue_templates') 'Default.md'
  Merge-ManagedTemplate -Kind 'Issue' -What 'issue description' -Source $Source -Target $target
}

function Set-MergeRequestTemplate {
  param([string]$Source)
  if (-not $Source) { $Source = Join-Path $PSScriptRoot '../references/merge-request-template.md' }
  $target = Join-Path (Join-Path (Join-Path $ProjectRoot '.gitlab') 'merge_request_templates') 'Default.md'
  Merge-ManagedTemplate -Kind 'Merge request' -What 'merge request description' -Source $Source -Target $target
}

# ---------------------------------------------------------------------------
# Phase 2, step 6: install the bundled .gitlab/duo/agent-config.yml
# ---------------------------------------------------------------------------
# The source travels with this skill. Installation stages the selected bytes in
# the target directory before replacing anything. With no explicit override it
# is a plain copy; the override edits only the first top-level image line in the
# staged copy and preserves every other byte, including line endings.

function Test-DuoConfigSource([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
  $stream = $null
  try {
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    return $true
  } catch {
    return $false
  } finally {
    if ($null -ne $stream) { $stream.Dispose() }
  }
}

# Writes the override to a staged file, or returns $false without writing when
# the source has no top-level image. This is text replacement, not YAML parsing.
function Copy-DuoConfigWithImage([string]$Source, [string]$Target, [string]$Image) {
  $text = [IO.File]::ReadAllText($Source)
  $match = [regex]::Match($text, '(?m)^image:[^\r\n]*(\r?\n|$)')
  if (-not $match.Success) { return $false }
  $output = $text.Substring(0, $match.Index) + 'image: ' + $Image + $match.Groups[1].Value +
    $text.Substring($match.Index + $match.Length)
  [IO.File]::WriteAllText($Target, $output, (New-Object Text.UTF8Encoding($false)))
  return $true
}

function Set-DuoAgentConfig {
  param([string]$Source)
  if (-not $Source) { $Source = Join-Path $PSScriptRoot '../references/agent-config.yml' }
  $dir = Join-Path (Join-Path $ProjectRoot '.gitlab') 'duo'
  $file = Join-Path $dir 'agent-config.yml'
  $backup = Join-Path $dir 'agent-config.bak'
  Write-Host "Installing the bundled GitLab Duo flow configuration in $file"

  # Validation precedes every target and backup write.
  if (-not (Test-DuoConfigSource $Source)) {
    throw "bundled Duo configuration source is unavailable or not a readable regular file: $Source; $file and $backup were left unchanged"
  }

  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $staged = Join-Path $dir ('.agent-config-' + [guid]::NewGuid().ToString('N') + '.tmp')
  try {
    if ($DuoImageExplicit) {
      if (-not (Copy-DuoConfigWithImage $Source $staged $DuoImage)) {
        throw "cannot apply -DuoImage because $Source has no top-level image"
      }
    } else {
      [IO.File]::Copy($Source, $staged, $false)
    }
  } catch {
    Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
    throw "$($_.Exception.Message); $file and $backup were left unchanged"
  }

  $hadTarget = Test-Path -LiteralPath $file
  if ($hadTarget) {
    try {
      if (Test-Path -LiteralPath $backup) {
        [IO.File]::Replace($file, $backup, [NullString]::Value)
      } else {
        [IO.File]::Move($file, $backup)
      }
    } catch {
      Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
      throw "could not move $file to $backup before installation: $($_.Exception.Message)"
    }
    Write-Host "  backed up: $file -> $backup (any older backup was replaced)"
  }

  try {
    [IO.File]::Move($staged, $file)
  } catch {
    $placementError = $_.Exception.Message
    Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
    if ($hadTarget) {
      try {
        [IO.File]::Copy($backup, $file, $true)
      } catch {
        throw "could not place the staged configuration or restore ${file}: $placementError; the previous target remains at $backup"
      }
      throw "could not place the staged configuration at ${file}: $placementError; the previous target was restored and the backup remains at $backup"
    }
    throw "could not place the staged configuration at ${file}: $placementError"
  }

  if ($DuoImageExplicit) {
    Write-Host "  installed: $file (top-level image: $DuoImage)"
  } else {
    Write-Host "  installed: $file (exact bundled copy)"
  }
}

# ---------------------------------------------------------------------------
# Phase 2, step 7: report, never delete, skills left in the user profile
# ---------------------------------------------------------------------------
function Write-ProfileSkillWarning {
  $stale = @(Get-ChildItem -Path $ProfileSkills -Directory -Filter 'openspec-*' -ErrorAction SilentlyContinue |
    Where-Object { Test-Path (Join-Path $_.FullName 'SKILL.md') }).Count
  if ($stale -eq 0) { return }

  Write-Warning "$stale OpenSpec skill(s) are also installed in your user profile ($ProfileSkills)."
  Write-Warning 'Project skills take precedence by name, so these are redundant and will drift.'
  Write-Warning "Remove them with:  Remove-Item -Recurse -Force $ProfileSkills/openspec-*"
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
Write-Banner
Set-GitlabMcpConfig
Install-OpenspecCli
New-ProjectSkills
Set-OpenspecVersionRecord
Set-GitlabGate
Write-MissingBindingWarning
Set-IssueTemplate
Set-MergeRequestTemplate
Set-DuoAgentConfig
Write-ProfileSkillWarning

Write-Host @"

Done, OpenSpec GitLab Integration configure-project $OpenspecDuoVersion

Next steps
  - Commit the generated files. GitLab Duo flows, CI and the GitLab UI read
    project-level skills only, so they must be in the repository:
        git add .agents/skills openspec .gitlab/duo/agent-config.yml .gitlab/issue_templates/Default.md .gitlab/merge_request_templates/Default.md
  - Merge .gitlab/duo/agent-config.yml to the default branch. GitLab Duo
    reads it only from there, so flows on other branches keep the image the
    default branch sets.
  - Then use /skills to confirm they are loaded, and ask Duo to use the
    openspec-propose skill to start.
  - Re-run this script any time: it updates the CLI, regenerates the skills
    without modifying the generated files, refreshes the GitLab gate and
    managed templates, and reinstalls the bundled Duo configuration. An
    existing .gitlab/duo/agent-config.yml is preserved at
    .gitlab/duo/agent-config.bak, replacing the previous backup.

Workflow set
  The six core workflows are installed by default. For all twelve:
      openspec config set profile custom
      openspec config set workflows '["propose","explore","new","continue","apply","update","ff","sync","archive","bulk-archive","verify","onboard"]'
      .\.agents\skills\openspec-gitlab-integration\scripts\$ScriptName

RESTART GITLAB DUO
  The skills generated by this run are invisible to any Duo session that is
  already open.
  - In an IDE (VS Code, JetBrains, Visual Studio): restart the GitLab Duo
    extension by reloading or restarting the IDE window. Opening a new chat
    is NOT enough, because the extension loads skills once at startup.
  - In the Duo CLI or the GitLab web UI: start a new Duo conversation.
  A GitLab MCP server written to mcp.json is invisible to a running client in
  the same way: the client reads that file once at startup, so restart GitLab
  Duo before expecting GitLab MCP tools. On first connect the server asks you to
  authorize in a browser, and each tool is approved per session.
"@
if ($McpWritten) {
  Write-Host ''
  Write-Host 'This run changed GitLab Duo user configuration outside the repository:'
  Write-Host "  $McpWritten"
}
