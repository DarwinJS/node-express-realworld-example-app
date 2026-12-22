---
name: openspec-gitlab-integration
description: "Use whenever any AI coding harness or agent operates on an OpenSpec change lifecycle or artifact, including in a fresh repository that has no openspec/gitlabintegration.yml yet (the overlay then runs the binding setup as its first action, in the same turn), including propose/new change, apply/implement tasks, archive/finalize, sync specs, continue/update artifacts, validate/status checks, or work under openspec/changes/*. This is the GitLab lifecycle overlay for OpenSpec work: bind GitLab issues, maintain openspec/gitlabintegration.yml, update GitLab issue business context/status, keep technical design/tasks in the repo, and link canonical specs from the GitLab issue after archive. Confirm that your harness is supported before loading this skill: https://openspec.dev/docs/supported-tools#support-matrix"
license: MIT
compatibility: Requires OpenSpec installation and GitLab access, either GitLab MCP tools or an authenticated glab CLI
metadata:
  author: "Darwin Sanoy (https://gitlab.com/darwinjs)"
  version: "0.8.8"
  slash-command: enabled
---

# OpenSpec GitLab Integration

Use this skill to run an OpenSpec change lifecycle while preserving a clear handoff boundary:

- GitLab issue owns the business "what": business goal, use cases, personas/workflows, scope, acceptance criteria, and stakeholder-facing status. Keep its managed description block synchronized from the business-facing content in `proposal.md`.
- The repo owns the technical "how": OpenSpec design decisions, tasks, implementation details, migrations, tests, and code.
- Canonical specs live under `openspec/specs/` and are the single source of truth. After archive succeeds, link those specs from the GitLab issue for stakeholder visibility. Never copy spec bodies into GitLab.

GitLab integration setup is mandatory whenever this skill is present. Once the setup exists, individual GitLab updates are best effort.

## Invocation Contract

- If the user asks to operate on an OpenSpec change, use this skill as the GitLab lifecycle overlay.
- Also use the base OpenSpec skill that matches the request, such as `openspec-propose`, `openspec-apply-change`, `openspec-archive-change`, or `openspec-sync-specs`.
- If `openspec/gitlabintegration.yml` exists, run the relevant GitLab hook for the current phase when possible.
- If `openspec/gitlabintegration.yml` is missing, that is a step to perform in the current turn, not a condition to report. The OpenSpec request that selected the workflow already authorizes the setup, so do not ask permission to run it. Run this first-action sequence in every phase, before proposal discovery, issue hunting, story selection, apply, archive, sync, or any other lifecycle work:
  1. Read `references/setup.md`.
  2. Run its step 0 first: the configuration script bundled in this skill's `scripts/` directory, `configure-project.sh` or `configure-project.ps1` for the contributor's platform. It runs before any setup question is asked.
  3. Run the rest of its numbered setup procedure.
  4. Confirm `openspec/gitlabintegration.yml` was written.
  5. Continue with the original request, in the same turn.
- The configuration script runs only when `openspec/gitlabintegration.yml` is missing. When the file exists, do not run the script as a side effect of ordinary lifecycle work.
- Setup may ask the project confirmation and the tracking questions, and nothing else.
- Announcing the missing config as a blocking prerequisite and ending the turn without attempting setup is a defect.
- Unreachable GitLab MCP tools are a condition to clear before they are a reason to stop. Setup probes for a GitLab MCP tool, provisions the GitLab MCP configuration through the bundled configuration script, which does so as its first phase, and probes again, as `references/setup.md` step 2 describes. When the re-probe still finds no tool, setup checks whether an authenticated `glab` can serve as the transport and continues on it when it can. Only when neither transport is usable does setup end in a restart report: the configuration is on disk at a named path, and the user restarts GitLab Duo and then runs `references/setup.md` again.
- Stop only when setup genuinely cannot complete, for example because the configuration script cannot be run, neither GitLab MCP tools nor an authenticated `glab` are usable after provisioning, or a required label does not exist. Then report the specific missing capability and the user action that clears it, write no config, and do not continue with a GitLab binding. The stop covers the binding and GitLab writes only: local OpenSpec work the user asked for with no issue binding is not blocked by it.
- For status, validate, sync, continue, and artifact-editing work, preserve GitLab binding awareness but do not move a GitLab issue to Done.

