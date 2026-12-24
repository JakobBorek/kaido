# Wingsuit design

Wingsuit should feel like something Apple ships with macOS: calm, fast, out of the way. When a detail
isn't covered here, do what the system does.

Every number below lives in `DesignTokens` (`Sources/WingsuitCore/DesignTokens.swift`). Views read
tokens or system styles and contain no literal colours, radii or durations.

## Principles

1. **The user's work is the hero.** The bar is small, glass and quiet. Nothing blinks for attention
   except a review.
2. **One accent.** Sky Signal marks what's alive: the listening glow, the active orb, the agent's
   cursor. Buttons, text and icons use system colours.
3. **Always know who's driving.** The agent's cursor is unmistakably not the user's pointer. When the
   user takes over, it fades at once.
4. **Drawn by a person.** Marks on screen look like a marker in a hand, never like vector shapes.
5. **Plain words.** Short sentences, no jargon, no exclamation marks. Say what happened and what to do.

## Material

- `glassEffect(.regular, in: .rect(cornerRadius: …, style: .continuous))`, grouped in a
  `GlassEffectContainer` where pieces touch or morph. Never glass on glass: controls inside a glass
  surface are plain or use `.fill` styles.
- Radius 22 for the bar, 14 for cards, 12 for chips, 8 for controls. All continuous.
- A 0.5 pt inner stroke, white at 12 %.
- Shadow: radius 30, y 12, black 25 %. One shadow per floating group, drawn by SwiftUI, with the panel
  large enough that it isn't cut off. Panels have `hasShadow = false`.
- **Reduce Transparency:** solid `windowBackgroundColor` with a separator stroke.
- **Increase Contrast:** a 1 pt stroke in the label colour, and secondary text becomes primary.

## Colour

| Token | Value | Use |
|---|---|---|
| Sky Signal | `#3D7BFF` | Agent cursor, active orb, listening glow, focus |
| Marker Red | `#FF3B30` | Default ink, recording dot |
| Highlighter Yellow | `#FFD60A` | Highlights, second ink |
| Ink White | `#FFFFFF` | Third ink |
| Review Amber | `#FF9F0A` | Review card tint and target outline. Nothing else is amber |
| Deep Navy | `#0B1533` | Icon background |

Everything else is semantic: `.primary`, `.secondary`, `.tertiary`, `Color.accentColor` in Settings.
Text on glass keeps a contrast of at least 4.5:1 over both a white and a black desktop.

## Type

SF Pro through text styles (`.body`, `.callout`, `.headline`), so Dynamic Type works. The bar's field
is `.title3`, the status line `.caption`, card text `.body`. Numbers that change use
`.monospacedDigit()`. Notes on screen use Caveat at 22 pt, with ±1.5° of rotation and ±0.6 pt of
baseline jitter per glyph. SF Mono appears only in latency readouts.

## Components

### Command bar
By default only a small icon: a 44 pt disc with the orb, 12 pt below the menu bar, centred on the active
display or in a corner. It listens as soon as it opens. While Wingsuit works the orb trembles by half a
point; Reduce Motion turns that off. The pointer brings out typing, history and
close beside it, and the microphone on it. The round button that pauses and goes on is in the line below (D-088).

Below it one short line in white on a small dark capsule (74 % black): what was heard so far, "Got it, on it
now", or what's happening. No step numbers. It cross-fades in 200 ms and is gone when there's nothing to say.

The text field is out of sight. It appears, 400×44 pt, when the microphone is off or not allowed, or after a
click on the icon. It grows downward to four lines, then scrolls.

The orb: a calm gradient disc at rest, moving with the voice while listening, turning while working, two bars when
paused, amber when it needs approval.

### Orb
One continuous shape that morphs, never a swap of icons. Drawn in a `Canvas` with `TimelineView`, and
paused completely when hidden or idle.

| State | Look |
|---|---|
| Idle | Soft grey disc, still |
| Listening | Sky Signal core whose edge follows the mic level, inside a slowly pulsing ring |
| Thinking | An angular gradient rotating once every 2.4 s |
| Acting | A bright head circling with a comet trail |
| Paused | The idle disc at 50 %, with two bars |
| Needs review | Amber, breathing |

