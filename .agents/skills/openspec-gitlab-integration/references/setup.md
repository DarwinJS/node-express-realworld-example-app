# GitLab Binding Setup

This is the procedure that creates `openspec/gitlabintegration.yml`. It is the document the managed context in `openspec/config.yaml` points at, so an agent that finds the binding missing resolves one file and reads ordered steps.

A missing binding is a step to perform, not a condition to report. Run this procedure now, in the current turn, then continue with the request that started the workflow. That request already authorizes the setup, so do not ask permission to run it. Announcing the missing config as a blocking prerequisite and ending the turn without attempting setup is a defect.

Setup is mandatory whenever this skill is in play. If `openspec/gitlabintegration.yml` is missing, run this flow first, in any phase, including apply, archive, sync, continue, validate, and status work, and before any artifact is written.

## Question Budget

Setup may ask the project confirmation (step 4, plus step 5 only when resolution is ambiguous) and the tracking questions (steps 8, 10, and 12), and nothing else. Any other question is outside the budget and is not asked. The cap is what makes running setup without a permission prompt safe. Establishing a GitLab transport in step 2, including provisioning GitLab MCP configuration and checking `glab`, asks nothing: it is pre-authorized by the same triggering request as the rest of setup, so it adds no question to the budget.

## Failure Report Shape

Stop only when setup genuinely cannot complete: a configuration script that cannot be run, no usable transport after provisioning (neither a reachable GitLab MCP server nor an authenticated `glab`), an unresolvable project, a project the user did not confirm, or a required label that does not exist. A stop report names two things:

1. The specific missing capability, for example "no GitLab MCP tool exposes `get_project`", "`glab` is not installed or not authenticated for `<host>`", "this session has no shell to run `configure-project`", "the running client has not loaded the GitLab MCP configuration written to `<path>`", or "the label `Workflow::Done` does not exist".
2. The user action that clears it, for example "restart GitLab Duo, then ask me to run `references/setup.md` again", "run `sh .agents/skills/openspec-gitlab-integration/scripts/configure-project.sh` yourself and tell me when it finishes", or "create the label in GitLab, then ask me to resume".

When neither transport is usable, the report names both missing capabilities: the GitLab MCP server and `glab`, each with the action that clears it. The restart case is the expected outcome of the first provisioning in a session, not a defect in what was written. Its report always names the configuration file that was written, by its absolute path, and asks for a restart of GitLab Duo followed by running this procedure again, and it adds that `glab` is missing or not authenticated and how to fix that, for example installing it and running `glab auth login`, or setting `GITLAB_TOKEN`. It does not blame the configuration. Only after one restart that still leaves no GitLab MCP tool does the report point at the next checks, which are GitLab administration and not local configuration: the group-level setting that allows external MCP tools, and, on GitLab Self-Managed, the `mcp_client` feature flag. Do not ask for a second restart before naming those.

Write nothing to `openspec/gitlabintegration.yml` when stopping. A partial config, or one holding a placeholder or guessed value, is never written. The configuration script never creates that file, so a stop at step 0 leaves it absent, and nothing else in this procedure has run yet.

## Steps

