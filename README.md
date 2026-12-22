# MILOS

[![CI](https://github.com/Laadnanimoustapha/MILOS/actions/workflows/ci.yml/badge.svg)](https://github.com/Laadnanimoustapha/MILOS/actions/workflows/ci.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)

MILOS is a personal task, habit, and skill manager with reminders, streaks,
prayer and habit counters, weekly analytics, scheduled daily reports, an AI
chat that can create tasks, cloud backup sync, and an MCP endpoint that lets
external AI apps (Claude, ChatGPT, Cursor) work with your data.

The app is bilingual (English / Arabic) and follows the **Bold Editorial**
visual identity: cream paper, heavy ink type, teal and amber accents. The
design system lives in [`designe.md`](designe.md).

![MILOS](milos.png)

## Features

- **Today planner** — tasks with importance (normal / important / high),
  date windows, repeats (daily, weekly, monthly, custom), super-reminders,
  in-progress tracking, and a first-run checklist.
- **Archive** — every completed or failed task, filtered by day or as a whole
  history.
- **Habits** — the five daily prayers with tap-to-log counters, custom
  habits, custom streaks, and streak reset/delete with confirmation.
- **Skills** — learning tasks with milestone steps and a progress percentage.
- **Dashboard** — completion rate, streaks, weekly consistency bars, and
  lifestyle sections.
- **Daily report** — generated on a schedule by the backend cron and pulled
  into the app as a chat entry.
- **AI chat** — model-backed conversation (Groq, NVIDIA, Gemini, OpenRouter)
  that can create tasks from natural language.
- **Cloud backup** — offline-first storage with last-write-wins sync,
  per-task timestamps, and delete tombstones so devices never clobber each
  other.
- **MCP endpoint** — `/api/mcp` exposes tasks, archive, skills, and progress
  to AI apps with full create / update / delete. See
  [`MCP_SETUP.md`](MCP_SETUP.md).

## Repository layout

| Path | Contents |
| --- | --- |
| `lib/` | Flutter app: Bold Editorial UI pages, stores, services, models |
| `rust/` | Axum + MongoDB backend: auth, backup sync, AI proxy, cron reports, MCP |
| `test/` | App smoke test (fresh install asks for language first) |
| `design/` | Design direction mockups used as the visual source of truth |
| `web/`, `android/`, `windows/`, `ios/` | Platform shells |

## Getting started

### App

Requires [Flutter](https://docs.flutter.dev) 3.47.1.

```bash
flutter pub get
flutter run
flutter build apk --release
```

### Backend

Requires Rust and a MongoDB database.

```bash
cd rust
cp .env.example .env    # set MONGODB_URI, JWT_SECRET, and the rest
cargo run               # listens on PORT (default 8080)
```

The app signs in against the server URL stored in its auth settings (default
`https://milos-mustapha-laadnanis-projects.vercel.app`). The backend can also
be deployed as a Vercel service using the root `vercel.json` and
`rust/Dockerfile`.

### Connect an AI app (MCP)

Follow [`MCP_SETUP.md`](MCP_SETUP.md): get a token from `/api/auth/login`,
then add `https://<your-host>/api/mcp` as a custom connector with
`Authorization: Bearer <token>`.

## Documentation

| Document | Purpose |
| --- | --- |
| [`designe.md`](designe.md) | Bold Editorial design system and tokens |
| [`FEATURES.md`](FEATURES.md) | Feature-by-feature reference |
| [`FEATURE_MAP.md`](FEATURE_MAP.md) | Feature to source-file map |
| [`PLAN.md`](PLAN.md) | Roadmap and phases |
| [`CHANGES.md`](CHANGES.md) | Changelog |
| [`SERVER_REVIEW.md`](SERVER_REVIEW.md) | Backend security and reliability review |
| [`MCP_PLAN.md`](MCP_PLAN.md) | MCP server architecture and roadmap |
| [`MCP_SETUP.md`](MCP_SETUP.md) | Connecting AI apps to MILOS |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | How to contribute |
| [`SECURITY.md`](SECURITY.md) | How to report vulnerabilities |
| [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) | Community standards |

## Contributing

Contributions are welcome — read [`CONTRIBUTING.md`](CONTRIBUTING.md) first.
By contributing you agree that your work is licensed under the same license
as the project (GPL-3.0-or-later), with attribution retained.

## License

Copyright (C) 2026 Moustapha Laadnani.

Licensed under the **GNU General Public License v3.0 or later** — see
[`LICENSE`](LICENSE).

In plain terms, anyone may use, modify, and share this code as long as:

1. the copyright and license notices are kept, including credit to the
   author; and
2. derivative works are distributed as open source under the same
   GPL-3.0-or-later terms.
