# MILOS — Feature Map (source of truth for the NIMOS rebuild)

Inventory extracted from the codebase at `c2fbb31` (post redesign #2). Every feature
listed here must exist in the rebuilt app unless the owner cuts it explicitly.

## 1. App shell & onboarding
- First-launch **language choice** (English / العربية), persisted (`milos.language.v1`); full RTL/LTR support app-wide.
- Startup gate: splash → language choice (if unset) → login (if no session) → Today.
- **Bottom navigation**: Tasks · Habits · Dashboard; extended **Add FAB** on Tasks tab.
- Language change later via Settings; no signup flow (login only).

## 2. Authentication & account
- **Email + password login**; hidden **custom server URL** field (defaults to prod server).
- 30-day JWT session persisted (`milos.auth.token` / `milos.auth.email`); logout.
- Backend is the separate Axum server (`rust/`): auth, backup sync, AI streaming proxy, admin, cron daily reports.

## 3. Tasks (core)
- **Quick create**: title only → defaults (today, one later reminder, normal priority, no repeat).
- **More options** (same sheet): importance `NORMAL / NECESSARY / SUPER NECESSARY`; schedule mode **range** (start–end window) or **fixed** (point in time); date; repeat `none / daily / weekly / monthly / custom (every N days|weeks|months)`; **skill/learning** type reuses AddSkillSheet.
- **List**: grouped by date via `DateSectionHeader` (count pill, "Move to Today" rollover action); focus-task row gets accent bar.
- **Task row**: animated done-checkbox (custom painter with burst), title (strikethrough when done), skill-progress chip `📚 Skill: x%`, importance label + time window + repeat suffix, popup menu → Details / Remind tomorrow / **Mark as Failed** / Delete.
- **Task details sheet**: full edit + delete + completion.
- **States**: done, **failed** (feeds dashboard + streaks), overdue (rolls into Today via headers).
- **Archive page**: past/finished tasks in sections, view + restore.
- Persistence: `TaskStore` (SharedPreferences), recurrence → `nextRecurrence()`, failed resets on recurrence.

## 4. Habits & prayers
- **Default habits** (incl. `Reading Quran / Book`) + **custom habits** (`milos.habits.custom`).
- **Prayer tracker**: 5 daily prayers, per-day count (0/1/2 = extra), all-time totals, legacy-bool migration.
- Complete from **Next Up card** (one-tap) or Habits page; "All done" states.
- **Streaks**: `StreakTracker`/`StreakStore`, flame badge + 7-day dots on Today's progress.

## 5. Progress & dashboards
- **Today — Next Up card**: focus task, prayers still at zero, next unfinished habit (all one-tap completable).
- **Today — Progress panel**: completion ring `%` (tasks only — pinned string `0 of 1 done today`), supporting counts, week dots, streak flame; empty variant `Nothing added yet`.
- **Today — Evening close**: finished/slipped/tomorrow's one thing + "Review with Milos" (opens AI chat with a reflection prompt); gentle note footer.
- **Dashboard** (deferred-loaded): AI coach banner, today's metrics (done/total/failed/overdue/%), **7-day consistency bar chart** (CustomPainter), lifestyle highlights, prayers breakdown, **learning & skills** section (steps + effective progress %).

## 6. AI chat
- **Two-phase streaming** (SSE): thinking phase (collapsible thought summary + elapsed seconds) → answer; typing indicator; streaming answer widget.
- **Sessions**: history list, open/rename/delete, new chat; persisted via `ChatStore` (`ChatMessage`/`ChatSession`; thought fields excluded from API context).
- **Task approval panel**: model emits `<<ACTIONS_JSON>>` (inspect / update / delete) → preview rows → apply to TaskStore (validated, normalized-title dedupe).
- **Model selector** with provider **key rotation/failover** (Groq · NVIDIA · Gemini · OpenRouter), per-provider model info.
- Input bar (multiline, send), suggestion chips, empty state, long-press copy.
- Entry points: Milos chip on Today, Evening coach prompt, Dashboard "progress analysis" prompt, `initialPrompt` deep-link.

## 7. Memory
- `MemoryStore` facts: add (normalized dedupe), forget (count), list; **Memory page** cards + empty state; AI can store/recall facts server-side.

## 8. Skills & learning
- `SkillStep` list per skill; `effectiveSkillProgress` %; **Add skill sheet** (title + steps); learning-category tasks carry skill + step progress; surfaced in Dashboard learning section.

## 9. Sync & backup
- `SyncService`: push/pull to server backup, **restore-if-empty**, 10s trailing debounce, sync banner + error copy (`Sign in to synchronize your data.`), "Sync now" in Settings.
- `TaskSyncMerge` reconciliation: `updatedAt` conflicts, **deleted-task tombstones** with timestamps.

## 10. Reminders & notifications
- `ReminderService` (flutter_local_notifications + flutter_timezone): schedule at start time, **hourly repeats** through end (range mode), density rules (normal/necessary → start+end only), foreground response → mark done / snooze, refresh on app resume.

## 11. Settings
- Language switcher (EN/AR), account email, server URL, **daily report toggle + time picker** (`DailyReportService`), Sync now, Clear data, Logout, **Check for updates** (`UpdateService` → GitHub releases, Dart-only), pending-update banner on Today (`MILOS vX available → Settings`).

## 12. Daily report
- Local settings (enabled + HH:MM, timezone) → server cron produces the daily report.

## 13. Internationalization
- Full EN/AR strings on every screen; Arabic weekday/month tables; `MaterialLocalizations` medium dates; RTL mirrored layouts.

---

## Test-pinned contracts (must survive, or tests are updated deliberately)
| Test | Pins |
|---|---|
| widget_test | `Sign in`, `Email`, `Password`, no `Create account`/`Sign up`; `Choose your language` → `العربية` → `اليوم` + `قائمتك فارغة.` + RTL; `Icons.settings_outlined` → `English` → `Today` + `0%`; sync debounce pump(11s) |
| today_page_test | `Leave a little room for the unexpected.`, `Nothing added yet`, `Reading Quran / Book`, `0 of 1 done today`, `All five checked` |
| chat_scroll_test | `buildChatMessageScrollView` exposes exactly **one** ListView; TextField anchored outside |
| improvements_test | pure logic: memory dedupe/forget, chat ACTIONS_JSON, merge/reconcile, skill progress, report settings |

## Out of scope for the app repo
- `rust/` backend (separate deployable; see SERVER_REVIEW.md for its backlog).
- CI (`.github/workflows/ci.yml`): analyze gate, tests, size report — keep running on any rebuild.
