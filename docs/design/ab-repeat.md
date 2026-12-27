# Loops (A-B repeat): UX spec

Status: ready to build · Applies to: player bar (B7), inspector (B8), menus (B16) in `docs/research/android-ui.md` Part B · Model: `TrackLoops` / `LoopSection` (PlayerCore).
In code the unit is a **section**. Everywhere in the UI it is a **loop**. Copy in this doc is final English. Every string goes through the String Catalog with plural variants.

---

## 1. Name and mental model

- **The feature is called "Loops".** Each part you mark is "a loop". Never show "A-B", "section", "region", or "repeat count" in the UI. ("Repeat" already means Repeat All/One.)
- One-sentence model, used in the empty state and the help tag: **"Pick parts of a song to hear again. Each part plays as many times as you like, then the next part plays."**
- A loop has a **start** and an **end**. It **plays N times** (or **forever**), with a **pause between plays**. A song also has a **pause between loops**.
- Loops belong to one song. They are saved automatically and are still there next time. Turning Loops off keeps them.
- When Loops are on, **only the loops play**, in time order. After the last loop, the song is done. The footer of the panel always says what happens next (§5.5).

**Copy glossary** (use these words exactly)

| Concept | UI word | Examples |
|---|---|---|
| section | loop | "Add Loop", "Delete Loop", "Loop 2" |
| A / B | start / end | "Set Start", "Set End", "Start", "End" |
| repeatCount | plays / times | "Play 3 times", "Once", "Forever" |
| pauseBetweenRepeats | pause between plays | "1 sec pause" |
| pauseBetweenSections | pause between loops | "Pause between loops" |
| isEnabled | Loops on/off | "Loops" switch, Controls › Loops ✓ |

Unnamed loops are labelled **"Loop N"**, where N is the loop's position in time order. N is computed when displayed and never stored, so loops renumber after sorting or deleting (see C5).

## 2. Entry points

| Where | What | Behaviour |
|---|---|---|
| **Player bar, right zone** | Loops button: the loop symbol (§9), 28×28, placed after Queue/Lyrics as the third inspector toggle | Same rules as Queue/Lyrics (B7): accent while the inspector shows Loops; click toggles or switches the inspector tab. Help tag: "Loops (⌥⌘O)". Right-click menu: Turn Loops On/Off · Set Loop Start · Next Loop · Previous Loop. Adds 42 pt to the right zone (lead: re-check the B7 min-width math). |
| **Player bar, left zone subtitle** | Live status (§7) replaces "Artist — Album" while Loops are active, following the same pattern as B7's error state | Click opens the Loops tab. Help tag: "Artist — Album · Click to show Loops". |
| **Inspector** | Third segment: "Queue \| Lyrics \| Loops" | §5 |
| **View menu** | Show Loops ⌥⌘O | Below Show Lyrics. Opens or closes the inspector on Loops, like Show Queue/Show Lyrics. ("O" looks like a loop.) |
| **Loops menu** | A top-level menu between Controls and Window (v1.1.0; the group moved from Controls with the same shortcuts, plus the waveform items, loop-waveform-editor.md §5.1) | See the table below |
| **Song context menu** (B6) | "Play with Loops", after "Add to Queue" | Plays the song (as Play does) and opens the Loops tab. If the song has loops, they are turned on. P1. |
| **Song table** | The loop symbol (10 pt, `.secondary`) after the title of songs with saved loops | Help tag: "3 loops". P1. |

**Loops menu: the loop group and its shortcuts** (none of these clash with B16 or standard macOS shortcuts)

| Item | Shortcut | Enabled when |
|---|---|---|
| Loops (checkmark) | ⌃⌘L | the current song has ≥ 1 loop |
| Set Loop Start | ⌥⌘[ | a song is loaded (pressing again while a start is marked moves the mark) |
| Set Loop End | ⌥⌘] | a start is marked |
| Next Loop | ⇧⌘→ | Loops active |
| Previous Loop | ⇧⌘← | Loops active |

- ⇧⌘←/→ go through the same text-input check as B16's Space/⌘←/⌘→. While a text field is editing, they pass through so text selection still works.
- In the Loops list: ↑/↓ select · Return plays the selected loop · ⌫ deletes it (Edit › Delete is titled "Delete Loop") · Esc cancels a marked start, otherwise closes the open editor · Space stays global Play/Pause.