1. Run the configure-project script in the openspec-gitlab-integration skill - pick the appropriate one for the operating system currently running. This step runs only because `openspec/gitlabintegration.yml` is missing, and it runs before step 1 so a project that received this skill and nothing else configures itself on first use. It is not a setup question and it is pre-authorized by the triggering request, so do not ask permission. Run the script bundled with this skill, from inside the project's git repository, for the contributor's platform. It configures the repository root, not the current directory:
   - Shell (macOS, Linux, WSL, Git Bash): `sh .agents/skills/openspec-gitlab-integration/scripts/configure-project.sh`
   - PowerShell (Windows): `.\.agents\skills\openspec-gitlab-integration\scripts\configure-project.ps1`

   If this skill is installed somewhere other than the project's `.agents/skills/`, run the `scripts/` file that sits next to this skill's `SKILL.md` instead. Both variants do the same work and are safe to run again. When the script finishes, continue at step 1 in the same turn. The script's first phase writes the GitLab MCP configuration, and step 2 reads what it reported. Its closing advice to commit files and restart Duo is for the contributor, so repeat it in the final report rather than acting on it now. Its warning that `openspec/gitlabintegration.yml` is missing is the condition this procedure is about to clear. If the script cannot be run, for example because the session has no shell, or it exits non-zero, stop and use the Failure Report Shape.

   The run also creates or refreshes `.gitlab/issue_templates/Default.md` and `.gitlab/merge_request_templates/Default.md` from the issue-template and merge-request-template sources bundled with the skill, and reports `created`, `updated`, `unchanged`, or `malformed` for each path. Both begin with the same OpenSpec explanation, and the merge request default holds nothing else. Only the managed region changes; existing content outside it is preserved, and a malformed file is left unchanged with a warning that does not block the other default. Commit the generated defaults so GitLab can use them. A default description set in project settings takes precedence over either file. MR automation also begins every merge request body it creates with the same explanation, read from the bundled merge request source, then links the change and each delta spec, with the rationale sentence immediately before every delta-spec link.

   The same run installs the skill's bundled `references/agent-config.yml` at `.gitlab/duo/agent-config.yml` and creates `.gitlab/duo/` when needed. The default target is an exact copy; `--duo-image <ref>` in shell or `-DuoImage <ref>` in PowerShell changes only its first top-level `image` line. An existing target is moved to `.gitlab/duo/agent-config.bak`, replacing any older backup. Source validation happens before either path changes, so a missing source or an override without a top-level image leaves both existing files unchanged. No skill or configuration content is fetched from the source repository. To recover, save any newer target that you need, then copy `.gitlab/duo/agent-config.bak` back to `.gitlab/duo/agent-config.yml`.
2. Establish a GitLab transport: probe, provision, re-probe, then check `glab`. No step ahead of this one calls a GitLab tool or command, and none after it does until it has passed. An unreachable server is a condition to clear, not a reason to stop at once.
   1. **Probe.** Check whether this session's tool list exposes a GitLab MCP tool such as `get_project`. Looking at the list is the probe; do not call a tool you have no reason to think exists. If one is present, select the MCP transport, write nothing and continue at step 3.
   2. **Provision.** Writing the GitLab MCP configuration is the first phase of the configuration script that step 1 ran, so do not run the script a second time. Read the outcome it printed:
      - `created` or `updated`: the GitLab entry is now in the user's Duo `mcp.json`, and the script printed that file's absolute path.
      - `already present`: the contributor already had a GitLab entry, which is left as they wrote it. Note the endpoint the script reported it would have written, because a pre-existing entry may point at a different instance.
      - `skipped` with a warning: no git remote named the instance host, or `node` was missing. Remember the warning as the missing MCP capability and its fix as the action: add the project's remote, or install Node.js 20 or later, then run this procedure again. Continue at the `glab` check below instead of stopping.
      - `not usable JSON`: the existing `mcp.json` could not be merged and was left untouched. Remember that file as the missing MCP capability, and fixing or removing it as the action. Continue at the `glab` check below.
      - `skipped (--skip-mcp)`: the contributor opted out when running the script. Treat it as a miss with nothing written and continue at the `glab` check below.
   3. **Re-probe.** Look at the tool list again. A running client reads MCP configuration once at startup, so a server that was just written is normally not visible yet; check anyway, because a client that reloads on its own would now expose it. If a GitLab MCP tool is present, select the MCP transport and continue at step 3 in the same turn.
   4. **Fallback check.** If the re-probe still finds no GitLab MCP tool, check whether `glab` can serve as the transport. Read the host from the git remote and run `glab auth status --hostname <host>`. If it succeeds, select the `glab` transport for the session, say in one sentence that `glab` is in use because no GitLab MCP tool is reachable, leave any MCP configuration the script wrote in place, and continue at step 3 in the same turn. Every later step uses the `glab` form of each capability from the GitLab Tool Mapping in `integration.md`. If `glab` is not installed, or the command fails, go to the restart report.
   5. **Restart.** If neither transport is usable, stop with the restart report from the Failure Report Shape. The missing capabilities are the client not having loaded the configuration at the reported path, or the warning from the provision outcome, and `glab` not being installed or authenticated. The actions are to restart GitLab Duo and then run this procedure again, and to install `glab` and authenticate it. Write no `openspec/gitlabintegration.yml`. The first GitLab MCP connection opens a browser to authorize, and each tool is approved per session, so tell the user to expect both.

   The transport is chosen once per session. When `openspec/gitlabintegration.yml` already exists, setup does not run, but the same probe, re-probe without provisioning, and fallback check run at the start of the phase to choose it.

   The stop applies to the binding and to GitLab writes only. A user who asks for an OpenSpec change with no issue binding keeps local OpenSpec work available while no transport is usable: write the change artifacts locally and skip the GitLab hooks.
