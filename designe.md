# MILOS — Design specification (fresh start, direction 2)

Source of truth for the from-scratch rebuild. Owner-selected mockup:
`design/direction2-c.jpg` — **bold editorial / graphic**.

## Character

Confident and graphic. Warm cream canvas, ink-black panels, ONE vivid teal,
amber as the spark. Hierarchy comes from **oversized bold type, color blocks
and thick dividers** — flat, high-contrast, no shadows, no washed-out grays.

## Palette (tokens in `app_theme.dart`)

| Token | Value | Role |
|---|---|---|
| `kPaper` | `#F5F2E9` | warm cream canvas |
| `kInk` | `#141414` | near-black: headlines, panels, strong text |
| `kCard` | `#1E1E1E` | cards inside ink panels |
| `kTeal` | `#18BFAE` | THE accent: checks, arcs, FAB, links, spans |
| `kTealDeep` | `#0E3B37` | dark teal pill backgrounds |
| `kTealPressed` | `#12A496` | pressed teal |
| `kTealSoft` | `#D9F5F2` | light teal tint on cream |
| `kAmber` | `#E8951E` | secondary spark: numbers, triangles, pills |
| `kAmberDeep` | `#4A3410` | dark amber pill backgrounds |
| `kMuted` | `#6F6B63` | warm gray text on cream |
| `kOnDark` | `#A8A8A8` | muted text on ink |
| `kWhite` | `#FFFFFF` | titles on ink, input fills |
| `kBorder` | `#E2DDD0` | cream hairlines |
| `kDanger` / `kDangerDeep` | `#E74C3C` / `#4A1713` | destructive only |

Rule: **teal is the hero, amber is the spark** — nothing else is colorful.

## Typography (system sans, very bold)

- **Display**: 46px `w800`, letterSpacing −1.5, ink — the giant "Today".
- **Stat**: 34px `w800` — big numerals (72%, 18, 13).
- **Headline**: 22px `w800` — panel titles ("Your Tasks") in white on ink.
- **Section label**: 12px `w700`, letterSpacing 1.6, UPPERCASE — micro labels
  (`TOTAL TASKS`, `MON, APR 28`).
- **Body**: 15px `w500`. **Caption**: 13px `w500` muted.
- Weight is the voice: `w700`–`w800` everywhere it matters.

## Shape & depth

- **Flat** — contrast does the work: ink panel on cream, never shadows.
- Dark sections = **ink panels with big radius (20–28)**; task cards inside =
  `kCard` (16 radius).
- Decorative geometry: **teal circles, amber triangles, ink blocks** bleeding
  off the top-right of headers.
- Thick teal divider bars above bottom nav; pill badges fully rounded.

## Components

- **Header**: cream, uppercase date, giant "Today", tagline with a **teal bold
  span** ("good day."), decorative shapes top-right.
- **Progress**: thick ring (teal arc, ink track) + stat rows separated by
  hairlines (big number + uppercase micro-label).
- **Section**: full-bleed **ink panel**, white bold title + teal "See All".
- **Task row**: `kCard`, teal check circle (ink checkmark), white bold title,
  muted subtitle, status pill (`kTealDeep`/`kAmberDeep` bg + tint text), due
  time.
- **FAB**: teal circle, **ink plus**, no elevation.
- **Bottom nav**: cream, thick teal top bar; selected = ink bold, else muted.
- **Buttons**: teal fill with **ink bold text** (the signature combo).

## Information architecture

Unchanged from `FEATURE_MAP.md`: tabs Tasks · Habits · Dashboard, Next Up,
progress, evening close, AI chat, archive, settings, language/RTL, reminders.

## Rebuild order

1. ✅ Tokens + theme + designed placeholder shell
2. Today → tasks → habits → dashboard → chat → settings/login
