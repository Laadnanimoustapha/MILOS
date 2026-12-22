# MILOS Rust Backend

Axum + MongoDB backend handling authentication, task/progress cloud backup, and Groq AI chat proxying.

## Environment Variables (`.env`)

See `.env.example`.

- `MONGODB_URI` — MongoDB connection string (already present in `.env`)
- `MONGODB_DB` — Database name (default: `milos`)
- `PORT` — HTTP port (default: `8080`)
- `JWT_SECRET` — Secret used to sign 30-day JWT tokens
- `GROQ_API_KEYS` — Comma-separated Groq API keys used for `/api/ai/chat`
- `NVIDIA_API_KEYS` / `GEMINI_API_KEYS` / `OPENROUTER_API_KEYS` — Comma-separated keys for the other AI providers (singular `*_API_KEY` also accepted as fallback)
- GitHub Models was retired on July 30, 2026. GitHub PATs do not provide a working model inference API; MILOS returns HTTP 410 for old GitHub Models configurations.
- `ADMIN_EMAIL` / `ADMIN_PASSWORD` — Optional initial user seeded on startup into `users` collection (since the app has no signup screen)
- `CRON_SECRET` — Secret shared with the Vercel Cron Job that calls `/api/cron/daily-reports`; use a random value of at least 16 characters

## Scheduled daily reports

The root `vercel.json` declares a static schedule targeting `/api/cron/daily-reports`. Set `CRON_SECRET` in the Vercel project; Vercel sends it as `Authorization: Bearer …` and the Rust handler rejects requests without it. Reports use each user's stored IANA timezone and local `HH:mm` setting. The unique `(user_id, report_date)` index makes generation idempotent.

Vercel's Hobby schedule limits and 15-minute jitter apply, so generation is not exact-time and the app must sync the stored report. The existing local notification is only a reminder to open MILOS, not a remote push guarantee. Remote push would require a separately reviewed APNs/FCM integration.

## Endpoints

- `GET /health` — Health check
- `POST /api/auth/login` — `{ email, password }` → `{ token, email }`
- `GET /api/auth/me` — Bearer token check
- `POST /api/backup/sync` — Upserts `{ tasks, deletedTasks, progress }` in MongoDB `user_backups`; completed tasks and per-task update timestamps are preserved
- `GET /api/backup/restore` — Returns `{ tasks, deletedTasks, progress, updatedAt }` for client-side last-write-wins reconciliation
- `DELETE /api/backup/clear` — Deletes the user's backup and generated daily reports
- `POST /api/cron/daily-reports` — Vercel-scheduled report generation; requires Vercel's `Authorization: Bearer $CRON_SECRET` header
- `GET /api/reports/daily` — Authenticated list of generated daily reports for insertion as new local chats
- `POST /api/ai/chat` — `{ model, messages, existing_tasks }` → `{ content }` (proxied to the model's configured provider: groq, nvidia, gemini, or openrouter). The app sends compact active task summaries; older clients fall back to the user's server backup.
- `POST /api/ai/chat/stream` — `{ model, messages, existing_tasks }` → SSE stream with thinking phase and answer. Both chat modes share the configured system prompt and duplicate-task rules.
- `POST /api/auth/pats` — Authenticated (JWT): create a personal API key `{name?}` → `{id, name, key}`; the `key` (`milos_pat_...`) is returned once, stored as an argon2 hash, max10 per user. Keys are accepted ONLY by `/api/mcp`.
- `GET /api/auth/pats` — Authenticated (JWT): list keys `{keys: [{id, name, created_at}]}`.
- `DELETE /api/auth/pats/:id` — Authenticated (JWT): revoke a key (owner-scoped).
- `POST /api/mcp` — **MCP (Model Context Protocol) endpoint** for external AI apps: JSON-RPC `initialize` / `tools/list` / `tools/call` with the same Bearer JWT. Tools: `milos_today`, `milos_list_tasks`, `milos_list_archive`, `milos_list_skills`, `milos_get_progress`, `milos_create_task`, `milos_update_task`, `milos_complete_task`, `milos_delete_task`. Task/skill writes use per-task `updatedAt` LWW + tombstones so the app's sync merge keeps working. `GET /api/mcp` returns 405 (POST-only). Client setup: `MCP_SETUP.md` at the repo root.
- `GET /api/admin/models` / `PUT /api/admin/models` — Admin-only model, thinking-model, and system-prompt configuration. The editable prompt supports `REPLACE_MEMORY`, `REPLACE_CURRENT_DATETIME`, and `REPLACE_EXISTING_TASKS` placeholders.
- `GET /api/admin/provider-models/:provider` — Admin-only live catalog for supported providers; `github` returns HTTP 410 (retired)
- `GET /api/admin/github-models` — Legacy route; returns HTTP 410

## Streaming Chat

The `/api/ai/chat/stream` endpoint forwards provider SSE chunks as they arrive and provides a two-phase streaming experience:

1. **Thinking phase** — A configured thinking model receives the complete conversation, current app/task/memory context, and instructions to return only a concise user-facing summary (never private chain-of-thought)
2. **Answer phase** — The user-selected model receives the complete original conversation, the same system context, and that concise thinking summary

Events are sent as Server-Sent Events (SSE) with the following types:
- `phase` — Indicates transition between thinking and answer phases
- `delta` — Contains text chunks for streaming
- `done` — Indicates completion with usage stats
- `error` — Reports errors

## Run

```bash
cargo run --release
```

## Create a user

Install the small Python admin dependencies:

```bash
python -m pip install pymongo argon2-cffi
python scripts/create_user.py user@example.com
```

The script reads `MONGODB_URI` and optionally `MONGODB_DB` from `rust/.env`,
prompts for the password without echoing it, normalizes the email to lowercase,
stores an Argon2 hash, and rejects duplicate emails.
