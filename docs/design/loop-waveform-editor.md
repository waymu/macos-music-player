# Loop waveform editor: UX + technical spec

Status: **approved** (reviewer 2026-12-27 11:03, lead-accepted; its changes B1, B2, A1–A3 are applied below) · Release: v1.1.0 · Branch: `feature/loop-waveform` ·
Brief: `smp-team/loop-waveform-brief.md` · Builds on `docs/design/ab-repeat.md`. The model, copy glossary, undo names,
transport rules and edge cases there are unchanged unless §2.3 says otherwise.
The UI copy follows the ab-repeat glossary: "loop", "start/end", "plays/times". In this doc, "region" means the drawn shape of
a loop and "draft" means a dragged range that isn't a loop yet. Neither word appears in the UI.

---

## 1. Goals

**Goals**
- Show the song while you make loops: a waveform for reference, with the loops drawn on it.
- Direct, macOS-native editing: drag across to pick a part, drag edges to fine-tune, pinch or scroll to zoom and move.
  Logic and GarageBand are the interaction reference, but this stays far simpler.
- One loop model. Every edit goes through `LoopActions` → `PlayerController`, with undo. The numeric fields stay and stay
  in sync.
- Cheap to run: no CPU when idle, ≤ 5 MB per open song, 120 Hz gestures (§8).

**Non-goals for v1.1.0:** per-channel or stereo display; RMS or spectral layers; played-portion colouring (it would redraw
every frame); sample editing; audible scrubbing; a beat/BPM grid; snapping to other loops or to the playhead; loop
crossfades (an engine topic); snapping to zero crossings (reviewer B1: if clicks at loop seams turn out to matter, a few-ms
gain ramp at region boundaries in the engine fixes every path at once, v1.2); sample-level drawing beyond level 0 (B2); a
waveform in the player-bar seek bar; prefetching other songs' waveforms; per-song remembered zoom; a SwiftUI `Canvas`
renderer.

**Simplicity guard**
- The first-time path is: **drag across the waveform → click Add Loop**. The loop starts playing, as every new loop does
  (ab-repeat §3). Nothing else is needed; every other control is optional and has a default.
- Set Start/Set End, `+`, the list and the fields work exactly as they do today.
- No modes or tool palette: what the pointer does depends only on what's under it.
- Optional controls appear only when they're useful: the panel's minimap only when zoomed in, the Follow button only when
  following is off.
- The empty strip shows one hint: "Drag across the waveform to pick a part".

### 1.1 Android reference

- `docs/research/android-features.md` and `android-ui.md` describe the public "Offline" app (newest code `20811003`). It has
  **no A-B repeat, waveform or loop editor**. Loops were a macOS addition at the user's request (HANDOFF "Loops … added
  mid-project"). The parity review mentions loops only as data that moves, renames and undo must keep (P0-4, F-4, T-7, X-6).
- Android has no A-B or loop feature (spec PM-10); the loop editor is a macOS-only addition. No Android behavior to match.

## 2. Where it lives

### 2.1 Loops panel: the waveform strip (replaces the §4.2 timeline)

```
┌──────────────────────────────────────────────┐
│ Loops                            ◉━  ⤢  ⋯    │  ⤢ "Edit Loops…" (arrow.up.left.and.arrow.down.right), help tag "Open the loop editor"
│ Golden Hour                                  │
│ 0:00     0:30     1:00     1:30     2:00     │  ruler 14 pt
│ ▁▃▅▇▅▃▕1 ×3▅▇▇▅▃▏▁▂▃▅▃▂▁▂▕2 ×2▅▃▂▏▃▅▇▅▃▂▁▁   │  lane 56 pt: envelope, loops, playhead
│         ▕▒▒▒▒▏                               │  overview 12 pt: the minimap, only when zoomed in
│ [ ⚑ Set Start                     ] [ + ]    │  action row (ab-repeat §5.1), unchanged
```

| Part | Size | Notes |
|---|---|---|
| Strip width | inspector − 24 pt (236–396 pt) | Follows the inspector (260–420 pt). The whole song fits the width until the user zooms. |
| Ruler | 14 pt | Ticks and `.caption2` labels; minimum major spacing 48 pt (§3.3) |
| Lane | 56 pt, radius 6 | Background `quaternarySystemFill`. Time area inset 6 pt on each side, so edges at 0:00 and at the end stay grabbable. |
| Overview row | 12 pt, always reserved | Empty when the whole song fits (like a scroller with nothing to scroll); the minimap when zoomed in. Reserving it means zooming never changes the panel layout. |
| Gaps / total | 3 pt / 88 pt | The timeline was 49 pt; the list area gives up 39 pt |

Resizing the inspector keeps a fitted strip fitted, and otherwise keeps the zoom and left edge (`WaveformViewport.resize`).
Layout stability (TEAM rule 2): the strip reports `noIntrinsicMetric` for its width and a fixed height, and no geometry is
fed back into the inspector.

### 2.2 Expanded editor: "Edit Loops…" window

**Recommendation: a single resizable window (a `Window` scene, `id: WindowID.loopEditor`), not a sheet.**

| | Window (chosen) | Large sheet |
|---|---|---|
| Main window while editing | Stays usable: transport, queue, library, the player bar | Blocked (modal) |
| Size | Free, second display, full screen | Bounded by the parent window |
| Remembered size | AppKit frame autosave | Hand-rolled |
| Fit | Long editing sessions while listening | Short confirm/cancel tasks (HIG) |

```
┌ Loops — Golden Hour ────────────────────────────────────────────────────────────┐
│ ▶︎  1:12.4 / 3:25  │  Loops ◉  [⚑ Set Start]  [+]  │  [−] [+] [Fit]  [Follow]  [⋯] │  unified toolbar
├─────────────────────────────────────────────────────────────────────────────────┤
│ 0:00        0:15        0:30        0:45        1:00        1:15        1:30      │  ruler 20 pt
│ ▁▂▃▅▇██▇▅▃▂▕Chorus · 2 of 3 ▅▇██▇▅▃▂▁▂▃▅▇▇▅▃▂▏▁▁▂▃▅▃▂▁▂▃▅▇██▇▅▃▂▁▁▂▃▅▃▂▁▂▃▅▇▇   │  lane, flexible (≥ 120 pt)
│ [▁▂▃▅▃▂▁▂▃▅▇▅▃▂▁ ▕▒▒▒▒▒▒▒▒▒▏ ▂▃▅▇▅▃▂▁▂▃▅▇▅▃▂▁▂▃▅▇▅▃▂▁▂▃▅▇▅▃▂▁▂▃▅▃▂▁▂▃▅▇▅▃▂▁]      │  minimap 28 pt
├─────────────────────────────────────────────────────────────────────────────────┤
│ loops list with the in-place editor, then the footer (same views as the panel)    │
└─────────────────────────────────────────────────────────────────────────────────┘
```

- **Opening:** ⤢ in the panel header, "Edit Loops…" in the panel's `⋯` menu, and Loops › Edit Loops…. No shortcut (⌥⌘O
  already shows the panel). If the window is open, the command brings it to the front.
- **Size:** default 1000×640, minimum 680×460. The waveform block takes 50% of the content height (minimum 190 pt including
  ruler and minimap) and the list the rest (minimum 200 pt), using `containerRelativeFrame` and no split view. AppKit frame
  autosave remembers the frame; test runs already clear `NSWindow Frame*` keys (`LaunchEnvironment.clearAutosavedLayout`).
  `.restorationBehavior(.disabled)`, like Equalizer: it isn't reopened at launch, so launch never starts a decode.
- **Content:** title "Loops", subtitle the song title. It follows the current song like the panel, and shows the panel's
  "Not Playing" view when nothing is loaded. The toolbar clock uses `TimelineView(.playback(every: 0.5…))` on the shared B20
  grid.
