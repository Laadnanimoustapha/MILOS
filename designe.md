# NIMOS — Design specification (Phase 1)

Source of truth for the from-scratch rebuild. Derived from the owner-selected
direction mockup: `design/nimos-direction-a.jpg` (calm / editorial / stationery).

## Character

Quiet productivity. The screen should feel like good paper: warm, flat, airy.
Hierarchy comes from **whitespace, hairlines and typography** — never from
shadows, floating cards or saturated color.

## Palette (tokens in `app_theme.dart`)

| Token | Value | Role |
|---|---|---|
| `kPaper` | `#F7F6F1` | warm canvas, app background |
| `kInk` | `#3B403A` | primary text, dark surfaces |
| `kMuted` | `#8C918A` | secondary text, display numerals |
| `kTeal` (sage) | `#7FA695` | the ONE accent: labels, ring, selected nav, focus |
| `kTealPressed` | `#6B9181` | pressed sage |
| `kTealSoft` | `#EAF1ED` | sage tint (badges, checked states) |
| `kBorder` | `#E4E3DC` | hairlines (1px) — the primary separator |
| `kWhite` | `#FFFFFF` | interactive surfaces only (sheets, dialogs, fields) |
| `kDanger` / `kOrange` / `kSky` | unchanged | functional states only |

Rule: **sage is the only decorative color.** Everything else is paper, ink, gray.

## Typography (system sans, no bundled fonts)

- **Overline**: 11–12px, `w500`, letterSpacing 1.8–2, UPPERCASE — used for
  section labels (`TODAY`, `FOCUS`, `TASKS`, dates). Sage for content sections,
  ink for page chrome.
- **Display**: 40px, `w400` (NOT bold), letterSpacing −1, color `kMuted` —
  big quiet numerals/phrases ("2 of 6 tasks").
- **Page title**: 24px `w500`. **Section title**: 15px `w600`.
- **Body/task**: 15–16px `w400`, `kInk`. **Caption**: 13px `kMuted`.
- Weight contrast is LOW: calm comes from size and color, not boldness.

## Shape & depth

- **No shadows** on content (tokens kept only for transient overlays).
- Separators are **1px hairlines** (`kBorder`), full-bleed inside sections.
- Radii are SMALL: controls 10, cards 14, sheets 24, pills only where a
  capsule genuinely helps (checkbox rings, chips).
- Cards sit **on the paper** (paper fill + hairline), never white floating
  tiles. White is reserved for fields/sheets/dialogs.

## Components

- **Section header**: sage UPPERCASE tracked label, no bars or dashes.
- **Checkboxes**: thin outline circles (1.5px), sage fill when checked.
- **Progress**: thin ring (track hairline, arc sage, no caps), light numeral.
- **Bottom nav**: flat bar, top hairline, icon + uppercase-tracked label;
  selected = sage icon + sage label, **no pill indicator**.
- **FAB**: flat sage circle, no elevation.
- **Buttons**: small radius (10), sage fill `w600`, or hairline outline.
- **Inputs**: white fill, hairline border radius 10, sage focus ring.
- **Empty states**: hairline circle + outline sage glyph, quiet copy.

## Information architecture (unch FEATURE_MAP)

Kept from `FEATURE_MAP.md`: tabs Tasks · Habits · Dashboard, Next Up, progress
panel, evening close, AI chat entry, archive, settings, language/RTL. The
mockup's labels are stylistic examples only — actual strings stay as pinned by
tests (`Today`, `0%`, `Choose your language`, …).

## Rebuild order (progressive)

1. ✅ Design tokens + theme + shared kit (this phase)
2. Today (header, Next Up, progress, list, nav)
3. Tasks (rows, sheets, archive) · Habits · Dashboard
4. Chat · Memory · Settings · Login/Language
