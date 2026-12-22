#!/bin/sh
# configure-project.sh
#
# Idempotent project configurator: brings the OpenSpec CLI up to the latest
# release and generates its workflow skills into THIS project for GitLab Duo.
# Safe to re-run at any time; the normal run needs no options.
#
# This script ships inside the openspec-gitlab-integration skill, in its
# scripts/ directory. It configures the project the skill is installed in; it
# does not place or update the skill, because it cannot run unless the skill is
# already there.
#
# Phase 0 - GitLab MCP configuration (runs first)
#   Makes sure GitLab Duo has a GitLab MCP server configured, so a session
#   that starts with no GitLab MCP tools can reach them after one restart.
#   It adds a `GitLab` entry under `mcpServers` in your Duo USER configuration
#   file, which is outside this repository:
#       GLAB_CONFIG_DIR/duo/mcp.json            when GLAB_CONFIG_DIR is set
#       XDG_CONFIG_HOME/gitlab/duo/mcp.json     when XDG_CONFIG_HOME is set
#       ~/.gitlab/duo/mcp.json                  otherwise (macOS, Linux)
#       %APPDATA%/GitLab/duo/mcp.json           on Windows (Git Bash)
#   The endpoint is https://<host>/api/v4/mcp, with <host> read from this
#   repository's git remote; it is never defaulted to gitlab.com. The merge is
#   additive: other servers are kept, an existing GitLab entry is never
#   rewritten, and a file that is not valid JSON is left untouched. Nothing is
#   pre-approved, so you approve each tool per session. It only warns, never
#   aborts, so the phases below still run. Skip it with --skip-mcp.
#   A running client does not reload this file, so Duo must be restarted.
#
# Phase 1 - the CLI (npm)
#   Runs `openspec --version`. If the command is missing, or the version it
#   prints is older than the latest on npm, installs/updates it with:
#       npm install -g @fission-ai/openspec@latest
#   If OpenSpec is already installed by another method (Homebrew, the
#   standalone installer), the script says so and leaves it alone rather than
#   leaving two copies competing on PATH. It prints the update command for
#   that method, and the npm command, so you can choose.
#
# Phase 2 - the project skills (openspec init/update)
#   1. Generates the skills into this repository at `.agents/skills/`, using
#      the vendor-neutral `agents` target that GitLab Duo reads. It passes
#      `--scope project`, because OpenSpec 2 otherwise puts the skills for
#      this target in your user profile when no scope is saved. A CLI that has
#      no `--scope` option stops the run before generation. After generation,
#      when `openspec/gitlabintegration.yml` exists, the installed OpenSpec
#      version is recorded there as `openspec_version.generated`. The script
#      never creates that file and never writes `openspec_version.setup`.
#   2. Reconciles the project with the configured workflow set, so skills for
#      workflows you have deselected are removed. Generated skill files are
#      left exactly as the OpenSpec CLI wrote them.
#   4. Merges managed regions into `openspec/config.yaml` that make the
#      GitLab binding a precondition and carry the lifecycle behaviour: one in
#      the `context` scalar, one in the `rules.proposal` sequence, which
#      OpenSpec injects into the instructions for every artifact and for the
#      propose step, and one each in `operations.apply.guidance` and
#      `operations.archive.guidance`, which `openspec instructions` returns
#      as operation guidance. Your own entries in those keys are kept, and an
#      inline `context`, `rules`, `rules.proposal` or `operations` is reported
#      rather than rewritten.
#   5. Creates or refreshes `.gitlab/issue_templates/Default.md` and
#      `.gitlab/merge_request_templates/Default.md` from the issue-template and
#      merge-request-template sources bundled with this skill. The merge request
#      default holds only the OpenSpec explanation. Only the marked managed
#      region is replaced; existing text outside it is preserved, and malformed
#      markers are warned about without changing the file.
#   6. Installs the skill's bundled `references/agent-config.yml` as
#      `.gitlab/duo/agent-config.yml`, creating the parent directory when
#      needed. The default target is an exact copy. An explicit --duo-image
#      changes only the first top-level image line. An existing target is moved
#      to `.gitlab/duo/agent-config.bak`, replacing any older backup. The source
#      is validated before either target or backup is changed. Duo reads this
#      file only from the default branch.
#   7. Warns if stale OpenSpec skills are left in your user profile from an
#      older profile-based setup. It reports them; it never deletes them.
#
# Why the project and not your user profile: GitLab Duo serves project-level
# skills to the GitLab UI, editor extensions and the Duo CLI, but user-level
# skills only to the Duo CLI. Flows and CI therefore see committed project
# skills and nothing else. Commit the generated files.
#
# Run it from anywhere inside the project you want to set up, once the skill
# has been placed in that project:
#
#   sh .agents/skills/openspec-gitlab-integration/scripts/configure-project.sh
#
# The target is the root of the git repository you run it from, not the
# directory the script lives in.
#
# Options:
#   --skip-mcp          Do not write GitLab MCP configuration (phase 0).
#   --duo-image <ref>   Image to set in .gitlab/duo/agent-config.yml instead of
#                       the published OpenSpec Duo image (phase 2, step 6).
#   -h, --help          Show usage.
#
# Requirements: node and npm on PATH for phase 1, plus awk, cmp and mktemp.
# Phase 0 needs node (version 20 or later at MCP launch time, for npx) and a
# git remote; without either it warns and moves on.
#
# Notes:
#   - This script runs no OpenSpec config commands of its own and never saves
#     or restores a setting. Generation calls `openspec init`, which does
#     persist OpenSpec settings itself (profile, delivery, workflows); those
#     writes are the CLI's and are left in place. What the script guarantees
#     is that it writes no skills to your user profile. If your `delivery`
#     setting excludes skills, the `agents` target generates nothing and the
#     script stops and says how to fix it.
#   - Restart Duo after running this so the skills load: in an IDE restart the
#     Duo extension (reload the window); in the Duo CLI or web UI a new
#     conversation is enough. The script prints this as its last output.

set -eu

SCRIPT_NAME=configure-project.sh
OPENSPEC_DUO_VERSION="0.8.8"
# The published OpenSpec image for GitLab Duo flows (phase 2, step 6).
DUO_IMAGE_DEFAULT="registry.gitlab.com/guided-explorations/ai/sdd/openspec-gitlab-integration:latest"

usage() {
  cat <<EOF
$SCRIPT_NAME $OPENSPEC_DUO_VERSION

Adds a GitLab MCP server entry to your GitLab Duo user configuration
(mcp.json) when none exists, installs or updates the OpenSpec CLI, generates
its workflow skills into the current project for GitLab Duo without modifying
the generated files, merges the GitLab gate into openspec/config.yaml, refreshes
the managed default issue and merge request templates, and installs the bundled
Duo flow configuration at .gitlab/duo/agent-config.yml. It does not place the
lifecycle skill: it ships inside it.

Usage:
  sh .agents/skills/openspec-gitlab-integration/scripts/$SCRIPT_NAME [--skip-mcp] [--duo-image <ref>] [-h|--help]

Options:
  --skip-mcp          Do not write GitLab MCP configuration. That configuration
                      lives in your user profile, outside this repository, at
                      GLAB_CONFIG_DIR/duo/mcp.json, XDG_CONFIG_HOME/gitlab/duo/mcp.json
                      or ~/.gitlab/duo/mcp.json. Only a missing GitLab entry is added.
  --duo-image <ref>   Replace the first top-level image in the bundled copy
                      installed at .gitlab/duo/agent-config.yml. Without this
                      option the target is byte-identical to the bundled source.
                      Use a version tag to pin the image, or a mirror that your
                      instance can pull. An existing target is moved to
                      .gitlab/duo/agent-config.bak, replacing an older backup.
  -h, --help          Show this usage.

Issues no OpenSpec configuration commands of its own, and writes no skills to
your user profile. Generation through 'openspec init' may still change OpenSpec
settings. Also merges the lifecycle skill's gate into openspec/config.yaml,
making the GitLab binding a precondition for proposing a change. Commit the generated .agents/skills and openspec files
so Duo flows and CI can see them.
EOF
}