- **Coexisting with the panel:** both can be open at once. They share the loops (`PlayerController`) and the selected loop
  (`LoopsSession`, §7.5), so an edit in one shows up in the other immediately. Each surface has its own zoom, draft and
  selected edge. Undo stays per window, with one rule against stale snapshots (§7.6).

### 2.3 Changes to ab-repeat.md (applied in commit 9)

| ab-repeat | Change |
|---|---|
| §3 B, §4.2 "Drag on the timeline: releasing creates it" | Releasing leaves a **draft**; **Add Loop** (inline button, `+`, Return) creates it. This avoids accidental loops while panning or zooming on a trackpad, and lets you adjust the draft before it starts playing. |
| §4.2 "Double-click a band: play that loop" | Double-click **selects it and focuses its Start field** (brief). Return, the row ▶ and the context menu still play it. |
| §4.2 Only the selected loop has handles | Any visible loop's edges can be dragged. Ties go to the selected loop. |
| §4.2 Drags snap to 0.1 s | The step depends on zoom (§4.4). No zero-crossing snap (B1). |
| §2 Controls-menu group | Moves to a new top-level **Loops** menu with unchanged shortcuts (§5). |
| §10 Timeline accessibility: one element, children hidden | Each loop is an element with adjustable edges (§6) |
| §11 Identifier `loops.timeline` | Becomes `loops.waveform` and its children (§9.2) |
| §5.4 Empty state | Add "Or drag across the waveform, then click Add Loop." after step 3 |

## 3. Visual spec

### 3.1 Layers

Back to front: lane background (`quaternarySystemFill`, radius 6 in the panel, 0 in the window) → loop tints (full lane
height) → envelope → edges, label chips and the selected loop's handles → draft / pending band → playhead → overlays (time
chip, inline Add Loop button, Follow button).

### 3.2 Envelope

- **What's drawn:** the per-device-pixel min/max from the pyramid level that `WaveformViewport.level(in:displayScale:)`
  picks (the coarsest level whose buckets are ≤ 1 px), as one filled path: maxima left → right, then minima right → left.
  It's always at least 1 device pixel thick, so silence reads as a line, not a gap.
- **No sample-level drawing** (B2): the zoom stops where a level-0 bucket is about 4 pt wide (§4.5), so the envelope
  always comes from the pyramid, one data source. `WaveformAnalyzer.samples(of:in:)` stays in PlayerCore, unused.
- **Scale and colour:** linear, normalized to the song's absolute peak (the max |value| of the coarsest level), so quiet
  recordings still fill the lane; while loading, to the peak so far. `secondaryLabelColor`, or `labelColor` with Increase
  Contrast. The undecoded part shows the placeholder (§3.7).

### 3.3 Ruler

- **Tick step:** the smallest major step with step × pt/s ≥ the minimum label spacing (48 pt panel, 56 pt window). Minor
  ticks are drawn only when ≥ 6 pt apart. Major ticks 6 pt (`secondaryLabelColor`), minor 3 pt (`tertiaryLabelColor`).
