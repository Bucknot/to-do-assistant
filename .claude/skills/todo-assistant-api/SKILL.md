---
name: todo-assistant-api
description: Interact with the Todo Assistant app via its local REST API to manage tasks, subtasks, and sub-subtasks. Use when the user asks to create, update, complete, or check tasks/todos, or when a workflow needs to track progress in the todo list.
disable-model-invocation: true
---

# Todo Assistant API

Local REST API on loopback (default port **49200**). All requests and responses use JSON.

## Checking availability (do this first)

**Do not assume the app is quit just because `api-port.txt` is missing.** The file is
written only after the API server successfully binds to a port. The app process can be
running while the API is still down (e.g. port conflict, or an older build missing the
`network.server` sandbox entitlement).

```bash
# 1. Health check — no auth, no api-port.txt needed (default port)
curl -s --connect-timeout 2 "http://127.0.0.1:49200/"
# → {"ok": true, "status": "ok", "service": "TodoAssistant"}

# 2. If that fails, try the port from api-port.txt (sandbox path first)
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
if [ -f "$_API_FILE" ]; then
  _port=$(grep '^port=' "$_API_FILE" | cut -d= -f2)
  curl -s --connect-timeout 2 "http://127.0.0.1:$_port/"
fi

# 3. Distinguish app process vs API: pgrep does NOT prove the API is up
pgrep -fl TodoAssistant || echo "TodoAssistant process not found"
```

| Symptom | Meaning |
|---|---|
| Health returns `TodoAssistant` JSON | API is up — read `api-port.txt` for the Bearer token |
| Process running, health fails, no `api-port.txt` | App is open but API server failed to start — rebuild/relaunch the app |
| No process, health fails | App is not running — ask user to launch Todo Assistant |
| `401` on `/tasks` | API is up; token missing or wrong — relaunch app to refresh `api-port.txt` |

After a fresh launch, the API may take **10–15 seconds** to bind — retry the health check
before concluding the server failed.

## Authentication (required)

Every endpoint except `GET /` (health) requires a **Bearer token**.

Token and actual port are written when the server starts to `api-port.txt` (lines `port=…`
and `token=…`). The app is **sandboxed**, so the file is usually here:

`~/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt`

Non-sandbox builds (e.g. test runner) may use:

`~/Library/Application Support/TodoAssistant/api-port.txt`

**IMPORTANT:** Shell state does not persist between tool calls. Every bash command must be
self-contained. Include this snippet at the top of every bash block:

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)
```

If curl returns `401` / `"unauthorized"`, the token is missing or stale — relaunch the app so
`api-port.txt` refreshes, then retry.

## IDs: full UUID in the API, 8-char prefix in chat

The REST API always uses **full UUID strings** (e.g. `"3fa85f64-5717-4562-b3fc-2c963f66afa6"`).
The in-app chat interface shows 8-character prefixes (e.g. `3fa85f64`) — these are NOT valid for
API calls. Always get IDs from `GET /tasks`.

## Workflow

**Always start by listing (or searching) current tasks** before creating or modifying anything.
This avoids duplicates and gives you the IDs needed for mutations.

```bash
# 1. Check what exists
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)
curl -s -H "Authorization: Bearer $_token" "http://127.0.0.1:$_port/tasks" | jq

# 2. Create / update / complete as needed (see endpoints below)

# 3. Verify the result
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)
curl -s -H "Authorization: Bearer $_token" "http://127.0.0.1:$_port/tasks" | jq
```

## Response Format

Every response returns JSON with an `ok` boolean:

```json
{ "ok": true, "tasks": [...] }
{ "ok": true, "message": "Task 3 completed" }
{ "ok": false, "error": "Task 99 not found" }
```

Batch responses include a `results` array with per-item outcomes:

```json
{ "ok": true, "results": [
    {"task_id": "uuid-1", "ok": true},
    {"task_id": "uuid-99", "ok": false, "error": "Task 99 not found"}
]}
```

HTTP status codes: 200 (success), 201 (created), 400 (bad request), 404 (not found), 500 (server error).

Path placeholders `{taskID}`, `{subtaskID}`, `{subsubtaskID}` are **full UUID strings** from `GET /tasks`.

---

## Endpoints

### Health check

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
curl -s "http://127.0.0.1:$_port/"
# → {"status": "ok", "service": "TodoAssistant"}  (no auth required)
```

### List tasks

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)
curl -s -H "Authorization: Bearer $_token" "http://127.0.0.1:$_port/tasks" | jq
```

Returns `{ "ok": true, "tasks": [...] }` with full task objects including subtasks, sub-subtasks, statuses, and IDs.

### Search tasks

Searches task descriptions, subtask descriptions, and sub-subtask descriptions (case-insensitive substring match).

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)
curl -s -H "Authorization: Bearer $_token" \
  "http://127.0.0.1:$_port/tasks/search?q=deploy" | jq
```