## 3. Creating a loop

There are three ways to create a loop, and they all end the same way. **The new loop is selected and its editor opens. Loops turn on. The loop starts playing from its start right away** (`playLoopSection`).

**A. Set Start → Set End while listening (the main flow)**
1. **Set Start** (button or ⌥⌘[) marks the start **0.2 s before the playhead**, clamped at 0:00. This makes up for reaction time.
2. The button turns into **Set End** (prominent). Below it appears: "Started at 0:42.3 — click Set End when the part ends. ⊗". ⊗ or Esc cancels.
3. A dashed "pending" band grows from the start to the playhead on both the seek bar and the timeline.
4. **While a start is marked, Loops pause**, so playback runs straight through and you can hear where the part ends. The status reads "New loop from 0:42.3…" (C2).
5. **Set End** (button or ⌥⌘]) creates the loop between the two marks.
   - If the end is before the start (you seeked back), the marks are swapped. This is not an error.
   - If the loop would be < 0.5 s, nothing is created and the start stays marked. The hint line turns red for 3 s: "Too short — a loop needs at least half a second."
6. A track change or the song ending cancels a marked start silently.

**B. Drag on the timeline** (panel, §4.2): press on empty space and drag more than 4 pt to draw a loop. Releasing creates it (minimum 0.5 s).

**C. Add Loop (`+`)**: adds a 10 s loop starting at the playhead.
- If less than 10 s remains, the loop ends at the song end, and the start is moved back so the loop keeps min(10 s, song length).
- With no playhead history, it starts at 0:00.

**Defaults for a new loop**

| Setting | First ever | After that |
|---|---|---|
| Plays | 3 times | the plays and pause of the **last loop you edited** (stored app-wide) |
| Pause between plays | 1 sec | same as above |
| Pause between loops (per song) | 2 sec | the last value you set on any song |
| Add Loop length | 10 s | — |

The UI passes these values explicitly; the model's init defaults (3, 0, 0) don't matter.

**Rules**: loops may **overlap**, with no warning. When loops overlap, the one that starts latest wins (`indexOfSection(containing:)`). There is no hard limit on the number of loops; the UI is tested with 50. Start and end are clamped to 0…song length.

## 4. Visualisation

### 4.1 Player-bar seek bar (display only; clicking still seeks)

```
              A                       B
   ░░░░░░     ▕▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▏         ░░░░
 ━━━━━━━━━━━━━━━━━━━━━━━━━━●───────────────────────────────   system Slider (.small), 4 pt track
   ░░░░░░     ▕▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▏         ░░░░
```
- Bands are drawn **behind** the `Slider`, 10 pt tall and centred on the track, so they show 3 pt above and below the slider's fill. Corner radius 2.
- Map x positions exactly as the slider does: `x = r + t/duration × (width − 2r)`, where r is the knob radius.
- Fill colours:

| Band | Light | Dark |
|---|---|---|
| Other loops | `accentColor` 0.25 | `accentColor` 0.30 |
| Active loop | 0.50 | 0.55 |
| Pending band | 0.20, with a 1 pt dashed accent stroke | same |

- The active loop also gets 1.5 pt accent **end ticks**, 12 pt tall, at A and B, so colour isn't the only cue.
- **Bands are hidden when Loops are off.** That is normal listening.
- **Short loops**: any band narrower than 3 pt is drawn 3 pt wide, starting at its start. Overlapping bands simply stack their translucency, so overlaps read darker.
- **P1**: hovering a band shows the help tag "Chorus · 0:42.3–1:05.5 · 3 times". Drop it if it fights the Slider's hit-testing; the panel has the same information.
- The pause countdown is **text only** (§7). The bar stays still during pauses.

### 4.2 Panel timeline (direct manipulation)

