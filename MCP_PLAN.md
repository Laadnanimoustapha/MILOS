# MILOS MCP Server — Build Plan

> **Status (2026-12-22): P0 + P1 are implemented** — `/api/mcp` ships read tools
> (today, tasks, archive, skills, progress) and task/skill write tools (create, update,
> complete, delete) inside the Rust server, with unit tests and a `backend` CI job.
> Remaining: P2 (per-key progress merge + progress write tools + rate limits)
> and P3 (prompts/resources). **Personal API keys shipped** (`POST/GET/DELETE /api/auth/pats`,
> minted in the app's Settings → API keys, accepted only by `/api/mcp`).
> Setup guide: `MCP_SETUP.md`.
>
> Goal: let external AI clients (Claude, ChatGPT, Cursor, any MCP-capable "cloud" agent)
> read and act on the user's MILOS data — today's tasks, habits, streaks, skills, reports —
> through the Model Context Protocol.

---

## 1. What exists today (data plane)

| Layer | Facts |
|---|---|
| App | Flutter, **local-first** — SharedPreferences is the runtime store (`task_store`, `habit_store`, `streak_store`, `memory_store`). |
| Backend | **In-repo** `rust/` — Axum 0.7 + MongoDB, single `src/main.rs`. JWT Bearer auth (login via `/api/auth/login`, 30-day tokens, Argon2). |
| Sync | Whole-backup document per user: `{updatedAt, tasks[], deletedTasks{}, progress{...}}`. |
| Sync contract | `synchronize()` = **pull → LWW-merge → push** (`lib/sync_service.dart:163`). Tasks merge per-entity by `updatedAt`; deletes are timestamped tombstones; `progress` merges as one section by `progressUpdatedAt`. |
| Existing routes | `/api/backup/sync`, `/api/backup/restore`, `/api/reports/daily`, `/api/ai/chat*`, `/api/admin/*`, `/api/cron/daily-reports`. |
| App pull triggers | On launch / after local mutations (10 s debounce). Progress section: local usually wins on mutation (`markLocalChanges=true`). |

**Key consequence:** task-level writes from outside are *already safe* (per-entity LWW +
tombstones). Progress-level writes (prayers, streaks, custom habits) are section-LWW — a
remote progress edit is overwritten by the next local progress touch. So progress writes
need a merge upgrade before they can be exposed (see §5, P2).

## 2. Architecture decision

**Put the MCP server inside the existing Rust server as one HTTP endpoint:**

```
Claude / ChatGPT / Cursor  ──MCP (streamable HTTP, JSON-RPC)──►  POST /api/mcp
                                                                  │  rmcp service
                                                                  ├─ JWT / PAT auth (same middleware)
                                                                  ├─ tool handlers
                                                                  └─ MongoDB (backup doc, targeted updates)
Flutter app  ── existing /api/backup/* sync ─────────────────────►  same Mongo doc
```

Why this shape:
- **One deploy, one auth system, one data source** — no second service, no REST-wrapping
  duplication, no read-modify-write races (handlers do *targeted* Mongo updates).
- **Remote MCP is the product**: Claude Desktop / Claude Code / Cursor / ChatGPT all
  support connecting to a remote MCP URL with a header token — no local process needed,
  which is exactly "cloud can use the app".
- Official Rust SDK **`rmcp`** (modelcontextprotocol/rust-sdk) provides the service,
  tool router, and streamable-HTTP/axum transport. Fallback if integration fights us:
  a thin `mcp.rs` implementing JSON-RPC POST/SSE by hand (the protocol surface we need
  is small: `initialize`, `tools/list`, `tools/call`).
- Optional later: a stdio subcommand (`milos-mcp stdio`) for local-only clients — same
  handlers, different transport. Not needed for the first delivery.

## 3. Tool surface

### P0 — read-only (ship first, zero risk)

| Tool | Args | Source |
|---|---|---|
| `milos_today` | — | tasks with `remindAt` today + not done/failed, pending prayers, streak, `completed/total` |
| `milos_list_tasks` | `status` (pending\|done\|failed\|overdue\|all), `date?`, `limit?` | backup `tasks` |
| `milos_list_skills` | — | `category=learning` with `skillSteps`, `skillProgress` |
| `milos_get_progress` | — | `progress`: streak, week history, prayers-by-day, custom streaks/habits |
| `milos_get_reports` | `date?` | `/api/reports/daily` data |
| `milos_get_memories` | — | `progress.memories` (notes) |

All served from one `restore`-shaped read of the user's doc (short in-memory cache, e.g.
30 s, to keep tool storms cheap).

### P1 — task writes (safe under existing merge rules)