Returns `{ "ok": true, "tasks": [...], "query": "deploy" }` — only tasks that match (including tasks where a subtask or sub-subtask matches). Prefer search over listing everything when you know a keyword.

### Create task

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single task
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks" \
  -H 'Content-Type: application/json' \
  -d '{"description": "Review PR #42"}'

# Single task with subtasks
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks" \
  -H 'Content-Type: application/json' \
  -d '{"description": "Ship v2.0", "subtasks": ["update changelog", "tag release", "deploy"]}'

# Batch: create multiple tasks at once
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks" \
  -H 'Content-Type: application/json' \
  -d '{"tasks": [
    {"description": "Review PR #42"},
    {"description": "Ship v2.0", "subtasks": ["update changelog", "tag release"]}
  ]}'
```

### Add subtask to existing task

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single subtask
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks" \
  -H 'Content-Type: application/json' \
  -d '{"description": "write integration tests"}'

# Batch: add multiple subtasks at once
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks" \
  -H 'Content-Type: application/json' \
  -d '{"descriptions": ["write unit tests", "write integration tests", "update docs"]}'
```

### Update task or subtask description

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Update task
curl -s -H "Authorization: Bearer $_token" -X PATCH "http://127.0.0.1:$_port/tasks/{taskID}" \
  -H 'Content-Type: application/json' \
  -d '{"description": "Review PR #42 (blocked until Monday)"}'

# Update subtask
curl -s -H "Authorization: Bearer $_token" -X PATCH "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}" \
  -H 'Content-Type: application/json' \
  -d '{"description": "write integration tests (use pytest)"}'
```

### Set status

Valid statuses: `open`, `in_progress`, `completed`.

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single task
curl -s -H "Authorization: Bearer $_token" -X PUT "http://127.0.0.1:$_port/tasks/{taskID}/status" \
  -H 'Content-Type: application/json' \
  -d '{"status": "in_progress"}'

# Batch: set status on multiple tasks
curl -s -H "Authorization: Bearer $_token" -X PUT "http://127.0.0.1:$_port/tasks/status" \
  -H 'Content-Type: application/json' \
  -d '{"task_ids": ["uuid-1", "uuid-2"], "status": "in_progress"}'

# Single subtask
curl -s -H "Authorization: Bearer $_token" -X PUT "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/status" \
  -H 'Content-Type: application/json' \
  -d '{"status": "in_progress"}'

# Batch: set status on multiple subtasks within a task
curl -s -H "Authorization: Bearer $_token" -X PUT "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/status" \
  -H 'Content-Type: application/json' \
  -d '{"subtask_ids": ["uuid-1", "uuid-2"], "status": "in_progress"}'
```

### Complete task or subtask

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single task (also completes all its subtasks)
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/complete"

# Batch: complete multiple tasks
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/complete" \
  -H 'Content-Type: application/json' \
  -d '{"task_ids": ["uuid-1", "uuid-2"]}'

# Single subtask (auto-completes parent if all subtasks done)
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/complete"

# Batch: complete multiple subtasks within a task
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/complete" \
  -H 'Content-Type: application/json' \
  -d '{"subtask_ids": ["uuid-1", "uuid-2"]}'
```

### Delete task or subtask

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single task
curl -s -H "Authorization: Bearer $_token" -X DELETE "http://127.0.0.1:$_port/tasks/{taskID}"

# Batch: delete multiple tasks
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/delete" \
  -H 'Content-Type: application/json' \
  -d '{"task_ids": ["uuid-1", "uuid-2"]}'

# Single subtask
curl -s -H "Authorization: Bearer $_token" -X DELETE "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}"

# Batch: delete multiple subtasks within a task
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/delete" \
  -H 'Content-Type: application/json' \
  -d '{"subtask_ids": ["uuid-1", "uuid-2"]}'
```

### Add sub-subtask to existing subtask

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single sub-subtask
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks" \
  -H 'Content-Type: application/json' \
  -d '{"description": "backup database"}'

# Batch: add multiple sub-subtasks at once
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks" \
  -H 'Content-Type: application/json' \
  -d '{"descriptions": ["backup database", "run migrations", "verify data"]}'
```

### Update sub-subtask description

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)
curl -s -H "Authorization: Bearer $_token" -X PATCH "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks/{subsubtaskID}" \
  -H 'Content-Type: application/json' \
  -d '{"description": "backup database (use pg_dump)"}'
```

### Set sub-subtask status

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single sub-subtask
curl -s -H "Authorization: Bearer $_token" -X PUT "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks/{subsubtaskID}/status" \
  -H 'Content-Type: application/json' \
  -d '{"status": "in_progress"}'

# Batch: set status on multiple sub-subtasks
curl -s -H "Authorization: Bearer $_token" -X PUT "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks/status" \
  -H 'Content-Type: application/json' \
  -d '{"subsubtask_ids": ["uuid-1", "uuid-2"], "status": "completed"}'
