# Connect your AI app to MILOS (MCP)

Your phone's AI app (Claude, ChatGPT, Cursor, ...) can see and manage your
MILOS tasks and skills through the MCP endpoint:

```
https://milos-mustapha-laadnanis-projects.vercel.app/api/mcp
```

(Use your own deployment host if it differs — the same path `/api/mcp`.)

## Step 1 — Create an API key (recommended)

API keys are permanent until you revoke them — create once, no renewing.

1. Open the MILOS app and go to **Settings**.
2. Scroll to **API keys**.
3. Tap **Create API key**, give it a name (e.g. `Claude`), tap **Create**.
4. **Copy the key now** — it is shown only once. It looks like
   `milos_pat_1a2b3c4d5e6f_...`.

You can revoke the key at any time from the same settings section.

### Alternative: short-lived JWT (30 days)

If you cannot open the app, get a30-day token with your account:

```bash
curl -X POST https://milos-mustapha-laadnanis-projects.vercel.app/api/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"you@example.com","password":"your-password"}'
```

Response: `{"token":"...","email":"..."}` — valid for30 days, then renew by
repeating this call.

## Step 2 — Add the connector in your AI app

| App | Where |
|---| ---|
| **Claude** (phone/desktop) | Settings → Connectors → Add custom connector |
| **Claude Code** | `claude mcp add --transport http milos <URL> --header "Authorization: Bearer <KEY>"` |
| **ChatGPT** | Settings → Connectors → Create connector |
| **Cursor** | `.cursor/mcp.json` (below) |

- **URL:** `https://milos-mustapha-laadnanis-projects.vercel.app/api/mcp`
- **Sign-in / key:** paste the API key from Step 1.
  - In Claude's connector form choose **API key** as the sign-in method and
    **Send as: Authorization: Bearer** — paste **just the key** (Claude adds
    the word `Bearer` itself).
  - The server accepts both `Authorization: Bearer milos_pat_...` and
    `Authorization: Bearer <JWT>`.

Cursor `mcp.json`:

```json
{
  "mcpServers": {
    "milos": {
      "url": "https://milos-mustapha-laadnanis-projects.vercel.app/api/mcp",
      "headers": { "Authorization": "Bearer <YOUR_KEY>" }
    }
  }
}
```

## Step 3 — Use it

Just talk to your AI app:

- "What's on my plate today?"
- "Show everything I completed this week"
- "Add a task: call the dentist tomorrow at10 in the morning, important"
- "Mark task12 done"
- "Push the meeting to4 pm"
- "Delete task7"
- "Show my Spanish skill and check off the second step"
- "How's my streak?"

## Tools

| Tool | What it does |
|---| ---|
| `milos_today` | Pending tasks for a day (default today) + done/failed/pending counts |
| `milos_list_tasks` | Filter by status (`pending`/`done`/`failed`/`overdue`/`all`), date, category |
| `milos_list_archive` | Completed/failed tasks — whole archive or one day (`date`) |
| `milos_list_skills` | Skills with milestone steps and progress % |
| `milos_get_progress` | Streak, week history, prayers, custom streaks/habits |
| `milos_create_task` | Create a task — or a skill with `category: "learning"` |
| `milos_update_task` | Edit any field (title, time, importance, steps, skill steps, ...) |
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
- API keys only open the MCP endpoint — they cannot delete your backup or
  reach admin routes. Keep them private; revoke and recreate if a key leaks.

## Troubleshooting

- `401 Invalid or revoked API key` — the key was revoked or mistyped; create
  a new one in Settings → API keys.
- `401 Invalid or expired token` — you are using a JWT from Step 1's
  alternative; get a fresh one.
- `404` on the URL — the backend must be redeployed with this feature.
- Connector says "streamable HTTP unsupported" — the header must be sent as
  `Authorization: Bearer ...` (with the word `Bearer`).