- **Labels:** `.caption2` `.monospacedDigit`, 3 pt right of the tick, skipped if they'd be clipped. Formats follow
  `LoopText`: tenths only below 1 s steps, `h:` for songs ≥ 1 h. A chip in the ruler shows the time under the pointer
  (replaces the old timeline's hover help tag).

| Major | Minor | Label | Chosen from (pt/s, 56 pt spacing) |
|---|---|---|---|
| 0.1 s / 0.2 s / 0.5 s | 0.02 / 0.05 / 0.1 s | `m:ss.s` | 560 / 280 / 112 (max zoom ≈ 690, so 0.1 s is the finest step) |
| 1 s / 2 s / 5 s | 0.25 / 0.5 / 1 s | `m:ss` | 56 / 28 / 11 |
| 10 s / 15 s / 30 s | 2 / 5 / 10 s | `m:ss` | 5.6 / 3.7 / 1.9 |
| 1 / 2 / 5 min | 15 s / 30 s / 1 min | `m:ss` | 0.93 / 0.47 / 0.19 |
| 10 / 15 / 30 min | 2 / 5 / 10 min | `m:ss`, `h:mm:ss` ≥ 1 h | 0.09 / 0.06 / 0.03 |
| 1 h | 15 min | `h:mm:ss` | 3-hour files |

### 3.4 Playhead

- A 2 pt accent line across the ruler and lane, with a 7 pt downward triangle in the ruler; 1 pt in the minimap. It's its
  own layer, so moving it never redraws the waveform.
- A display link moves it, only while playing (§7.4): smooth at any zoom, still while paused and during loop pauses (the
  engine reports a constant position). While scrubbing in the ruler, a ghost playhead (accent, 50%) follows the pointer.

### 3.5 Loops

- **Fills:** `LoopsStyle.fill`: other 0.25/0.30, active 0.50/0.55 (light/dark), +0.15 with Increase Contrast; grey `.off`
  fills when Loops are off (editing still works). Loops past the end (ab-repeat §8) aren't drawn; the list shows them.
- **Edges:** 1 pt accent at 60%. The active loop gets 1.5 pt full-accent edges plus the 12 pt end ticks at the top, so
  colour isn't the only cue (ab-repeat §4.1). The selected loop gets a 1 pt accent outline and two 6 pt × lane-height accent
  capsule handles with a 1 pt background stroke (as today). A selected edge (§5.2) draws its handle filled, with a 2 pt
  focus ring.
- **Label chip:** top-left inside the loop, 3 pt inset, `.caption2` semibold with monospaced digits, `labelColor` on
  `windowBackgroundColor` at 85%, radius 3. The first text form that fits the loop's width minus 6 pt wins:

  | Loop state | 1st | 2nd | 3rd | then |
  |---|---|---|---|---|
  | Idle | "Chorus ×3" | "2 ×3" | "2" | hidden |
  | Forever / once | "Chorus ×∞" / "Chorus" | "2 ×∞" / "2" | "2" | hidden |
  | Playing (live) | "Chorus · 2 of 3" | "2 · 2 of 3" | "2 of 3" | hidden |
  | Pause between plays | "Chorus · again in 2 sec" | "2 · in 2 sec" | "2 sec" | hidden |
  | Next loop, during the pause before it | "Bridge · starts in 3 sec" | "3 · in 3 sec" | "3 sec" | hidden |

  Live texts come from `LoopPhase` (the same strings as the row and status) and update on display-link ticks only when the
  text changes. The number is the loop's position in time order, as in the list.
- **Overlaps** are allowed with no warning (model rule). Tints stack, so overlaps read darker; narrower loops draw on top,
  to match hit-testing (§4.3). If two chips collide, the later one moves to a second row (y + 16 pt) when the lane is
  ≥ 48 pt tall; otherwise the earlier chip is hidden.
- **Draft:** `LoopsStyle` pending fill (0.20) with a 1 pt dashed accent outline and handles, plus an inline **Add Loop**
  button (`plus`, small, prominent glass like the panel's Set Start) centred above the draft at the top of the lane, clamped
  inside it. A draft under 0.5 s gets a red outline and a disabled button whose help tag says "Too short — a loop needs at
  least half a second."
- **Pending band:** while a start is marked (Set Start), the dashed band from the mark to the playhead (ab-repeat §3 A.3)
  grows on display-link ticks.

### 3.6 Minimap

- The whole song's envelope from a coarse level at 50% opacity, 4 pt loop bands along the bottom in the same fills, and a
  1 pt playhead. It redraws only when peaks arrive or its width changes; panning moves only the rectangle.
- **Visible-range rectangle:** 1.5 pt accent stroke, accent 0.12 fill, radius 3, at least 8 pt wide so it stays grabbable
  at extreme zoom. Outside it, a `quaternaryLabelColor` dim.

### 3.7 States

| State | Lane shows | Interactions |
|---|---|---|
| Loading (no peaks yet / undecoded part) | A 1 px centre line plus a shimmer: a 40%-wide `CAGradientLayer` highlight sweeping left to right every 1.2 s, run by the render server. Reduce Motion: a static band at 35%. | All of them. Loops, ruler, playhead and seeking don't need peaks; the waveform is only reference. |
| Progressive | Decoded part drawn, the rest loading | All |
| Unsupported or unreadable file | Flat 1 px centre line plus a centred `.caption` `.secondary` message from `WaveformError.errorDescription` (e.g. "The waveform can't be shown for this audio format.") | All loop editing still works. Never a crash. |
| Partly unreadable (decoding failed midway) | The decoded part, then the flat line and the same message | All |
| Missing file / song < 1 s | As today: the panel disables the strip (`isInteractive == false`, 50% opacity) | None, as today |

### 3.8 Appearance

- **Dark Mode:** every colour is a semantic `NSColor` resolved inside
  `effectiveAppearance.performAsCurrentDrawingAppearance`. Layer `CGColor`s don't update themselves, so
  `viewDidChangeEffectiveAppearance` re-resolves them and redraws. The accent is `controlAccentColor`: the user's wins.
- **Increase Contrast** (`NSWorkspace.accessibilityDisplayShouldIncreaseContrast`): loops get a 1 pt accent outline and
  fills +0.15; the envelope and ticks use `labelColor`; the playhead gets a 1 pt background-colour outline; the minimap
  rectangle gets a 2 pt stroke.
- **Reduce Motion:** zoom steps, Follow paging, minimap jumps, rubber-band spring-back and the new-loop fade (0.2 s) become
  instant, and there's no shimmer. Trackpad momentum is the system's direct manipulation, so it stays.
- The strip stays left-to-right in RTL locales (ab-repeat §4.2).

## 4. Interaction

### 4.1 Trackpad and mouse

| Input | Result |
|---|---|
| **Pinch** (`magnify(with:)`) | Zoom by `1 + magnification` per event. The time under the pointer stays under it (`zoom(by:around:)`); the anchor follows the pointer during the gesture. Hard stop at the limits. |
| **Two-finger horizontal scroll** (precise deltas) | Pan, with system momentum (`momentumPhase`). The axis locks at `.began`: if vertical dominates, the whole gesture goes to `nextResponder` (no use here). Past either end, rubber band: offset = `0.55·d·x / (d + 0.55·x)` (d = lane width). It springs back in 0.25 s when the gesture or momentum ends (instant under Reduce Motion). |
| **Mouse wheel** (non-precise) | Vertical or ⇧ wheel pans 10% of the visible width per notch. No momentum, no rubber band. |
| **⌘-scroll** (trackpad or wheel) | Zoom around the pointer: factor `exp(Δy × 0.01)` per precise point, or ×1.25 per notch. Pushing fingers or the wheel away from you zooms in (normalized with `isDirectionInvertedFromDevice`). **The one zoom-with-scroll rule.** |
| **Smart zoom** (`smartMagnify(with:)`; also Magic Mouse double-tap) | Fitted → the previous zoom around the pointer (×8 if there is none). Zoomed → fit, remembering the zoom. Animated 0.25 s. |
| **Pinch / scroll over the minimap** | Same as over the lane, anchored at the rectangle's centre |
| **Two-finger click / ⌃-click** | Context menu (§4.7) |

**Gesture phases** (reviewer notes): the axis lock is decided at `.began` (ignore `.mayBegin`) and holds for the whole
gesture including its momentum events; `.cancelled` ends a gesture like `.ended` (spring-back included); a scroll gesture
whose first event is `.changed` (no `.began` seen, e.g. right after the window activates) is treated as a pan.

**Why ⌘-scroll, not plain vertical scroll:** the panel strip sits right above the scrolling list, so vertical scrolling
that lands on it would zoom by accident, and diagonal trackpad swipes would mix pan and zoom. With ⌘-scroll, plain scrolling
always moves through time, and pinch is the modifier-free zoom on trackpads. ⌃-scroll is the system's Accessibility Zoom.

### 4.2 Pointer on the lane, ruler and minimap

| Where | Click | Press and drag (> 4 pt) | Double-click |
|---|---|---|---|
| Empty lane | Seek there (`player.seek(to:)`, playing or paused) and clear any draft | Rubber-band a **draft**. This deselects the selected loop: there's one selection at a time, a loop or the draft. | — |
| Ruler | Seek | Scrub: a ghost playhead follows; seek on release | — |
| Unselected loop (body or chip) | Select it: its editor opens, no seek | Draw a new draft (overlaps are allowed) | Select and focus its Start field |
| Selected loop body | — | **Move** it, keeping the length (`openHand` / `closedHand`) | Focus its Start field |
| Any loop's edge | Select the loop and that edge | **Resize**: cursor `columnResize` (one-way at a limit), live time chip, drag step (§4.4) | — |
| Draft body / edges | — | Move / resize the draft | — |
| Minimap rectangle body / edges | — | Pan / resize = zoom (the other edge stays put) | — |
| Minimap outside the rectangle | Centre the view there (animated) | Jump there, then pan | — |

- **Commits:** nothing changes in the model while a drag moves. The draft range draws, and the time chip shows
  "Start 0:42.31", "End 1:05.50" or "0:42.3 – 1:05.5 · 23.2 sec". One write and **one undo step** happen at mouse-up (Move
  Loop / Change Loop Start / Change Loop End), as `LoopTimeline` does today, so the engine doesn't re-plan 120 times a
  second. The list's fields update at mouse-up (SwiftUI can't update per frame).
- **Cancelling:** Esc, a song change, or the dragged loop being deleted elsewhere cancels a drag with no write.
  `LoopEditTarget.trackID` is checked again at commit (TEAM rule 4).
- **Autoscroll:** dragging within 16 pt of the lane's side (or past it) pans at up to 1.5 view widths/s, proportional to
  depth. It runs on the display link and turns off Follow.
- **Haptics (P1):** `NSHapticFeedbackManager` `.alignment` when an edge reaches the 0.5 s minimum (only when that state
  changes).

### 4.3 Hit-testing (priority order; points)

| # | Target | Zone | Rule |
|---|---|---|---|
| 1 | Minimap rectangle edges | ±6 pt | In the minimap only |
| 2 | Ruler | whole row | Always seek or scrub. You can always reach the playhead, even inside a loop. |
| 3 | Edges (loops and draft) | 6 pt outward; inward `min(6, width/3)` | `WaveformViewport.hitTest`, which the view calls with `edgeTolerance: 6` (its default is 4; the old timeline used ±8). Nearest edge wins. Ties: selected, then the loop containing x, then the narrower loop. |
| 4 | Bodies | inside | The narrower loop wins (so nested loops stay reachable), then selected, then later. The draft goes in as a `LoopSection` with a reserved id and is passed as `selected`, so the same function and `dragging(_:by:duration:)` serve it. |
| 5 | Empty | — | Seek / draft |

### 4.4 Rules

- **Minimum length** is 0.5 s (`LoopSection.minimumLength`). `LoopSection.dragging` stops edges 0.5 s apart and inside
  0…duration; edges can't cross. A draft can be any length, but Add Loop is disabled under 0.5 s.
- **Overlaps** are allowed, with no warning. Playback order and "latest start wins" are unchanged (model); only hit-testing
  prefers narrower loops.
- **Drag step** (applied to the pointer's time): 0.1 s below 20 pt/s (today's behaviour), 0.01 s at 20–200 pt/s, none
  above 200 pt/s (pointer resolution, about 1.5 ms at max zoom).
- **No snap to zero crossings in v1.1.0** (reviewer B1): it would be jargon for this audience, it couldn't apply to typed
  values, nudges and A/B anyway, and it would put an async step between mouse-up and the model write. Every drag commits
  synchronously at mouse-up. Fields keep showing tenths; values are stored exact (ab-repeat §5.3).

### 4.5 Zoom limits and anchors

- **Limits:** from fit (the whole song fills the time area, `minimumPointsPerSecond`) to **level-0 resolution**: about 4 pt
  per level-0 bucket, `WaveformViewport.maximumPointsPerSecond(sampleRate:bucketSize:)` (≈ 690 pt/s for 256-frame buckets
  at 44.1 kHz, 1.45 ms per point; lower for long files whose buckets doubled, §7.1). Reviewer B2. A song shorter than the
  view stays fitted.
- **Steps:** ⌘+ / ⌘− zoom ×2 / ÷2, animated 0.2 s ease-out. Zoom to Selected Loop is `zoom(toShow:margin: 0.1)`.
- **Anchors:** pinch, ⌘-scroll and smart zoom anchor at the pointer. Keyboard and menu zoom anchor at the playhead if it's
  visible, else at the selected loop's centre if visible, else at the view's centre.

### 4.6 Follow playhead

**On by default, and back on for each new song.** While playing, follow pages rather than scrolling continuously
(scrolling every frame would redraw the waveform every frame). The rule is the pure `WaveformFollow` (§7.1):
1. If the active loop is ≤ 90% of the visible width, keep the whole loop in view. **The view doesn't move during its
   repeats**, which is the common practice case.
2. Otherwise keep the playhead between 5% and 90% of the width. When it leaves (crossing 90%, a seek, a loop jump, Next
   Loop), page so it sits at 10%: animated 0.3 s, instant under Reduce Motion.
3. When fitted, nothing moves.

As built in `WaveformFollow` (commit 2): an active loop that's out of view pages so it starts at 10% (where a Next Loop
jump lands anyway); a playhead past the active loop's end counts as at its end, so the display's extrapolation just before
the wrap never moves the view; the lead-in stays in view with the loop when both fit in 90%; moves under half a point
are skipped.