> **v1.1.0: replaced by the waveform** (docs/design/loop-waveform-editor.md). The panel shows the song's waveform with
> the loops drawn on it, and the Edit Loops… window shows a larger one. What changed from the timeline below:
> - dragging across empty space leaves a **draft**; **Add Loop** (the inline button, `+` in the menu, Return) creates
>   the loop;
> - double-clicking a loop selects it and focuses its Start field (Return, the row ▶ and the context menu play it);
> - any loop's edges can be dragged, not only the selected loop's (ties go to the selected loop);
> - the drag step depends on the zoom (0.1 s zoomed out, 0.01 s, then none); there's no zero-crossing snap;
> - pinch or ⌘-scroll zooms, two-finger scroll pans, the overview minimap shows the visible part;
> - each loop is an accessibility element with adjustable edges (§10); the identifier is `loops.waveform`.
>
> The timeline description below is kept for reference.

```
┌──────────────────────────────────────────┐
│   ░░░░░░        ▓▓▓▓▓▓│▓▓▓▓▓▓    ░░░░     │  32 pt, radius 6, fill .quaternary
└──────────────────────────────────────────┘       (selected loop shows ▐ handles at its edges)
 0:00                                 3:25    .caption .secondary .monospacedDigit
```
- Bands are 20 pt tall, radius 4. Fills match §4.1, but **when Loops are off the bands are grey** (`.secondary` 0.25), because editing is still allowed.
- The **selected** loop gets a 1 pt accent stroke and two **handles**:
  - each handle is 6×20 pt, an accent capsule with a 1 pt `.background` inner stroke;
  - the hit area is 16×32 pt;
  - the cursor is `resizeLeftRight`.
- The playhead is a 2 pt accent line, full height. It is not draggable.
- Hovering shows the time under the pointer as a help tag ("1:12.4").
- Mouse actions:

| Action | Result |
|---|---|
| Click empty space | seek there |
| Drag empty space | create a loop |
| Click a band | select it (opens its editor; no seek) |
| Double-click a band | play that loop |
| Drag a selected band's body | move the loop, keeping its length (cursor `openHand`/`closedHand`) |
| Drag a handle | resize; handles can't cross, minimum 0.5 s |

- During any drag, a floating label shows "0:42.3 – 1:05.5". Drags snap to 0.1 s. Each drag is one undo step.
- With no loops, a centred hint reads "Drag across to make a loop" (`.caption .tertiary`).
- When two handles are within 16 pt of each other, the selected loop's handle wins.
- The timeline and seek bar **stay left-to-right in RTL locales**, as Apple media timelines do.

## 5. Loops panel (inspector tab)

### 5.1 Layout (inspector 300 pt; must also work at 260 pt)

