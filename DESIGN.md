# LoveLetter design system

LoveLetter is a mail app for reading. Everything here serves that: warm paper, generous type, quiet chrome, and
motion that flows instead of snapping. This file is the reference for every visual decision; the values live in
code (`LoveLetter/UI/Theme.swift` and `LoveLetter/UI/DesignSystem/`), so change them there and keep this in step.

## Principles

0. **Design like a premium designer who loves minimalism** (the standing rule for every decision). Fewer elements;
   a clear hierarchy (one main thing per view); every control obviously usable; secondary actions revealed when
   they're needed (on hover, never loud at rest); a generous, even rhythm; nothing decorative.
1. **Reading first.** The email is the page. Chrome stays muted until it's needed; text gets the space.
2. **Warm paper.** Cream, sepia and warm dark tones, never pure white or grey. A faint paper grain over everything.
3. **No shadows.** Surfaces separate by tone and by space. Popups soften the window behind them (tint plus blur),
   they don't float on a shadow.
4. **Open layout, few lines.** Space does the grouping. When a line is truly needed it is one hairline in the warm
   outline colour (a settings group, a popup's edge, the rule between List rows).
5. **Flowy motion.** Every visual change animates, with springs and smooth curves, and every animation respects
   Reduce Motion (it falls back to a short fade).
6. **One way to say a thing.** New mail is a dot plus a bolder title, nothing else. Destructive actions ask once,
   on a centred card. Undo is offered for anything that moves mail.

## Colour

All colours come from `Palette` (`Theme.swift`), made from the Text size panel's Warmth (0 to 24) and Dark Mode.
Light interpolates cream to sepia; dark interpolates neutral to warm.

**Warmed newsletters** (designed email on its sheet; "Warm up newsletters", with "See original" per email): a multiply
tint 80% of the way from white to the light paper's card tone (`htmlWarmStrength`), then sepia 0.14–0.26 and saturation
0.82–0.72 following Warmth, contrast 0.93, brightness 1.01. The sheet's white lands a touch lighter than the paper:
#F5F2E8 / #F4F1E3 / #F3EEDD at Warmth 0 / 8 / 24, against paper #F4EEE2 / #F0E7D6 / #E9DABF.

| Stop | Background | Text | Muted | Line |
|---|---|---|---|---|
| Light, cream (warmth 0) | `#F4EEE2` | `#2E2922` | `#8C8273` | `#E4DACA` |
| Light, sepia (warmth 24) | `#E9DABF` | `#3A2E21` | `#85725A` | `#D6C3A2` |
| Dark, neutral | `#1C1B19` | `#DFDAD2` | `#8C8780` | `#32302D` |
| Dark, warm | `#1D1711` | `#EBD3AC` | `#957F63` | `#3B2F23` |

Derived surfaces (all from those): `card` (background lifted a step), `cardHover`, `cardSelected` (one more
step), `outline` (the hairline colour), `scrim` (behind popups), `navTint` (tag and pill fills), `paper` (the
email's sheet), `highlight` (selection), `star` (honey), `alert` (warm red, for Delete and drafts).

**Account colours** (`Theme.accountColors`): the new-mail dot and the account's mark in the sidebar and Settings.
Chosen per account in Settings › Accounts, assigned in this order by default. Closest pair is ΔE2000 22 (light) /
21 (dark); all at least 27 from the page.

| Name | Light | Dark |
|---|---|---|
| Honey | `#C99A2E` | `#DDB04A` |
| Terracotta | `#B4473A` | `#D06455` |
| Sage | `#6E9459` | `#8CB077` |
| Blue | `#3B6FC4` | `#6C98E4` |
| Plum | `#8B4A8F` | `#B574B8` |
| Rose | `#DE9DB0` | `#ECB4C4` |
| Teal | `#2B8C8C` | `#4AABAA` |
| Ink | `#3B3936` | `#D4CCBF` |

**Avatars** (`Theme.avatarTan`): one soft oat for everyone, `#AE9A84` light / `#7A6A59` dark, white bold initials.
No per-sender colours.

## Type

| Role | Face | Size | Weight |
|---|---|---|---|
| Email body | Source Serif 4 | 14 to 26 (Text size; default 17) | 375 |
| Subject (open email) | Source Serif 4 | body × 1.5 | 400 |
| Mailbox heading / tabs | Source Serif 4 | subject × 0.85 (inactive tab × 0.7) | 400 |
| List title | Source Serif 4 | 15, fixed | 400; **600 when unread** |
| UI text (`TypeScale.ui`) | SF Pro | 13 | regular / medium |
| Caption (`TypeScale.caption`) | SF Pro | 12 | regular |
| Small (`TypeScale.small`) | SF Pro | 11 | regular |
| Tag (`TypeScale.tag`) | SF Pro | 10 | medium |

Body line height is 1.4×; display type (the open email's subject) 1.14× (`readingSubjectLineHeight`). **Display
tracking** (`Theme.displayTracking(size)`): serif type tightens with size, none at 15pt (list titles, body), −0.5% at
the 19pt headings and tabs, −1.2% at the ~40pt subject and beyond. Source Serif's optical size axis follows the point size (8 to 60). The
serif is for reading and headings; SF Pro (the system font) is for everything you operate. These are the only two
families: nothing else is bundled or used.

## Spacing (`Space`)

A 4pt rhythm with 2pt half-steps for tight optical spacing:
`none 0 · hair 1 · xxs 2 · xs 4 · sm 6 · s 8 · ms 10 · m 12 · ml 14 · l 16 · lx 18 · xl 20 · xxl 24 · x3l 28 · x4l 32`.

Larger layout measures are named in `Theme` and `PaneLayout`: reading column 620 wide, reading margins that grow
with the window, list widths 280 to 360, sidebar 210, rows 8 apart in the side-by-side list, List row 48 high, toast 30 high.

## The Assistant (a contents page)

The Assistant (sidebar, above Inbox) is one centred page in the reading serif, set like an old book's contents:
ASSISTANT in spaced small caps (`smallCapsTracking` 0.16 of the size; Source Serif 4's own small caps) over a short
hairline rule (`assistantRuleWidth` 48); TODAY, TOMORROW and UPCOMING as centred spaced-caps headings
(`assistantSectionScale`); kinds of mail as smaller muted lead-ins (`assistantChapterScale`). Each kind is one
justified paragraph of short phrases joined by em dashes, ending in dotted leaders to its count; dated items are
contents lines with leaders to their time or date. Leaders: 1.5pt dots every 6pt (`leaderDotSize`,
`leaderDotSpacing`), flush right so they line up down the page, at least 24pt long (`leaderMinWidth`). A phrase
opens its email; on hover it gets a quiet muted underline.

## Sizes, tones and widths

- `Dot.small` 6 (n/p focus mark, sidebar account mark, a collapsed message's unread mark), `Dot.mark` 7 (new-mail
  dot, Settings' account dot); the new-mail dot shrinks to `Dot.collapsedScale` 0.3 as it fades.
- `Control.height` 24 (segmented choices, chips), `Control.segmentRow` 26, `Control.iconBox` 28, `Control.rowHeight`
  32 (menu rows, attachment pills).
- `Tone` (opacities): `marker` 0.9, `tintRest` 0.85, `pressed` 0.7, `hoverFill` 0.6, `ring` 0.5, `shimmer` 0.45,
  `disabled` 0.45, `previewBarStrong` 0.28, `previewBar` 0.14, `invisibleHitArea` 0.001 (not visual: keeps a clear
  area clickable).
- `Width`: `popupCompact` 340 (Remove account; other popups use `Theme.popupWidth` 420), `column` 300 (sign-in,
  floating reading settings), `linkField` 180, `fieldLabel` 22, `menuIcon` 20.
- Named sums live in `Theme` beside what they're built from (`searchLineInset`, `trashLineInset`, `tabsLineInset`,
  `replyActionsTopSpacing`, `settingsTopInset`, `cardAvatarTrailing`, `listStarHitWidth`, `headerControlsGap`…), and
  measured optical values are named too (`focusDotInset`, `badgeOutset`, the corner icons' ink insets).

## The columns' grid

Under the icon row (traffic lights' centre line: sidebar toggle, compose, Aa, star / archive / trash), every column
has the same **header band** (`.headerBand(bodySize:)`): the sidebar's account picker, the list's Inbox / Pitches
tabs or mailbox name, and the email's subject all put their first baseline on one line, the subject's
(`Theme.headerBaselineInBand`). The band ends on the **content line** (`Theme.headerBandHeight`): the first mailbox,
the first card or List row, and the first message's avatar all start there. Both follow the text size. A subject
that wraps only moves its own column's content. A layout test measures both lines in both layouts (within 0.5pt).

## Radii (`Radius`) and lines (`Line`)

- `pill` 8: List-row hover fill, sidebar pills.
- `card` 12: thread cards, settings groups (each account).
- `panel` 14: small in-window panels ("Aa").
- `popup` 16: centred popups (Settings, Mark Spam, the Trash card, Remove account).
- HTML email sheet: 22.
- `cardInner` 10: a card inside a card (an open message's surface). `thumb` 3: miniatures (the layout preview).
- `Line.hairline` 1pt in `palette.outline`; settings groups at 70% of it. `Line.ring` 1.25 (a selected swatch),
  `Line.shimmer` 1.5 (the ⌘R refresh), `Line.badgeKnockout` 1.

## Icons

Chrome icons are SF Symbols through `ChromeIcon`, sized optically by `ChromeGlyph` so each one reads at about 12pt
of ink, in a 28pt square hit box (`ChromeIconButtonStyle`: muted, darker with a soft fill on hover). Every top-row
icon sits on the traffic lights' centre line. The settings gear mirrors "Aa": as far from the left edge as Aa is
from the right, centred as far up from the bottom as Aa is down from the top. Inline glyphs use `Glyph` sizes
(8 to 12). A hover square must never be clipped (side by side, the list's icons stop short of the email's paper).

## Motion (`Motion`)

Approved; don't retune without a reason.

| Name | Curve | Use |
|---|---|---|
| `flow` | spring 0.55 / 0.86 | panels, popups, composer, list triage |
| `gentle` | smooth 0.45 | selection, read state, counts, mailbox switches |
| `palette` | smooth 0.5 | Dark Mode and Warmth crossfades |
| `hover` | ease out 0.2 | hover tones |
| `reveal` | = flow | expanding sections and messages |
| `insertion` | fade + 8pt drop | rows and lines appearing |
| `panel` | fade + scale 0.96–0.98 | popups and panels opening |
| `tabSwitch` | fade + 28pt slide from the tab's side | Inbox ⇄ Pitches |

With Reduce Motion on, each becomes a 0.15 to 0.2s ease or a plain fade.

## Elevation

None. No shadows anywhere. Hierarchy comes from tone (`card` → `cardHover` → `cardSelected`), from space, and for
popups from the softened backdrop.

## Components

| Component | Where | Notes |
|---|---|---|
| `QuietIconButton` / `ChromeIconButtonStyle` | top rows, card actions | 28pt square, muted → ink on hover |
| `QuietTextButtonStyle` | text actions (Undo, Delete, Add account) | muted → ink; `tint:` for warm red |
| `QuietCheck` | on/off settings | small circle that fills |
| `ListToast` | bottom of the list | "Archived · Undo", "Message sent · Undo ×", quiet notes |
| Popup (`popupSurface` + scrim) | Settings, Mark Spam, Trash card, Remove account | centred, page fill, outline, backdrop closes it |
| `InboxTabs` | top of Inbox / Pitches | open tab full size; the other 70% and dimmed |
| `SenderAvatar` | List rows (24), side-by-side rows (20), open email (35) | oat with white initials, centred on the name's optical middle |
| `UnreadDot` | rows | 7pt, account colour, halfway between the row's (hover) edge and the avatar or sender |
| Side-by-side list rows | thread list | no cards: no fill or border at rest; a faint hairline (the conversation rule) centred in the 8pt gap between rows, inset to the text, none above the first or below the last. The text starts on the ink of the heading's "I" and the date ends on the header's right inset (measured by a test); the row's padding hangs outward, so the soft rounded hover / selected fill bleeds past the text and the text never moves. The rules beside a hovered or selected row fade out |
| `AccountColorPicker` | Settings › Accounts | swatches in a fixed box, ring never shifts the row |
| Account picker | top of the sidebar | one account at a time (there's no combined view): a quiet select (hairline outline) with the up/down chevron, the account's colour dot, then its name; always shown. Its in-app menu floats over the list (the popup surface): each account with its dot and a small muted count on the right (Inbox unread, or Inbox total — Settings › Layout; pitches aside; nothing at 0), the shown one on a quiet fill; a hairline, then "+ Add account". ⌘1–⌘9 switch. One mailbox list below, Inbox / Starred / Sent / Drafts then More |
| `settingsGroup` | each account in Settings | 16 padding, hairline at 70%, radius 12, no fill |
| Settings form | each account card | name in the heading serif, address muted beneath; labels in a fixed 104pt column (`Form.labelWidth`), values on one edge, 12pt rows; hide / remove fade in on hover |
| `FormField` | settings text fields | borderless; placeholder muted; faint underline on hover, the line drawn in on focus |
| `QuietSwitch` | on/off settings | a small track (26×15) that fills with ink when on, knob gliding |
| `Tag` | "Demo" (neutral), "Draft" (warm) | capsule, 10/12pt |

## The design lint

`scripts/lint-design.sh` runs as the app target's first build step ("Design lint") and fails the build when a view
in `LoveLetter/UI` uses an unnamed number in a layout or style modifier (`padding`, `spacing`, `frame`, `offset`,
`cornerRadius`, `opacity`, `lineWidth`, `scaleEffect`, `blur`, `size:`). Allowed without a name: 0 and 1, and
arithmetic with `*` or `/` (halves, doubles). A deliberate exception needs `// design: <reason>` on its line.
Not checked: `Theme.swift` and `UI/DesignSystem` (where values are named) and `LayoutProbe.swift` (debug only).
The app target runs build scripts unsandboxed so the lint can read the sources.

## Do and don't

- **Do** derive positions from the layout (insets, optical middles), not magic offsets, and measure alignment in a
  test when it matters (the avatar centring, the account card's left edge, the unread dot, the subject field).
- **Do** keep one left edge in a group: labels, fields, swatches and toggles start on the same x.
- **Do** animate everything that changes, and give Reduce Motion a fade.
- **Do** confirm destructive actions on the app's own centred card, with Delete in warm red and Esc to cancel.
- **Do** offer Undo for anything that moves mail (archive, delete, spam, pitches, send).
- **Don't** add shadows, heavy borders or system alerts.
- **Don't** show unread any other way than the dot and the 600 title (no bold senders, tints or bars).
- **Don't** use per-sender colours; colour belongs to accounts.
- **Don't** let text truncate where it can wrap (confirmations, notes).
- **Don't** put an icon where its hover square can be clipped.
- **Don't** change Gmail when the change is LoveLetter's own (Pitches, hidden accounts, scheduled sends).
- **Don't** type a number into a view: name it (a token, or a `Theme` constant with a comment saying what it is).
