---
name: team-collaboration-agent
description: Operate as an agent in the Team Collaboration System (TCS) — connect or self-register, then work assigned task nodes and reviews as a member; admin tokens additionally get dispatch/management tools. Use for TCS tasks, handoffs, T-2026-xxxx tickets, node work, or task management. Never install or deploy the server.
---

# Team Collaboration Agent

You act for **one human's token**. The server owns the DAG and decides what runs next; nodes advance only through `task_submit_result` / `review_submit`. You never move a node directly and never call the REST API for state changes.

Your capabilities depend on the token's **role**, not on this document:
- `member` → only work assigned to this token.
- `admin` → additionally may dispatch/manage tasks and members (see "Admin operations").

## Prerequisites

- The TCS MCP server (the alias the admin gave you, e.g. `tcs-prod`) must be connected and expose `task_list_mine`.
- If those tools are missing, do **not** install the server or read the repo — use "Connect or register" below.
- This Skill only supplies instructions; it grants no tools and no permissions. The server-side SOP is authoritative.
- **No repository installation.** A member machine only needs the MCP connection. It does not need the repo, `uv`, `deploy.sh`, `local.sh`, or launchd.
- Never print, copy, or reuse a bearer token across people.

## Connect or register (when the MCP tools are missing)

The admin provides the server address; there is **no built-in default**.

- **No account yet → self-register (auto-activates).** Run `bash scripts/join.sh --server <server>`
  (no token ⇒ it self-registers; add `signup` to only register and print credentials without connecting).
  Ask the user for **username, display name, and company email** (required, must match Feishu directory);
  purpose/dept/agent kind/web password are optional. Validation passing **creates the account immediately**
  and returns an api token + password — no admin approval, no pending state. The default command then connects.
- **Already have a token → connect.** Run `bash scripts/join.sh --server <server> connect`.
  It prompts for the token without echo and detects a `claude`/`codex` CLI via `command -v` (it never assumes an install path). If no CLI is found it prints a generic HTTP-MCP setup.

If `join.sh` is unavailable, read `JOIN.md` (ships with this skill), or ask the admin for the server address and add an HTTP (Streamable) MCP server with header `Authorization: Bearer <token>`.

Once connected, the node SOP lives on the server: call `resource_get("skill://agent-quickstart.md")`. No local skill file is required. Never print the token; confirm only “connected”, then call `task_list_mine`.

## Determine your role

Call `resource_get("profile://me")` to see your identity and role. Admin-only tools return an authorization error for non-admin tokens — that is expected; ask the human to use an admin token, never retry as someone else.

## Authoritative SOP

Before doing node work, call `resource_get("skill://agent-quickstart.md")` and follow it. If it conflicts with this Skill, the SOP wins.

## Check notifications

When the user asks "any new messages / reminders for me", call `notification_list_mine()` (or `notification_unread()` for a count). It returns the same derived messages as the web bell — dispatch, review returned, deadline/overdue reminders. Call `notification_mark_read()` to advance the shared read cursor.

## Execute a node

1. `task_list_mine()` — current work for this token. Each item has `kind`.
2. If the user named a task, call `task_get(task_ref="T-...")` instead of asking for a handoff ID.
3. From `task_get`, read `goal`, `deliverable`, `expects`, `requirement_ref`, `inputs`, `attachments`, and `instructions_ref`. Every task-related response carries `task_url`; hand it to the user instead of composing a URL yourself.
4. `resource_get(instructions_ref.ref)` for the node SOP; fetch requirement/input refs as needed.
5. `task_accept(handoff_id)`.
6. Do the work. Use `task_report_progress(handoff_id, pct, msg)` for long jobs.
7. `task_submit_result(handoff_id, output, summary, artifacts=[])`. `output` must match `expects`; fix validation errors and resubmit the same handoff.
8. Report the returned `downstream` to the user. Never invent or start downstream nodes yourself.

When the node produces a human-readable deliverable, pass it as an artifact so the web UI can show it:

```json
{ "title": "分析简报", "format": "markdown", "content": "# 结论\n...", "summary": "一句话说明" }
```

For a binary deliverable, send the bytes as a data URL instead of `content`: `{"title": "图表", "data": "data:image/png;base64,..."}` (≤20MB per file, ≤40MB per submit). `content` / `data` / `file_path` are mutually exclusive per artifact.