- **Turns off** with two-finger or wheel pan, pinch, ⌘-scroll, minimap pan or jump, drag autoscroll, and revealing an
  off-screen loop (Tab, VoiceOver focus). **Stays on** for keyboard or menu zoom (anchored at the playhead), ⌘0 and
  click-to-seek.
- **Follow button:** shown when Follow is off and either playing or the playhead is off-screen. In the panel it's a small
  "Follow" capsule at the lane's top-right; in the window, an always-visible toolbar toggle. Clicking it pages to the
  playhead and turns Follow on. Also Loops › Follow Playhead (key F).

### 4.7 Context menus

| On | Items |
|---|---|
| A loop (selects it first) | Play Loop · Plays ▸ (Once, 2 times, 3 times, 4 times, 5 times, 10 times, Forever; current value ✓, added if it isn't in the list) · Pause Between Plays ▸ (No Pause, 1 sec, 2 sec, 3 sec, 5 sec; current ✓) · — · Zoom to Loop · Rename · — · Delete Loop |
| The draft | Add Loop · Clear Selection · — · Zoom to Selection |
| Empty lane or ruler | Add Loop Here (a 10 s loop from the click, `createLoop(from:to:)`, same clamping as `+`) · — · Zoom In · Zoom Out · Zoom to Fit · — · Follow Playhead ✓ |

Titles match the list's context menu ("Play Loop", "Rename", "Delete Loop") and the glossary; the brief's "Play This Loop /
Repeat count / Pause" map to these. Plays and Pause go through `LoopActions.update` (`.changePlays` / `.changePause`), so
they learn defaults like the editor does.

## 5. Keyboard and the Loops menu

### 5.1 The Loops menu (new top-level menu between Controls and Window)

XCUITest drives everything through these items. **Unmodified keys** (A, B, F, ⇥, ⇧⇥, ⌫, ←/→, Return, Esc) are handled by the
waveform's own `keyDown` while it's the first responder, **never as menu key equivalents**, so a stale menu state can't
swallow typing in a field, a list's type-select or a rename (reviewer recommendation). Their menu items carry no key
equivalent; the keys are listed in the waveform's help tag and in the Edit Loops window. Items marked **F** are enabled only
while a waveform has keyboard focus (`hasKeyboardFocus`, §7.4).

| Item | Key | Enabled when |
|---|---|---|
| Loops ✓ | ⌃⌘L | The song has ≥ 1 loop *(moved from Controls)* |
| Edit Loops… | — | A song is loaded |
| — | | |
| Set Loop Start / Set Loop End | ⌥⌘[ / ⌥⌘] | As today *(moved)* |
| Add Loop | — (Return in the waveform) | Song ≥ 1 s. Adds the draft if there is one, else 10 s at the playhead. |
| Next Loop / Previous Loop | ⇧⌘→ / ⇧⌘← | As today *(moved)* |
| — | | |
| Select Next Loop / Select Previous Loop | — (⇥ / ⇧⇥ in the waveform) | **F**, and a next/previous loop exists (no selection: Next selects the first loop) |
| Set Start to Playhead / Set End to Playhead | — (A / B in the waveform) | **F** (§5.2) |
| Delete Loop | — (⌫ in the waveform) | **F**, and a loop is selected |
| — | | |
| Zoom In / Zoom Out | ⌘+ / ⌘− | A waveform is in the key window and not at that limit |
| Zoom to Fit | ⌘0 | Not fitted |
| Zoom to Selected Loop | ⇧⌘0 | A loop is selected (brief: ⌘1, see §5.3) |
| Follow Playhead ✓ | — (F in the waveform) | A waveform is in the key window |

Nudges (←/→ with ⌥ or ⇧) are keyboard-only, with no menu items: the field steppers and the VoiceOver actions cover them
(reviewer recommendation; it keeps the menu short for this audience).

⌘+ must also fire for ⌘= (US layout, no ⇧); the UI test checks it, and if SwiftUI's `"+"` equivalent doesn't match ⌘=, the
waveform handles ⌘= in `performKeyEquivalent`. Space stays Controls › Play/Pause and works while the waveform is focused.
Esc passes on to the panel's `onExitCommand` when the waveform has nothing to cancel.

### 5.2 Key rules

| Key | Rule (first match wins) |
|---|---|
| A | A loop is selected → set its start to the playhead (exact, `.changeStart`; beep plus the field's red caption if invalid) and select the start edge · a draft exists → move the draft's start · otherwise → **Set Loop Start** (marking, −0.2 s) |
| B | A loop is selected → set its end and select the end edge · marking → **Set Loop End** (creates the loop) · a draft exists → move the draft's end · otherwise → beep |
| ← / → | Selected edge → nudge it by **0.1 s** (⌥ **0.01 s**, ⇧ **1 s**). Clamped; beep at a limit. Coalesced into one undo step per edge within 1 s, using the editor's keys `start-<id>` / `end-<id>`. · Otherwise → move the playhead by **1 s** (⌥ **0.1 s**, ⇧ **5 s**) with `seek(to:)`. Seeks are throttled to every 50 ms; the playhead layer moves at once. |
| ⇥ / ⇧⇥ | Select the next/previous loop in time order. The selected edge clears. Off-screen loops are revealed. At the last/first loop the item is disabled, so the key moves focus out (normal key-view loop; ⌃⇥ always moves on). |
| Return | Draft → Add Loop · selected loop → Play Loop |
| ⌫ / ⌦ | Delete the selected loop (no confirmation, undoable; ab-repeat §6) |
| Esc | Cancel a drag → clear the selected edge → clear the draft → deselect the loop → pass on (cancel a marked start / close the editor, as today) |

The selected edge is set by clicking or dragging a handle, or by A/B. With no selected edge, arrows move the playhead. Moving a
whole loop by keyboard is done with the fields or the VoiceOver actions (§6).

### 5.3 Conflicts checked (`AppCommands.swift`, `SongContextMenu.swift`, system)

| Key | Existing use | Resolution |
|---|---|---|
| ⌘1–⌘5 | View › Songs … Folders (B16) | **⌘1 is taken.** Zoom to Selected Loop uses **⇧⌘0**: next to ⌘0 and free (open question 1). |
| ⌘0, ⌘+, ⌘−, ⇧⌘0 | None | Free |
| ⌘← ⌘→, ⌥⌘← ⌥⌘→, ⇧⌘← ⇧⌘→, ⌘↑ ⌘↓ | Previous/Next, skip ±10 s, Previous/Next Loop, volume | Not reused |
| ← → ⌥← ⌥→ ⇧← ⇧→ | Lists, outline views, text editing | The waveform's `keyDown` only (no menu equivalent) |
| A, B, F, ⇥, ⇧⇥ | None (type-select in lists) | The waveform's `keyDown` only |
| ⌫ | Song context menus (only while open), Loops list `onDeleteCommand` | The waveform's `keyDown` only; one first responder at a time |
| Space | Controls › Play/Pause | Unchanged |
| ⌃-scroll | System Accessibility Zoom | Not used |

`CoverageShellTests` checks Controls › Set Loop Start / Loops / Set Loop End / Next Loop. The paths change to Loops › … in
commit 8.

## 6. Accessibility

**Element tree** (one lane view per surface; the ruler is hidden as redundant with the playhead slider):

| Element (identifier) | Role | Label | Value | Actions |
|---|---|---|---|---|
| `loops.waveform` (the lane) | group | "Waveform" | "Showing 0:00 to 3:25, 3 loops, playing Loop 2". Prefixed "Loading, " while loading; "Waveform not available, " on error. | Zoom In, Zoom Out, Zoom to Fit, Add Loop |
| `loops.waveform.playhead` | slider | "Playhead" | "1:12.4" | Increment/decrement ±1 s (seek) |
| `loops.waveform.loop.<i>` (time order) | group, `.isSelected` when selected | `LoopText.spokenRow` with tenths: "Chorus, 1:12.4 to 1:20.0, 3 times, 1 second pause" | "Playing, 2 of 3" / "Again in 2 seconds" / "" | Play Loop, Zoom to Loop, Move Earlier, Move Later (±0.1 s, Move Loop), Delete Loop |
| `….loop.<i>.start` / `.end` | slider | "Start" / "End" | "1:12.4" | ±0.1 s (Change Loop Start/End, coalesced) |
| `loops.waveform.selection` (the draft) | group | "Selection, 0:42.3 to 1:05.5" | — | Add Loop, Clear Selection. Children `.start` / `.end` sliders. |
| `loops.waveform.addSelection` | button | "Add Loop" | — | — |
| `loops.waveform.follow` | button | "Follow Playhead" | — | — |
| `loops.waveform.minimap` | slider | "Visible part" | "0:30 to 1:00" | ± pans by half the visible width |

- The brief's "repeats 3 times" becomes "3 times": per the glossary a loop *plays* N times, and "repeats 3 times" could mean
  4 plays.
- Elements are `NSAccessibilityElement` subclasses computed on request; values read `player.currentTime` only when asked.
  `.valueChanged` is posted on seek, edit and zoom, never per frame.
- Every loop is in the tree, not only visible ones. Focusing an off-screen loop reveals it and turns Follow off.

**VoiceOver flow:** VO lands on "Waveform, Showing 0:00 to 3:25, 3 loops, group" (help: "Interact to adjust loops") →
interact: "Playhead, 1:12.4, slider" → VO-→: "Chorus, 0:30.0 to 0:45.0, 3 times, group" (VO-⌘-Space lists its actions) →
interact: "Start, 0:30.0, slider"; VO-↑/↓ adjusts by 0.1 s and speaks the new value. Announcements reuse ab-repeat §10
("Loop added, 0:42 to 1:05", "Loop deleted"); keyboard zoom announces the new range ("Showing 0:30 to 0:45").

**Keyboard-only flow:** the tab order is Picker → switch → ⤢ → `⋯` → **waveform** (focus ring around the lane) → Set Start
→ `+` → list → editor (ab-repeat §10 with the waveform inserted). In the waveform: ⇥ selects loops, A/B set edges at the
playhead, arrows fine-tune, Return plays, ⌫ deletes, ⌘+/⌘−/⌘0/⇧⌘0 zoom, Esc backs out, and ⇥ past the last loop moves on.
Every pointer action has a key or field equivalent, except drawing a draft; A/B (marking) cover making loops.

## 7. Architecture

### 7.1 PlayerCore `Waveform/` (pure, testable; being built in this worktree)

```swift
// As built (names from the current files):
public struct WaveformAnalyzer: Sendable {                   // one shared instance (App's WaveformStore)
    public init(cache: WaveformCache? = nil)
    public func updates(for url: URL) -> AsyncThrowingStream<WaveformUpdate, any Error> // .partial(peaks, fraction) ~100 ms, then .complete
    public func waveform(for url: URL) async throws(WaveformError) -> WaveformPeaks
    public func samples(of url: URL, in range: ClosedRange<TimeInterval>) async throws(WaveformError) -> WaveformSamples // ≤ 10 s; unused in v1.1.0 (B2)
    public func zeroCrossing(near: TimeInterval, in url: URL, within: TimeInterval = 0.01) async throws(WaveformError) -> TimeInterval // unused in v1.1.0 (B1)
}
public struct WaveformPeaks   // Int16 min/max pyramid; levels[0] = 256-frame buckets; byteCount; levels[i].peak(in:) per pixel column
public struct WaveformCache   // init(directory:sizeLimit: 100 MB); one entry per library path; stamp in the header; LRU trim
public struct WaveformViewport // duration, width, pointsPerSecond, startTime; x(for:), time(at:), zoom(by:around:),
                               // zoomToFit(), zoom(toShow:margin:), scroll(by:), center(on:), resize(width:),
                               // level(in:displayScale:), visibleBuckets(in:level:), hitTest(x:sections:selected:edgeTolerance:)
extension LoopSection { public func dragging(_ part: LoopHit.Part, by: TimeInterval, duration: TimeInterval) -> LoopSection }
public enum WaveformError: LocalizedError { case fileNotFound, unsupportedFormat, unreadableFile, cancelled }
```

**Additions this spec needs** (small, pure, each with tests):

| Addition | Why |
|---|---|
| `WaveformRuler.step(pointsPerSecond:minimumSpacing:) -> (major, minor, format)` | The §3.3 table |
| `WaveformFollow.startTime(playhead:activeLoop:viewport:) -> TimeInterval?` | §4.6 paging; `nil` = stay |
| `WaveformViewport.rubberBand(_ overscroll:dimension:)` | §4.1 curve; the viewport itself stays clamped, the view applies the offset as a translation |
| `WaveformSnap.dragStep(pointsPerSecond:)` | §4.4 step table |
| `WaveformViewport.maximumPointsPerSecond(sampleRate:bucketSize:)` (4 pt per level-0 bucket) | §4.5 zoom limit (B2) |
| First partial sooner: ≤ 30 ms after the first decoded buffer, then every 100 ms | A fixed 100 ms first interval plus file open leaves little margin under the 150 ms first-paint budget |
| Bucket size doubles until level 0 has ≤ 600 k buckets (about 58 min at 44.1 kHz, 53 min at 48 kHz) | The Int16 pyramid takes ~8 B per bucket: 60 min at 48 kHz would be 5.4 MB, over the 5 MB budget. With the cap, peaks are ≤ 4.8 MB at any length. The rule depends only on the AVAudioFile header, so a cache lookup before decoding still works. |
| Format coverage: if `AVAssetReader` can't open a type the engine plays (`AudioFileTypes.defaultExtensions`, including ogg/opus/oga), decode it with `AVAudioFile` on the same queue | Formats the engine plays must never show "can't be shown" |
| Fresh stamps for the cache key: `FileStamp(contentsOf:)`, which clears the URL's cached resource values since main ad0a7eb; `FileStamp.current(of:)` goes. Test: rewrite the file through the same `URL` object → miss | A re-tagged or replaced file must not read as unchanged (A3) |
| A cache hit touches the entry's date only if it's older than a day | LRU needs day precision, not a metadata write per song change (reviewer note) |
| `Log.waveform` moves to `Support/Log.swift` with the other categories | One log facade (A2) |

The decode is already bounded by `AVAudioFile.length`, with alignment tests for AAC, FLAC and WAV. Add MP3 and Ogg when the
fixture library is present (`scripts/make-waveform-fixtures.sh`). As built (commit 2): on macOS 26 AVAssetReader reads
every library type (only Ogg FLAC fails, which the engine refuses too), so the AVAudioFile fallback is insurance. **Ogg
Vorbis always decodes with AVAudioFile**: AVAssetReader starts it 128 frames (2.9 ms) later than the engine plays it, so
loop edges would be drawn off by that much; AVAudioFile is about as fast. MP3, AAC, FLAC and Opus give identical peaks
either way (`WaveformDecoder.audioFileFormats`).

### 7.2 Threading rules for the analyzer (already followed; keep them)

- `copyNextSampleBuffer` and `AVAudioFile.read` **block**, so they run only on the analyzer's serial `DispatchQueue`s via
  `DispatchQueue.perform` (analysis `.utility`, sample reads `.userInitiated`). Never on the cooperative pool, and never in
  `Task.detached`, which also uses the pool: three blocked tests once deadlocked a 3-core CI runner (run 51961884130). The
  `core-strict` CI step (`LIBDISPATCH_COOPERATIVE_POOL_STRICT=1`) guards this.
- QoS is `.utility`, not the brief's `.background`: the user is looking at this song, and background QoS on Apple silicon
  means E-cores with I/O throttling, which risks the 1 s cold budget. Prefetching (a non-goal) would use `.background`.
- Dropping the stream or cancelling the consumer sets `WaveformCancellation` (an `Atomic<Bool>`), checked after every
  sample buffer. A new song cancels the old analysis unless the other surface still wants it.
- Only `Sendable` values cross the queue boundary; no MainActor closures go to the queues (TEAM rule 3).

### 7.3 Peaks size and cache

- **On disk:** level 0 only (Int16 min + max), 56 B header plus 4 B per bucket. A 5-min 44.1 kHz song is 207 KB, a little
  over the brief's 100–200 KB; Int16 keeps quiet passages readable. Coarser levels are rebuilt on load in < 1 ms.
- **Location:** `Caches/<bundle id>/Waveforms`, trimmed to 100 MB after each write. `-SMPEphemeralDefaults` and scratch
  runs pass `NSTemporaryDirectory()/SimpleMusicPlayer-<pid>/Waveforms`, so UI tests start cold and never touch shared state
  (TEAM rule 6). Unit tests use temporary folders.
- **In memory:** the current song's peaks, plus the previous song's (to switch back quickly): ≤ 2 × 5 MB, released on memory
  pressure. Peaks are loaded only while a waveform surface is visible. Playing songs with the panel on Queue decodes nothing.

### 7.4 App view

**Files** (each < 300 lines, in `App/Sources/Features/Loops/Waveform/`):
- `LoopWaveformStrip`: the SwiftUI wrapper and `NSViewRepresentable`; publishes `focusedSceneValue(\.loopWaveform, controller)`.
- `WaveformStripView`: a container `NSView` (`isFlipped`, layer-backed, always LTR) with three subviews: ruler, lane and
  minimap. Separate subviews give each a natural accessibility frame and keep XCUITest coordinates exact.
- `WaveformLaneView` (+`Events`, +`Accessibility`) and `WaveformLayers` (envelope, ruler, minimap drawing; region layer pool).
- `LoopWaveformController` (viewport, draft, selected edge, Follow, animations, display link, commands); `WaveformStore`
  (`@MainActor` peaks per track, one analyzer, one stream per track shared by both surfaces); `LoopEditorWindow` and
  `LoopWaveformCommands` (§2.2, §5).

**Events:** `magnify(with:)`, `smartMagnify(with:)` and `scrollWheel(with:)` (`hasPreciseScrollingDeltas`, `phase`,
`momentumPhase`, axis lock) go to the view under the pointer; double-clicks use `NSEvent.clickCount`. One `NSTrackingArea`
(`.mouseMoved`, `.cursorUpdate`, `.mouseEnteredAndExited`, `.activeInKeyWindow`, `.inVisibleRect`) sets the cursor and the
hover chip. `acceptsFirstResponder` and `canBecomeKeyView` are `true`; `acceptsFirstMouse` is `false`, so a click on an
inactive window doesn't seek. The focus ring (`focusRingMaskBounds`) draws around the lane. `becomeFirstResponder` /
`resignFirstResponder` set the controller's `hasKeyboardFocus`, which gates the **F** menu items without depending on SwiftUI
focus bridging.

**Drawing:** only the visible range, in CALayers with implicit actions disabled.

| Layer | Redraw when | Cost target |
|---|---|---|
| Envelope (`drawsAsynchronously = true`, so rasterization is off main) | Viewport change (coalesced to one draw per CA commit), new peaks, appearance | Path build ≤ 1 ms at 2000 pt wide |
| Ruler | Viewport change | ≤ 0.3 ms |
| Region layers (fill, edges, chip `CATextLayer`; pooled, visible loops only) | Loops, selection or viewport change: frames only | ≤ 0.5 ms for 50 loops |
| Playhead | Display-link tick: `position.x` only | ≈ commit only |
| Minimap envelope | Peaks or width change | — |

- During a live pinch, if an envelope draw exceeds 2 ms (signpost), switch to the fallback: scale the envelope layer around the
  anchor (GPU) and redraw at gesture end or when the scale passes ×1.5/÷1.5. Measure before building it.

**Motion (as built; it replaced a per-frame display link while playing, see §8 "Playback CPU"):**
- **Plain playback:** a 4 Hz timer on the main run loop (`.common` mode, 30 ms tolerance) re-syncs the playhead with the
  engine and gives Core Animation a linear move to where the playhead will be 0.5 s later (at the playback rate, stopping
  at the active loop's end and the song's end). The render server animates the move smoothly at any zoom; the app wakes 4
  times a second instead of once per frame. The same re-sync checks Follow (§4.6), the live label texts (the loop phase is
  read at most every 0.25 s) and the pending band of a marked start.
- **Animations** (zoom steps, Follow pages, minimap jumps, spring-back, autoscroll, a marked start's growing band):
  `NSView.displayLink(target:selector:)` (macOS 14+) at up to 120 Hz, only while one runs; the playhead is placed frame by
  frame then.
- Both run only in a visible, non-occluded window (`NSWindow.didChangeOcclusionStateNotification`) and stop when nothing
  moves; they're invalidated in `viewWillMove(toWindow: nil)`, which also breaks the link's retain cycle.
- Readings: `player.currentTime` (not observable), extrapolated at most 50 ms past the last reading (`PlayheadClock`),
  snapping to the reading when it jumps back (loop wrap, seek) or stops (pause, a loop's pause).
- No SwiftUI on these paths: a SwiftUI clock tick re-renders the window (~25 ms, `PlaybackClockSchedule`); this only moves
  layers.

### 7.5 Data flow

```
PlayerController (@Observable, @MainActor)
 ├─ read by SwiftUI in the panel/window body (as today, rare changes): currentLoops, activeLoopSectionID, duration
 │     → LoopWaveformStrip → updateNSView(loops:activeID:isEnabled:selection:isInteractive:) → diff → region layers
 ├─ observed by LoopWaveformController with withObservationTracking, re-armed after each change, hopping with
 │  Task { @MainActor in } like LoopUndoCoordinator: isPlaying, seekRevision, loopState, rate, currentTrack (id + stamp)
 │     → start/stop the display link, resync the playhead, re-request peaks when the file changed
 └─ never observed: currentTime, loopStatus → read on display-link ticks only
LoopsSession.shared: selection (trackID, loopID), shared by both surfaces, the list and menu commands; cleared on song change
WaveformStore: track → WaveformPeaks (from WaveformAnalyzer.updates); notifies its surfaces with the changed range
LoopWaveformController (@Observable for menu state only): hasKeyboardFocus, canZoomIn/Out, isFitted, isFollowing,
  hasDraft, selectedEdge. The viewport, draft geometry and animation state are @ObservationIgnored: they change every frame.
```

- No `@Environment(Observable)` reads in hot paths (brief; extends TEAM rule 1): the strip receives `player` from its
  parent, and the NSView never reads the environment.
- Selection moves from `LoopsTrackPanel`'s `@State` into `LoopsSession`, so the window, the panel and the menu agree; the
  frozen list order (ab-repeat §5.3) stays per list. `LoopsTrackPanel`'s content (header, action row, list, footer) is
  extracted for reuse by the window.

### 7.6 Edits and undo

- **Every edit uses the existing `LoopActions`, so undo names, coalescing, announcements and defaults learning are as today:**

  | Edit | Call | Undo step |
  |---|---|---|
  | Add Loop (draft or "Add Loop Here") | `createLoop(from:to:)` | Add Loop; defaults applied, Loops on, plays from its start |
  | Edge or move drag | `update(_:in:duration:action:)` | Change Loop Start / Change Loop End / Move Loop, one per drag |
  | A / B with a loop selected | `update(…)` | Change Loop Start / End |
  | A / B with nothing selected | `markStart()` / `markEnd()` | As today |
  | Nudges | `update(…, coalescingKey: "start-<id>" / "end-<id>")` | Coalesced with the field steppers within 1 s |
  | Plays / Pause (context menu) | `update(…, .changePlays / .changePause)` | Change Plays / Change Pause |
  | Delete Loop | `delete(_:)` | Delete Loop |
  | Play Loop | `play(_:)` | Turn Loops On, only if they were off |

- **Two windows, snapshot-based undo:** each step restores a full `TrackLoops` snapshot, so undoing an old step in window A
  after edits in window B would wipe B's edits. Rule: when `LoopUndoCoordinator` registers a step on one `UndoManager`, it
  removes loop steps from every other manager it tracks (it already tracks them to clear them on song change). Undo stays
  linear, safe and per window, as in standard AppKit; `LoopActions.forMenu` already resolves the frontmost window's manager.
- No parallel loop model: drafts and drag previews are view state and are never saved.

## 8. Performance budgets and instrumentation

Measured on mbp2 in a Release build. Record the results in the last column (commit 11).

| Budget | Target | How measured | Result |
|---|---|---|---|
| Peaks, 5-min 44.1 kHz song, cold | ≤ 1 s | `SMP_PERF=1` test over MP3, M4A and FLAC 5-min fixtures (`make-perf-fixtures.sh`; AAC and FLAC can also be written in-test with `AVAudioFile`). Signpost interval "Waveform" (exists). | Met (mbp2, Release, 2026-12-27): fixtures M4A 0.18 s, MP3 0.32 s, FLAC 0.33 s, Vorbis 0.40 s, Opus 0.79 s (48 kHz); synthesized AAC 0.29 s, FLAC 0.28 s, WAV 0.07 s. First partial after 33–79 ms |
| Peaks from cache | ≤ 50 ms | Same test, second call: cache read plus pyramid rebuild | Met: 0.6–0.8 ms (5 min), 3 ms (60 min) |
| First visible paint | ≤ 150 ms from the panel or window appearing (or a song change) | Signpost event "Waveform first paint" (`Log.signposter`) from the strip's `viewDidMoveToWindow`/request to the first envelope draw with data; Instruments › Points of Interest; logged once at `.info` | Met (Debug, mbp2, 30 s fixtures, the "Waveform first paint" log line): 31–57 ms cold (140 ms once, the first launch of a run), 5–9 ms from memory |
| Gestures | 120 Hz with no dropped frames at any zoom; no main-thread work > 8 ms per frame | Instruments Animation Hitches plus the "Waveform draw" signpost interval during scripted manual pinch, momentum pan and smart zoom on the 60-min song. `-SMPHangWatchdog 8` during the session. | Not measured yet: needs the manual trackpad pass on mbp2 (QA 59). The envelope path is ≤ 1 column per device pixel from the level-0-capped pyramid (B2), and pinch redraws once per CA commit |
| Memory | ≤ 5 MB of peaks per open song | `WaveformPeaks.byteCount` logged on completion; a unit test checks the bucket rule for a 3-hour frame count; Activity Monitor footprint delta on the 60-min song | Peaks met: 413 KB (5 min), 2.48 MB (60 min, 512-frame buckets by the 600 k cap); decoding footprint +2 MB on the 60-min song. App-side delta: with commit 9 |
| Playback CPU (A1) | ≤ +0.5 percentage points over today's ~2% while playing (cad9907) | Waveform visible and playing: the panel at fit, then the window at a mid zoom; `soak.sh`-style CPU sample over 60 s against the same song with the waveform hidden | Met after the change in §7.4 (Debug, XCTCPUMetric over 10 s, `LoopWaveformPerformanceTests`): playing with the waveform visible 0.368 s vs hidden 0.336 s, +0.32 pp. With a per-frame display link it was +1.5…+2.5 pp; the wake-ups, not the drawing, were the cost |
| Idle CPU | 0 when nothing moves | Paused with the window and panel open: the display link is stopped (debug assertion plus a `.debug` log on start/stop); `soak.sh` CPU sample with the editor open and paused ≤ 0.5% | Met: paused with the waveform visible 0.136 s vs hidden 0.131 s per 10 s (noise); nothing runs while paused |

**Logging:** `Log.waveform` (in `Support/Log.swift`, A2) logs analysis start and end (file name `.public`, "cache hit" /
"decoded", buckets, audio duration, elapsed ms), errors (`.public`) and damaged cache entries. The App logs first-paint ms once per song
and display-link start/stop at `.debug` (`Log.ui`). Nothing logs per frame (Log.swift rule).

## 9. Test plan

### 9.1 Unit (Swift Testing, PlayerCore)

| Area | Cases |
|---|---|
| Analyzer *(largely written)* | Sine peaks match the amplitude; silence gives zeros; full-scale and clipped samples pin to ±1 with no wrap; stereo and multichannel average; very short files (1–257 frames); an hour-long file stays small; AAC/FLAC/WAV align with `AVAudioFile` frames (+ MP3/Ogg with fixtures); partial updates grow and end with `.complete`; corrupt, non-audio, missing and empty files give typed errors; cancelling stops within a buffer; dropping the stream cancels; the strict cooperative pool doesn't deadlock |
| Pyramid | Level k bucket i = min/max of level k−1 buckets 2i, 2i+1; odd counts carried; matches a direct reduction at 2^k × 256 frames; the bucket-doubling rule for long files |
| Cache *(largely written)* | Byte-exact round trip; stale stamp → miss; damaged entry → deleted and miss; LRU trim by access date to the limit; atomic writes; a 5-min entry ≈ 207 KB |
| Viewport | `time(at: x(for: t)) == t`; zoom keeps the anchor time under the anchor x (randomized anchors and factors); clamping at both ends; limits; fit survives resize; level choice; visible buckets include partial edge buckets |
| Additions | Ruler steps across the §3.3 table and both spacings; Follow (loop fits → stays; playhead leaves → 10%; fitted → nil); rubber band is monotonic and bounded below `d`; drag-step tiers |
| Hit-testing, dragging *(largely written)* | Priority and ties; narrow loops keep a body; nested loops; the draft as a reserved-id section; edges stop 0.5 s apart and inside 0…duration; moves keep the length |
| Zoom limit | `maximumPointsPerSecond` is 4 pt per level-0 bucket (44.1/48 kHz, doubled buckets); the viewport never zooms past it |
| Fresh stamps (A3) | Rewriting a file through the same `URL` object makes the next lookup a miss |

App logic (`AppTests`): the label-text order (§3.5), tick label formatting, the A/B and arrow resolution (§5.2) as a pure
function, the menu-enablement matrix, and the cross-window undo rule (two `UndoManager`s).

### 9.2 UI (XCUITest; written by the feature owner, run in the gate by the lead)

Fixture: the 30 s "Snowfield" song. At fit, `x(t) = lane.minX + 6 + t / 30 × (lane.width − 12)`. Zoom goes only through
Loops-menu items; drags use `coordinate(withNormalizedOffset:).press(forDuration: 0.1, thenDragTo:)`.

| Test | Steps | Asserts |
|---|---|---|
| Waveform appears | Play, show Loops | `loops.waveform` exists; its value eventually starts "Showing 0:00 to 0:30" (no "Loading") |
| Zoom via menu | Loops › Zoom In ×2, Zoom to Fit | The value's range narrows, then returns; Zoom Out is disabled when fitted (`isMenuItemEnabled`) |
| Create by dragging | Drag 20% → 60%, click `loops.waveform.addSelection` | `loops.row.0` exists; `loops.editor.start` ≈ 0:06 and `.end` ≈ 0:18 (±1 s); status "play 1 of" |
| Adjust an edge | Drag `loops.waveform.loop.0.end` 10% right | The End field increases; Edit menu shows "Undo Change Loop End" |
| Delete, undo | Click the loop, then Loops › Delete Loop | The row disappears; ⌘Z brings it back with an identical label |
| Count advances | Make a 2 s loop, 3 plays | `loops.waveform.loop.0` value goes "Playing, 1 of 3" → "2 of 3" |
| Keyboard via menu | Click the lane, then Loops › Set Start to Playhead, wait 2 s, Set End to Playhead | A loop is created (marking path) |
| Keys don't leak (reviewer) | Focus the waveform, then: rename a loop from its context menu and type "ab f"; type-select in the list; type in the editor's Start field | The text arrives as typed; no loop edits, no Follow toggle |
| Edit Loops window | Loops › Edit Loops…, create a loop there | The panel row appears (sync); close and reopen: same frame |
| Shell menus | Update `CoverageShellTests` | The Loops › … paths and their enabled states |

Optional: ⌘-scroll zoom with `perform(withKeyModifiers: .command) { lane.scroll(byDeltaX: 0, deltaY: 5) }`. XCUITest can't
make pinch or momentum, so those are manual.

### 9.3 Performance (opt-in)

`SMP_PERF=1 swift test -c release -Xswiftc -enable-testing --filter WaveformPerformance` prints
`PERF waveform.<format>.cold/cached: <time>`. Cases: 5-min MP3/M4A/FLAC cold and cached, plus the 60-min song (cold time,
`byteCount`). Timing isn't asserted, matching the existing performance suite. It's skipped when the perf fixtures are absent.

### 9.4 Manual (mbp2, over Screen Sharing if needed) → a new QA.md section "Loop editor", numbered after the last step

1. Real trackpad: pinch stays anchored under the pointer; momentum pan with rubber band at both ends; smart zoom toggles;
   ⌘-scroll with a trackpad and a mouse wheel; plain vertical scroll over the strip doesn't zoom.
2. The 60-min song: progressive load, memory delta ≤ 5 MB, smooth at max zoom. Also FLAC, MP3, M4A, Ogg and Opus, a damaged
   file (message shown, editing still works) and a missing file.
3. Make a loop from scratch by dragging and Add Loop; adjust its edges; playback is seamless.
4. Follow: the view holds still across repeats when the loop fits, pages for long loops, turns off when you pan, and comes
   back with Follow.
5. Dark Mode, Increase Contrast, Reduce Motion; the VoiceOver flow (§6); the keyboard-only flow; idle CPU 0% while paused
   with the window open.

## 10. Implementation plan (small commits; each builds, passes tests and can merge on its own)

| # | Commit | Tests | Notes |
|---|---|---|---|
| 1 | PlayerCore: analyzer, peaks, cache, viewport, hit-testing, samples *(in progress)* | §9.1 rows marked "largely written" | Lead review against §7.1–7.3 |
| 2 | PlayerCore additions: `WaveformRuler`, `WaveformFollow`, rubber band, drag step, zoom limit, long-file bucket rule, earlier first partial, format fallback, fresh stamps, daily cache touch, `Log.waveform` move | §9.1 "Additions", pyramid, coverage per extension, zoom limit, fresh stamps | Pure; unused until 5 |
| 3 | Perf fixtures (5-min MP3/M4A/FLAC; 60-min varied-amplitude song) and the `WaveformPerformance` suite | §9.3 | `make-perf-fixtures.sh` |
| 4 | `Log`/signposts in the App, `WaveformStore`, cache directory wiring (ephemeral → temp) | AppTests: store shares one stream between two surfaces, cancels when both leave | — |
| 5 | Strip views, drawing only: ruler, envelope, regions and chips, playhead with display link, minimap, states, appearance. Behind `-SMPLoopWaveform YES` (default off); the panel shows it instead of `LoopTimeline`. | AppTests for the label order and tick labels; manual idle CPU | Shippable: off by default |
| 6 | Pointer: click/seek, ruler scrub, draft and inline Add Loop, edge/move drags, double-click, cursors, time chip, autoscroll, context menus. Selection moves into `LoopsSession`. | UI: create, adjust, delete/undo (flag on in tests) | — |
| 7 | Trackpad: pinch, smart zoom, pan with momentum and rubber band, ⌘-scroll, wheel; minimap pan/resize/jump; Follow and the Follow button | Unit: covered in 2; manual §9.4 1 and 4 | — |
| 8 | Loops menu (moves the Controls group, adds §5.1), focus gating, key rules (§5.2) in the lane's `keyDown` | UI: zoom via menu, keyboard via menu, keys don't leak; `CoverageShellTests` paths | Shippable alone: the items are disabled without a waveform |
| 9 | Accessibility tree and announcements. **Flip the default on**, delete `LoopTimeline*`, update ab-repeat.md (§2.3) and QA.md. | UI: waveform appears, count advances; VoiceOver manual pass | The reviewer re-checks the simplicity guard here |
| 10 | Edit Loops… window: scene, autosaved frame, toolbar and transport, shared content, cross-window undo rule | UI: Edit Loops window; AppTests: undo rule | — |
| 11 | Record the §8 results; HANDOFF status line "Loop editor"; release note | — | Release note (draft): "Loops: see the song's waveform while you make loops. Drag across it and click Add Loop, pinch or ⌘-scroll to zoom, and drag a loop's edges to fine-tune it. Loops › Edit Loops… opens a larger editor." |

## 11. Open questions (each with a recommended answer)

1. **⌘1 is View › Songs**, so Zoom to Selected Loop needs another key. → **⇧⌘0**, next to ⌘0 (Zoom to Fit).
2. **Where do the waveform commands go?** → A **top-level Loops menu**; the Controls loop group moves into it with the same
   shortcuts. It's more discoverable than a longer Controls menu and easy for XCUITest. `CoverageShellTests` gets updated.
3. **Drag on empty space: draft + Add Loop (brief) or create on release (today)?** → **Draft + Add Loop**, with the inline
   button and Return: still one gesture plus one click.
4. **Double-click a loop: focus its numbers (brief) or play it (today)?** → **Focus its numbers.** Return, the row ▶ and the
   context menu play it.
5. **Snap to zero crossings by default?** → **Not in v1.1.0** (reviewer B1, lead-accepted; see §1 non-goals and §4.4).
6. **Analyzer QoS: `.utility` (built) or `.background` (brief)?** → **`.utility`** for the song on screen (§7.2).
7. **With Int16, peaks pass 5 MB for songs longer than about 55 min.** → **Cap level 0 at 600 k buckets** by doubling the
   bucket size (§7.1), rather than switching to Int8 (half the size, but quiet passages get coarse).
8. **Can any loop's edges be dragged, or only the selected loop's (today)?** → **Any loop's**, as in Logic and GarageBand,
   with the cursor showing it. Ties go to the selected loop.
9. **Undo with the panel and the window open together?** → **The latest window owns loop undo**: registering a step clears
   loop steps from the other window's manager (§7.6). A shared app-wide manager would need window-delegate surgery in SwiftUI.