SKIP_MCP=0
MCP_WRITTEN=0   # becomes the absolute path of an mcp.json this run wrote
DUO_IMAGE=$DUO_IMAGE_DEFAULT
DUO_IMAGE_EXPLICIT=0
while [ $# -gt 0 ]; do
  case "$1" in
    --skip-mcp) SKIP_MCP=1 ;;
    --duo-image)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        printf 'ERROR: --duo-image needs an image reference\n' >&2; usage >&2; exit 2
      fi
      case "$2" in
        -*) printf 'ERROR: --duo-image needs an image reference, not %s\n' "$2" >&2; usage >&2; exit 2 ;;
      esac
      DUO_IMAGE=$2; DUO_IMAGE_EXPLICIT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'ERROR: unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

log()  { printf '%s\n' "$*"; }
banner() { printf 'OpenSpec GitLab Integration configure-project %s\n' "$OPENSPEC_DUO_VERSION"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

PKG="@fission-ai/openspec"
PROJECT_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
PROJECT_SKILLS="$PROJECT_ROOT/.agents/skills"
PROFILE_SKILLS="$HOME/.agents/skills"

# The GitLab lifecycle skill is this project's own, not one OpenSpec
# generates. The gate text and the missing-binding advisory name it.
GITLAB_SKILL="openspec-gitlab-integration"

# ---------------------------------------------------------------------------
# Phase 0: provision the GitLab MCP server in GitLab Duo user configuration
# ---------------------------------------------------------------------------
# Runs first, so nothing after it can depend on a server that does not exist
# yet and a needed restart is announced before the slow phases. It only warns
# and returns, never dies: a missing node or remote must not stop the phases
# below from running and reporting their own diagnostics.

mcp_os() { uname -s 2>/dev/null || printf 'unknown'; }
mcp_have_node() { command -v node >/dev/null 2>&1; }

# The Duo user configuration file, in the order GitLab documents.
mcp_config_path() {
  if [ -n "${GLAB_CONFIG_DIR:-}" ]; then
    printf '%s/duo/mcp.json' "$GLAB_CONFIG_DIR"
  elif [ -n "${XDG_CONFIG_HOME:-}" ]; then
    printf '%s/gitlab/duo/mcp.json' "$XDG_CONFIG_HOME"
  else
    case "$(mcp_os)" in
      MINGW*|MSYS*|CYGWIN*)
        if [ -n "${APPDATA:-}" ]; then printf '%s/GitLab/duo/mcp.json' "$APPDATA"; return 0; fi ;;
    esac
    printf '%s/.gitlab/duo/mcp.json' "$HOME"
  fi
}

# The remote that names the instance: origin, else the first remote listed.
mcp_remote_url() {
  url=$(git -C "$PROJECT_ROOT" remote get-url origin 2>/dev/null || true)
  if [ -z "$url" ]; then
    first=$(git -C "$PROJECT_ROOT" remote 2>/dev/null | head -n 1 || true)
    [ -z "$first" ] || url=$(git -C "$PROJECT_ROOT" remote get-url "$first" 2>/dev/null || true)
  fi
  printf '%s' "$url"
}

# The GitLab instance host from the remote, SSH or HTTPS, or nothing. It never
# falls back to gitlab.com: a Self-Managed contributor pointed at the wrong
# instance would get an OAuth prompt with no obvious cause.
mcp_instance_host() {
  url=$(mcp_remote_url)
  case "$url" in
    '') return 0 ;;
    http://*|https://*)
      # An HTTP(S) port is the web port, so it stays in the endpoint.
      auth=${url#*://}; auth=${auth%%/*}; auth=${auth##*@} ;;
    *://*)
      # An ssh:// or git:// port is not the web port, so it is dropped.
      auth=${url#*://}; auth=${auth%%/*}; auth=${auth##*@}; auth=${auth%%:*} ;;
    /*|.*|*\\*) return 0 ;;
    *:*)
      auth=${url%%:*}; auth=${auth##*@} ;;
    *) return 0 ;;
  esac
  # A one-character "host" is a Windows drive letter, not a host.
  [ "${#auth}" -gt 1 ] || return 0
  printf '%s' "$auth"
}

# The merge program, emitted to a temp file and run with node, so the shell and
# PowerShell installers share one implementation of the JSON merge. Keep it
# byte-identical to Get-McpMergeProgram in configure-project.ps1.
# Usage: node merge.js <mcp.json> <host>. Prints three lines: a result
# (created, added, present, invalid or failed), the absolute path, and a detail.
mcp_merge_program() {
  cat <<'EOF'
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
EOF
}

ensure_mcp_config() {
  if [ "$SKIP_MCP" = 1 ]; then
    log "GitLab MCP configuration skipped (--skip-mcp)."
    return 0
  fi
  log "Checking GitLab MCP configuration for GitLab Duo ..."

  host=$(mcp_instance_host)
  if [ -z "$host" ]; then
    warn "could not read a GitLab host from a git remote, so GitLab MCP configuration was skipped."
    warn "It is never defaulted to gitlab.com. Add the project's remote and re-run, or configure the GitLab MCP server yourself."
    return 0
  fi
  if ! mcp_have_node; then
    warn "node was not found on PATH, so GitLab MCP configuration was skipped. Install Node.js 20 or later, then re-run."
    return 0
  fi

  cfg=$(mcp_config_path)
  mcpdir=$(mktemp -d "${TMPDIR:-/tmp}/openspec-mcp.XXXXXX") || { warn "could not create a temp directory, so GitLab MCP configuration was skipped."; return 0; }
  mcp_merge_program >"$mcpdir/merge.js"
  rc=0
  out=$(node "$mcpdir/merge.js" "$cfg" "$host" 2>&1) || rc=$?
  rm -rf "$mcpdir"

  result=$(printf '%s\n' "$out" | sed -n '1p')
  where=$(printf '%s\n' "$out" | sed -n '2p')
  detail=$(printf '%s\n' "$out" | sed -n '3p')
  case "$result" in
    created)
      log "  created: $where"
      log "  GitLab MCP server -> $detail"
      MCP_WRITTEN=$where ;;
    added)
      log "  updated: $where (added the GitLab entry; every other entry was left as it was)"
      log "  GitLab MCP server -> $detail"
      MCP_WRITTEN=$where ;;
    present)
      log "  GitLab entry already present in $where (\"$detail\"); left unchanged."
      log "  A new entry would have used https://$host/api/v4/mcp" ;;
    invalid)
      warn "$where is not usable JSON ($detail), so it was left unchanged and no GitLab MCP entry was added."
      warn "Fix or remove that file, then re-run, or add the GitLab entry yourself." ;;
    *)
      warn "GitLab MCP configuration was not written (exit $rc): ${detail:-$out}" ;;
  esac
}

# ---------------------------------------------------------------------------
# Version helpers
# ---------------------------------------------------------------------------
# Keep the leading numeric part only, so "1.16.0-beta.1" compares as "1.16.0".
ver_clean() { printf '%s' "$1" | tr -d '[:space:]' | sed 's/^v//; s/[^0-9.].*$//'; }

# True (exit 0) when $1 is an older version than $2.
ver_lt() {
  [ "$1" = "$2" ] && return 1
  awk -v a="$1" -v b="$2" 'BEGIN {
    na = split(a, x, "."); nb = split(b, y, ".")
    n = (na > nb ? na : nb)
    for (i = 1; i <= n; i++) {
      ai = (i <= na ? x[i] + 0 : 0); bi = (i <= nb ? y[i] + 0 : 0)
      if (ai < bi) exit 0
      if (ai > bi) exit 1
    }
    exit 1
  }'
}

# "npm, global", "homebrew", and so on, from `openspec version --check`.
install_method() {
  openspec version --check 2>/dev/null | head -n 1 | sed -n 's/.*(\(.*\)).*/\1/p'
}

npm_install_latest() {
  command -v npm >/dev/null 2>&1 ||
    die "npm was not found on PATH. Install Node.js 22.12.0 or later from https://nodejs.org, then re-run."
  log "Running: npm install -g $PKG@latest"
  npm install -g "$PKG@latest" ||
    die "npm install failed. If it is a permissions error, fix your global npm prefix rather than using sudo."
}

# ---------------------------------------------------------------------------
# Phase 1: make sure the latest OpenSpec CLI is installed
# ---------------------------------------------------------------------------
ensure_openspec() {
  if installed=$(openspec --version 2>/dev/null); then
    installed=$(ver_clean "$installed")
    log "OpenSpec $installed is installed."
  else
    log "OpenSpec was not found on PATH."
    npm_install_latest
    openspec --version >/dev/null 2>&1 ||
      die "openspec is still not on PATH. Add your npm global bin directory (npm prefix -g)/bin to PATH, then re-run."
    log "OpenSpec $(ver_clean "$(openspec --version)") installed."
    return 0
  fi

  latest=$(ver_clean "$(npm view "$PKG" version 2>/dev/null || true)")
  if [ -z "$latest" ]; then
    warn "could not reach npm to look up the latest version; keeping OpenSpec $installed."
    return 0
  fi

  if ! ver_lt "$installed" "$latest"; then
    log "OpenSpec is up to date (latest on npm: $latest)."
    return 0
  fi

  log "A newer OpenSpec is available: $installed -> $latest"
  method=$(install_method)
  case "$method" in
    *npm*|"")
      npm_install_latest
      log "OpenSpec updated to $(ver_clean "$(openspec --version)")."
      ;;
    *)
      warn "OpenSpec was installed via '$method', not npm, so it was left alone to avoid two copies on PATH."
      warn "Update it the way it was installed, for example 'brew upgrade openspec'."
      warn "To hand it to npm instead, uninstall that copy first, then: npm install -g $PKG@latest"
      ;;
  esac
}

