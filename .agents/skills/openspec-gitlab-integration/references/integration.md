# OpenSpec GitLab Integration

Use it to coordinate proposal, apply, and archive integration events while keeping GitLab responsible for the business "what" and the repo responsible for the technical "how". Confirm that your AI harness is supported by this overlay before relying on it: https://openspec.dev/docs/supported-tools#support-matrix

## Tool Naming

GitLab MCP tool names vary by client. Some clients expose them unprefixed, such as `save_work_item`; others expose the same tool as `gitlab_save_work_item`. Every tool name in this document is written unprefixed. Match tools by capability and use whichever name the current client exposes.

## Tool Access Policy

GitLab MCP tools are the preferred and default path to GitLab. The `glab` CLI is a permitted fallback, used only when no GitLab MCP tool is reachable.

- Use GitLab MCP tools for every issue query and every issue change whenever a GitLab MCP tool is reachable. Do not run `glab` while an MCP tool covers the capability.
- The transport is chosen once per session, in the probe at `setup.md` step 2: MCP when a tool is exposed, otherwise `glab` when `glab auth status` succeeds for the project's host, otherwise stop with the report naming both missing capabilities. When the binding file already exists, the same probe runs at the start of the phase. Later phases in the session use the same transport without re-probing.
- When the fallback is selected, say in one sentence that `glab` is in use because no GitLab MCP tool is reachable.
- An error from a reachable MCP tool is a GitLab failure handled by the non-blocking rules, never a reason to retry through `glab`. Falling back on error would hide failed writes and could apply a transition twice.
- Command surface under the fallback: prefer a dedicated `glab` subcommand. `glab issue` and `glab mr` subcommands are preferred over `glab work-items`, which is experimental. Use `glab api`, including `glab api graphql`, only for a capability with no dedicated subcommand: work item status reads, status writes, and status-filtered candidate queries.
- Body passing under the fallback: pass descriptions, notes, and merge request bodies through `--description-file` or standard input, never interpolated into the command line, so quoting cannot damage them. The quick-action sanitization rule and the managed-block algorithm apply unchanged.
- Never call the GitLab REST API or GraphQL API outside `glab`, including through `curl`, `wget`, `httpie`, scripts, or language HTTP clients.
- Never act through the GitLab web UI. Links in this document exist so a human can click them.
- Never install or authenticate `glab`, and never use it to create labels.
- A capability that neither transport can perform is a reported limitation, not a reason to reach for another route. Say what is missing and let the user decide.
- Reading the local git remote with `git` is allowed, because it inspects the local repository rather than calling GitLab, and the result is always confirmed with `get_project`, or its `glab` form.

## Ownership Boundary

- GitLab issue owns the business "what": business goal, business use cases, user/persona context, workflows, scope, acceptance criteria, and stakeholder-facing status. Keep its managed description block synchronized from the business-facing content in `proposal.md`.
- Repo change artifacts own the technical "how": design decisions, architecture trade-offs, data models, migrations, implementation tasks, test plans, and code.
- `proposal.md` is a lightweight repo coordination artifact. It records GitLab binding metadata, capability impact, and a concise repo-facing summary; use its business-facing sections to refresh the managed description block when those details change.
- `design.md` and `tasks.md` stay in the repo. Do not copy detailed technical design, architecture, task lists, or implementation notes into the GitLab issue.
- Canonical specs live under `openspec/specs/` and are the single source of truth. After archive succeeds, link the finalized canonical specs from the GitLab issue so stakeholders can find them.
- Never mirror spec bodies into GitLab. Links only.

## Project Context

This skill assumes the developer is already working inside the project's git repository. GitLab has no separate team entity to choose: the project is the working context, and it is knowable from the environment. Never present a group picker or a project picker.

The project is resolved, confirmed once, and then recorded. The recorded binding is authoritative for every later phase.

## Config

Project-local GitLab setup lives at `openspec/gitlabintegration.yml`.

```yaml
project:
  id: "<gitlab-project-id>"
  full_path: "<group/full/path/project>"
  web_url: "<https://host/group/full/path/project>"
  default_branch: "<default-branch>"
  binding: "detected"
tracking:
  mode: "status"
  candidate_status:
    name: "To do"
  statuses:
    todo:
      name: "To do"
      id: "gid://gitlab/WorkItems::Statuses::SystemDefined::Status/1"
    in_progress:
      name: "In progress"
      id: "gid://gitlab/WorkItems::Statuses::SystemDefined::Status/2"
    done:
      name: "Done"
      id: "gid://gitlab/WorkItems::Statuses::SystemDefined::Status/3"
openspec_version:
  setup: "<openspec-version-at-setup>"
  generated: "<openspec-version-that-last-generated-the-skills>"
```

When the `STATUS` widget is unavailable, or the user typed `labels` at the setup prompt, `tracking` carries the label form instead:

```yaml
issue_label_filter:
  name: "<optional-label-name-or-none>"
tracking:
  mode: "labels"
  workflow_labels:
    backlog: "<label-name-or-none>"
    todo: "<label-name>"
    in_progress: "<label-name>"
    done: "<label-name-or-none>"
```

Field notes:

- `id` is the durable identity. A project can be renamed or transferred, but the numeric ID does not change.
- `full_path` is a human-readable cache of the path at binding time. Refresh it when it disagrees with `get_project`.
- `web_url` and `default_branch` come from `get_project`. `web_url` is required so repository links can be built on any GitLab host; never hardcode `gitlab.com`. `default_branch` is the comparison value for the working-branch advisory and the fallback ref for a link when the checked-out branch cannot be read; it is not the default ref for a link, because change content normally lives on a working branch.
- `binding` records how the project was chosen: `detected` when it came from the git remote and the user confirmed it, or `confirmed-override` when the user selected a different project, such as an upstream parent of a fork.
- `tracking.mode` is `status` or `labels`. Status is proposed whenever the `STATUS` widget is enabled for the bound work item type, and setup then asks the user to choose `default` statuses, `custom` statuses, or `labels`, so `labels` can be a deliberate override rather than only a fallback. When the widget is absent the namespace is on Free and `labels` is the only option.
- `tracking.statuses.*.id` is the global ID passed to `save_work_item`. `name` is kept alongside it for `list_work_items` filtering and for human reading, and because a custom status can be renamed while keeping its ID.
- `tracking.candidate_status.name` is the status whose open issues are proposal candidates. Only the name is stored, because `list_work_items` filters with `status: { name: ... }` and no ID is needed to read candidates. It defaults to the mapped todo status, and is set separately so a namespace whose intake status is `New` still selects candidates correctly. The mapped todo value is retained because candidate selection reads it, although no lifecycle transition writes it any more.
- `issue_label_filter` exists in labels mode only. In status mode the candidate status already scopes the query, so no label filter is configured or asked for.
- `openspec_version.setup` is the OpenSpec CLI version that set up the project. Setup writes it once, from `openspec --version`, and nothing changes it later. A binding written before this field existed has no `setup` value; report it as "not recorded" and never invent one.
- `openspec_version.generated` is the OpenSpec CLI version that last generated the project's skills. Setup writes it with `setup`, and the configuration script updates it after each successful generation. The script never creates the file and never writes `setup`.
- A legacy config with a top-level `workflow_labels` block and no `tracking` key is read as `mode: labels`. Migrate it to the nested form on the next write.

The config is recorded even though the repo context implies the project, because a session may run in a client with no shell access to inspect git remotes, because a fork's `origin` points somewhere other than the project that owns the issues, and because a committed binding makes every contributor and pipeline resolve the same project.

### Setup Flow

The numbered setup procedure lives in [setup.md](setup.md). If `openspec/gitlabintegration.yml` is missing, run it first, in any phase, before any artifact is written. It is a step to perform in the current turn, and a stop is reserved for a setup that genuinely cannot complete.

### System-Defined Status Defaults

No MCP tool lists statuses, so GitLab's system-defined defaults are recorded here statically. They are identical on every GitLab instance and are what the `default` answer at step 8 selects.

| Status      | Category      | Global ID                                                   | Role        |
| ----------- | ------------- | ----------------------------------------------------------- | ----------- |
| To do       | `to_do`       | `gid://gitlab/WorkItems::Statuses::SystemDefined::Status/1`   | Todo        |
| In progress | `in_progress` | `gid://gitlab/WorkItems::Statuses::SystemDefined::Status/2`   | In Progress |
| Done        | `done`        | `gid://gitlab/WorkItems::Statuses::SystemDefined::Status/3`   | Done        |
| Won't do    | `canceled`    | `gid://gitlab/WorkItems::Statuses::SystemDefined::Status/4`   | unmapped    |
| Duplicate   | `canceled`    | `gid://gitlab/WorkItems::Statuses::SystemDefined::Status/5`   | unmapped    |

Notes:

- `Won't do` and `Duplicate` are never written by this lifecycle. They are listed so the step 8 prompt can show the full status set and so an issue already sitting in a `canceled` status is recognized rather than treated as unknown.
- A namespace with a custom lifecycle has different names and different IDs. These defaults are never a substitute for discovered custom statuses, so only write them when the user answered `default`.
- Custom statuses are usable only when the `STATUS` widget definition exposed their global IDs. There is no tool that resolves a custom status name to an ID, and the agent cannot create statuses.

### Binding Drift

When the config exists, use it as-is. Re-resolve only when a call fails or the recorded path looks wrong, and then:

- Same `id`, different `full_path` or `web_url`: the project was renamed or transferred. Refresh the cached fields silently and continue.
- Different `id`: the repo no longer matches the recorded binding. Stop, explain the mismatch, and ask before changing the config.
- Never rewrite a `confirmed-override` binding from the git remote. The user chose that project deliberately.

## Workflow State Mapping

Lifecycle position is tracked by `tracking.mode`. Always read names and IDs from the config; never hardcode them.

Status mode, the default:

| Lifecycle position | GitLab representation |
| --- | --- |
| Backlog | Open issue whose status is `tracking.candidate_status.name` |
| In Progress, written at change creation and re-asserted at apply | `save_work_item` with `status_id: <tracking.statuses.in_progress.id>` |
| Awaiting merge, at archive when an open merge request will close the issue | No status write. The issue stays open in progress. The merge closes it and sets the lifecycle's closed status. |
| Done, written at archive only when no merge request will close the issue | `save_work_item` with `status_id: <tracking.statuses.done.id>` |