## Start

- Check for `openspec/gitlabintegration.yml` first. If it is missing, run the setup procedure in `references/setup.md` before anything else, whatever the phase.
- Read `references/integration.md` before doing lifecycle work.
- Run `openspec list --json` to understand active changes.
- Determine the phase from the request:
  - Proposal: create or continue an OpenSpec change and bind a GitLab issue.
  - Apply: implement `tasks.md` while updating the bound GitLab issue.
  - Archive: archive the OpenSpec change, then link canonical specs. Defer the issue closure to an open merge request, or write done when no merge request will close the issue.
  - Sync/status/validate/continue/artifact work: keep the GitLab binding in view, preserve the ownership boundary, and avoid Done transitions.
- If another OpenSpec skill also applies, use this skill as the GitLab lifecycle overlay and follow the base OpenSpec skill for normal artifact generation, task execution, or archive mechanics.

## Tool Naming

GitLab MCP tool names vary by client. Some expose them unprefixed, such as `save_work_item`; others expose the same tool as `gitlab_save_work_item`. Match tools by capability, not by exact string, and use whichever name the current client exposes. The names below are written unprefixed. Every hook in this overlay is written in terms of these MCP capabilities. Under the `glab` fallback, each capability runs through its `glab` form in the GitLab Tool Mapping in `references/integration.md`.

## Tool Access Policy

GitLab MCP tools are the preferred and default path to GitLab. The `glab` CLI is a permitted fallback, used only when no GitLab MCP tool is reachable.

- Use GitLab MCP tools for every GitLab operation whenever a GitLab MCP tool is reachable. Do not run `glab` while an MCP tool covers the capability.
- Choose the transport once per session, in the probe at `references/setup.md` step 2: MCP when a tool is exposed, otherwise `glab` when `glab auth status` succeeds for the project's host, otherwise stop with the report that names both missing capabilities. When `openspec/gitlabintegration.yml` already exists, run the same probe at the start of the phase. Do not re-choose the transport later in the session.
- When the fallback is selected, say in one sentence that `glab` is in use because no GitLab MCP tool is reachable.
- An error returned by a reachable MCP tool is a GitLab failure, never a reason to switch to `glab`.
- Under the fallback, prefer a dedicated `glab` subcommand. Use `glab api`, including `glab api graphql`, only for a capability with no dedicated subcommand, which in practice is reading and writing a work item status. Pass descriptions, notes, and merge request bodies through a file or standard input, never interpolated into the command line.
- Never call the GitLab REST API or GraphQL API outside `glab`, including through `curl`, `wget`, `httpie`, scripts, or language HTTP clients.
- Never use the GitLab web UI as an execution path. Links shown to the user are for the user to click, not for the agent to act through.
- Never install or authenticate `glab`, and never create labels through it.
- If neither transport can perform a needed capability, stop and tell the user what is missing. Do not substitute another route.
- Reading the local git remote with `git` is allowed, because it inspects the local repository rather than calling GitLab. Every value derived from it is still confirmed with `get_project`, or its `glab` form.

## Project Context

The developer is already inside the project's git repository, so the GitLab project is knowable from the environment. Never ask the user to browse for a group or project.

- Resolve the project from the git remote, then confirm it with `get_project`.
- Ask only for a yes/no confirmation of the resolved project, not for a selection.
- Ask a real question only when resolution is ambiguous: no remote, several remotes pointing at different projects, or a fork where `upstream` likely owns the issues.
- Record the confirmed project in `openspec/gitlabintegration.yml`. The recorded binding, not the live remote, is authoritative for later phases, because a session may lack shell access and because a fork's issues often live upstream.

## GitLab Rules

