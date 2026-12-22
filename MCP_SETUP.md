# Connect your AI app to MILOS (MCP)

Your phone's AI app (Claude, ChatGPT, Cursor, …) can see and manage your MILOS
tasks and skills through the MCP endpoint:

```
https://milos-mustapha-laadnanis-projects.vercel.app/api/mcp
```

(Use your own deployment host if it differs — the same path `/api/mcp`.)

## Step 1 — Get a token

The endpoint uses the same JWT as the MILOS API. Get one with your MILOS
account (the account you sign into the app with):

```bash
curl -X POST https://milos-mustapha-laadnanis-projects.vercel.app/api/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"you@example.com","password":"your-password"}'
```

Response: `{"token":"…","email":"…"}` — keep the token; it is valid for30 days.

## Step 2 — Add the connector in your AI app

| App | Where |
|---|---|
| **Claude** (phone/desktop) | Settings → Connectors → Add custom connector → enter the URL below |
| **Claude Code** | `claude mcp add --transport http milos https://milos-mustapha-laadnanis-projects.vercel.app/api/mcp --header "Authorization: Bearer <token>"` |
| **ChatGPT** | Settings → Connectors → Create connector |
| **Cursor** | `.cursor/mcp.json` → `{"mcpServers":{"milos":{"url":"…/api/mcp","headers":{"Authorization":"Bearer <token>"}}}}` |

- **URL:** `https://milos-mustapha-laadnanis-projects.vercel.app/api/mcp`
- **Header:** `Authorization: Bearer <your token>`

## Step 3 — Use it

Just talk to your AI app:

- *"What's on my plate today?"* → `milos_today`
- *"Show everything I completed this week"* → `milos_list_archive`
- *"Add a task: call the dentist tomorrow at10 in the morning, important"* → `milos_create_task`
- *"Mark task12 done"* → `milos_complete_task`
- *"Push the meeting to4 pm"* → `milos_update_task`
- *"Delete task7"* → `milos_delete_task`
- *"Show my Spanish skill and check off the second step"* → `milos_list_skills` + `milos_update_task`
- *"How's my streak?"* → `milos_get_progress`

## Tools

| Tool | What it does |
|---|---|
| `milos_today` | Pending tasks for a day (default today) + done/failed/pending counts |
| `milos_list_tasks` | Filter by status (`pending`/`done`/`failed`/`overdue`/`all`), date, category |
| `milos_list_archive` | Completed/failed tasks — whole archive or one day (`date`) |
| `milos_list_skills` | Skills with milestone steps and progress % |
| `milos_get_progress` | Streak, week history, prayers, custom streaks/habits |
| `milos_create_task` | Create a task — or a skill with `category: "learning"` |
| `milos_update_task` | Edit any field (title, time, importance, steps, skill steps, …) |
| `milos_complete_task` | Mark done / undo |
| `milos_delete_task` | Soft-delete with tombstone (vanishes from the app too) |

Notes:

- **Times are UTC.** Dates use `YYYY-MM-DD`, timestamps RFC3339
  (e.g. `2026-12-22T18:30:00Z`). Say times in your timezone in chat and the
  model will convert.
- **Importance:** say `normal`, `important`, or `high`.
- **Skills are tasks** with `category: "learning"` — same id space, same tools.
- Changes appear in the app after its next sync (opening the app or any edit
  triggers it), and both sides merge without clobbering each other.

## Troubleshooting

- `401 Invalid or expired token` — get a fresh token (Step 1).
- `404` on the URL — the backend must be redeployed with this feature.
- Connector says "streamable HTTP unsupported" — make sure the header is
  `Authorization: Bearer …` (with the word `Bearer`).
