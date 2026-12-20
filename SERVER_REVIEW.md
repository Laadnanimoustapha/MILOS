# MILOS Server Review — Improvement Proposals

> Scope: `rust/` (Axum 0.7.9 + MongoDB 3 + reqwest, single `src/main.rs`, 2,594 lines).
> Reviewed against the live app behavior (login, backup sync, streaming AI chat, cron
> daily reports, admin panel). No code was changed by this review.

## What's already solid

- Argon2 password hashing with per-user salts; generic login errors; unique email index.
- Provider key round-robin with 429 failover; upstream timeouts (12 s connect / 55 s total).
- Two-phase SSE (thinking → answer) with clean event protocol; usage logging per answer.
- Idempotent daily reports via unique `(user_id, report_date)` index + duplicate-key tolerance.
- Password hashes redacted in the admin DB dump; GitHub Models retired endpoint returns 410.
- Unit tests exist for prompt building and report content (`cargo test`).

---

## P0 — Security & correctness (do first)

### 1. Default JWT secret = forgeable tokens
`main()` falls back to the literal `"change-this-jwt-secret-in-production"` when
`JWT_SECRET` is unset (main.rs:346). Anyone knowing the repo can mint a valid token for
any `sub` and read/overwrite that user's backup.
**Fix:** refuse to start when `JWT_SECRET` is missing/short (<32 chars) or equal to the
placeholder. Same treatment for `ADMIN_SECRET` and `CRON_SECRET`.

### 2. No rate limiting anywhere — login brute force + AI cost runaway
There is zero throttling (grep confirms). `/api/auth/login` can be brute-forced
(Argon2 slows it but there is no lockout), and `/api/ai/chat*` has no per-user quota —
a leaked/lost token (30-day lifetime) can burn provider tokens unbounded.
**Fix:**
- Login: per-IP + per-email sliding window (e.g. 10 attempts / 5 min) in Mongo or memory.
- AI: per-user daily cap checked against `usage_logs` (sum of `total_tokens` for today)
  before proxying; return 429 with a friendly message. Also cap `messages` array size
  (count + total chars) so a buggy client can't forward megabytes upstream.