- Use GitLab MCP tools whenever one is reachable: `get_project`, `get_work_item_types`, `search_labels`, `list_work_items`, `get_work_item`, `save_work_item`, `save_note`, `get_user` for the current user, and the merge request lookup, creation and update capabilities (`list_merge_requests`, `create_merge_request`, `update_merge_request`). When none is reachable and `glab` is authenticated, run each capability through its `glab` form in `references/integration.md`. Never substitute a direct REST/GraphQL call or the web UI for any of them.
- If `openspec/gitlabintegration.yml` is missing in any phase, perform setup now, before any other work, following `references/setup.md`: resolve and confirm the project, detect the tracking mode, resolve the workflow values, then write the config and continue the request. Setup is pre-authorized by the triggering request, so do not ask permission, and ask nothing beyond the project confirmation and the tracking questions.
- Track lifecycle position with GitLab's native work item **status** field by default. Use labels when the `STATUS` widget is unavailable, or when the user chooses labels at the setup confirmation prompt.
- During missing-config setup, use only the capabilities `get_project`, `get_work_item_types`, and `search_labels`, through whichever transport was chosen. Do not call `list_work_items` until after `openspec/gitlabintegration.yml` exists and story selection is required.
- No MCP tool enumerates work item statuses. Resolve them from the `STATUS` widget definition, an observed issue status, or the statically recorded system-defined defaults: `To do`, `In progress`, `Done`, `Won't do`, and `Duplicate`. The first three map to the lifecycle roles; the two `canceled` statuses are never written.
- When the `STATUS` widget is present, the namespace is on a paid tier. Show the status table once and ask exactly one question with three options, ending with this sentence verbatim: `To accept default statuses type "default", for custom statuses type "custom", to use labels instead type "labels". Custom statuses and labels are not created by this agent, you must create them yourself.`
- When the `STATUS` widget is absent, the namespace is on Free and statuses do not exist. Skip the status table entirely and prompt for labels directly.
- In status mode, the last setup question asks which status marks a proposal candidate, noting that `New` and `To do` are the most common. Never ask for an issue label filter in status mode; the candidate status already scopes selection. The label filter question belongs to labels mode only.
- `custom` works only when the `STATUS` widget definition exposed the custom statuses and their global IDs, because `save_work_item` needs the ID and no tool resolves a status name to one. Otherwise say so, ask the user to create the statuses and re-run setup, and offer labels as the path that works now. Under the `glab` fallback the widget definition is not readable, so `custom` is unavailable: say so and offer `default` or `labels`. Never guess a status ID.
- Labels mode auto-adopts labels whose names match the built-in status names (`To do`, `In progress`, `Done`), compared case-insensitively and ignoring any scope prefix. Ask, one question at a time, only for the roles that did not match.
- Outside that exact-name match, never infer or auto-select a label from ordering, previous results, or seemingly obvious matches. Project resolution is the only other value derived from the environment, and it still requires confirmation.
- Workflow labels must already exist in GitLab. Verify every supplied label with `search_labels` and stop setup if one is missing, because no MCP tool can create labels.
- After `openspec/gitlabintegration.yml` exists, GitLab unavailability is non-blocking. Continue local OpenSpec work and skip GitLab updates silently.
- Keep GitLab notes short, at most two sentences.
- Sanitize every description and note body before saving. No line may begin with `/`, because GitLab parses it as a quick action and the tool rejects it.
- Only ever write the managed business block in an issue description. Never replace text a stakeholder wrote outside that block.
- Do not make GitLab the specification source of truth. Canonical specs live under `openspec/specs/`.
- Do not transition the bound GitLab issue to Done before OpenSpec archive succeeds. At archive, write Done only when no open merge request will close the issue.
- Keep detailed technical design out of GitLab issue descriptions and notes; keep business context out of repo design/tasks except where needed to make technical decisions traceable.

## Workflow States

Lifecycle position is tracked by `tracking.mode` in `openspec/gitlabintegration.yml`. Never hardcode a status name, status ID, or label name; read them from the config.

**Status mode (default).** GitLab's work item status field is the lifecycle field, the way Linear models status.

- Backlog: open issues whose status is `tracking.candidate_status.name`. There is no issue label filter in status mode; the status is the filter.
- In Progress: `save_work_item` with `status_id: <tracking.statuses.in_progress.id>` when the change is created. Apply re-asserts it, writing only when a read shows the issue is not already in progress.
- Awaiting merge: at archive, when an open merge request will close the issue, write no status. The issue stays open in progress, and the merge closes it.
- Done: `save_work_item` with `status_id: <tracking.statuses.done.id>` at archive, only when no merge request will close the issue.