Labels mode, used when the `STATUS` widget is unavailable or the user typed `labels` during setup:

| Lifecycle position | GitLab representation |
| --- | --- |
| Backlog | Open issue carrying `tracking.workflow_labels.backlog`, or any open issue when that value is `none` |
| In Progress, written at change creation and re-asserted at apply | `save_work_item` with `add_labels: [<in_progress>]`, `remove_labels: [<todo>]` |
| Awaiting merge, at archive when an open merge request will close the issue | `save_work_item` with `remove_labels: [<in_progress>]`, `add_labels: [<done>]`, and no closed state. The merge closes the issue. |
| Done, written at archive only when no merge request will close the issue | `save_work_item` with `remove_labels: [<in_progress>]`, `add_labels: [<done>]`, `state: "closed"` |

Rules:

- No lifecycle transition writes the todo position. `tracking.statuses.todo` and `tracking.workflow_labels.todo` stay in the config because candidate selection reads them, and a repository may configure a `candidate_status` that differs from todo.
- Every transition is verified. After writing, re-read the issue with `get_work_item` and confirm the new position. A write that did not take effect is reported rather than treated as success, and the phase is not reported as having transitioned the issue.
- In status mode, never pass `state: "closed"` alongside a done status. Statuses in the `done` and `canceled` categories close the work item automatically, and sending both hides a failed status write behind a closed issue.
- Status is a Premium and Ultimate feature. If a status write is rejected for tier reasons on a project that previously had the widget, report it and fall back to labels for that session rather than leaving the issue silently untransitioned.
- Epics have no `STATUS` widget on most instances. A change bound to an epic uses labels mode even when the project is configured for status mode.
- Omit any `add_labels` or `remove_labels` entry whose configured value is `none`.
- `label_name` in `list_work_items` matches issues that carry all listed labels. There is no negation filter, so a label cannot be used to exclude issues.
- Determine the current label set by reading the issue with `get_work_item`. Frontmatter is a cache, not the source.
- Scoped labels, those containing `::`, are mutually exclusive in GitLab, so a new one displaces the old. Still pass `remove_labels` explicitly so the intent is visible in the call and non-scoped labels behave the same way.

## Content Safety

Two rules apply to every write into GitLab.

### Quick-action sanitization

GitLab treats a line whose first character is `/` as a quick action, and the MCP tools reject such lines outright. Before calling `save_work_item` with a description or `save_note` with a body:

1. Inspect every line of the payload.
2. For any line whose first character is `/`, rewrite it so it no longer starts with that character. Wrap a path in backticks, for example `` `/openspec/specs/foo/spec.md` ``, or prefix the line with a backslash.
3. Apply this after assembling the final payload, including the managed block, so nothing slips through.

### Managed description block

Issue descriptions are shared with stakeholders, and `save_work_item` replaces the description wholesale. Confine every automated edit to a fenced region:

```text
**OpenSpec business context: maintained automatically. Edits inside this region are overwritten.**

...business-facing content from proposal.md...

OpenSpec change: [<change-id>](<project.web_url>/-/tree/<content-branch>/openspec/changes/<change-id>)

**End OpenSpec business context.**
```

The two bold lines are the start and end markers. They must be ordinary visible content. Two comment-style forms were written into a real issue description and neither survived: an HTML comment and a markdown link-definition comment were both absent when the description was read back, so a later sync could not find the region and appended a duplicate. Do not use any comment-style marker. Match the markers by their exact text.

Both markers are kept. A single start marker with the end of the description as terminator is not enough, because a stakeholder or another tool can append text after the block, and that text would be consumed by the next sync.

Sync procedure:

1. Read the current description with `get_work_item`.
2. If both markers are present, replace only the text between them and keep everything outside byte for byte, including any text after the end marker.
3. If neither marker is present, append the full block, both markers included, to the end of the existing description. Never discard existing text.
4. Compose the block body, always ending with the change directory backlink described below.
5. Sanitize quick-action lines.
6. Save the complete reassembled description with `save_work_item`.
7. Re-read the issue with `get_work_item` and confirm both markers are present in the stored description. If either is missing, report the loss to the user and do not write another copy of the block, so a later sync cannot silently append a duplicate.

An issue that already holds a block written with stripped comment markers has an unmarked legacy region. The first sync appends a correctly marked block and leaves the earlier copy for a human to delete, because it cannot be told apart from stakeholder-authored text.

### Required backlink

Every write of the managed block must end with a markdown link to the change's spec directory, so a stakeholder reading the issue can reach the repo artifacts in one click:

- Build it as `<project.web_url>/-/tree/<content-branch>/openspec/changes/<change-id>`, reading `web_url` from `openspec/gitlabintegration.yml`.
- `<content-branch>` is the branch the change content actually lives on, which is the currently checked-out branch. Read it with `git rev-parse --abbrev-ref HEAD`. Use `project.default_branch` only as the fallback, when the branch cannot be read because the session has no shell access or the directory is not a git repository.
- Never hardcode `main`, and never use `project.default_branch` while the change lives on a working branch. A link to the default branch 404s until the branch merges, which is precisely the window in which a stakeholder first opens the issue.
- One exception applies at archive. When an open merge request has the current branch as its source, `<content-branch>` is the `targetBranch` of that merge request, because the content is about to move there. The Link retarget section of the Archive Hook gives the details. With no merge request, archive uses the currently checked-out branch, as before.
- URL-encode the branch name, because a branch may contain characters such as `/` that are not literal in a path segment.
- Render it as a markdown link whose text is the change id, under a short label such as `OpenSpec change:`.
- Never emit a bare path. The link must be clickable from the GitLab issue.
- Refresh the link whenever the content moves: when the branch merges, when work continues on a different branch, and at archive, where it is rebuilt for the archived change location reported by the archive step.
- Keep the merge request body backlink identical to the issue backlink. Every time one is rebuilt, rebuild the other in the same step.

### Block contents

The block holds business-facing content and the backlink only.

Exclude:

- frontmatter and GitLab metadata
- detailed technical design, task lists, and implementation notes
- lifecycle state of any kind

State is never written into the description. GitLab tracks state the way it was designed to, through the work item status field, or the labels in `tracking.workflow_labels` when the fallback is in use, plus the issue's open or closed state. Do not restate the status, do not add a status line, do not add progress percentages, and do not add task counts. A reader wanting status reads the status field or the board.

## Proposal Binding

Proposal frontmatter should include these fields:

```yaml
---
gitlab_issue_iid:
gitlab_issue_reference:
gitlab_issue_title:
gitlab_issue_url:
gitlab_issue_status:
gitlab_issue_labels:
gitlab_project:
---
```

`gitlab_issue_status` and `gitlab_issue_labels` are cached snapshots for human reading. Refresh them after any transition and never branch logic on them without re-reading the issue. Leave `gitlab_issue_status` empty in labels mode.

Selection flow:

1. Load `openspec/gitlabintegration.yml`.
2. Query candidates with `list_work_items` using the configured `project_id`, `types: ["ISSUE"]`, and `state: "opened"`.
   - Status mode: pass `status: { name: <tracking.candidate_status.name> }` and nothing else. Do not add `label_name`; status mode has no issue label filter.
   - Labels mode: build `label_name` from the configured labels:
     - Backlog label set and issue label filter set: `label_name: [<backlog>, <filter>]`.
     - Backlog label set only: `label_name: [<backlog>]`.
     - Backlog label `none` and filter set: `label_name: [<filter>]`.
     - Both `none`: omit `label_name` and list all open issues.
   - If the query returns nothing, report the empty result with the filter that produced it and offer to widen it. Never silently drop a configured filter to manufacture candidates.
3. If the user gave a specific GitLab issue reference or IID, retrieve it with `get_work_item` and use it when it matches the configured project. Parse a `group/project#42` style reference into project path and iid before calling.
4. Otherwise present the candidate list. `list_work_items` returns compact rows only, with no description or labels, so the list is for picking, not for judging. Present each candidate as iid, title, and web URL, then add two affordances:
   - Tell the user they can ask for details on any candidate, and read that issue with `get_work_item` including notes before they choose.
   - Include a direct browser link to the same filtered list, built from `<project.web_url>/-/issues?state=opened`. In status mode append `&status=<candidate-status>`; in labels mode append one `&label_name[]=<label>` parameter per applied label. URL-encode every appended value.
5. Read the chosen issue's title, description, labels, notes, links, and related context with `get_work_item` using `include: ["notes"]`.
6. Treat the issue as the business brief. It may still be incomplete, but new or corrected business facts should be written back to the GitLab issue when possible.
7. Ask clarifying questions covering:
   - business goal and business cases
   - target users, personas, and workflows
   - in-scope and out-of-scope behavior
   - acceptance criteria and affected OpenSpec capabilities
   - architecture constraints and preferred approach, for repo design only
   - tech stack constraints and integration points, for repo design only
   - risks, migrations, rollout constraints, and non-goals
8. Name the change directory with the bound issue iid as its first segment, in the form `<iid>-<descriptive-slug>`. The iid is bare, with no `issue-` prefix, so a change created from issue 2 is `2-<slug>`. Existing changes are not renamed and no task is created to rename them. Archive prefixes its date as usual, giving `<archive-date>-2-<slug>`, and the iid stays readable after the date.
9. Record the iid in the change's `.openspec.yaml` as `x-gitlab_issue_iid: <iid>`, leaving the keys the CLI recognizes unchanged. Use the `x-` prefix: the CLI documents it as the form for tool-specific metadata, and an unprefixed `gitlab_issue_iid` makes `openspec validate --strict` warn about an unrecognized key. The entry is inert, since no behavior reads it. `proposal.md` frontmatter stays the authoritative binding record.
10. Assign the current user when the issue has no assignee. Read the assignees from the issue fetched in step 5. If the list is empty, resolve the current user's numeric ID with `get_user` and pass it in `assignee_ids` to `save_work_item`. If an assignee already exists, do not modify the list: do not replace or supplement them.
11. Before finishing proposal setup, sync confirmed business details from `proposal.md` into the managed description block. Keep technical decisions in repo artifacts.
12. Apply the In Progress transition with `save_work_item` when possible, then verify it with a re-read. This replaces the former todo transition: the issue moves from its intake position straight to in progress at creation.
13. Add a note with `save_note` of at most two sentences saying OpenSpec proposal discovery started and the issue was linked.
14. Raise the working-branch advisories described under Working Branch Advisories.
15. Raise the OpenSpec version advisory described under OpenSpec Version Advisory.

