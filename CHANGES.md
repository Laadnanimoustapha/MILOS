# MILOS — Release: Seven daily-flow improvements

This release rewires Today so the app is faster to capture, harder to ignore, and easier to close out. No new packages, assets, fonts, or native configuration were added; all work stays in the existing Dart/Flutter codebase.

## The changes (in priority order)

| Order | Change | Where it lives |
|---|---|---|
| 1 | **Save from title alone.** Creating a task now only needs a name. Default schedule is “one reminder later today,” normal priority, no repeat. Priority, date/time window, repeat, and skill type move behind “More options.” Skill is a type inside the same sheet; `AddSkillSheet` is reused without duplicating its form. | `lib/main.dart` (`_AddTaskSheet`)<br>`lib/add_skill_sheet.dart` (`onBack`) |
| 2 | **One card at the top of Today.** A “Next up” card shows the focus task, prayers still at zero, and the first unfinished habit. Progress now counts tasks, prayers, and habits together. A single Add button replaces the two separate task/skill FABs. | `lib/main.dart` (`_NextUpCard`, `_dayTotal`/`_dayCompleted`, `_ProgressPanel`) |
| 3 | **Default reminders are start + finish.** Normal and necessary tasks get two notifications (start and “have you finished?”). The dense interval cadence is kept only for Super necessary tasks; fixed tasks ping once. | `lib/main.dart`<br>`lib/reminder_service.dart` (`upcomingReminders`)<br>`lib/task.dart` (`reminderIntervalMinutes` removed) |
| 4 | **Smaller retry after failure.** After “Mark as failed,” the app offers “Add retry,” creating a fixed-time task for tomorrow titled `10 min: <title>`. | `lib/main.dart` (`_markFailed`) |
| 5 | **Editable task details.** Task details now lets you change the title, date, and time. Delete and “Mark as failed” stay where they were. Saving reschedules reminders. | `lib/main.dart` (`_TaskDetailsSheetState`) |
| 6 | **Once-per-morning overdue decision.** If overdue tasks exist, Today asks “Move all to today or Drop” once per day before the task list appears. | `lib/main.dart` (`_maybeReviewOverdue`) |
| 7 | **Evening close sent to the coach.** A close card on Today shows finished / slipped / tomorrow’s one thing, with “Review with Milos.” The Arabic empty-chat suggestion chips are filled in. | `lib/main.dart` (`_EveningClose`)<br>`lib/ai_chat_page.dart` (Arabic suggestions) |

## What was removed or simplified

- Removed `Task.reminderIntervalMinutes` getter (replaced by explicit schedule logic in `ReminderService`).
- Removed duplicate “New skill” FAB from Today; skills are now created inside the same capture sheet via category picker.
- Removed priority/date/time/repeat fields from the default create flow; they remain available behind “More options.”

## Size impact

- **Dependencies:** unchanged (5 direct deps: `flutter_local_notifications`, `flutter_timezone`, `shared_preferences`, `timezone`, `cupertino_icons`). No new packages, fonts, images, or native config.
- **Release bundle:** ~52.1 MB → ~20.4 MB (single-ABI release build).
- **Release arm64 APK:** ~19.2 MB → ~19.3 MB (+65 KB).
- Shrinking kept enabled: minify, shrinkResources, obfuscate, split-debug-info, tree-shake-icons, split-per-abi.

## Verification

- `flutter analyze --no-pub` — clean
- `flutter test --no-pub` — 8 tests pass (5 original + 3 new covering reminder density, editable title/date/time, and retry creation)

## Admin page — AI model type filter (`admin_create_user.html`)

Added to the **AI Models & Icons** tab so admins can filter models by capability:

- Eight new filter pills: **Text**, **Embedding**, **Image**, **Audio**, **Video**, **Code**, **Reasoning**, **Multimodal** (alongside the existing provider filters).
- `activeModelType` state + `setModelType(type, btn)` function that narrows the model list.
- `renderModelsList()` now applies both provider and type filters together.
- The "Add Custom / New Model" form includes a type dropdown (Text / Embedding / Image / Audio / Video / Code / Reasoning / Multimodal), defaulting to `text`.
- Models added from the provider catalog default to type `text`.
- Existing models without a `type` field default to `text` so cached configs keep working.

## Admin page — filter live provider catalog by type

Added type filter pills (All Types / Text / Embedding / Image / Audio / Video / Code / Reasoning / Multimodal) directly on the **Live Models from Groq (and other providers)** catalog card so admins can narrow the server-fetched model list before adding models to MILOS:

- `activeCatalogType` state + `setCatalogType(type, btn)` function.
- `renderProviderCatalog()` filters by both the text search input and the selected type.
- Provider catalog models default to `text` type when fetched from the server (they carry no type field).
- Switching providers resets the type filter to "All Types".
- Models fetched from the provider catalog are auto-categorized by name/ID: `embed` → embedding; `image`/`dall-e`/`midjourney`/`stable-diffusion`/`flux`/`imagen` → image; `tts`/`speech`/`whisper`/`audio` → audio; `video`/`sora`/`runway`/`pika` → video; `code`/`coder`/`code-llama` → code; `reason`/`o1`/`r1`/`deepseek-r` → reasoning; `vision`/`vlm`/`claude-3`/`gemini-1.5`/`gpt-4o` → multimodal; everything else → text.
- When adding a model from the catalog to MILOS, its detected type is preserved.
- The local model filter bar and the add-model dropdown include all types: Text, Embedding, Image, Audio, Video, Code, Reasoning, Multimodal.