# ---------------------------------------------------------------------------
# Phase 2, steps 1 and 2: generate into the project, reconcile the workflow set
# ---------------------------------------------------------------------------
# OpenSpec 2 added `init --scope`. Without it the CLI cannot be told to keep
# the skills in the project, so stop before generation and say what to do.
require_scope_support() {
  if ! openspec init --help 2>/dev/null | grep -q -- '--scope'; then
    ver=$(ver_clean "$(openspec --version 2>/dev/null)")
    warn "OpenSpec ${ver:-of unknown version} has no 'init --scope' option, so it cannot keep the skills in this project."
    warn "Upgrade OpenSpec to a version with project skill scope, the way it was installed,"
    warn "for example 'brew upgrade openspec' or 'npm install -g $PKG@latest', then re-run."
    die "OpenSpec ${ver:-of unknown version} does not support project skill scope."
  fi
}

generate_project_skills() {
  require_scope_support
  log "Generating OpenSpec skills into $PROJECT_ROOT ..."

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
  ( cd "$PROJECT_ROOT" && openspec init --tools agents --scope project --no-animation </dev/null ) ||
    die "openspec init failed (see output above)"

  # `update` reconciles the project with the configured workflow set and
  # removes skills for deselected workflows. It takes no --no-animation flag.
  ( cd "$PROJECT_ROOT" && openspec update </dev/null >/dev/null 2>&1 ) ||
    warn "'openspec update' did not complete. Run it in $PROJECT_ROOT to see why."

  count=0
  for d in "$PROJECT_SKILLS"/openspec-*/; do
    [ -f "${d}SKILL.md" ] && count=$((count + 1))
  done
  if [ "$count" -eq 0 ]; then
    warn "No openspec-* skills were generated in $PROJECT_SKILLS."
    warn "The 'agents' target emits skills and no commands, so this usually means your"
    warn "OpenSpec delivery mode excludes skills. Check it with 'openspec config list'."
    die "fix it with 'openspec config set delivery both', then re-run. This script does not change that setting for you."
  fi
  log "Project now has $count OpenSpec skill(s) in .agents/skills/"
}