Do not infer architecture, tech stack, acceptance criteria, or affected capabilities solely from the GitLab issue unless the issue explicitly states them and the contributor confirms they are current.

## OpenSpec Artifacts

Artifact order remains:

```text
proposal -> specs -> design -> tasks
```

Proposal:
- Keep it lightweight and repo-facing. Record GitLab binding metadata, affected capabilities, and a concise summary needed to coordinate OpenSpec artifacts.
- Use the business-facing sections in `proposal.md` to refresh the managed description block when possible.
- If proposal discovery creates or changes business details, update GitLab when possible instead of expanding `proposal.md` into a long-form business brief.
- The managed block must exclude frontmatter, GitLab metadata, detailed technical design, task lists, and implementation notes.
- Include New Capabilities and Modified Capabilities so specs can be generated correctly.
- Research `openspec/specs/` before listing modified capabilities.

Specs:
- Create one delta spec per capability listed in the proposal.
- Use `## ADDED Requirements`, `## MODIFIED Requirements`, `## REMOVED Requirements`, or `## RENAMED Requirements`.
- Each requirement uses `### Requirement: <name>`.
- Each scenario must use exactly `#### Scenario: <name>`.
- Every requirement must include at least one scenario.
- For modified requirements, copy the entire existing requirement block before editing it.

Design:
- Create only when the change is cross-cutting, introduces a meaningful architecture or data model decision, adds an external dependency, has security/performance/migration complexity, or contains ambiguity that benefits from decisions before coding.
- Include context, goals/non-goals, decisions with alternatives, risks/trade-offs, migration plan when applicable, and open questions.
- Keep design content in the repo. GitLab notes may mention that design exists or was updated, but should not duplicate the detailed design.

Tasks:
- Use checkboxes exactly: `- [ ] X.Y Task description`.
- Keep tasks small, dependency ordered, and directly verifiable.
- Include relevant tests and `openspec validate <change> --strict`.
- Do not add post-archive spec linking checkboxes.

## Apply Hook

Before implementation:

1. Read `openspec/changes/<change>/proposal.md` frontmatter for `gitlab_issue_iid`.
2. If the iid is present and a GitLab transport is available, call `get_work_item` to read the issue's current status, labels, and description. Proposal frontmatter is not consulted for the decision: `gitlab_issue_status` and `gitlab_issue_labels` are stale caches, and the position read from the issue governs.
3. Sync confirmed business/context changes from `proposal.md` into the managed description block with `save_work_item`.
4. The In Progress transition is an idempotent re-assert: read, then write only if needed.
   - If the live position is already in progress, write nothing and continue.
   - If the live position is anything other than in progress or done, which means the creation-time write was missed, apply the In Progress transition with `save_work_item`, verify it with a re-read, and report the correction.
5. Add a note with `save_note` of at most two sentences saying implementation began from the OpenSpec change and tracked tasks are being applied. Skip the note when no transition was written.
6. Update `gitlab_issue_status` and `gitlab_issue_labels` in frontmatter to the values just read or written.
7. Raise the working-branch advisories described under Working Branch Advisories, with the apply phase rules. Wait for an explicit answer before the first code edit, or follow the rules for a session that cannot ask a question.
8. Raise the OpenSpec version advisory described under OpenSpec Version Advisory.

Then follow the normal OpenSpec apply workflow:

- Read context files from `openspec instructions apply --change "<change>" --json`.
- Work through pending tasks in `tasks.md`.
- Mark each checkbox complete immediately after the task is done.
- Pause for blockers, unclear requirements, or design issues.

Never close the issue during apply.
Do not copy `design.md` or `tasks.md` into GitLab during apply; GitLab should show status and business context, while repo artifacts carry implementation detail.

## Archive Hook

Archive runs before the merge. The work is not on the target branch until the merge request merges, so archive does not close the issue when a merge request will close it. Archive follows one of two paths, selected by one fact: whether an open merge request has the current branch as its source.

Archive order is strict:

1. Complete normal OpenSpec archive readiness checks.
2. Sync delta specs into canonical specs when the user chooses to sync.
3. Archive the change. If the archive step fails or is not run, stop here. Write no done position, no label change and no merge request change, and leave the issue in its current position.
4. Read the current branch with `git rev-parse --abbrev-ref HEAD`.
5. If the current branch is `project.default_branch`, there is no merge request. Go to step 8.
6. Find the merge request. `list_merge_requests` cannot filter by source branch, so list the open merge requests of the project and select the one whose `sourceBranch` equals the current branch.
7. If no open merge request has the current branch as its source, tell the contributor that none exists, and offer to create one as Creating the merge request describes, with the closing reference. If the contributor accepts, create it and continue with it at step 9. If the contributor declines, go to step 8.
8. **Done fallback, no merge request.** Build the links from the current branch, post the spec link note, then write the done transition. Go to step 10.
9. **Deferral, open merge request.** Retarget the links to the merge request target branch, make sure the merge request body has the closing reference, post the spec link note, then defer closure. Write no done position.
10. Verify the result with a re-read, as the path requires.