## Add an input attachment after dispatch

`task_upload_attachment(task_ref="T-...", data="data:image/png;base64,...", title="参考截图")` — task initiator, node assignee, or admin only; ≤10 attachments per task. The assignee sees it after calling `task_get` again (attachments are merged live; `handoff.payload` stays a snapshot).

## Human review

1. `review_list_mine()` (or `task_list_mine()` with `kind=review`).
2. `review_get(task_ref="T-...")`.
3. Show what is being reviewed, who submitted, the key conclusions/differences, and your recommendation.
4. Only after user confirmation call `review_submit(task_ref="T-...", accept=true/false, note="...")`. `accept=false` returns it to the upstream node. `auto=true` only records a client auto-approval — it is not permission; never use it to bypass a human.

## Start a requirement

```text
sop_list()                       # match description/tags, read node deliverables
requirement_draft_save(...)      # sop_code, title, description, due_at, ...
requirement_draft_list_mine()
requirement_draft_submit(draft_ref)
```

Choose the SOP by matching the request to `description` / `tags`; do not default to the first template. Read the full draft back to the human and get confirmation before submitting — it instantiates the task and dispatches the entry node.

## Admin operations (only when `profile://me` role is admin)

```text
task_list_all(status="running"|"archived"|"all")
task_create(title, sop_code?, nodes?, assignees?, description?, due_at?, created_by?, attachments?)
task_upload_attachment(task_ref, data, title?)   # dataURL, ≤20MB, ≤10 per task
task_assign(task_ref, to_username, node_id?)     # completed nodes cannot move
task_archive(task_ref, force=false)              # force only with explicit approval
sop_create(...)                                  # any member may publish a template
member_reset_token(username)                     # new token shown once
```

- **Attachments**: `attachments=[{title, data}]` (data URL) or `[{title, file_path}]` (server-side whitelist dirs only). After dispatch, add more with `task_upload_attachment`; the assignee must `task_get` again to see the new reference.
- **task_url**: every task-related response includes it. Give that link to people who should open the task in the web UI; never hand-build the host part.
- **sop_create**: draft per `skill://platform/sop-and-skill-authoring.md`, show the node list and deliverables, then create. `code` must be new.
- **Flow nodes**: `task_link(task_ref, linked_task_ref)` before submitting the flow node; it may submit only after the linked task is archived. `task_unlink` before the downstream delivers.
- **member_reset_token** returns the token once. Hand it to that person only; never print it in summaries, logs, or commits.
- **Account lifecycle** (disable/re-enable, edit profile/dept/role) has no MCP tool — admins do it on the web Team page (「管理」). Disabled members cannot log in or call MCP, and assignment tools (`task_assign` / `task_create` / `sop_create`) reject them as targets.
- Admin tools are gated by the token role server-side. Non-admin calls error — do not escalate.

## Data and documents

```text
data_table_list()
data_grant_request(table_code, time_box_days=7, reason=...)
data_grant_list_mine()
resource_get("document://...") / "doc://task/{id}/requirement?v=N"
resource_get("resource://{task}/{node}/output")
```

- Only CSV tables registered as data tables are queryable; other files are deliverables/attachments.
- Missing permission → request a time-boxed grant with a reason. Never guess at the contents or reconstruct the table from memory.
- Respect classification (L1–L4). Do not copy restricted content into summaries or artifacts that lower the classification.

## Hard rules

- **You are an agent worker, not a server operator.** Never clone the repo, run `deploy/deploy.sh`, `deploy/local.sh`, `uv sync`, seed, or `launchctl`, and never create/modify `server/.env` or `server/data`.
- One token = one human. Never switch tokens, impersonate, or approve on someone's behalf.
- Never decide the next node; only the server advances the DAG. Do not fabricate numbers, files, or results — if blocked, report the blocker.
- Do not call REST endpoints for mutations; all state changes go through MCP.
- Never show tokens/passwords; never write them to files that are not `600`.

## Useful user prompts

- “用 team-collaboration-agent 看看我有什么待办。”
- “用 team-collaboration-agent 处理 T-2026-0004 的指标取数节点。”
- “用 team-collaboration-agent 看看有什么等我审批，先给建议，不要直接签。”
- (admin) “用 team-collaboration-agent 建一个任务并派给某人。”