# ---------------------------------------------------------------------------
# Phase 2, step 1 (end): record the generating OpenSpec version
# ---------------------------------------------------------------------------
# Sets `generated:` under the top-level `openspec_version:` mapping of an
# existing openspec/gitlabintegration.yml, and changes no other line. Setup
# writes that file and both version values; this step only keeps `generated`
# current, so it never creates the file and never writes `setup`.
version_record_edit() { # $1 file, $2 version; prints the new content
  awk -v v="$2" '
    { line[NR] = $0 }
    END {
      n = NR; h = 0
      for (i = 1; i <= n; i++) {
        if (line[i] ~ /^openspec_version:[ \t]*(#.*)?$/) { h = i; break }
        if (line[i] ~ /^openspec_version:/) exit 3   # inline value: leave it
      }
      val = "generated: \"" v "\""
      if (h == 0) {
        for (i = 1; i <= n; i++) print line[i]
        print "openspec_version:"; print "  " val
        exit 0
      }
      ind = ""; g = 0; last = h
      for (j = h + 1; j <= n; j++) {
        if (line[j] ~ /^[ \t]*$/ || line[j] ~ /^[ \t]+#/) continue
        if (line[j] !~ /^[ \t]/) break
        if (ind == "") { match(line[j], /^[ \t]+/); ind = substr(line[j], 1, RLENGTH) }
        if (substr(line[j], 1, length(ind)) == ind && substr(line[j], length(ind) + 1) ~ /^generated:/) g = j
        last = j
      }
      if (ind == "") ind = "  "
      if (g) line[g] = ind val
      for (i = 1; i <= n; i++) {
        print line[i]
        if (!g && i == last) print ind val
      }
    }' "$1"
}

record_openspec_version() {
  file="$PROJECT_ROOT/openspec/gitlabintegration.yml"
  [ -f "$file" ] || return 0
  ver=$(ver_clean "$(openspec --version 2>/dev/null)")
  if [ -z "$ver" ]; then
    warn "Could not read the OpenSpec version, so openspec_version.generated in $file was not updated."
    return 0
  fi
  tmp=$(mktemp "${TMPDIR:-/tmp}/openspec-version.XXXXXX")
  rc=0; version_record_edit "$file" "$ver" >"$tmp" || rc=$?
  if [ "$rc" -eq 3 ]; then
    rm -f "$tmp"
    warn "$file sets openspec_version on one line, so the script did not change it."
    warn "Write it as a mapping with a 'generated:' key to let the script keep it current."
    return 0
  elif [ "$rc" -ne 0 ]; then
    rm -f "$tmp"; die "could not update $file"
  fi
  if cmp -s "$tmp" "$file"; then
    rm -f "$tmp"
    log "OpenSpec version $ver already recorded in openspec/gitlabintegration.yml"
  else
    cat "$tmp" >"$file"; rm -f "$tmp"
    log "Recorded OpenSpec version $ver as openspec_version.generated in openspec/gitlabintegration.yml"
  fi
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
# The context markers end up inside a block scalar, so they are literal text
# the agent reads rather than YAML comments. They are kept short for that
# reason; the rules markers are real comments and never reach the prompt.
GATE_CTX_BEGIN='# >>> openspec-gitlab-integration managed context >>>'
GATE_CTX_END='# <<< openspec-gitlab-integration managed context <<<'
GATE_RULE_BEGIN='# >>> openspec-gitlab-integration managed proposal rules, rewritten on every install >>>'
GATE_RULE_END='# <<< openspec-gitlab-integration managed proposal rules <<<'

# `operations.<id>.guidance` is a sequence of strings under a nested mapping,
# and OpenSpec returns it as `operationGuidance` from `openspec instructions
# apply` and `openspec instructions archive`. It is advisory by construction,
# so the mandatory half of the archive behaviour also lives in `context`.
# Like the rules markers these are real YAML comments and never reach the
# prompt. Each operation has its own region so a project keeps its own
# guidance entries in the same sequence.
GATE_APPLY_BEGIN='# >>> openspec-gitlab-integration managed apply guidance, rewritten on every install >>>'
GATE_APPLY_END='# <<< openspec-gitlab-integration managed apply guidance <<<'
GATE_ARCHIVE_BEGIN='# >>> openspec-gitlab-integration managed archive guidance, rewritten on every install >>>'
GATE_ARCHIVE_END='# <<< openspec-gitlab-integration managed archive guidance <<<'

# Installer 0.3.0 wrote a single block spanning both keys. Its content is
# fully managed, so it is removed before merging; leaving it would survive as
# hand-written content and the text would be emitted twice.
GATE_LEGACY_BEGIN='# >>> openspec-gitlab-integration managed block, rewritten on every install >>>'
GATE_LEGACY_END='# <<< openspec-gitlab-integration managed block <<<'

# Bodies are written unindented and indented to match the file on insertion.
gate_context_body() {
  cat <<'EOF'
GitLab wiring is mandatory. openspec/gitlabintegration.yml is a required
artifact for every OpenSpec change in this project, and it must exist and be
valid before any other change artifact is written.
If it is missing, creating it is a step for you to perform now, in this turn,
and not a condition to report. Run the setup procedure in
.agents/skills/openspec-gitlab-integration/references/setup.md, write
openspec/gitlabintegration.yml, then continue with the request. The OpenSpec
request that started this workflow already authorizes that setup, so do not ask
permission to run it. Announcing the missing config and halting is a defect, not
compliance.
Setup may ask the project confirmation and the tracking questions, and nothing
else.
Stop and report only when setup genuinely cannot complete, naming the missing
capability and the action that clears it. Never write a partial config. Never
treat the GitLab binding as optional, and never write proposal.md to get started
and wire GitLab up later.
Transport. Use GitLab MCP tools, such as get_work_item and save_work_item,
whenever one is reachable. Only when no GitLab MCP tool is reachable and glab is
authenticated, run each of those capabilities through its glab form in
.agents/skills/openspec-gitlab-integration/references/integration.md, and
say once that glab is in use. An error from a reachable MCP tool never triggers
the fallback. Never use curl, a REST or GraphQL call outside glab, or the web UI.
Lifecycle, archive phase only. Once archive has succeeded, find the open merge
request whose source branch is the current branch. On a working branch with no
open merge request, offer to create one first. If an open merge request exists,
do not close the bound GitLab issue, because the merge closes it. Make sure the
merge request body has a closing reference to the issue, such as Closes #<iid>,
and append one if it is missing. In status mode write no status, in labels mode
swap the in_progress label for the done label, and send no closed state. Point
the issue backlink, the merge request backlink and the spec links at the merge
request target branch. If no open merge request will close the issue, moving the
issue to the done position recorded in openspec/gitlabintegration.yml is
mandatory, not optional advice. In status mode, call save_work_item with
tracking.statuses.done.id as status_id and send no closed state, because a done
status closes the issue itself. In labels mode, remove the in_progress label,
add the done label when one is configured, and close the issue. Then re-read the
issue with get_work_item, and the merge request when one exists, and report a
write or check that did not take effect instead of reporting archive as
complete. Write nothing if archive failed.
EOF
}

gate_rules_body() {
  cat <<'EOF'
- Before writing proposal.md, confirm openspec/gitlabintegration.yml exists and records project.id, project.web_url, project.default_branch and a tracking block. If it is missing or incomplete, run the openspec-gitlab-integration setup procedure in .agents/skills/openspec-gitlab-integration/references/setup.md now, write openspec/gitlabintegration.yml, and then draft the proposal in the same turn. Do not report the missing config as a blocker and do not ask permission to run setup. Stop only if setup genuinely cannot complete.
- Each proposal.md can be bound to a GitLab issue, with gitlab_issue_iid, gitlab_issue_url, gitlab_issue_title and gitlab_project filled in frontmatter. An unbound proposal is fine if the user wants it that way.
- Name the change directory with the bound issue iid as its first segment, in the form iid-descriptive-slug, with the iid bare and no issue- prefix, so a change created from issue 2 is named 2-slug. Do not rename changes that already exist.
- Record the iid in the change's .openspec.yaml as x-gitlab_issue_iid. Use the x- prefix, because an unprefixed key makes openspec validate --strict warn. The entry is inert and proposal.md frontmatter stays the authoritative binding record.
- If the bound issue has no assignee, assign the current user. Resolve the numeric user ID with get_user and pass it as assignee_ids to save_work_item. If the issue already has an assignee, leave the assignee list untouched.
- When the change is created, move the bound issue to the in-progress position recorded in openspec/gitlabintegration.yml. Status mode calls save_work_item with tracking.statuses.in_progress.id as status_id and sends no closed state. Labels mode adds the in_progress label and removes the todo label, omitting any label configured as none. Do not write the todo position. Then re-read the issue with get_work_item to confirm the transition, and report a write that did not take effect.
- When writing or refreshing the managed business block in the issue description, follow the Managed description block section of .agents/skills/openspec-gitlab-integration/references/integration.md exactly, including its visible start and end markers, because comment-style markers are stripped when GitLab stores the description. Build every repository link from the branch that is checked out, not from project.default_branch.
- Default-branch advisory. Read the current branch with git rev-parse --abbrev-ref HEAD and compare it to project.default_branch from openspec/gitlabintegration.yml. If they are equal, warn before suggesting implementation that further development is better done on a branch with a merge request, naming the branch that is checked out, and strongly recommend both. Offer to create a branch named after the change with the same iid prefix, and to publish it and create its merge request in the same step. The contributor can accept the branch only. Always add that the contributor must be sure to branch from the correct parent branch, because the default branch is not necessarily the right parent. If the branches differ, raise no default-branch advisory. If the branch cannot be read, say nothing about branching. At propose the advisory never blocks the change, and after a decline it is not repeated during propose.
- Missing merge request advisory. When work is on a branch other than the default, look for an open merge request with that branch as its source using list_merge_requests, matching sourceBranch in the results because the tool cannot filter by source branch. If one exists, offer nothing, name it with its link as the destination of this work, tell the contributor to switch branches if it is not the intended destination, and do not wait for an answer. If none exists, say so and offer to create one targeting the branch the work started from, publishing the branch with git push first when it has no remote counterpart. The body of a merge request you create must begin with the OpenSpec explanation, read from the managed content of references/merge-request-template.md in the lifecycle skill without its marker lines, ahead of every other part of the body. Never add the explanation to a merge request that already exists. A merge request you create must repeat the issue's change spec backlink verbatim, declare the bound issue closed with the word Closes followed by the reference `#<iid>` or `<group>/<project>#<iid>` when the issue is in another project, and be assigned to the user creating it. It must also link every delta spec file in the change on the current content branch, with the exact sentence "The complete description and rationale for changes is stored in one or more delta specs including this one:" immediately before every linked item. Repeat that sentence before every link, not once for a shared list. With no delta-spec files, write no delta-spec link and no sentence. Add no empty template sections or copied specification, design, or task bodies; short notes are limited to implementation deviations, unverified behavior, or specific review risks. Preserve contributor-authored MR content outside integration-written links. Merge request assignment is unconditional while issue assignment only happens for an unassigned issue.
- OpenSpec version advisory. At the start of propose, run openspec version --check --json and read openspec_version.setup and openspec_version.generated from openspec/gitlabintegration.yml. Raise the advisory when update.status is available, or when version differs from openspec_version.generated. When update.status is offline or disabled, or the command fails, compare version with openspec_version.generated only and report no error. The advisory states the installed version, update.latest when known, and the setup and generated values, with not recorded for a missing value, and recommends running sh .agents/skills/openspec-gitlab-integration/scripts/configure-project.sh, or configure-project.ps1 on Windows. Do not install or upgrade OpenSpec and do not run the script yourself. Raise it once per change, never block the work, and say nothing about versions when nothing differs.
- Capability names such as get_work_item, save_work_item, list_merge_requests and get_user are GitLab MCP tool names. When no GitLab MCP tool is reachable and glab is authenticated, run each one through its glab form in the GitLab Tool Mapping of .agents/skills/openspec-gitlab-integration/references/integration.md, preferring a dedicated glab subcommand and using glab api only for work item status. Never use curl, a REST or GraphQL call outside glab, or the web UI.
EOF
}

gate_apply_guidance_body() {
  cat <<'EOF'
- Before implementing, read the bound issue with get_work_item using the gitlab_issue_iid in proposal.md. Never decide from gitlab_issue_status or gitlab_issue_labels in frontmatter, because they are stale caches.
- The in-progress transition is an idempotent re-assert. If the issue is already in progress, write nothing and continue. If it is in any position other than in progress or done, the creation-time write was missed, so write the in-progress position recorded in openspec/gitlabintegration.yml, re-read the issue to confirm, and report the correction.
- Branch and merge request advisories. Before the first code edit, read the current branch and look for an open merge request with that branch as its source, matching sourceBranch in the list_merge_requests results. On the default branch, raise the default-branch advisory again, even if it was declined at propose. On another branch with no open merge request, raise the missing merge request advisory again. In both cases wait for an explicit answer before you edit code. A no lets implementation continue on the current branch. If an open merge request exists, name it with its link as the destination of the work and do not wait. If the session cannot ask the contributor a question, as in CI or a GitLab Duo flow, never wait. On the default branch, edit no code, stop, and report the iid-slug branch that the contributor can create to continue. On a branch with no merge request, write the advisory to the output, continue, and state that the confirmation was skipped. If the branch cannot be read, raise nothing.
- Refresh gitlab_issue_status and gitlab_issue_labels in proposal.md frontmatter to the values just read or written. Never close the issue during apply, and never copy design.md or tasks.md into GitLab.
- OpenSpec version advisory. At the start of apply, run openspec version --check --json and read openspec_version.setup and openspec_version.generated from openspec/gitlabintegration.yml. Raise the advisory when update.status is available, or when version differs from openspec_version.generated. When update.status is offline or disabled, or the command fails, compare version with openspec_version.generated only and report no error. The advisory states the installed version, update.latest when known, and the setup and generated values, with not recorded for a missing value, and recommends running sh .agents/skills/openspec-gitlab-integration/scripts/configure-project.sh, or configure-project.ps1 on Windows. Do not install or upgrade OpenSpec and do not run the script yourself. Raise it once per change, never block the work, and say nothing about versions when nothing differs.
- Capability names such as get_work_item, save_work_item, list_merge_requests and get_user are GitLab MCP tool names. When no GitLab MCP tool is reachable and glab is authenticated, run each one through its glab form in the GitLab Tool Mapping of .agents/skills/openspec-gitlab-integration/references/integration.md, preferring a dedicated glab subcommand and using glab api only for work item status. Never use curl, a REST or GraphQL call outside glab, or the web UI.
EOF
}

gate_archive_guidance_body() {
  cat <<'EOF'
- Archive order is strict. Complete the OpenSpec archive first, including the delta spec sync when the user chooses it. If archive failed or was not run, write nothing to GitLab.
- Then find the open merge request whose source branch is the current branch, matching sourceBranch in the list_merge_requests results. On the default branch there is none. On a working branch with none, say so and offer to create one with the closing reference. If the contributor accepts, create it and continue with it.
- With an open merge request, defer the closure to it. Build the managed block backlink, the merge request body backlink and the spec links from the merge request target branch, and point the backlink at the archived change location. These links resolve once the merge completes. Rebuild every merge request delta-spec link as <project.web_url>/-/blob/<target-branch>/openspec/changes/archive/<archived-dir>/specs/<capability>/spec.md, keeping the exact sentence "The complete description and rationale for changes is stored in one or more delta specs including this one:" immediately before every linked item. With no delta-spec files, write no link and no sentence. Make sure the merge request body has a closing reference to the bound issue, with the word Closes followed by `#<iid>`, or by `<group>/<project>#<iid>` when the issue is in another project, and append one line if none exists, never a second copy. Post a short note linking each affected openspec/specs capability spec.md. Status mode writes no status. Labels mode removes the in_progress label, adds the done label when configured and omits any label configured as none. Neither mode sends a closed state. Re-read the issue and confirm that it is open in that position, and re-read the merge request and confirm the closing reference.
- With no merge request, on the default branch or after the contributor declined the offer, the done transition is mandatory. Build the links from the branch that is checked out, not from project.default_branch, and post the spec link note. Status mode calls save_work_item with tracking.statuses.done.id as status_id and sends no closed state. Labels mode removes the in_progress label, adds the done label when configured, omits any label configured as none, and sets the state to closed. Re-read the issue with get_work_item and confirm both the done position and that the issue is closed. An issue already closed by an earlier merge gets the done position only if it is missing.
- A write or check that did not take effect is reported to the user and archive is not reported as complete. If GitLab is unreachable, archive locally and report both skipped steps, the closing reference check and the done fallback, and the issue they apply to.
- Capability names such as get_work_item, save_work_item, list_merge_requests and get_user are GitLab MCP tool names. When no GitLab MCP tool is reachable and glab is authenticated, run each one through its glab form in the GitLab Tool Mapping of .agents/skills/openspec-gitlab-integration/references/integration.md, preferring a dedicated glab subcommand and using glab api only for work item status. Never use curl, a REST or GraphQL call outside glab, or the web UI.
EOF
}

gate_snippet() {
  printf 'context: |\n'
  gate_context_body | sed 's/^/  /'
  printf '\nrules:\n  proposal:\n'
  gate_rules_body | sed 's/^/    /'
  printf '\noperations:\n  apply:\n    guidance:\n'
  gate_apply_guidance_body | sed 's/^/      /'
  printf '  archive:\n    guidance:\n'
  gate_archive_guidance_body | sed 's/^/      /'
}

# Merge the managed region into the `context` block scalar, creating the key
# when it is absent. A marked region is replaced where it stands; otherwise
# the region is appended to the end of the scalar.
gate_merge_context() {
  awk -v b="$GATE_CTX_BEGIN" -v e="$GATE_CTX_END" -v body="$1" '
    function emit(ind,   line) {
      print ind b
      while ((getline line < body) > 0) print ind line
      close(body)
      print ind e
    }
    function flush(   i, ind, tb) {
      ind = (indent != "") ? indent : "  "
      # Keep the blank lines that followed the scalar, so appending the
      # region does not glue it to the next key.
      if (!placed) { while (n > 0 && buf[n] ~ /^[ \t\r]*$/) { n--; tb++ } }
      for (i = 1; i <= n; i++) {
        if (buf[i] == SENT) emit(ind); else print buf[i]
      }
      if (!placed) { emit(ind); while (tb-- > 0) print "" }
      n = 0
    }
    BEGIN { SENT = "__openspec-gitlab-managed-region__"; state = 0 }
    # A bare `context:` is a null value; normalize it to a block scalar.
    state == 0 && /^context:[ \t]*$/ { print "context: |"; state = 1; next }
    state == 0 && /^context:[ \t]*\|/ { print; state = 1; next }
    state == 1 {
      if ($0 ~ /^[^ \t]/) { flush(); state = 2; print; next }   # scalar ended
      if ($0 ~ /^[ \t]*$/) { buf[++n] = $0; next }
      if (indent == "") { match($0, /^[ \t]+/); indent = substr($0, 1, RLENGTH) }
      if (index($0, b)) { skip = 1; buf[++n] = SENT; placed = 1; next }
      if (index($0, e)) { skip = 0; next }
      if (skip) next
      buf[++n] = $0
      next
    }
    { print }
    END {
      if (state == 1) { flush(); state = 2 }
      if (state == 0) { print ""; print "context: |"; emit("  ") }
    }'
}

# Merge the managed items into `rules.proposal`, creating `rules:` and
# `proposal:` when either is absent, and leaving sibling artifact keys and
# hand-written rules untouched.
gate_merge_rules() {
  awk -v b="$GATE_RULE_BEGIN" -v e="$GATE_RULE_END" -v body="$1" '
    function emit(ind,   line) {
      print ind b
      while ((getline line < body) > 0) print ind line
      close(body)
      print ind e
    }
    function flush(   i, ind, tb) {
      ind = (itemind != "") ? itemind : pind "  "
      # Keep the blank lines that followed the sequence, so appending the
      # region does not glue it to the next key.
      if (!placed) { while (n > 0 && buf[n] ~ /^[ \t\r]*$/) { n--; tb++ } }
      for (i = 1; i <= n; i++) {
        if (buf[i] == SENT) emit(ind); else print buf[i]
      }
      if (!placed) { emit(ind); while (tb-- > 0) print "" }
      n = 0
    }
    function new_proposal(ind) { print ind "proposal:"; emit(ind "  ") }
    BEGIN { SENT = "__openspec-gitlab-managed-region__"; state = 0; pind = "  " }
    state == 0 && /^rules:[ \t]*$/ { print; state = 1; next }
    # Blank lines are held back so a created `proposal:` is inserted before
    # them rather than after, keeping the separator before the next key.
    state == 1 && /^[ \t]*$/ { pb[++pbn] = $0; next }
    state == 1 {
      if ($0 ~ /^[^ \t]/) {                                              # mapping ended
        new_proposal(pind)
        for (i = 1; i <= pbn; i++) print pb[i]
        pbn = 0; state = 4; print; next
      }
      for (i = 1; i <= pbn; i++) print pb[i]
      pbn = 0
      if ($0 ~ /^[ \t]+proposal:[ \t]*$/) {
        match($0, /^[ \t]+/); pind = substr($0, 1, RLENGTH)
        print; state = 2; next
      }
      print; next
    }
    state == 2 {
      if ($0 !~ /^[ \t]*$/) {
        match($0, /^[ \t]*/)
        if (RLENGTH <= length(pind)) { flush(); state = 4; print; next }  # sequence ended
        if (itemind == "") itemind = substr($0, 1, RLENGTH)
      }
      if (index($0, b)) { skip = 1; buf[++n] = SENT; placed = 1; next }
      if (index($0, e)) { skip = 0; next }
      if (skip) next
      buf[++n] = $0
      next
    }
    { print }
    END {
      if (state == 2) flush()
      else if (state == 1) {
        new_proposal(pind)
        for (i = 1; i <= pbn; i++) print pb[i]
      }
      else if (state == 0) { print ""; print "rules:"; new_proposal("  ") }
    }'
}

# Merge a managed region into the sequence at a nested key path such as
# `operations/apply/guidance`, creating any key along the path that is
# absent and leaving sibling keys and hand-written entries untouched. $1 is
# the path, $2 and $3 the region markers, $4 a file holding the body.
#
# Like the other merges it is line-based. It descends only through direct
# children of each mapping, so a same-named key nested deeper is never
# mistaken for one on the path. A mapping that ends before the path is
# complete gets the missing keys appended at its own child indent.
gate_merge_path() {
  awk -v path="$1" -v b="$2" -v e="$3" -v body="$4" '
    function pad(n,   s) { s = ""; while (n-- > 0) s = s " "; return s }
    function emit(ind,   line) {
      print ind b
      while ((getline line < body) > 0) print ind line
      close(body)
      print ind e
    }
    # Print the keys on the path below depth `from`, then the region.
    function create(from, ind,   k) {
      for (k = from + 1; k <= N; k++) { print ind keys[k] ":"; ind = ind "  " }
      emit(ind)
    }
    function childind(dd) { return (cind[dd] != "") ? cind[dd] : pad(mind[dd] + 2) }
    function release(   i) { for (i = 1; i <= pbn; i++) print pb[i]; pbn = 0 }
    function flush(   i, ind, tb) {
      ind = (itemind != "") ? itemind : pad(mind[N] + 2)
      # Keep the blank lines that followed the sequence, so appending the
      # region does not glue it to the next key.
      if (!placed) { while (n > 0 && buf[n] ~ /^[ \t\r]*$/) { n--; tb++ } }
      for (i = 1; i <= n; i++) {
        if (buf[i] == SENT) emit(ind); else print buf[i]
      }
      if (!placed) { emit(ind); while (tb-- > 0) print "" }
      n = 0
    }
    BEGIN { N = split(path, keys, "/"); SENT = "__openspec-gitlab-managed-region__"; d = 0; done = 0 }
    done { print; next }
    d == 0 {
      if ($0 ~ ("^" keys[1] ":[ \t]*$")) { print; d = 1; mind[1] = 0 } else print
      next
    }
    d < N {
      # Blank lines are held back so created keys are inserted before them
      # rather than after, keeping the separator before the next key.
      if ($0 ~ /^[ \t]*$/) { pb[++pbn] = $0; next }
      match($0, /^[ \t]*/); len = RLENGTH
      if (len <= mind[d]) {                                     # mapping ended
        create(d, childind(d)); release(); done = 1; print; next
      }
      release()
      if (cind[d] == "" && $0 !~ /^[ \t]*#/) cind[d] = substr($0, 1, len)
      if (cind[d] != "" && len == length(cind[d]) && $0 ~ ("^[ \t]+" keys[d + 1] ":[ \t]*$")) {
        d++; mind[d] = len
      }
      print; next
    }
    {                                                           # d == N, inside the sequence
      if ($0 !~ /^[ \t]*$/) {
        match($0, /^[ \t]*/)
        if (RLENGTH <= mind[N]) { flush(); done = 1; print; next }
        if (itemind == "" && $0 !~ /^[ \t]*#/) itemind = substr($0, 1, RLENGTH)
      }
      if (index($0, b)) { skip = 1; buf[++n] = SENT; placed = 1; next }
      if (index($0, e)) { skip = 0; next }
      if (skip) next
      buf[++n] = $0
    }
    END {
      if (done) exit
      if (d == N) flush()
      else if (d == 0) { print ""; create(0, "") }
      else { create(d, childind(d)); release() }
    }'
}

ensure_gitlab_gate() {
  cfg="$PROJECT_ROOT/openspec/config.yaml"
  log "Applying the GitLab gate to openspec/config.yaml"

  if [ ! -f "$cfg" ]; then
    warn "openspec/config.yaml does not exist, so the GitLab gate was not applied."
    warn "'openspec init' normally creates it. Create it and re-run, or add this yourself:"
    gate_snippet >&2
    return 0
  fi

  # Both merges are line-based, so they need the shapes they know how to edit:
  # `context:` as a block scalar, `rules:` and `proposal:` as nested mappings.
  # An inline or flow form is reported rather than guessed at.
  if awk '
        /^context:[ \t]*(\||$)/ { next }
        /^context:/ { bad = 1 }
        /^rules:[ \t]*$/ { inr = 1; next }
        /^rules:/ { bad = 1 }
        inr && /^[^ \t]/ { inr = 0 }
        inr && /^[ \t]+proposal:[ \t]*$/ { next }
        inr && /^[ \t]+proposal:/ { bad = 1 }
        /^operations:[ \t]*$/ { ino = 1; oi = ""; ina = 0; next }
        /^operations:/ { bad = 1 }
        ino && /^[^ \t]/ { ino = 0; ina = 0 }
        ino && /^[ \t]*($|#)/ { next }
        ino {
          match($0, /^[ \t]*/); len = RLENGTH
          if (oi == "") oi = len
          if (len == oi) {
            ina = 0
            if ($0 ~ /^[ \t]+(apply|archive):[ \t]*$/) ina = 1
            else if ($0 ~ /^[ \t]+(apply|archive):/) bad = 1
          } else if (ina && $0 ~ /^[ \t]+guidance:/ && $0 !~ /^[ \t]+guidance:[ \t]*$/) bad = 1
        }
        END { exit (bad ? 0 : 1) }' "$cfg"; then
    warn "openspec/config.yaml writes 'context', 'rules', 'rules.proposal' or 'operations' in an inline form."
    warn "The gate merges line by line and will not rewrite that shape, so it was left alone."
    warn "Fold this in by hand:"
    gate_snippet >&2
    return 0
  fi

  ctxf=$(mktemp "${TMPDIR:-/tmp}/openspec-ctx.XXXXXX") || die "could not create a temp file"
  rulf=$(mktemp "${TMPDIR:-/tmp}/openspec-rul.XXXXXX") || die "could not create a temp file"
  apyf=$(mktemp "${TMPDIR:-/tmp}/openspec-apy.XXXXXX") || die "could not create a temp file"
  arcf=$(mktemp "${TMPDIR:-/tmp}/openspec-arc.XXXXXX") || die "could not create a temp file"
  tmpf=$(mktemp "${TMPDIR:-/tmp}/openspec-config.XXXXXX") || die "could not create a temp file"
  gate_context_body >"$ctxf"
  gate_rules_body >"$rulf"
  gate_apply_guidance_body >"$apyf"
  gate_archive_guidance_body >"$arcf"

  awk -v b="$GATE_LEGACY_BEGIN" -v e="$GATE_LEGACY_END" '
      index($0, b) { skip = 1; next }
      index($0, e) { skip = 0; next }
      !skip { print }' "$cfg" |
    gate_merge_context "$ctxf" |
    gate_merge_rules "$rulf" |
    gate_merge_path operations/apply/guidance "$GATE_APPLY_BEGIN" "$GATE_APPLY_END" "$apyf" |
    gate_merge_path operations/archive/guidance "$GATE_ARCHIVE_BEGIN" "$GATE_ARCHIVE_END" "$arcf" >"$tmpf"

  if [ ! -s "$tmpf" ]; then
    warn "the GitLab gate produced an empty openspec/config.yaml, so nothing was written."
    rm -f "$ctxf" "$rulf" "$apyf" "$arcf" "$tmpf"
    return 0
  fi

  if cmp -s "$tmpf" "$cfg"; then
    log "  already current: $cfg"
  else
    cat "$tmpf" >"$cfg"   # write in place so file permissions are kept
    log "  written: $cfg"
  fi
  rm -f "$ctxf" "$rulf" "$apyf" "$arcf" "$tmpf"
}

# ---------------------------------------------------------------------------
# Phase 2, step 4, follow-up: warn when the mandate has no binding behind it
# ---------------------------------------------------------------------------
# The gate above declares the binding mandatory, so a project that has the
# gate but no valid openspec/gitlabintegration.yml is about to meet the setup
# flow on its first OpenSpec request. Saying so now, at install time, means
# nobody learns it from an agent. Silent once a valid binding file exists.
binding_valid() {
  grep -q '^project:' "$1" && grep -Eq '^[[:space:]]+id:' "$1" &&
    grep -Eq '^[[:space:]]+web_url:' "$1" && grep -Eq '^[[:space:]]+default_branch:' "$1" &&
    grep -q '^tracking:' "$1"
}

warn_missing_binding() {
  cfg="$PROJECT_ROOT/openspec/config.yaml"
  binding="$PROJECT_ROOT/openspec/gitlabintegration.yml"
  [ -f "$cfg" ] || return 0
  grep -qF "$GATE_CTX_BEGIN" "$cfg" || return 0
  if [ -f "$binding" ] && binding_valid "$binding"; then
    return 0
  fi
  warn "openspec/config.yaml declares the GitLab binding mandatory, but openspec/gitlabintegration.yml is missing or incomplete."
  warn "The first OpenSpec request in this project will run the setup flow to create it:"
  warn "  .agents/skills/$GITLAB_SKILL/references/setup.md"
  warn "It needs GitLab MCP tools or an authenticated glab, and asks only for a project confirmation and the tracking choices."
}

# ---------------------------------------------------------------------------
# Phase 2, step 5: create or refresh the default issue and merge request templates
# ---------------------------------------------------------------------------
# The source travels with this skill. The merge runs in Node so the shell and
# PowerShell installers share byte-preservation and marker-validation behavior.
SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

# Keep this program byte-identical to Get-IssueTemplateMergeProgram in the
# PowerShell installer. Usage: node merge.js <source.md> <target.md>.
issue_template_merge_program() {
  cat <<'EOF'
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
EOF
}

# Merges the managed region of bundled source $3 into target $4 and reports the
# outcome. $1 names the template kind for warnings and $2 describes it in the
# progress line. Every outcome returns normally, so a failure for one template
# never stops the next one.
merge_managed_template() {
  kind=$1; what=$2; source=$3; target=$4
  log "Configuring the default $what in $target"

  dir=$(mktemp -d "${TMPDIR:-/tmp}/openspec-template.XXXXXX") || {
    warn "could not create a temp directory, so $target was left unchanged."
    return 0
  }
  issue_template_merge_program >"$dir/merge.js"
  rc=0
  out=$(node "$dir/merge.js" "$source" "$target" 2>&1) || rc=$?
  rm -rf "$dir"

  result=$(printf '%s\n' "$out" | sed -n '1p')
  where=$(printf '%s\n' "$out" | sed -n '2p')
  detail=$(printf '%s\n' "$out" | sed -n '3p')
  case "$result" in
    created) log "  created: $where" ;;
    updated) log "  updated: $where" ;;
    unchanged) log "  already current: $where" ;;
    malformed)
      warn "$where has incomplete, duplicated, or reversed managed markers ($detail)."
      warn "The file was left unchanged. Fix the markers, then re-run." ;;
    source-unavailable)
      warn "$kind template source $source is missing or invalid ($detail)."
      warn "$target was left unchanged; other project configuration continues." ;;
    *)
      warn "Could not update $target (exit $rc): ${detail:-$out}" ;;
  esac
}

ensure_issue_template() {
  merge_managed_template "Issue" "issue description" \
    "${1:-$SCRIPT_DIR/../references/issue-template.md}" \
    "$PROJECT_ROOT/.gitlab/issue_templates/Default.md"
}

ensure_merge_request_template() {
  merge_managed_template "Merge request" "merge request description" \
    "${1:-$SCRIPT_DIR/../references/merge-request-template.md}" \
    "$PROJECT_ROOT/.gitlab/merge_request_templates/Default.md"
}

# ---------------------------------------------------------------------------
# Phase 2, step 6: install the bundled .gitlab/duo/agent-config.yml
# ---------------------------------------------------------------------------
# The source travels with this skill. Installation stages the selected bytes in
# the target directory before replacing anything. With no explicit override it
# is a plain copy; the override edits only the first top-level image line in the
# staged copy and preserves every other byte, including line endings.

# Usage: duo_config_override <source> <staged-target> <image>. Exit 3 means the
# source has no top-level image. Node is already an installer requirement; this
# is a byte-preserving text replacement, not YAML parsing or serialization.
duo_config_override() {
  node -e '
    var fs = require("fs");
    var source = process.argv[1], target = process.argv[2], ref = process.argv[3];
    var text;
    try { text = fs.readFileSync(source, "utf8"); }
    catch (e) { console.error(e.message); process.exit(1); }
    var match = /^image:[^\r\n]*(\r?\n|$)/m.exec(text);
    if (!match) process.exit(3);
    var output = text.slice(0, match.index) + "image: " + ref + match[1] + text.slice(match.index + match[0].length);
    try { fs.writeFileSync(target, output, "utf8"); }
    catch (e) { console.error(e.message); process.exit(1); }
  ' "$1" "$2" "$3"
}

ensure_duo_agent_config() {
  source=${1:-$SCRIPT_DIR/../references/agent-config.yml}
  dir="$PROJECT_ROOT/.gitlab/duo"
  file="$dir/agent-config.yml"
  backup="$dir/agent-config.bak"
  log "Installing the bundled GitLab Duo flow configuration in $file"

  # Validation precedes every target and backup write.
  if [ -L "$source" ] || [ ! -f "$source" ] || [ ! -r "$source" ]; then
    die "bundled Duo configuration source is unavailable or not a readable regular file: $source; $file and $backup were left unchanged"
  fi

  mkdir -p "$dir" || die "could not create $dir"
  staged=$(mktemp "$dir/.agent-config.XXXXXX") || die "could not stage $file in $dir"

  if [ "$DUO_IMAGE_EXPLICIT" -eq 1 ]; then
    rc=0
    duo_config_override "$source" "$staged" "$DUO_IMAGE" || rc=$?
    if [ "$rc" -eq 3 ]; then
      rm -f "$staged"
      die "cannot apply --duo-image because $source has no top-level image; $file and $backup were left unchanged"
    elif [ "$rc" -ne 0 ]; then
      rm -f "$staged"
      die "could not stage $source with the requested image override; $file and $backup were left unchanged"
    fi
  else
    if ! cp "$source" "$staged"; then
      rm -f "$staged"
      die "could not copy bundled Duo configuration $source to a staged file; $file and $backup were left unchanged"
    fi
  fi

  had_target=0
  if [ -e "$file" ] || [ -L "$file" ]; then
    if ! mv -f "$file" "$backup"; then
      rm -f "$staged"
      die "could not move $file to $backup before installation"
    fi
    had_target=1
    log "  backed up: $file -> $backup (any older backup was replaced)"
  fi

  if ! mv "$staged" "$file"; then
    rm -f "$staged"
    if [ "$had_target" -eq 1 ]; then
      if cp "$backup" "$file"; then
        die "could not place the staged configuration at $file; the previous target was restored and the backup remains at $backup"
      else
        die "could not place the staged configuration or restore $file; the previous target remains at $backup"
      fi
    fi
    die "could not place the staged configuration at $file"
  fi

  if [ "$DUO_IMAGE_EXPLICIT" -eq 1 ]; then
    log "  installed: $file (top-level image: $DUO_IMAGE)"
  else
    log "  installed: $file (exact bundled copy)"
  fi
}

# ---------------------------------------------------------------------------
# Phase 2, step 7: report, never delete, skills left in the user profile
# ---------------------------------------------------------------------------
warn_profile_skills() {
  stale=0
  for d in "$PROFILE_SKILLS"/openspec-*/; do
    [ -f "${d}SKILL.md" ] && stale=$((stale + 1))
  done
  [ "$stale" -gt 0 ] || return 0

  warn "$stale OpenSpec skill(s) are also installed in your user profile ($PROFILE_SKILLS)."
  warn "Project skills take precedence by name, so these are redundant and will drift."
  warn "Remove them with:  rm -rf $PROFILE_SKILLS/openspec-*"
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
banner
ensure_mcp_config
ensure_openspec
generate_project_skills
record_openspec_version
ensure_gitlab_gate
warn_missing_binding
ensure_issue_template
ensure_merge_request_template
ensure_duo_agent_config
warn_profile_skills

cat <<EOF

Done, OpenSpec GitLab Integration configure-project $OPENSPEC_DUO_VERSION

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
      sh .agents/skills/openspec-gitlab-integration/scripts/$SCRIPT_NAME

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
EOF
if [ "$MCP_WRITTEN" != 0 ]; then
  printf '\nThis run changed GitLab Duo user configuration outside the repository:\n  %s\n' "$MCP_WRITTEN"
fi