Do not also pass `state: "closed"` in status mode. Statuses in the `done` and `canceled` categories close the work item automatically, so sending both is redundant and can mask a failed status write.

**Labels mode.** Used when the bound work item type has no `STATUS` widget, or when the user chose labels over statuses during setup.

- Backlog: issues carrying `tracking.workflow_labels.backlog`. When that value is `none`, every open issue is a candidate.
- In Progress: `save_work_item` with `add_labels: [<in_progress>]` and `remove_labels: [<todo>]` when the change is created. Apply re-asserts it, writing only when a read shows the issue does not already carry the in-progress label.
- Awaiting merge: at archive, when an open merge request will close the issue, `save_work_item` with `remove_labels: [<in_progress>]` and `add_labels: [<done>]` when configured, and no closed state. The merge closes the issue.
- Done: `save_work_item` with `remove_labels: [<in_progress>]`, `add_labels: [<done>]` when configured, and `state: "closed"` at archive, only when no merge request will close the issue.

The todo status or label is no longer written by any lifecycle transition. It stays in the config because candidate selection still reads it, and because `tracking.candidate_status` may differ from it. Never remove it from the binding file.

Omit any `remove_labels` or `add_labels` entry whose configured value is `none`. Determine the current status or label set by reading the issue with `get_work_item`, not from proposal frontmatter.

Every transition is verified: after writing, re-read the issue with `get_work_item` and confirm the new position. A write that did not take effect is reported to the user, and the phase is not reported as having transitioned the issue. If a status write is rejected for tier reasons, report it and use labels for the rest of the session.

Epics have no `STATUS` widget on most instances, so a change bound to an epic uses labels mode even when the project is configured for status mode.

## Managed Description Block

Business-facing proposal content is synced into a fenced region so stakeholder edits survive:

```text
**OpenSpec business context: maintained automatically. Edits inside this region are overwritten.**

...business-facing content from proposal.md...

OpenSpec change: [<change-id>](<project.web_url>/-/tree/<content-branch>/openspec/changes/<change-id>)

**End OpenSpec business context.**
```

The two bold lines are the start and end markers. They are ordinary visible content on purpose: comment-style markers, whether an HTML comment or a markdown link-definition comment, are stripped when GitLab stores the description, which leaves a later sync unable to find the region and liable to append a duplicate. Match the markers by their exact text. Keep both: text can be appended after the block, so the end of the description is not a reliable terminator.

Read the current description with `get_work_item`, replace only the text between the markers, append the block at the end when the markers are absent, and save the full reassembled description. After saving, re-read the description and confirm both markers are present. If either is missing, report the loss to the user and do not write another copy of the block.

Every write of the block must end with a clickable markdown link to the change's spec directory, built from `project.web_url` and the branch the content lives on, which is the currently checked-out branch. Fall back to `project.default_branch` only when that branch cannot be read. Never emit a bare path, never link the default branch while the change lives on a working branch, and refresh the link whenever the content moves, including at archive time. At archive, when an open merge request exists, build the link from its target branch instead, because the content is about to move there.

The block carries business-facing content and that backlink only. Exclude frontmatter, GitLab metadata, detailed technical design, task lists, and lifecycle state. State belongs in the work item status field, or in labels when the fallback is in use, plus the issue's open or closed state, the way GitLab was designed to track it, so never write a status line, progress percentage, or task count into the description.

## Phase Hooks

