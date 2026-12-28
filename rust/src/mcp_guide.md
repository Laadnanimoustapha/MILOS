# MILOS MCP guide

MILOS is a personal task and skill manager. Tasks and skills share one id space.
A skill is a task with `category: "learning"`, so every tool works on both.

## General rules

- Times are UTC. Dates are `YYYY-MM-DD`. Timestamps are RFC3339, for example `2026-12-22T18:30:00Z`.
- When the user speaks in their own timezone, convert to UTC before calling a tool. If you do not know their timezone, ask once.
- Task ids are integers. Find them with `milos_today`, `milos_list_tasks` or `milos_search` before editing or deleting.
- Deleting is permanent from the user's point of view. Confirm with the user before calling `milos_delete_task`.
- Importance values: `normal`, `important`, `high`. (`necessary` and `superNecessary` are also accepted.)
- Changes appear in the MILOS app after its next sync, and the app merges them without losing its own edits.

## Recommended first call

Call `milos_today` for the overview. Use `milos_get_progress` for streaks and habits.

## Read tools

### milos_today
Agenda for one day. Returns `date`, `counts` (`pending`, `done`, `failed`) and the pending `tasks` sorted oldest first.
- `date` (optional, `YYYY-MM-DD`): defaults to today (UTC).

### milos_list_tasks
Filtered task list, sorted oldest first.
- `status`: `pending` (default), `done`, `failed`, `overdue`, `all`. `overdue` means pending tasks scheduled before today.
- `date` (optional): only tasks scheduled on that day.
- `category`: `regular` (default) or `learning`.
- `limit` (optional): default 50, maximum 200.

### milos_list_archive
Completed and failed tasks, like the app's Archive screen. Sorted newest first.
- `include`: `all` (default), `done` or `failed`.
- `date` (optional): only that day.
- `limit` (optional): default 50.

### milos_list_skills
Skills with their milestone steps, progress percent, schedule and status.
- `include_done` (optional, default true).
- `limit` (optional, default 50).

### milos_get_progress
Daily streak, week history, prayer counts by day, custom streaks and custom habits. Takes no arguments.

### milos_get_daily_report
The daily report for one day: completed, failed and missed tasks, habits, prayers and streak.
Returns the stored report text (`stored_report`, null if none was saved) and a fresh summary (`live_report`).
- `date` (optional): defaults to today (UTC).

### milos_get_task
Full details of one task or skill, including steps, skill steps, flags and schedule.
- `id` (required).

### milos_search
Text search across task titles, steps and skill step titles. Case-insensitive.
- `query` (required).
- `include_archive` (optional, default true). Set false to search only open tasks.
- `limit` (optional, default 50).

### milos_stats
Totals for tasks scheduled in a date range (inclusive): `total`, `done`, `failed`, `pending`, `completion_percent`, and a split between `regular` and `learning`.
- `from` and `to` (optional, `YYYY-MM-DD`). Default: the last 7 days ending today. Maximum range: 366 days.

## Write tools

### milos_create_task
Creates a task, or a skill when `category` is `learning`.
- `title` (required, 1 to 500 characters).
- `remind_at` (optional): when it starts. Default: now. This decides which day it shows in Today.
- `remind_until` (optional): end time. Default: one hour after `remind_at`.
- `importance` (optional): `normal`, `important`, `high`.
- `repeat` (optional): `none`, `daily`, `weekly`, `monthly`, `custom`.
- `custom_repeat_every` and `custom_repeat_unit` (for `custom`): unit is `days`, `weeks` or `months`.
- `category` (optional): `regular` or `learning`.
- `steps` (optional): array of strings, for a regular task checklist.
- `skill_steps` (optional, for skills): array of `{title, date?, done?}`.
- `skill_progress` (optional, 0 to 100). Calculated from `skill_steps` when omitted.
- `in_progress` (optional boolean), `nudge` and `finish_nudge` (optional text).

### milos_update_task
Changes only the fields you send. Everything else stays the same.
- `id` (required).
- Any of: `title`, `remind_at`, `remind_until`, `importance`, `repeat`, `custom_repeat_every`, `custom_repeat_unit`, `schedule_mode` (`range` or `fixed`), `super_reminder_interval_minutes`, `category`, `done`, `failed`, `in_progress`, `steps`, `completed_steps` (array of step indexes), `skill_steps`, `skill_progress`, `nudge`, `finish_nudge`.
- Setting `done: true` also clears `failed` and `in_progress`.
- When `skill_steps` is sent without `skill_progress`, the progress percent is recalculated.

### milos_complete_task
Marks a task done, or undoes it.
- `id` (required).
- `done` (optional, default true). `false` undoes completion.

### milos_bulk_complete
Marks several tasks or skills done (or undone) in one call.
- `ids` (required): array of up to 100 ids.
- `done` (optional, default true).
- The result lists `updated` ids and `errors` for unknown or deleted ids.

### milos_reschedule_overdue
Moves pending tasks to a new day and keeps their time of day. Use it for catch-up planning.
- `to_date` (required): `YYYY-MM-DD`, today or later.
- `ids` (optional): move exactly these pending tasks. Without it, every pending task scheduled before today is moved.
- Completed and failed tasks are never moved. The result lists `moved` and `not_moved_ids`.

### milos_delete_task
Deletes a task or skill. This is a soft delete: it disappears from the app too.
- `id` (required).

## Typical requests

- "What's on my plate today?": `milos_today`.
- "What did I finish this week?": `milos_stats` with the default range, then `milos_list_archive` with `include: "done"`.
- "Add a task: call the dentist tomorrow at 10, important": `milos_create_task` with `title`, `remind_at` (tomorrow 10:00 in UTC) and `importance: "important"`.
- "Mark tasks 4, 5 and 9 done": `milos_bulk_complete` with `ids: [4, 5, 9]`.
- "I missed yesterday, move everything to today": `milos_reschedule_overdue` with `to_date` set to today.
- "Show my Spanish skill": `milos_search` with `query: "Spanish"`, then `milos_get_task` for the id you need.
- "How's my streak?": `milos_get_progress`.