3. Resolve the project from the environment:
   1. Read the remote with `git remote get-url origin`.
   2. If `origin` is absent, inspect the other remotes from `git remote -v`.
   3. Parse the host and the project path from the remote URL, handling both SSH and HTTPS forms and stripping any trailing `.git`.
4. Confirm the resolution with `get_project` (under the fallback, `glab repo view -F json`), capturing `id`, `full_path`, `web_url`, and `default_branch`.
5. Show the resolved project and ask the user to confirm it with a yes/no question. Do not offer a list.
6. Ask a real question only when resolution is ambiguous:
   - No git remote exists, or the shell is unavailable. Ask the user for the project path or URL, then confirm it with `get_project`.
   - Several remotes point at different projects. Show them and ask which one owns the issues.
   - An `upstream` remote exists alongside `origin`, which usually means `origin` is a fork. Ask which project owns the issues, and note that issues and labels normally live upstream.
   - Record any non-`origin` outcome as `binding: "confirmed-override"`.
7. Detect whether statuses are available at all. Call `get_work_item_types` for the project and read the `Issue` type's widget definitions. Under the `glab` fallback, read the `widgets` of one existing issue with `glab api graphql` and look for a `STATUS` widget instead, since the namespace widget definitions are not readable.
   - `STATUS` present: the namespace is on a paid tier and statuses are usable. Continue at step 7.
   - `STATUS` absent: the namespace is on Free and statuses do not exist. Set `mode: labels` and skip straight to step 9. Do not show the status table and do not offer a status choice, because there is nothing to choose from. Say once that work item status requires Premium or Ultimate, then prompt for labels.
8. Resolve the namespace's statuses through the chosen transport only. Never query `allowedStatuses` through a direct GraphQL call outside `glab`. **No MCP tool enumerates work item statuses**, and under the fallback the namespace `widgetDefinitions` and `allowedStatuses` are not readable through `glab`, so there is no listing call to make; resolution is best effort.
   - Read the `STATUS` widget definition returned by `get_work_item_types` and use the statuses it reports when they are present. This is the only path that can reveal a namespace's custom lifecycle, including custom status names and their global IDs.
   - Otherwise read one or more existing issues with `get_work_item` (under the fallback, the `glab api graphql` status read in the GitLab Tool Mapping) to observe the statuses in use.
   - Otherwise assume nothing and treat the statuses as undiscovered. Carry the system-defined defaults as the proposal, clearly marked as defaults rather than as confirmed namespace values.