Proposal:
- Load `openspec/gitlabintegration.yml`; if it is missing, create it first using the mandatory setup rules above.
- Select a candidate issue using the configured entry point: in status mode, issues whose status is `tracking.candidate_status.name`; in labels mode, issues carrying the configured backlog label plus the optional issue label filter.
- Present candidates with iid, title, and web URL, tell the user they can ask for full details on any candidate so you can read it with `get_work_item`, and include a direct link to the filtered issue list in the web UI.
- Read the chosen issue title, description, labels, notes, links, and related context with `get_work_item`.
- Treat the GitLab issue as the business brief. If proposal discovery produces new or corrected business details, update the GitLab issue when possible instead of making `proposal.md` the long-form business record.
- Ask clarifying questions before writing artifacts.
- Name the change directory `<iid>-<descriptive-slug>`, with the bound issue iid bare as the first segment (issue 2 becomes `2-<slug>`). Do not rename existing changes.
- Record the iid in the change's `.openspec.yaml` as `x-gitlab_issue_iid: <iid>`. The `x-` prefix is the form the CLI sanctions for tool metadata; an unprefixed key makes `openspec validate --strict` warn. Nothing reads this entry, and `proposal.md` frontmatter remains the authoritative binding.
- Keep `proposal.md` lean: record GitLab metadata in frontmatter, include capability impact and a concise repo-facing summary, and link back to the GitLab issue for business details.
- After writing or updating `proposal.md`, refresh the managed description block when possible.
- Assign the current user to the issue when, and only when, it has no assignee: resolve the user with `get_user` and pass `assignee_ids` to `save_work_item`. Leave an existing assignee untouched.
- Apply the In Progress transition when possible, verify it, and add a short note that proposal discovery started.
- Raise the working-branch advisories below.
- Raise the OpenSpec version advisory below.

Apply:
- Read `gitlab_issue_iid` from `openspec/changes/<change>/proposal.md` before implementation.
- Re-read the issue with `get_work_item` to get its current status and labels. Treat `gitlab_issue_status` and `gitlab_issue_labels` in frontmatter as stale caches and never decide from them.
- Before implementation, sync useful business/context changes from `proposal.md` into the managed description block when possible, but do not copy technical design details from `design.md` into GitLab.
- The In Progress transition is an idempotent re-assert. If the issue is already in progress, write nothing. If it is in any position other than in progress or done, write the In Progress transition, report the correction, and add a short note that implementation began from the OpenSpec change.
- Refresh `gitlab_issue_status` and `gitlab_issue_labels` in frontmatter after any transition.
- Raise the working-branch advisories below, with the apply phase rules: wait for an explicit answer before the first code edit, or follow the rules for a session that cannot ask a question.
- Raise the OpenSpec version advisory below.
- Only after the advisories are settled, work through `tasks.md`, marking checkboxes complete as tasks finish.
- Leave the Done transition for archive.

Archive:
- Complete the normal OpenSpec archive flow first, including delta spec sync when applicable. If archive fails or is not run, write nothing to GitLab.
- With an open merge request for the current branch: retarget the links to its target branch, including rebuilding every MR delta-spec link to the archived delta spec with the exact rationale sentence immediately before it, make sure its body says `Closes #<iid>`, post the spec link note, and leave the issue open. The merge closes it.
- With no merge request: offer one on a working branch. If declined, or on the default branch, post the spec link note and write the Done transition.
- Verify every write with a re-read. Follow the Archive Hook in `references/integration.md` for the full sequence.

## OpenSpec Version Advisory

At the start of propose and of apply, once per change in each phase, run `openspec version --check --json` and read `openspec_version.setup` and `openspec_version.generated` from `openspec/gitlabintegration.yml`.

- Raise the advisory when `update.status` is `available`, or when the installed `version` differs from `openspec_version.generated`.
- When `update.status` is `offline` or `disabled`, or the command fails, compare with `generated` only and report no error.
- State the installed version, `update.latest` when known, and the `setup` and `generated` values, with "not recorded" for a missing value. Recommend running the bundled configuration script again.
- Never install or upgrade OpenSpec, and never run the script because of this advisory. Never block the work. Say nothing when nothing differs.

The full rules are under OpenSpec Version Advisory in `references/integration.md`.

## Working Branch Advisories

Each advisory is raised once per phase per change. After the contributor declines, it is not repeated in the same phase, but the next phase raises it again.

Phase rules, in full under Working Branch Advisories in `references/integration.md`:

- Propose: never block.
- Apply: raise the advisory again and wait for an explicit answer before the first code edit. If the session cannot ask a question, stop on the default branch, and on another branch continue and state that the confirmation was skipped.
- On a branch with an open merge request: name it as the destination of the work, and do not wait.

