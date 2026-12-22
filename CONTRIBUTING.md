# Contributing to MILOS

Thanks for taking the time to contribute. This project follows the
[Contributor Covenant](CODE_OF_CONDUCT.md); be kind and constructive.

## Ground rules

- Everything lands through a **pull request against `main`** — never push
  directly to `main`.
- Keep PRs focused: one concern per change.
- **CI must be green** before a PR is merged: Dart analyze + tests, and
  `cargo build` / `cargo test` for `rust/`.
- Documentation is plain markdown: **no emoji in `.md` files.**
- Do not reintroduce secrets, API keys, or user data into the repository.

## Development setup

### App (Flutter 3.47.1)

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

### Backend (`rust/`)

```bash
cd rust
cp .env.example .env     # MONGODB_URI, JWT_SECRET, and the rest
cargo build
cargo test
```

Every push runs `.github/workflows/ci.yml` (Dart analyze, tests, and the
backend build/test job). If your local toolchain differs, CI is the source
of truth.

## Making changes

### UI and design

The app uses the **Bold Editorial** system defined in [`desinge.md`](desinge.md)
(cream paper, heavy ink type, teal and amber, oversized headings). Large
visual changes should follow the mockup in `design/direction2-c.jpg` and be
described in the issue or PR before large rework. Keep the identity intact:
`kPaper`, `kInk`, `kTeal`, `kAmber`, heavy font weights.

### Tests

`test/app_smoke_test.dart` is the automated app contract: a fresh install
must reach the language picker. Do **not** add tests that pin exact UI
strings without prior agreement — display strings change often during design
work.

### Engine code (stores, services, models)

Preserve the sync contract: per-task `updatedAt` last-write-wins and
timestamped delete tombstones (`lib/sync_reconciliation.dart`, the
`sync_backup` / `restore_backup` handlers in `rust/src/main.rs`). Both the
app and the MCP endpoint rely on this merge staying stable.

### Backend (`rust/`)

- Match the existing style of `rust/src/main.rs`.
- New endpoints must authenticate with the same Bearer JWT (`AuthUser`).
- Keep pure logic unit-tested (see the `mcp_tests` module as an example).
- The MCP tool surface is documented in `MCP_PLAN.md`; update it when tools
  change.

## Commits and pull requests

- Imperative, scoped subjects: `fix:`, `feat:`, `docs:`, `test:`, `ci:`.
- Explain **what** changed and **why**; attach screenshots for UI changes.
- Link related issues.
- Update the relevant `.md` documents when behavior changes, and keep them
  emoji-free.

## Licensing

By contributing you agree that your contributions are licensed under the
**GNU General Public License v3.0 or later** (the same license as the
project), with attribution retained. See [`LICENSE`](LICENSE).
