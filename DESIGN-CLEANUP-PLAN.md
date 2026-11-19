# Design cleanup plan: no more one-off values

Status: applied (see "What changed from the plan" at the end). After the design-system pass (`DESIGN.md`), about 70 raw numbers remain in
the UI code. This plan names, snaps or removes every one of them, then adds a check so new ones can't creep in.

Visible shift key: **none**, **<1pt**, **1–2pt**, **more**.

## 1. Arithmetic on tokens ("token + 4") — 10

Where: the search line and the Trash/Inbox tab lines above the cards, the reply actions under an email, the
sign-in screen's top, Settings' content top and its close button, the card avatar's gap.

Fix: give each sum its own name in `Theme` (e.g. `searchLineInset`, `tabsLineInset`, `replyActionsTop`,
`settingsCloseInset`), defined once from the tokens it's built on. Same numbers.

Shift: **none**.

## 2. Negative paddings — 6

Where: under every Settings section heading (4 × "pull the caption up 8"), the composer's format-bar hit area (-10),
the envelope badge's knock-out ring (-1), the swatch row's edge correction (-2.5).

Fix: structural. The Settings heading gets a smaller bottom gap of its own so captions no longer pull up; the
format bar uses `contentShape` with an inset instead of negative padding; the swatch correction becomes part of the
swatch component (its colour starts at its frame edge, with the ring drawn outside); the badge ring becomes a
named stroke.

Shift: **none** (Settings headings, composer, Accounts).

## 3. Optical nudges — 7

Where: the n/p focus dot beside a sender (x −13), the "blocked" envelope badge (3, 3), the swatch inset (3.5), the
swatch ring (1.25pt), the refresh shimmer's height (1.5), the Settings layout preview's inner offsets.

Fix: derive from layout. The focus dot sits halfway into the margin left of the sender (like the unread dot's
rule); the badge is aligned to the envelope's bottom-trailing corner by alignment, not offset; the ring and shimmer
become `Line.ring` (1.25) and `Line.shimmer` (1.5).

Shift: focus dot **<1pt** (open email); others **none**.

## 4. Odd paddings and stack spacings off the 4pt rhythm — 9

Where: the side padding of the Trash card, the Mark Spam menu and Remove account (22), the gap between a sender's
name and their "to …" line in an open email and on cards (3, two places), the Settings layout preview's rows (5),
the gap between a QuietCheck circle and its label (7).

Fix: snap. 22 → `Space.xxl` (24); 3 → `Space.xs` (4); 5 → `Space.xs` (4); 7 → `Space.sm` (6).

Shift: popups **1–2pt** wider inside (Trash card, Mark Spam, Remove account); open email header and cards **1pt**
looser between name and subject; Settings checkboxes **1pt** tighter; layout preview **1pt**.

## 5. Small fixed sizes — 12

Where: dots (focus dot 5, sidebar account dot 6, Settings account dot 8, unread dot 7), the Mark Spam menu's row
height (32) and width, the Trash and Remove cards' widths (420 / 340), Settings control heights (24, 26), the
composer's link field width (180), the From picker's column (22), the sign-in column (300), the tag-icon column (20).

Fix: dots become two sizes, `Dot.small` 6 (focus, sidebar) and `Dot.mark` 7 (unread, Settings account). Heights
become `Control.height` 24 and `Control.rowHeight` 32 (used 3+ times). Widths each get a name (`Popup.width`,
`Popup.compactWidth`, `Composer.linkFieldWidth`, `SignIn.columnWidth`).

Shift: focus dot **1pt** bigger (open email); Settings account dot **1pt** smaller (Accounts); the rest **none**.

## 6. Radii — 3

Where: the Mark Spam menu's row highlight (8), the Settings layout preview's frame (10) and its mini cards (3).

Fix: 8 → `Radius.pill` (same value); the preview's 10 → `Radius.card` (12); 3 → a named `Radius.thumb`.

Shift: layout preview **<1pt**; others **none**.

## 7. Opacities — 9

Where: Draft marker (0.9), hover fills (0.6), the refresh shimmer (0.45), the layout preview's bars (0.14, 0.28),
the swatch ring (0.5), the hit-testing fill (0.001).

Fix: name them in `Palette`'s neighbourhood (`Tone.subtle`, `Tone.hoverFill`, `Tone.hitTarget`…); the 0.001 becomes
`Tone.invisibleHitArea` with a comment (it keeps a transparent area clickable).

Shift: **none**.

## 8. Type outside the scale — 2

Where: the composer's bold "B" button (Geist 12 bold), the Remove account card's question (Source Serif 17).

Fix: "B" → `TypeScale.captionBold`; the question uses the same reading-serif size as the Trash card's question
(the body size), so both popups match.

Shift: Remove account question **<1pt** at the default text size (it then follows Text size like the Trash card).

## 9. Values that must stay (named and documented, not changed) — about 12

- Traffic-light alignment (`trafficLightCenterY` and the panel's top) is measured from the window at runtime, so it
  stays computed; the 16pt it settles on becomes `Chrome.trafficLightLine`, used by the gear's mirror rule.
- Zero-size sentinels (`frame(height: 0)` scroll-offset reader, the 1pt "load more" trigger, hidden Esc catchers)
  become `Sentinel.zero` / `Sentinel.trigger`, documented as not visual.
- The Settings layout preview draws a miniature of the window; its proportions become a `LayoutPreview` set of
  named ratios.
- Debug-only probes (`LayoutProbe`) are excluded from the rule.
- Window and pane minimums already live in `PaneLayout`; they stay there.

## End state and the check

- Zero unnamed numbers in `LoveLetter/UI` view code: every number is a token (`Space`, `Radius`, `Line`,
  `TypeScale`, `Glyph`, `Dot`, `Control`, `Tone`) or a named `Theme` / `PaneLayout` constant.
- A build step, `scripts/lint-design.sh`, scans the UI files (not the token files, not `LayoutProbe`) for raw
  numbers in layout modifiers (`padding`, `spacing`, `frame`, `offset`, `cornerRadius`, `opacity`, `lineWidth`,
  `font(size:)`) and fails the build if it finds one. A deliberate exception needs a `// design: <reason>`
  comment on the line, so every exception is visible and explained.
- `DESIGN.md` gains the new token groups.

## Screens that would visibly move

- Trash card, Mark Spam menu, Remove account card: 2pt more side padding.
- Open email header and thread cards: name-to-subject gap 1pt looser; focus dot 1pt bigger.
- Settings: checkbox label gap 1pt tighter; account dot 1pt smaller; layout preview under 1pt.
- Everything else: no visible change.

## What changed from the plan

- The n/p focus dot keeps its place: `focusDotInset` (13) is a named constant rather than a derived position, so it
  doesn't move. The blocked-envelope badge likewise keeps a named outset rather than alignment alone.
- A collapsed message's unread mark (5pt, not in the inventory) joins `Dot.small` 6: 1pt bigger in conversations.
- Settings' layout preview: its frame radius goes 10 → 12 and its text offset 5 → 4, as planned; all its other
  proportions are named in `LayoutPreview`.
- The swatch row is rebuilt so the colour starts at its frame and the ring sits outside it; the row lines up with
  the address's first letter through `textInkInset` (Geist's 1pt side bearing), measured by the Accounts test.
- `Theme.swift`'s own small view helpers aren't linted: it is the file where values are named.
- To let the lint read the sources, the app target runs build scripts without the script sandbox.
