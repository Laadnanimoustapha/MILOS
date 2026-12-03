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

## Endpoints

- `GET /health` — Health check
- `POST /api/auth/login` — `{ email, password }` → `{ token, email }`
- `GET /api/auth/me` — Bearer token check
- `POST /api/backup/sync` — Upserts `{ tasks, progress }` in MongoDB `user_backups`
- `GET /api/backup/restore` — Returns `{ tasks, progress }` from MongoDB `user_backups`
- `DELETE /api/backup/clear` — Deletes user's backup from MongoDB `user_backups`
- `POST /api/ai/chat` — `{ model, messages, existing_tasks }` → `{ content }` (proxied to the model's configured provider: groq, nvidia, gemini, or openrouter). The app sends compact active task summaries; older clients fall back to the user's server backup.
- `POST /api/ai/chat/stream` — `{ model, messages, existing_tasks }` → SSE stream with thinking phase and answer. Both chat modes share the configured system prompt and duplicate-task rules.
- `GET /api/admin/models` / `PUT /api/admin/models` — Admin-only model, thinking-model, and system-prompt configuration. The editable prompt supports `REPLACE_MEMORY`, `REPLACE_CURRENT_DATETIME`, and `REPLACE_EXISTING_TASKS` placeholders.
- `GET /api/admin/provider-models/:provider` — Admin-only live catalog for supported providers; `github` returns HTTP 410 (retired)
- `GET /api/admin/github-models` — Legacy route; returns HTTP 410

## Streaming Chat

The `/api/ai/chat/stream` endpoint forwards provider SSE chunks as they arrive and provides a two-phase streaming experience:

1. **Thinking phase** — A configured thinking model provides a concise summary of its reasoning
2. **Answer phase** — The user-selected model generates the final response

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