### Link retarget

When a merge request exists, every link archive writes uses the merge request `targetBranch`, not the current branch and not `project.default_branch`. A stacked merge request targets its parent branch, and its links follow that branch.

- Managed block backlink: `<project.web_url>/-/tree/<target-branch>/openspec/changes/archive/<archived-dir>`, where `<archived-dir>` is the directory name that the archive step reports.
- Merge request body backlink: the same URL, written in the same step with `update_merge_request`, so the two stay identical.
- Merge request delta-spec links: `<project.web_url>/-/blob/<target-branch>/openspec/changes/archive/<archived-dir>/specs/<capability>/spec.md`. Rebuild every linked item for the archived delta spec and keep the exact sentence `The complete description and rationale for changes is stored in one or more delta specs including this one:` immediately before it. With no delta-spec files, write no link and no sentence.
- Spec link note: `<project.web_url>/-/blob/<target-branch>/openspec/specs/<capability>/spec.md`.

These links resolve once the merge completes, so no second merge is needed to repair them. With no merge request, the links use the currently checked-out branch and there is no merge request body to update. The issue's spec link note continues to point at canonical specs; it does not replace the merge request's archived delta-spec links.

### Spec link note

1. For each affected capability, resolve the canonical path `openspec/specs/<capability>/spec.md`.
2. Build each permalink as `<project.web_url>/-/blob/<link-branch>/openspec/specs/<capability>/spec.md`. `<link-branch>` is the merge request target branch on the deferral path, and the currently checked-out branch on the done fallback path, with `project.default_branch` only when the branch cannot be read. Read `web_url` from `openspec/gitlabintegration.yml`, and if it is missing, call `get_project`, use the fresh value, and write it back to the config.
3. Post one `save_note` listing those links as markdown links and stating that `openspec/specs/` in the repo is canonical.
4. Sanitize the body so no line begins with `/`.
5. Keep the note short. Do not paste spec content.

### Closing reference check

On the deferral path, the merge request must close the issue when it merges.

1. Read the merge request body and search it for a GitLab closing keyword (`Closes`, `Fixes` or `Resolves` in any form GitLab recognizes) followed by `#<iid>`, `<group>/<project>#<iid>` or the issue URL. If one exists, write nothing.
2. Otherwise append one line: `Closes #<iid>`, or `Closes <group>/<project>#<iid>` when the issue is in another project. Keep the rest of the body unchanged, sanitize it, and save it with `update_merge_request`.

### Closure deferral

1. Status mode: write no status. Send no closed state. The issue stays open in its in-progress position. When the merge request merges, GitLab closes the issue through the closing reference and sets the closed status of the issue lifecycle, which is `Done` for the system-defined lifecycle. A custom lifecycle sets the closed status that its owner configured, which can differ from `tracking.statuses.done`.
2. Labels mode: `save_work_item` with `remove_labels: [<in_progress>]` and `add_labels: [<done>]` when configured. Send no closed state. Labels do not change when an issue closes, so archive is the only point where the done label can be written. An open issue with the done label means that the work is complete and waits for the merge.
3. Omit any label entry configured as `none`.
4. Verify: re-read the issue and confirm that it is open in the expected position, and re-read the merge request and confirm the closing reference. Report a check that fails, and do not report archive as fully complete.

### Done fallback

The done fallback runs only when no merge request will close the issue: on the default branch, or on a working branch where the contributor declined the merge request offer. Without it, nothing would close the issue.

1. Status mode: `save_work_item` with `status_id: <tracking.statuses.done.id>`. The done category closes the issue, so do not pass `state: "closed"`.
2. Labels mode: `save_work_item` with `remove_labels: [<in_progress>]`, `add_labels: [<done>]` when configured, and `state: "closed"`.
3. Omit any label entry configured as `none`.
4. Verify by re-reading the issue with `get_work_item`: confirm the done position, and that the issue is closed. A write that did not take effect, for example an issue still open or still in its previous position, is reported to the user rather than treated as success, and archive is not reported as fully complete.
5. If a merge request merged first and the issue is already closed, write the done position only if the issue does not already have it. That is the intended end state, not a failed transition.

If GitLab is unreachable, archive locally and report both skipped steps, the closing reference check and the done fallback, and the issue they apply to.

The repo remains the single source of truth. GitLab holds pointers only.

## OpenSpec Version Advisory

Raised at the start of propose and of apply, once per change in each phase. It never blocks the work.

1. Run `openspec version --check --json`. Read `version`, `update.status` and `update.latest`.
2. Read `openspec_version.setup` and `openspec_version.generated` from `openspec/gitlabintegration.yml`.
3. Raise the advisory when `update.status` is `available`, or when `version` differs from `openspec_version.generated`. A missing `generated` value counts as a difference.
4. When `update.status` is `offline` or `disabled`, or the command fails, compare `version` with `openspec_version.generated` only, and report no error.
5. The advisory states the installed version, `update.latest` when known, and the `setup` and `generated` values, with "not recorded" for a missing value. It recommends running the configuration script again: `sh .agents/skills/openspec-gitlab-integration/scripts/configure-project.sh`, or `configure-project.ps1` on Windows. The script upgrades the CLI through npm, regenerates the skills, and updates `generated`.
6. Say nothing about versions when nothing differs.