```

### Complete sub-subtask

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single (auto-completes parent subtask if all sub-subtasks done)
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks/{subsubtaskID}/complete"

# Batch
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks/complete" \
  -H 'Content-Type: application/json' \
  -d '{"subsubtask_ids": ["uuid-1", "uuid-2"]}'
```

### Delete sub-subtask

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)

# Single
curl -s -H "Authorization: Bearer $_token" -X DELETE "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks/{subsubtaskID}"

# Batch
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/tasks/{taskID}/subtasks/{subtaskID}/subsubtasks/delete" \
  -H 'Content-Type: application/json' \
  -d '{"subsubtask_ids": ["uuid-1", "uuid-2"]}'
```

### Generic tool execution

Pass-through to the internal tool engine — same tool names and arguments the in-app LLM uses.
Useful for scripting complex mutations without constructing REST paths manually.

```bash
_API_FILE="$HOME/Library/Containers/com.todoassistant.app/Data/Library/Application Support/TodoAssistant/api-port.txt"
[ -f "$_API_FILE" ] || _API_FILE="$HOME/Library/Application Support/TodoAssistant/api-port.txt"
_port=$(grep '^port='  "$_API_FILE" | cut -d= -f2)
_token=$(grep '^token=' "$_API_FILE" | cut -d= -f2)
curl -s -H "Authorization: Bearer $_token" -X POST "http://127.0.0.1:$_port/execute" \
  -H 'Content-Type: application/json' \
  -d '{"tool": "addTask", "arguments": {"taskDescription": "new task", "subtasks": ["step 1", "step 2"]}}'
```

Available tools: `addTask`, `addSubtask`, `addSubSubtask`, `completeSubtask`, `completeTask`, `updateItem`, `setStatus`, `getStatus`.

`getStatus` returns the full unfiltered task list (all statuses, all levels), regardless of what the chat interface is currently showing.

---

## Batch Endpoints Quick Reference

| Operation | Endpoint | Body key |
|---|---|---|
| Search tasks | `GET /tasks/search?q=...` | query param `q` |
| Complete tasks | `POST /tasks/complete` | `task_ids` |
| Set task status | `PUT /tasks/status` | `task_ids` + `status` |
| Delete tasks | `POST /tasks/delete` | `task_ids` |
| Create tasks | `POST /tasks` | `tasks` (array of objects) |
| Complete subtasks | `POST /tasks/{id}/subtasks/complete` | `subtask_ids` |
| Set subtask status | `PUT /tasks/{id}/subtasks/status` | `subtask_ids` + `status` |
| Delete subtasks | `POST /tasks/{id}/subtasks/delete` | `subtask_ids` |
| Add subtasks | `POST /tasks/{id}/subtasks` | `descriptions` (array of strings) |
| Complete sub-subtasks | `POST /tasks/{id}/subtasks/{subId}/subsubtasks/complete` | `subsubtask_ids` |
| Set sub-subtask status | `PUT /tasks/{id}/subtasks/{subId}/subsubtasks/status` | `subsubtask_ids` + `status` |
| Delete sub-subtasks | `POST /tasks/{id}/subtasks/{subId}/subsubtasks/delete` | `subsubtask_ids` |
| Add sub-subtasks | `POST /tasks/{id}/subtasks/{subId}/subsubtasks` | `descriptions` (array of strings) |

All IDs in body fields must be **full UUID strings**.

---

## Best Practices

1. **Search before listing** — Use `GET /tasks/search?q=keyword` when you know what you're looking for; falls back to `GET /tasks` only when you need everything.
2. **List before creating** — If a relevant task exists, add a subtask or update it instead of creating a duplicate.
3. **Use batch operations** — When completing, deleting, or updating status for multiple items, use batch endpoints to avoid N round-trips.
4. **Use subtasks and sub-subtasks** — Break work into subtasks (and sub-subtasks for detailed steps) so progress is granular. Completing all sub-subtasks auto-completes the parent subtask; completing all subtasks auto-completes the parent task.
5. **Set status** — Mark items `in_progress` when you start, `open` when blocked/delayed.
6. **Update descriptions** — Append context (blockers, links, notes) to descriptions rather than creating new tasks.
7. **Complete as you go** — Complete subtasks as soon as the work is done; don't batch completions at the end.
8. **Self-contained calls** — Always read `_port` and `_token` in the same bash call as the curl. Shell env vars do not persist between tool calls.

---

## Data Model

```
Task {
  id: UUID string,
  description: String,
  status: "open" | "in_progress" | "completed",
  subtasks: [Subtask],
  created_at: ISO8601
}

Subtask {
  id: UUID string,
  description: String,
  status: "open" | "in_progress" | "completed",
  subsubtasks: [SubSubtask],
  created_at: ISO8601
}

SubSubtask {
  id: UUID string,
  description: String,
  status: "open" | "in_progress" | "completed",
  created_at: ISO8601
}
```

Completing all subtasks auto-completes the parent task. Completing all sub-subtasks auto-completes the parent subtask.