9. Present the status choice. Show the status list as a table, then ask exactly one question with three options. Present it as:

   ```text
   Lifecycle tracking can use GitLab work item statuses:

   | Role        | Status      | Category    |
   | ----------- | ----------- | ----------- |
   | Todo        | To do       | to_do       |
   | In Progress | In progress | in_progress |
   | Done        | Done        | done        |

   Not mapped (canceled category): Won't do, Duplicate

   To accept default statuses type "default", for custom statuses type "custom", to use labels instead type "labels". Custom statuses and labels are not created by this agent, you must create them yourself.
   ```

   - Fill the table from whatever step 7 resolved. When discovery returned the namespace's real statuses, show those, including custom lifecycle names, and say they were read from the project. When discovery returned nothing, show the system-defined defaults and say they are assumed, not confirmed.
   - Always list the unmapped `canceled` statuses under the table so the user can see what the lifecycle will never write.
   - Reproduce the final sentence verbatim. The agent cannot create statuses or labels, and the user must know that before choosing `custom` or `labels`.
   - Ask this question once per setup. Do not re-ask it on later phases.

   Handle the answer:

   - **`default`**: map the system-defined defaults, `To do` to todo, `In progress` to in progress, `Done` to done, and continue to step 12 with `mode: status`.
   - **`custom`**: map one custom status to each of the three roles, then continue to step 12 with `mode: status`.
     - When step 7 discovered the namespace's statuses, choose by category: `to_do` to todo, `in_progress` to in progress, `done` to done. Ask nothing extra when a category holds exactly one status. Ask the user to choose when a category holds several, and ask which status to use when a category is empty.
     - Under the `glab` fallback the widget definition is not readable, so custom statuses are unavailable. Say so plainly, offer `default` or `labels`, and ask nothing else about custom statuses.
     - When step 7 discovered nothing, the agent cannot learn a custom status's global ID, and `save_work_item` needs that ID. Say so plainly, ask the user to create the statuses in GitLab and then re-run setup so the widget definition can be read, and offer `labels` as the path that works now. Never invent a status ID and never write a guessed one into the config.
     - Do not map the `canceled` category. A custom lifecycle's cancellation statuses are not archive outcomes.
   - **`labels`**: set `mode: labels` and run steps 9 through 11. Record it as a deliberate override, because the `STATUS` widget was available and the user declined it.
10. Labels mode only, whether reached because the `STATUS` widget is absent or because the user typed `labels` at step 8. Call `search_labels` (under the fallback, `glab label list`) with the project `full_path` and `is_project: true`, which also resolves labels inherited from ancestor groups. Auto-adopt a label whose name matches a built-in status name, comparing case-insensitively and ignoring any scope prefix, so `Done`, `done`, and `Workflow::Done` all satisfy the done role. Report every auto-adopted label to the user.
11. Ask, one at a time, only for the roles step 9 left unmatched:
    1. Todo label. Required, no "none" option.
    2. In-progress label. Required, no "none" option.
    3. Done label, with an explicit "no done label" option. Explain that closing the issue already signals done.
    4. Backlog label, with an explicit "no backlog label" option. Explain that choosing none means every open issue becomes a candidate.
    Each question asked must be answered explicitly. Do not default a value and do not proceed with a partial set.
12. Validate every supplied label with `search_labels` (under the fallback, `glab label list`) before writing the config. No MCP tool can create labels, so if a label does not exist, stop and ask the user to create it in GitLab, then re-validate. Do not write a config that references a nonexistent label. Outside the exact-name match in step 9, never infer or auto-select a label from ordering, previous results, or seemingly obvious matches.
13. Ask the one remaining question, which differs by mode:
    - **Status mode**: ask which status marks an issue as a proposal candidate, and note that `New` and `To do` are the most common choices. Offer the statuses resolved in step 7, default to the status mapped to todo when the user expresses no preference, and record the answer as `tracking.candidate_status.name`. Never ask for an issue label filter in status mode; the status already scopes candidate selection, so a second filter only narrows the list for no benefit.
    - **Labels mode**: ask for the optional issue label filter, with an explicit "no label filter" option. Warn when the proposed filter is a scoped label that shares its scope with a configured workflow label, because GitLab makes scoped labels mutually exclusive and the ANDed query can never match.
14. Write the project identity, URL, default branch, binding mode, and the tracking block to `openspec/gitlabintegration.yml`, including `candidate_status` in status mode or `issue_label_filter` in labels mode. Record a skipped option as the literal `none`. Also write the `openspec_version` block: run `openspec --version` and record the result as both `setup` and `generated`, as a quoted bare version such as `"2.1.1"`. Step 0 generated the skills with that same CLI. When setup runs again for a project whose file already records `openspec_version.setup`, keep that value. The configuration script only updates `generated` in an existing file, and never creates the file.
15. Return to the Proposal Binding flow; list GitLab issues only after `openspec/gitlabintegration.yml` exists and story selection is required.

## After Setup

Once step 13 has written the file, continue with the lifecycle work that was requested. The hard stop in this procedure applies to setup only. After `openspec/gitlabintegration.yml` exists, individual GitLab failures are non-blocking: continue local OpenSpec work and skip the GitLab update.

The status table used by step 8 is recorded under System-Defined Status Defaults in [integration.md](integration.md). The Proposal Binding flow that step 14 returns to is in the same file.