Default-branch advisory, at propose and again at apply:
- Read the current branch with `git rev-parse --abbrev-ref HEAD` and compare it to `project.default_branch` from `openspec/gitlabintegration.yml`. Never assume `main`.
- If they are equal, warn, naming the branch checked out, that further development is better done on a branch with a merge request, and strongly recommend both. Do this before suggesting implementation.
- Offer to create and check out a branch named for the change, with the same iid-prefixed form as the change directory, and to publish it and create its merge request in the same step. The contributor can accept the branch only.
- Always warn that the contributor should be sure to branch from the correct parent branch, whether or not the offer is accepted. Do not assume the default branch is the right parent: the contributor may be stacking on an in-flight branch, and the choice of parent is theirs.
- If the branch cannot be read, because there is no shell access or the directory is not a git repository, stay silent. If the current branch differs from `project.default_branch`, raise no default-branch advisory; only the missing merge request advisory applies.

Missing merge request advisory, whenever change work proceeds on a branch other than the default:
- Look for an open merge request whose source branch is the current branch with `list_merge_requests`, matching `sourceBranch` in the results because the tool cannot filter by source branch.
- If one exists, offer nothing. Name it, with a link, as the destination of the work, and tell the contributor to switch branches if it is not the intended destination. Do not wait.
- If none exists, say so and offer to create one targeting the branch the work was started from.
- If the branch has no remote counterpart, publishing it with `git push` is part of what the offer performs, and the merge request is created once the branch exists remotely. Publishing happens only after the contributor accepts.

A merge request this overlay creates (`create_merge_request`, or `glab mr create` under the fallback) must:
- begin its body with the OpenSpec explanation, read from the managed content of `references/merge-request-template.md` in this skill, the lines between the two marker lines and without them, ahead of every other part of the body. Make no network request for it. Never add the explanation to a merge request that already exists, including when a backlink or closing reference is repaired. The explanation is neither an empty template section nor a copied artifact body;
- repeat the issue's change spec backlink verbatim, the same URL as in the issue's managed block, including the branch ref. When the backlink is rebuilt because the content moved, update the merge request body to the same new link with `update_merge_request`;
- declare the bound issue closed by writing a closing reference in the description, for example `Closes #<iid>` when the issue is in the merge request's target project, or the full `<group>/<project>#<iid>` reference otherwise, so a reader can identify the issue from the body alone;
- link every delta spec file in the change on the current content branch, with the exact sentence `The complete description and rationale for changes is stored in one or more delta specs including this one:` immediately before every linked item. With no delta specs, write neither the links nor the sentence. Add no empty template sections or copied artifact bodies; short notes are limited to implementation deviations, unverified behavior, or specific review risks;
- be assigned to the user creating it, resolved with the same `get_user` lookup as issue assignment. If the contributor names a different assignee, set that one instead and do not add the current user alongside.

Merge request assignment is unconditional because a merge request created here has no assignee to preserve, while issue assignment is additive only because an existing issue assignee reflects a team decision this overlay has no standing to overwrite.

## Guardrails

- Keep post-archive spec linking guidance out of `tasks.md`; it belongs to archive behavior.
- Never duplicate spec bodies into GitLab. Link to canonical specs under `openspec/specs/` instead.
- GitLab issues carry business context and status only, never draft design notes or implementation tasks.
- Never guess a GitLab host, default branch, status name, status ID, or label name. Read them from `openspec/gitlabintegration.yml`. Read the branch a repository link points at from git, not from that file.
- Reach GitLab through MCP tools, or through `glab` only under the fallback in the Tool Access Policy. Never use `curl`, a direct REST or GraphQL call outside `glab`, or the web UI. A capability that neither transport can perform is reported to the user, not worked around.
- Treat `project.id` as the durable identity and `project.full_path` as a refreshable cache, because projects get renamed and transferred.
- If the active OpenSpec schema already encodes GitLab lifecycle behavior, honor OpenSpec CLI instructions and avoid duplicating conflicting guidance.
- If the active schema is local-only, layer this skill's GitLab hooks around the normal proposal/apply/archive workflow.