### Task chips
Under the status line, one per task that isn't finished: a 28 pt glass capsule with the app's icon, a
three-word title and a 14 pt progress ring (indeterminate while working, still while paused, amber for a
review). Hidden when there's only one task. Clicking focuses the task. The focused chip has a Sky Signal
stroke.

### Answer card
420 pt wide, under the bar. Markdown: headings, lists, code, links, tables. At most 60 % of the
screen's height, then it scrolls. Footer: Copy, Open in chat, Dismiss. Text is selectable.

### Review card
Amber-tinted glass, 420 pt wide, under the bar. Top row: a symbol for the kind of action, the app's
icon and name. Then the summary in `.headline`, at most three lines, and a preview of the target. Then
**Cancel ⎋** and **Approve ⏎**. Approve starts disabled inside a ring that fills over three seconds,
then becomes the default button. The target pulses in amber on screen at the same time. Clicks and keys
that Wingsuit itself posted never count.

### Question, budget and problem cards
Same surface as the answer card. A question has the text and points at the bar's field for the answer.
Budget banners are one line with a thin bar and leave after 20 seconds. The 50 % card stays, with
**Keep going** and **Stop for now**. Problems say what's wrong and offer the button that fixes it.

### Agent cursor
A 28 pt Sky Signal arrow with a white edge and a soft glow, clearly different from the system pointer.
A six-frame comet trail follows it. It glides on a critically damped spring in 450, 220 or 90 ms.
A click sends out a ring (0.6 to 1.6 in size, fading over 250 ms). While typing, a small caret badge
shows the latest characters. When the user takes over, it fades to 30 % and a "You're driving" pill
appears beside the user's pointer.

### Marks on screen
- Drawn as if by hand at 900 pt/s. Ink is a filled outline between 2.5 and 4.5 pt wide: thinner when
  fast, heavier when slow and at the ends.
- Circles overshoot their start by 8–20° and don't close perfectly. Rectangles have slightly bowed
  sides and corners that overlap. Arrowheads are two separate strokes. Underlines are one confident,
  slightly tilted stroke. Highlights are a wide translucent yellow stroke under the text.
- Shapes are seeded by their ID, so a mark looks the same every time it's redrawn.
- Badges are 26 pt glass discs with a bold number. Notes write themselves letter by letter.
- Every colour stays readable on light and dark content: ink has a hairline halo of the opposite
  brightness.
- Hovering shows an X disc at the mark's top left. Removing a mark plays the drawing backwards in
  200 ms.

### Onboarding
A 720×520 window: a step rail on the left (200 pt, glass), content on the right. Each step has one
large illustration of layered SF Symbols with `symbolEffect`, a short headline, one or two sentences and
one primary button at the bottom right. Permission ticks turn green by themselves. "Try it" runs live
with the overlay visible.

### Settings
A `Settings`-style window with a sidebar: General, Engine, Speed, Voice, Usage, Learning, Privacy,
Shortcuts, About. `Form` with `.formStyle(.grouped)` and standard controls only.

### Menu bar and Dock
The menu-bar item is a template image of the wing. Its menu: Open Wingsuit, Stop Wingsuit, Settings…,
Quit Wingsuit. The Dock menu adds Send Feedback, which opens the log folder.

### Icon
An abstract swept wing that reads as an arrow, in Sky Signal light, on deep-navy glass in the macOS
rounded square. No letters, faces, stars or sparkles.

## Motion

- Every transition is `DesignTokens.Motion.spring` (response 0.35, damping 0.85). Nothing is linear and
  nothing lasts longer than 400 ms, except drawing marks.
- Things come from where they belong: cards grow out of the bar, the bar drops from the menu bar.
- **Reduce Motion:** 150 ms cross-fades. The cursor jumps, marks appear at once.

## Sound

Synthesized, short, quiet (peak −18 dBFS), and off with one switch: *listen* is two soft sine partials
rising a fourth, *tick* a 12 ms filtered click, *success* two notes a major third apart, *stop* a low
80 Hz thud.

## Accessibility

Every control has a label and, where it helps, a hint. State changes are announced, such as "Wingsuit
is acting: opening Safari". The whole bar works by keyboard: Tab moves, Return submits or continues, Esc
clears focus, ⌘D switches voice and typing. Text never clips at any Dynamic Type size. Colour is never
the only signal.

## Screenshots

`scripts/gallery.sh --out docs/screens` photographs every state in light and dark. The design review
compares those pictures with this page.