```
┌──────────────────────────────────────────────┐
│ [   Queue   |   Lyrics   |   Loops   ]       │  segmented Picker (B8)
│ Golden Hour                       ◉━  ⤢  ⋯   │  InspectorHeader: song .headline · Toggle(.switch,.mini) · Edit Loops · ⋯ menu
│ 3 loops                                      │  "3 loops" / "No loops", .subheadline .secondary, 1 line
│ ┌──────────────────────────────────────────┐ │
│ │  ░░░░░       ▓▓▓▓▓│▓▓▓▓       ░░░░       │ │  timeline (§4.2)
│ └──────────────────────────────────────────┘ │
│ 0:00                                   3:25  │
│ ┌──────────────────────────────────┐ ┌────┐  │
│ │ ⚑  Set Start                     │ │ +  │  │  .controlSize(.large); + = "Add Loop"
│ └──────────────────────────────────┘ └────┘  │
│ ──────────────────────────────────────────── │
│ ▶  Intro                       0:05 – 0:21   │  row 44 pt
│    Once · no pause                           │
│ 🔊 Chorus                      0:42 – 1:05   │  playing row: accent 0.12 bg, title semibold
│    Playing 2 of 5                        ⏭   │
│ ▶  Loop 3                      1:30 – 1:41   │
│    3 times · 1 sec pause                     │
│ ──────────────────────────────────────────── │
│ Pause between loops          [−] 2 sec [+]   │  shown when ≥ 2 loops
│ After the last loop, the next song plays.    │  .subheadline .secondary (§5.5)
└──────────────────────────────────────────────┘
```
- **Padding**: 12 pt horizontal. 8 pt between the header, timeline, and action row. 12 pt before the list. The list scrolls; the header, timeline, action row, and footer stay fixed.
- **Header**: the shared `InspectorHeader` (docs/design/ui-polish.md #34, #35), like Queue and Lyrics:
  - song / "3 loops", with the buttons in 22 pt hit frames on the title line, so the header keeps its height when the
    first loop adds the switch;
  - the switch (`.mini`) is the Loops on/off control, hidden when the song has no loops, with a help tag saying what it does;
  - `⤢` opens the Edit Loops… window; the `⋯` menu holds "Edit Loops…" and "Delete All Loops…" (§6);
  - the header's help tag is the how-to that used to be the empty state (§5.4).
- **Set Start button**:
  - prominent (macOS 26 `.glassProminent`, accent) when there are no loops, or while it reads **Set End** (`flag.checkered`);
  - bordered (`.glass`) otherwise;
  - help tags: "Mark where the loop begins (⌥⌘[)" / "Mark where the loop ends (⌥⌘])".
- **`+` help tag**: "Add a 10-second loop here".

### 5.2 Rows (`List(selection:)`, single selection, 44 pt collapsed)

- **Leading 22 pt button**:
  - `play.fill` ("Play this loop") restarts the loop at play 1, and turns Loops on if they are off;
  - on the playing loop it shows `speaker.wave.2.fill` (playing) or `speaker.fill` (paused) in accent, as in B4.1.
- **Line 1**: name (`.body`, tail-truncated) · trailing "0:42 – 1:05" (`.subheadline .monospacedDigit .secondary`; `m:ss` here, tenths only in the editor).
- **Line 2**: summary "3 times · 1 sec pause" / "Once · no pause" / "Forever · 2 sec pause" (`.subheadline .secondary`), or the live state on the playing row (§7) plus a trailing `forward.end.fill` button "Next loop (⇧⌘→)".
- **Interactions** (per B5):

| Input | Result |
|---|---|
| Click | select, which opens the editor (no seek) |
| Double-click, Return | play the loop |
| Right-click | Play Loop · Rename · — · Delete Loop · Delete All Loops… |
| Trackpad trailing swipe | "Delete", destructive, `trash` |

- **Auto-follow**: the playing row is scrolled into view when the loop changes, unless the user scrolled within the last 3 s (B8.1 rule). Selection never follows playback.

### 5.3 Editor (selected row expands in place; one at a time)

```
│ ▶  [Chorus                              ]    │  name: borderless TextField; an unnamed loop shows "Loop 2" as primary text (ui-polish #37)
│    Playing 2 of 5                        ⏭   │  (only if this loop is playing)
│      Start  [−][ 0:42.3 ][+]  ⚑              │  ⚑ = flag.fill: "Set start to the current position"
│        End  [−][ 1:05.5 ][+]  🏁             │  🏁 = flag.checkered: "Set end to the current position"
│       Play  [−][   3    ][+]  times          │
│             ☐ Loop forever                   │  checked → count field shows "∞" and is disabled
│      Pause  [−][ 1 sec  ][+]  between plays  │
│                                Delete Loop   │  borderless, destructive (red), trailing
```
- **Grid**: labels trailing-aligned, `.subheadline .secondary`; controls 22 pt tall; rows 6 pt apart; about 190 pt expanded. Trailing unit text may wrap in long locales.
- **Stepper groups** are custom `[−] field [+]`. Buttons are 22×22 with `minus`/`plus` at 10 pt semibold. Holding a button repeats after 0.5 s, then every 0.1 s.

| Field | Width | Step (±) | ⌥-click / ⇧↑↓ | Range | Typed input |
|---|---|---|---|---|---|
| Start / End | 64 pt | 0.1 s | 1 s | 0…length, ≥ 0.5 s apart | `m:ss.s` (`h:mm:ss.s` ≥ 1 h); accepts "42", "1:05", "1:05.25", and "." or the locale decimal separator; shown to 0.1 s, stored exact |
| Play | 40 pt | 1 | — | 1…99 | integer |
| Pause | 56 pt | to the next whole second | — | 0…60 s | decimals allowed ("1.5"); shown "1.5 sec" |

- In fields, ↑/↓ act like −/+. Return commits, Esc reverts.
- A − or + button is disabled at its limit.
- **Invalid typed values** (for example a start after the end) revert with `NSSound.beep()` and a red caption under the field for 3 s: "Start must be before 1:05.5" / "End must be after 0:42.3".
- **The list keeps its order while an editor is open.** It re-sorts by start time, and "Loop N" labels update, when the editor closes. This stops the row jumping away mid-edit. Playback uses the true order at all times.
- Editing the playing loop doesn't interrupt it (engine behaviour).
  - Lowering Plays below the current play finishes the current play, then moves on.
  - A new pause applies from the next pause.
- **Loop forever** help tag: "Keeps repeating until you skip or pick another loop."

### 5.4 Other states

| State | Panel shows |
|---|---|
| No song loaded | `ContentUnavailableView("Not Playing", systemImage: <loop symbol>, description: "Play a song to add loops to it.")` |
| Song has no loops | Header without the switch; the waveform with its hint; the prominent **Set Start**; then the empty state below |
| Song < 1 s long | `ContentUnavailableView("No Loops", …, description: "This song is too short for loops.")`. Set Start and `+` are disabled |

**Empty state** (in the list area; `ContentUnavailableView` like every other empty state, docs/design/ui-polish.md #38):
`ContentUnavailableView("No Loops", systemImage: <loop symbol>, description: "Click Set Start where the part begins, then Set End.")`.
The longer how-to is the help tag on the panel's "Loops" title: "Pick parts of a song to hear again, like a chorus, a
guitar solo, or a sentence in a language lesson. Click Set Start when the part begins and Set End when it ends, or drag
across the waveform and click Add Loop. Each part plays as many times as you like, then the next part plays."

### 5.5 Footer "what happens next" line (always visible when ≥ 1 loop)

| Condition (first match wins) | Text |
|---|---|
| Loops off | "Loops are off. The whole song plays." |
| Every loop is past the song's end (§8) | "None of these loops fit this song." |
| The last loop is Forever | "The last loop repeats until you move on." |
| Repeat One | "After the last loop, the loops start over." |
| Stop After Current Song | "After the last loop, playback stops." |
| Otherwise | "After the last loop, the next song plays." |

## 6. Editing, deleting, undo

- **Rename**: type in the editor's name field, or use the row's Rename command (which opens the editor and focuses the field). Clearing the name returns it to "Loop N". Maximum 60 characters.
- **Delete one loop**: Delete Loop button · ⌫ · context menu · swipe. **No confirmation**; it can be undone (B14 rule). Deleting the playing loop moves on to the next loop right away.
- **Delete All Loops…** (`⋯` menu, context menu): confirms, because its undo is lost when the song changes.
  - Alert title: "Delete all loops in “Golden Hour”?"
  - Informative text: "This deletes 4 loops."
  - Buttons: "Delete All" (destructive) / "Cancel".
  - Afterwards the panel shows the empty state, and the song plays normally.
- **No manual reordering**: loops always play in time order, which the list shows. To change the order, change the times.
- **Undo** (window `UndoManager`; Edit › Undo ‹action›). Action names:

| Action name | Grouping |
|---|---|
| Add Loop | — |
| Delete Loop | — |
| Delete All Loops | — |
| Rename Loop | one step per commit |
| Change Loop Start / Change Loop End | nudges on the same field within 1 s form one step |
| Move Loop | one step per drag |
| Change Plays | — |
| Change Pause | — |
| Turn Loops On / Turn Loops Off | — |

  Implement each step by restoring the `TrackLoops` snapshot from before it. **When the current song changes, remove all loop undo actions**, so ⌘Z never edits loops you can't see.
- Pending text edits **commit before** a song change and apply to the song they were typed for.

## 7. Playback feedback and transport

**Live status copy** (subtitle = player-bar left zone with the loop symbol in accent, text `.secondary`; row = line 2 of the row concerned)

| State | Player-bar subtitle | Row line 2 |
|---|---|---|
| Playing a counted loop | "Chorus · 2 of 5" | "Playing 2 of 5" |
| Playing a forever loop | "Chorus · 7 of ∞" | "Playing 7 of ∞" |
| Pause between plays | "Chorus · again in 2 sec" | "Again in 2 sec" |
| Pause between loops | "Next: Bridge in 3 sec" | next loop's row: "Starts in 3 sec" |
| Free play before a loop (C1) | "Next: Bridge at 1:30" | — |
| Free play after the last loop (C1) | "Past the last loop" | — |
| Start marked | "New loop from 0:42.3…" | (hint under Set End) |
| Paused | the same text, frozen | same |

- Countdowns show **whole seconds rounded up**, so pauses under 1 s show "in 1 sec". A 0 s pause shows nothing.
- Use `Duration.UnitsFormatStyle` (abbreviated) for "sec". Never build strings by concatenation.
- Only the seek row, the subtitle, and the playing row observe the clock (B20).

**Transport while Loops are active**
- **Next / Previous buttons, media keys, and Control Center act on the song, not the loop.**
  - Next goes to the next song.
  - Previous: if you are in the first loop's first play and less than 15 s in, go to the previous song; otherwise restart from the first loop at play 1 (C6).
- **Next Loop** (⇧⌘→, row ⏭) goes to the next loop at play 1. On the last loop it finishes the song.
- **Previous Loop** (⇧⌘←): if you are more than 2 s into the current play, restart this loop at play 1; otherwise go to the previous loop. On the first loop it restarts that loop.
- **Seeking** (seek bar, timeline, ±10 s):
  - into the playing loop: continue, keeping the count;
  - into another loop: that loop starts at play 1;
  - outside all loops: play from there until the next loop begins (C1).
- **Turning Loops on**:
  - inside a loop: keep playing; that loop is active at play 1;
  - before or between loops: jump to the next loop;
  - after the last loop: jump to the first loop.
- **Turning Loops off** continues normal playback from the current position, including mid-pause.
- **A song that starts with Loops on** starts at its first loop.

## 8. Edge cases

| Case | Behaviour |
|---|---|
| Song shorter than the 10 s Add Loop length | Loop = whole song (if ≥ 0.5 s) |
| Saved loops beyond the end after the file changed | A loop that is partly past the end is clamped to the end and saved. A loop that starts at or after the end stays in the list dimmed (`.tertiary`), with `exclamationmark.triangle.fill` (yellow) and line 2 "Past the end of the song". It is skipped in playback, can be deleted, and its editor works. |
| Switching songs | The panel follows the current song instantly: the editor closes, a marked start is cancelled, undo is cleared (§6) |
| Loops on, but every loop is past the end | Plays normally. The footer says "None of these loops fit this song." |
| Many short loops | Seek bar: 3 pt minimum bands (§4.1). List: rows scroll normally. Timeline: 16 pt hit areas, selected loop on top. |
| Forever loop in the middle | Later loops play only after Next Loop or a row ▶. The row summary says "Forever". |
| Playback speed ≠ 1× | Loops follow the music. **Pauses stay real seconds** (C7). |
| Missing or broken file | Panel stays editable, with the B7 error state in the bar. Set Start, `+`, and the timeline are disabled. |
| Two loops with identical times | Allowed; ordered by creation |

## 9. Visual specs

**SF Symbols**

| Use | Symbol | Size / colour |
|---|---|---|
| Loops (player-bar button, inspector segment, status, song-table glyph, empty state) | `point.forward.to.point.capsulepath` (verify in the macOS 26 SDK; fallback `arrow.trianglehead.2.clockwise`) | 15 pt in the bar; 10 pt in status/table; 36 pt `.secondary` in the empty state |
| Set Start / editor start-to-now | `flag.fill` | 13 pt button / 11 pt inline |
| Set End / editor end-to-now | `flag.checkered` | same |
| Add Loop | `plus` | 13 pt |
| Play loop | `play.fill` | 11 pt in a 22 pt hit area |
| Playing / paused loop | `speaker.wave.2.fill` / `speaker.fill` | accent, static (B18: no custom motion) |
| Next loop (row) | `forward.end.fill` | 11 pt, `.secondary` |
| Nudge / steppers | `minus` / `plus` | 10 pt semibold |
| Cancel marked start | `xmark.circle.fill` | 12 pt `.tertiary` |
| More menu | `ellipsis.circle` | B8 |
| Delete (swipe, menus) | `trash` | system destructive |
| Out-of-range loop | `exclamationmark.triangle.fill` | `Color.yellow` |

- **Colour**: use `Color.accentColor` only. Part B's AccentColor is deep purple, and the user's system accent wins; never hard-code teal or purple. Use system semantic text colours.
  - Accent is for glyphs, fills, and strokes only, never small text (contrast).
  - Destructive actions use `Color.red`.
  - **Increase Contrast**: every band gets a 1 pt accent stroke, and fills go up 0.15.
- **Type**: B18 styles throughout. Inspector header and editor name `.headline`; row title `.body`; everything secondary, times, and status `.subheadline`, with `.monospacedDigit()` wherever digits change.
- **Motion** (B18: system defaults, no springs):
  - the editor expands and collapses with the default animation; the list re-sort is animated with the default animation;
  - a new band fades in over 0.2 s;
  - under **Reduce Motion**, all of these are instant.
  - The pending band grows with the playhead. That is data, not decoration, so it stays.

## 10. Accessibility and localisation

- **VoiceOver labels**:

| Element | Label | Value | Other |
|---|---|---|---|
| Player-bar button | "Loops" | "On"/"Off" | hint "Shows the loops for this song" |
| Status | "Loop Chorus, play 2 of 5" | — | forever: "…play 7, repeats forever"; trait `.updatesFrequently` |
| Row | "Chorus, 0:42 to 1:05, 3 times, 1 second pause" | — | custom actions Play, Rename, Delete |
| Stepper fields | — | — | adjustable (VO-↑/↓ = ±) |
| Flag buttons | "Set start to current position, 0:47.2" (and the end equivalent) | — | — |

- **Waveform** (v1.1.0; it replaced the timeline): label "Waveform", value "Showing 0:00 to 3:25, 3 loops, playing Chorus"; a playhead slider, each loop a group with Start/End sliders and actions (loop-waveform-editor.md §6). The list stays an accessible editing surface too.
- **Announcements** only for user actions: "Loop added, 0:42 to 1:05" · "Loop deleted" · "Start marked at 0:42". Never on every repeat.
- **Keyboard**:
  - full Tab order: Picker → switch → `⋯` → Set Start → `+` → list → editor (name → Start → its flag → End → its flag → Play → Loop forever → Pause → Delete Loop) → footer stepper;
  - every action has a non-pointer path (§2);
  - timeline-only actions (move, resize) have list equivalents.
- **Localisation**:
  - plural variants for "%d times" (one = "Once") and "%d loops";
  - locale decimal separators in times;
  - "·" separators live inside localized format strings;
  - no text in images;
  - unit text wraps instead of truncating.

## 11. Acceptance criteria and UX test script

Fixture: a 3:00 track with audible markers ("verse" at 0:10, "chorus" 0:30–0:45, "bridge" 1:30–1:40). It is added to `scripts/make-fixtures.sh`.
Human targets apply to first-time, non-technical participants, with no instructions beyond the task. A task passes if 4 of 5 participants meet the time with no help.
Engineers script the same flows as XCUITests and assert the state shown.

| # | Task (said to the participant) | Target | Assert (UI test) |
|---|---|---|---|
| T1 | "Make the chorus repeat 3 times with a 2-second break in between." (song playing from 0:20) | ≤ 60 s including listening | 1 loop ≈ 0:30–0:45 (±0.5 s); 3 times; pause 2 s; Loops on; status "· 1 of 3" |
| T2 | "Now make it play 5 times." | ≤ 10 s | count 5; status "of 5" |
| T3 | "Make it keep repeating until you stop it." | ≤ 10 s | count nil; status "of ∞" |
| T4 | "Also loop the bridge, and leave 3 seconds between the two parts." | ≤ 60 s | 2 loops sorted; pause between loops 3 s; footer visible |
| T5 | "Jump to the bridge loop." | ≤ 5 s | active = loop 2, play 1 |
| T6 | "Make the chorus loop start half a second earlier." | ≤ 15 s | start −0.5 s (±0.1) |
| T7 | "Name the first loop ‘Chorus’." | ≤ 10 s | name "Chorus"; subtitle shows it |
| T8 | "Delete the bridge loop… oops, bring it back." | ≤ 10 s | loop restored with identical values; Edit menu said "Undo Delete Loop" |
| T9 | "Listen to the whole song normally." then "Turn your loops back on." | ≤ 5 s each | `isEnabled` false/true; loops unchanged |
| T10 | "Which repeat is playing, and how long until it plays again?" | ≤ 5 s, correct answer | — |
| T11 | "Remove every loop from this song." | ≤ 15 s | 0 loops after confirming; empty state shown |
| T12 | Keyboard only: create a loop with ⌥⌘[ / ⌥⌘], then go to the next loop with ⇧⌘→ | ≤ 30 s | loop created; active loop changed |
| T13 | VoiceOver only: T1 + T2 | completes | — |

**Automated invariants**
- (a) Set Start stores the playhead −0.2 s.
- (b) A reversed Set End swaps the marks.
- (c) A loop < 0.5 s is never created.
- (d) A new loop selects itself, turns Loops on, and plays at play 1.
- (e) The list order equals start order after the editor closes.
- (f) Loop undo stack is empty after a song change.
- (g) Loops persist across relaunch, including `isEnabled` false.
- (h) No loop UI changes while Loops are off, except the grey bands.
- (i) Space types a space in the name field; ⇧⌘← selects text in a time field.

**Accessibility identifiers**
- `loops.barButton`, `loops.status`, `loops.enabledSwitch`, `loops.moreMenu`, `loops.waveform` (and `loops.waveform.playhead`, `.loop.<i>`, `.loop.<i>.start/.end`, `.selection`, `.addSelection`, `.follow`, `.minimap`), `loops.setStartEnd`, `loops.add`, `loops.cancelMark`
- `loops.row.<index>`, `loops.row.<index>.play`
- `loops.editor.name`, `.start`, `.end`, `.startToNow`, `.endToNow`, `.plays`, `.forever`, `.pause`, `.delete`
- `loops.pauseBetweenLoops`, `loops.footer`

## 12. Concerns and clarifications for engineering

These were checked against the current `PlayerController` / `TrackLoops`. **C1 and C2 are push-backs; the spec above assumes both are accepted.** The rest are clarifications.

- **C1. Seeking outside all loops should play from there until the next loop starts.** Currently `seek(to:)` jumps to the next section, or finishes the song when past the last one.
  - Why: a click that snaps the playhead somewhere else feels broken to non-technical users. Clicking past the last loop would skip to the next song. And with Loops on, users can't listen to an unlooped part to mark it.
  - Needs: free play (`setLoopRegion(nil)`) plus a seamless "play into the region" mode. If the playhead is before `start`, keep playing and enter the region at `start`, so there is no jump.
  - Free play past the last loop ends the song normally.
  - Fallback if rejected: keep the jump, but then Set Start must always be usable, and §7's free-play status rows go away.
- **C2. A marked start must suspend Loops** until Set End or cancel. Without this, the playhead wraps at the current loop's end and you can't mark past it.
  - Needs a controller flag, for example `isMarkingLoop`, that clears the region and restores it on finish or cancel. On cancel, use `reapplyLoops` rules.
- **C3.** Seeking inside the active loop keeps its count. `playLoopSection` restarts at play 1. Both match the current code; please keep them. The "select a section → jump and play" from the brief maps to ▶, double-click, Return, and Next/Previous Loop. A single click only selects for editing.
- **C4. Previous Loop** needs the 2 s restart rule. Currently `previousLoopSection()` always goes back one.
- **C5. Names**: keep `name == nil` for unnamed loops. The UI shows "Loop N" (update the `LoopSection.name` doc comment, which says "Section N").
- **C6. Repeat One and Previous.**
  - With Repeat One, the last region's `pauseAfter` should be `pauseBetweenSections` when there are ≥ 2 loops, or that loop's `pauseBetweenRepeats` when there is 1 loop. That gives the restart a breath. Currently it is 0.
  - `previous()`'s 15 s test uses the track position, so with Loops on and the first loop starting after 0:15, Previous can never reach the previous song. Use §7's rule instead.
- **C7.** Pauses must be wall-clock seconds at any playback speed. If silence is scheduled before the time-pitch unit, a 2 s pause becomes 4 s at 0.5×. Engine owner to verify.