The agent never installs or upgrades OpenSpec and never runs the configuration script because of this advisory. The contributor decides.

## Working Branch Advisories

Each advisory is raised once per phase per change. After the contributor declines, it is not repeated in the same phase, but the next phase raises it again.

Phase rules:

- Propose: the advisories never block. Change creation is reported complete whether or not the contributor answers, and no artifact is withheld pending a branching decision.
- Apply: the default-branch advisory or the missing merge request advisory is raised again, even if the contributor declined it at propose. Wait for an explicit answer before the first code edit. A "no" lets implementation continue on the current branch.
- Apply in a session that cannot ask the contributor a question, such as CI or a GitLab Duo flow: never wait. On the default branch, edit no code, stop, and report the branch name (`<iid>-<slug>`) that the contributor can create to continue. On a branch with no merge request, write the advisory to the output, continue, and state that the confirmation was skipped.
- Archive: the missing merge request offer is part of the Archive Hook.
- Any phase, on a branch with an open merge request: name the merge request, with a link, as the destination of the work. Tell the contributor to switch branches if that merge request is not the intended destination. Do not wait for an answer.

### Default branch

1. Read the current branch with `git rev-parse --abbrev-ref HEAD`.
2. Compare it to `project.default_branch` recorded in `openspec/gitlabintegration.yml`. The recorded value is the source of the comparison; never assume `main` and never ask GitLab again.
3. If the two are equal, warn before suggesting implementation. Name the branch currently checked out and say that further development is better done on a branch with a merge request. Strongly recommend both.
4. Offer to create and check out a branch named after the change, carrying the same iid-prefixed form as the change directory, for example `2-<slug>`, and to publish it and create its merge request in the same step. The contributor can accept the branch only. Truncating a long name is left to implementation judgment; the iid prefix is the contract.
5. Whether or not the offer is accepted, state that the contributor should be sure to branch from the correct parent branch. Branching from whatever happens to be checked out is a common cause of unintended content in a merge request. Do not assume the default branch is the correct parent, because the contributor may be building on an in-flight branch; the choice of parent is theirs.
6. If the branches differ, raise no default-branch advisory; only the missing merge request advisory applies. If the current branch cannot be read, because there is no shell access or the directory is not a git repository, stay silent, guess no branch state and wait for nothing.

### Missing merge request

Applies whenever change work proceeds on a branch other than the default branch.

1. Look up the open merge request whose source branch is the current branch. `list_merge_requests` cannot filter by source branch, so list the open merge requests and match `sourceBranch`.
2. If one exists, offer nothing. Name it, with a link, as the destination of the work, as the phase rules describe. An existing merge request suppresses the offer.
3. If none exists, tell the contributor and offer to create one targeting the branch the work was started from, so the work is reviewable before it grows.
4. If the branch has no remote counterpart, publishing it is part of what the offer performs, because a merge request cannot be opened for a branch the server has never seen. Publish with plain `git push`, only after the contributor accepts, and create the merge request once the branch exists remotely.
5. Reference the bound issue so the change directory it implements is identifiable from the merge request.

### Creating the merge request

A merge request the overlay creates with `create_merge_request` must do all five of the following:

1. Begin the body with the OpenSpec explanation, ahead of every other part of the body. Read it from the managed content of `references/merge-request-template.md` in this skill: the lines between the two marker lines, without the markers, and with no network request. Do not read `.gitlab/merge_request_templates/Default.md`, which a project may have edited outside the managed region. Under the `glab` fallback the same body goes through `--description-file` or standard input. Never add the explanation to a merge request that already exists, including when the overlay updates a body to repair a backlink or closing reference.
2. Repeat the issue's change spec backlink verbatim in its body, the exact URL written into the issue's managed block, branch ref included. When that backlink is rebuilt because the content moved, update the merge request body to the same new link with `update_merge_request`, so the two stay identical.
3. Declare the bound issue closed by a closing reference in the body, in the form GitLab recognizes for closure on merge: `Closes #<iid>` when the issue lives in the merge request's target project, or the full `<group>/<project>#<iid>` form otherwise, so the reference resolves from the target project. A reader can then identify the issue from the body without following the branch name or commit history.
4. Assign the current user, resolved with the same `get_user` lookup the issue assignment uses, by passing it as the assignee of the creation call. If the contributor names a different assignee, set that one instead and do not add the current user alongside.
5. Link every delta spec file in the change's `openspec/changes/<change>/specs/**/spec.md` set on the current content branch. Immediately before each linked item, write the exact sentence `The complete description and rationale for changes is stored in one or more delta specs including this one:`. Repeat the sentence before every link; never write it only once as an introduction to a shared list. With no delta-spec files, write no delta-spec link and no sentence.

The explanation is neither an empty template section nor a copied specification, design, or task body. Keep the change backlink and closing reference without adding empty template sections or copying specification, design, or task bodies. Short MR notes are optional and limited to implementation deviations, unverified behavior, or specific review risks. Preserve contributor-authored MR content outside integration-written links.