| Tool | Behavior |
|---|---|
| `milos_create_task` | `title` (req), `remindAt?`, `importance?` (normal\|important\|high), `repeat?`, `category?`, `steps?` — server assigns `id`, sets `updatedAt=now` |
| `milos_update_task` | `id` + patch — **only touched fields**, bump that task's `updatedAt` |
| `milos_complete_task` | `id`, `done=true|false` (also clears `failed`) |
| `milos_delete_task` | `id` — append `deletedTasks[id]=now` tombstone (app drops it on next merge) |

Rules the handlers MUST follow (they keep the app's `reconcileTasks` correct):
1. Always UTC ISO-8601 `updatedAt`, strictly newer than the stored value.
2. Deletes are tombstones, never array removals.
3. Never rewrite untouched tasks or the `progress` section from a task tool.
4. `inProgress`/`failed` transitions allowed via `milos_update_task`.

### P2 — progress writes (needs merge upgrade first)

`milos_log_prayer`, `milos_log_habit`, `milos_log_streak` — only after progress becomes
**per-key LWW** (each prayer-day / habit / streak carries its own `updatedAt` inside
`progress`, merged key-by-key). Touches: `rust` handlers + `lib/sync_service.dart`
progress merge + `sync_reconciliation.dart`. Until then these tools would be silently
clobbered by the next local edit — do not ship them early.

### Prompts & resources (P0.5, cheap polish)

- Prompts: `plan_my_day`, `weekly_review`, `catch_up` (overdue triage).
- Resources (read-only URIs): `milos://today`, `milos://tasks`, `milos://progress`,
  `milos://report` — so clients can pin MILOS context into the conversation.

## 4. Auth & security

- **P0:** reuse the existing JWT — client config sends
  `Authorization: Bearer <token>` obtained from `/api/auth/login`. The MCP route goes
  through the same auth middleware as `/api/backup/*`; `sub` scopes every query.
- **P1 (auth UX):** dedicated **personal access tokens** — `POST /api/auth/pats`
  (mint, list, revoke; stored hashed; optional `read`/`readwrite` scope). Users should
  not paste their password into a connector config.
- Rate-limit MCP calls per token (the SERVER_REVIEW P0 "no rate limiting" item applies
  here too — MCP multiplies request volume).
- MCP exposes **only user-scope data**; admin/cron routes stay behind their secrets.
- Input validation on every tool arg (title length, valid dates, enum values) — mirrors
  the review's "cap payload size" guidance.

## 5. Phases

| Phase | Deliverable | Touches | Acceptance |
|---|---|---|---|
| **P0 — read-only MCP** | `/api/mcp` route + `mcp.rs` (initialize/tools/list/tools/call), 6 read tools | `rust/` only | Claude Code connects to local server; `milos_today` returns real data; `cargo test` + existing CI green |
| **P1 — task writes** | 4 write tools with LWW rules + PAT minting | `rust/` only | create/complete/delete from Claude appears in the app after next sync, no clobber of concurrent app edits (test: simulated two-writer merge) |
| **P2 — cloud rollout** | Deployed endpoint docs, per-key progress merge + 3 progress tools, rate limits | `rust/` + `lib/` (sync merge) | ChatGPT/Cursor connector guides; prayer logged from Claude survives a local app edit |
| **P3 — polish** | Prompts, resources, stdio subcommand, change notification (MCP `notifications` or SSE resync hint) | `rust/` | Weekly-review prompt produces a grounded plan from live data |

Effort order of magnitude: P0 ≈ 1–2 sessions, P1 ≈ 1–2, P2 is the risky one (merge
semantics + app release), P3 small.

## 6. Testing & CI

- Unit tests in `rust/`: tool handlers against an in-memory/mock Mongo layer; merge
  invariant tests (MCP write vs. stale local pull).
- Protocol smoke: `mcp-inspector` (or a scripted JSON-RPC session) against
  `http://localhost:8080/api/mcp` in CI.
- Add a `cargo check`/`cargo test` job to `.github/workflows/ci.yml` (currently
  Flutter-only).
- Manual acceptance matrix: Claude Desktop (remote connector), Claude Code
  (`claude mcp add --transport http`), Cursor.

## 7. Open questions (defaults chosen — say if you disagree)

1. **Which client is "cloud"?** Default target: any remote-MCP client, verified on
   Claude Code + Claude Desktop first.
2. **PAT in P1 vs P0?** Default: JWT first (zero backend auth work), PATs right after.
3. **Progress writes (P2)** — worth the app-side merge upgrade, or keep MCP to tasks
   + reads for now? Default: tasks + reads until the app next ships anyway.
4. Host header/CORS for browser-based connectors (ChatGPT) — needs explicit
   allow-origin on `/api/mcp` when we get there.