### 3. One bad timezone aborts the whole cron run
`cron_daily_reports` does a per-user `$dateToParts` aggregation and propagates any
Mongo error with `?` (main.rs:1341-1350). A single invalid `timezone` string in any
user's settings500s the endpoint and skips every remaining user's report.
**Fix:** validate timezones (see #17) and wrap per-user work in a local
`match` that logs and continues; return `{processed, failed}`.

### 4. Cron & admin secret comparisons are not constant-time
`provided != expected` (main.rs:276) and header `!=` for cron (main.rs:1309).
**Fix:** compare with a constant-time eq (tiny helper over bytes, or the `subtle`
crate). Also: `require_admin` silently falls back to `JWT_SECRET` when `ADMIN_SECRET`
is unset — warn loudly at startup or refuse (see #1).

### 5. Streaming is capped by the global 55 s request timeout
The reqwest builder `timeout(55s)` covers *until the response body finishes* — a slow
answer stream longer than 55 s dies mid-flight ("timed out while streaming").
**Fix:** two clients: default (12 s connect / 30 s total) for JSON calls, and a
streaming client with connect timeout only + an idle-watchdog (reset a
`tokio::time::timeout` on every chunk inside `stream_provider_response`).

---

## P1 — Reliability & observability

### 6. No structured logging
Only three `println!/eprintln!`s exist; a Vercel-hosted failure is invisible.
**Fix:** add `tracing` + `tracing-subscriber` (env-filter) and
`tower_http::trace::TraceLayer`; log method, path, status, latency, request id.
Never log bodies or provider keys.

### 7. No graceful shutdown
`axum::serve(listener, app)` without `with_graceful_shutdown` — SIGTERM (deploy,
Docker stop) kills in-flight SSE streams and backups instantly.
**Fix:** `with_graceful_shutdown` on ctrl_c + SIGTERM.

### 8. `/health` doesn't check the database
It returns OK even when Mongo is down (state.db set at boot only).
**Fix:** `db.run_command(doc!{"ping":1})` with a short timeout; report
`{status, db: up|down}` — useful for uptime monitors.

### 9. Internal errors leak into API responses
Many handlers return `e.to_string()` as the HTTP body (Mongo connection strings,
driver internals). **Fix:** log the full error server-side; return a generic message
plus a short request id for correlation.

### 10. `admin_usage` full-scans `usage_logs` into memory
No index on `usage_logs`, and the handler streams every document to aggregate in Rust
(main.rs:680-760). Grows linearly forever.
**Fix:** index `{created_at: -1}` (and `{user_email: 1, created_at: -1}`), aggregate
with a Mongo `$group` pipeline, and page `recent` with `sort+limit`.

### 11. `admin_db` dumps every collection unbounded
Whole `user_backups` + `usage_logs` in one response — will time out as data grows.
**Fix:** per-collection `limit` query param, `find` projection to exclude large fields
(`tasks`, `progress`) unless requested.

### 12. Login timing reveals valid emails
Missing user returns immediately; existing user pays the Argon2 verify.
**Fix:** when the user is absent, verify against a fixed dummy hash so both paths
cost one Argon2 operation.

---

## P2 — Protocol & product polish

### 13. SSE heartbeats
No keep-alive events during long thinking-model pauses; proxies (incl. serverless
egress) may buffer or drop an idle stream.
**Fix:** emit `: ping` comment events every ~15 s while waiting (also lets the client
show "still thinking").

### 14. Retry policy differs between endpoints
`ai_chat` returns 502 immediately on any non-429 upstream error; only network errors
and 429 rotate keys. The stream endpoint behaves the same.
**Fix:** extract one shared `call_provider_with_rotation(...)` used by both, retrying
on 429 **and** 5xx/network, with the same error shaping.

### 15. Unknown provider silently falls back to Groq
`provider_spec` `_ => groq` (main.rs:95): a typo like `"groqq"` in admin model config
sends requests to Groq with a foreign model id and surfaces a confusing upstream error.
**Fix:** validate `provider ∈ {groq,nvidia,gemini,openrouter}` in `admin_save_models`
and400 on anything else; make `provider_spec` return `Option`.

### 16. Deduplicate `ai_chat` / `ai_chat_stream`
Model validation, memory section, system-prompt build, key rotation loops and the
3-char chunker are copy-pasted (~200 lines duplicated). Extract helpers — easier to
fix retry/timeout logic once (see #5, #14).

### 17. Move timezone math from MongoDB into Rust
The per-user `$dateToParts` aggregation (#3) can be replaced with `chrono-tz`
(compute local time in-process): validates timezones when saving settings, removes
the N+1 query per cron run, and eliminates the whole class of Mongo timezone errors.

### 18. Token revocation
30-day JWTs cannot be revoked (password change / logout-everywhere impossible).
**Fix:** add `token_version: u32` to `UserDoc` + `Claims`; bump it on password
change/delete; `AuthUser` rejects mismatched versions.

### 19. Explicit body limits
axum's default 2 MB `Json` limit applies silently; a large backup gets an opaque 413.
**Fix:** `DefaultBodyLimit::max(...)` per route group + a clear error message on
`/api/backup/sync` ("backup too large").

### 20. Cache-Control: no-store on auth responses
Tokens in JSON responses should never be cached by intermediaries.

---

## P3 — Engineering hygiene

### 21. No server CI
Workflows only build the Flutter app; `cargo test` (3 tests) never runs.
**Fix:** `ci-server.yml`: `cargo fmt --check`, `cargo clippy -- -D warnings`,
`cargo test`, `cargo build --release`.

### 22. Dockerfile hardening
- Only `Cargo.toml` is copied before `cargo fetch` → dependency resolution is
  **not reproducible** (lockfile ignored). Copy `Cargo.lock` too.
- Runs as **root** in the runtime image → add a non-root `USER`.
- No `HEALTHCHECK` (add `curl -f localhost:8080/health`).
- Consider `cargo-chef` for cleaner layer caching.

### 23. Dependency refresh
- `axum 0.7` → `0.8` (route syntax `:id` → `{id}`, better defaults).
- `tower-http` only enables `cors` — add `trace` (see #6).
- `CorsLayer::permissive()` → allow only the app's origins
  (`https://milos-*.vercel.app`, `capacitor://localhost`, `http://localhost:*`).

### 24. Data hygiene
- `usage_logs`: TTL index (e.g. 90 days) so the admin stats stay cheap.
- Log thinking-phase usage too (currently only the answer phase is logged).
- `deleted_tasks`: prune entries older than 30 days during `sync_backup`
  (client already caps at 200; server-side prune keeps it honest).

### 25. Ops niceties
- Startup banner listing configured providers/key counts (never the keys).
- `POST /api/admin/rotate-key` or hot-reload env? (env change + redeploy is fine —
  just document it in README).
- Pin Rust toolchain in `rust/rust-toolchain.toml` to match the Docker builder.

---

## Suggested order

| Wave | Items | Effort |
|------|-------|--------|
| 1 — this week | #1, #3, #4, #9, #12, #15, #20 | ~half day, pure fixes |
| 2 — next | #2 (quotas), #6, #7, #8, #10, #21 | ~1 day |
| 3 — when convenient | #5, #13, #14, #16, #17 | ~1–2 days (refactor) |
| 4 — backlog | #11, #18, #19, #22–#25 | as needed |