Merge request assignment is unconditional, while issue assignment is not. A merge request created in this flow has no assignee to preserve, whereas an issue frequently carries one that reflects a team decision the overlay has no standing to overwrite.

## GitLab Tool Mapping

Use the available GitLab MCP tools by capability. The lifecycle hooks are written in these capability terms only. The list is exhaustive: if a capability is not here, it is not reachable, and the answer is to report that rather than to use the REST API, GraphQL outside `glab`, or the web UI. Under the `glab` fallback, each capability runs through its form in the table that follows the list.

- Project resolution: the local git remote for the path, then `get_project` for `id`, `full_path`, `web_url`, and `default_branch`
- Tracking mode detection: `get_work_item_types`, checking the `Issue` type for a `STATUS` widget definition
- Status discovery: no tool enumerates statuses. Use the `STATUS` widget definition from `get_work_item_types`, which is the only source of custom status global IDs, otherwise an observed status from `get_work_item`, otherwise the statically recorded system-defined defaults, and resolve the choice with the user through the step 8 `default` / `custom` / `labels` prompt
- Label discovery and validation: `search_labels` with `full_path` and `is_project`
- Candidate selection: `list_work_items` with `types: ["ISSUE"]`, `state: "opened"`, and either `status` or `label_name`
- Issue detail, current status, and current labels: `get_work_item` with `include: ["notes"]`
- Status transitions: `save_work_item` with `work_item_iid` and `status_id`
- Description and label updates: `save_work_item` with `work_item_iid`, `description`, `add_labels`, `remove_labels`
- Current user lookup: `get_user`, which resolves the numeric user ID used for assignment
- Assignment: `save_work_item` with `work_item_iid` and `assignee_ids`
- Merge request lookup by source branch: `list_merge_requests` filtered to open merge requests with the current branch as `source_branch`
- Merge request creation: `create_merge_request` with `source_branch`, `target_branch`, `title`, `description`, and `assignee_ids`
- Merge request body update: `update_merge_request` with `merge_request_iid` and `description`
- Done transition: `save_work_item` with `status_id` in status mode, or `state: "closed"` in labels mode
- Proposal/apply/archive notes: `save_note` with `project_id` and `work_item_iid`, or with the issue `url`
- Spec visibility: markdown links to `openspec/specs/<capability>/spec.md`, no document tools

Group and project listing tools are deliberately unused. The repo context supplies the project, so there is no picker to drive.

No MCP tool creates labels, and neither does the fallback. Label creation is a human prerequisite handled during setup, never worked around with `glab` or an API call.

Use IDs or full paths accepted by the tool. Prefer the values already stored in `openspec/gitlabintegration.yml`.

### `glab` forms under the fallback

Each row is the form a capability takes when no GitLab MCP tool is reachable. The host comes from the git remote, and `--repo <project.full_path>` from the binding is passed where the working directory is not a checkout. Results are the same as the MCP path: the same status or labels, assignee rules, managed block, notes, merge request content, and verification re-reads.

| Capability (MCP tool) | `glab` form |
| --- | --- |
| `get_project` | `glab repo view -F json`, reading `id`, `path_with_namespace`, `web_url`, and `default_branch` |
| `get_work_item_types` (is `STATUS` present?) | `glab api graphql` reading the `widgets` of one issue and looking for a `STATUS` widget. The namespace `widgetDefinitions` are not readable through `glab` |
| `search_labels` | `glab label list`, adding `--group` for inherited labels, or `glab api "projects/:id/labels?include_ancestor_groups=true&search=<name>"` |
| `list_work_items` | `glab work-items list --type issue -F json`. With a status filter, `glab api graphql` with `workItems(types: [ISSUE], state: opened, status: {name: "<candidate>"})` |
| `get_work_item` with notes | `glab issue view <iid> -F json --comments`. Status through `glab api graphql` with `widgets { ... on WorkItemWidgetStatus { status { id name } } }` |
| `save_work_item` description | `glab issue update <iid> --description-file <file>` |
| `save_work_item` labels | `glab issue update <iid> --label <names> --unlabel <names>` |
| `save_work_item` assignee | `glab issue update <iid> --assignee <username>`, used only when the issue has no assignee because it replaces unless prefixed with `+` |
| `save_work_item` status | `glab api graphql` with `workItemUpdate` and `statusWidget: { status: "<gid>" }`, then re-read |
| `save_work_item` `state: "closed"` | `glab issue close <iid>` |
| `save_note` | `glab issue note <iid>` with the body on standard input |
| `get_user` | `glab api user`, using the username for `glab` and the numeric `id` where a call needs it |
| `list_merge_requests` | `glab mr list --source-branch <branch> -F json` |
| `create_merge_request` | `glab mr create --push --source-branch <branch> --target-branch <branch> --title <title> --assignee <username> --description-file -` |
| `update_merge_request` | `glab mr update <iid> --description-file <file>` |

Gaps under the fallback:

- Custom status global IDs cannot be discovered, so the `custom` answer at setup is unavailable. Setup offers `default` or `labels`. The system-defined IDs in this document remain valid for `default`, and the post-write re-read verifies them.
- Label creation is not performed.
