# AB Loop Player 2: the practice player

What the app does, for 2.1. What changed in each version is in `docs/release-notes/`.

**Who it's for:** someone learning Japanese who has a course on their Mac as a folder of audio files. They open the
folder and play a lesson. They mark the phrases they want to practise, and the app repeats each phrase as many times
as they ask, with pauses to repeat after it. There's no library, no settings and no technical words.

## 1. The window

There's one window: a sidebar of folders on the left, the track list on the right, and the practice bar at the bottom.
There's no inspector and no search. Its title is the selected folder's name (none when no folder is selected, never the
app's name). It opens at 900 × 692 pt (less on a smaller screen, down to the minimum), and its minimum size is
900 × 600 pt; the sidebar is 180–320 pt wide (220 at first) and can be hidden. Closing the window quits the app (after
saving).

**Everything about loops happens in this one window,** in the practice bar at the bottom. There's no loop window,
popover, sheet or Edit Loops… command. When a file has several loops, the bar lists them all, one line
each, with their settings in aligned columns, so they read at a glance. If you want more room, drag the divider
above the bar to make it taller.

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ ● ● ● [sidebar toggle]                    Lesson 3                             │ the one toggle; the title
├───────────────────────┬──────────────────────────────────────────────────────┤
│ FOLDERS               │  00 Introduction                                      │
│ ▾ Japanese Course     │  01 Greetings                                         │ the track list
│   ▸ Dialogues         │🔊02 At the Station                                    │ (playing)
│   ▾ Lesson 1   🔊     │  01 Shopping                                          │
│   ▸ Lesson 2          │  02 Bad Copy                     Can't play this file │
│ ▸ Podcast Japanese    │  …                                                    │
│ [+]                   │                                                       │
╞═══════════════════════╧══════════════ (drag to resize) ══════════════════════╡ divider
│ 02 At the Station   ·  Japanese Course › Lesson 1                             │ title line
│ ⏮ ⏯ ⏭   0:42 ━━━━━━━━━━━━●━━━━━━━━━━━━━━━━━━━━━━━━ −1:28   [−] 0.8× [+]   🔈━━  │ controls + slider
│ ▁▂▃[▓1×3▓]▅▇▅▃▂▁▂[▓2×3▓▓]▃▂▁▂▃▅▇▅[▓3×3▓]▂▁▂▃▅▇▅▃▂▁▂▃▅▃▂▁▂▃▅▇▅▃▂▁▂▃▅▃▂▁▂▃▅▇▅  │ waveform
│ (Loops ●)   Pause between loops [−] 2 s [+]        Loop 2 · 1 of 3 · next in 1 s│ loops row
│   On   Loop  Part               Plays                     Pause between plays │ column titles
│   [✓]   1    0:12.3 – 0:15.8    [−]  3 [+]   [ ] Forever     [−] 1 s [+]    🗑 │ X
│ ▶ [✓]   2    0:31.2 – 0:35.8    [−]  3 [+]   [ ] Forever     [−] 1 s [+]    🗑 │ Y: playing, selected
│   [✓]   3    0:48.0 – 0:52.4    [−]  3 [+]   [ ] Forever     [−] 1 s [+]    🗑 │ Z
└──────────────────────────────────────────────────────────────────────────────┘
```

The sketch shows the user's example: loops X, Y and Z (numbered 1, 2, 3), each played 3 times with 1 s between plays,
and 2 s between loops. Playback is in Y's pause after its first play.

### 1.1 Header (the title bar)
- One sidebar toggle, the system's, next to the window's buttons, in the same place whether the sidebar shows or not
  (decisions 37 and 40); View › Show/Hide Sidebar (⌃⌘S) and dragging the sidebar closed do the same, and it's
  remembered. The standard toolbar holds only that toggle and the sidebar's separator, so nothing can overflow into a
  "»" while the sidebar opens. No Back button, no path, no Open Folder… button.
- The window title is the selected folder's name.

### 1.2 The sidebar: your folders, as trees (like Finder)
- **Top level:** the folders you added, in the order you added them, under one **Folders** heading. The app can only
  see folders you give it (it's sandboxed), so there's no browsing of the whole disk.
- **Adding a folder:** the **+** button at the bottom of the sidebar, **File › Add Folder… (⌘O)**, dragging folders
  from Finder onto the sidebar or the window, or dropping one on the app's Dock icon. Each one is remembered with a
  security-scoped bookmark. Adding a folder that's already there (or inside one that is) selects it instead;
  adding the folder that holds one that's there puts it in that one's place, with that one inside its tree, and a folder
  selected inside it stays selected.
- **Removing:** **Remove from Sidebar** in its context menu, or ⌫ with it selected. The files are never touched.
- **The tree:** each folder with subfolders has a disclosure triangle. → opens and ← closes the selected folder, like
  Finder; ⌥-click on a triangle opens or closes everything under it. Subfolders are in Finder's order
  (`localizedStandardCompare`).
- **What shows:** under your folders, only subfolders with playable audio somewhere below them, so there's no empty
  clutter. Hidden folders (dot names and Finder-hidden ones), packages and bundles (.app, .photoslibrary, .logicx,
  .xcodeproj, .framework…) and node_modules folders are left out; symlinked folders aren't followed.
  A folder you added stays even if it has no audio (the list says so).
- **Selecting:** one click on any folder, yours or a subfolder, shows its tracks on the right, as in Finder.
- **Marks:** a speaker icon on the folder the playing file is in, or, if that folder is inside a closed one, on the
  nearest closed folder you can see.
- The sidebar can be hidden (View › Hide Sidebar, ⌃⌘S), and its width is remembered.

### 1.3 The track list: every audio file under the selected folder
- **One flat list** of every playable file under the selected folder, in its subfolders too, at any depth.
- **Order:** Finder's order, walked depth-first. At each level, files and subfolders are sorted together by name
  (Finder's default, folders not kept on top), so "00 Introduction" comes before "Lesson 1/…", and Lesson 1's files
  come before Lesson 2's. Names sort the way Finder sorts them: "2" before "10", Japanese names, and names stored in
  decomposed Unicode (NFD) alike.
- **Names only:** each row is the file's name without its extension, with no column titles. The list can't be
  sorted: the order is the course's order. The playing file's folders show in the practice bar's title line.
- **Reading:** the list is read off the main thread and fills in as files are found; a small "Reading… 1,240 files"
  line shows until it's done. It's read again when a folder is selected and when you come back to the app. It doesn't
  watch folders live.
- **What's listed:** only files the Mac can play (MP3, M4A/AAC, WAV, AIFF, FLAC, CAF…). Hidden files and other files
  are left out. A subfolder the Mac won't let the app read is skipped.
- Rows are 32 pt high, and the whole row is the click target.

**Playing:**
- Double-click a track, or select it and press Return. It plays, then the tracks after it in this list, across
  subfolders, to the end. After the last track, playback stops. Pressing Play starts that track again from its
  beginning.
- **The queue is the list playback started from.** Selecting other folders doesn't stop or change playback. A track
  played while its folder is still being read gets the whole list once the read is done.
- **Previous:** back to the start of the track, or to the previous track in its first 3 seconds. With Loops on, it
  restarts the first loop instead, and goes to the previous track only from the first loop's first play.
- **Next:** the following track. It's dimmed on the last one.
- **A file that can't be played:** once playback has tried it, it's greyed, with a small "Can't play this file" at
  the row's trailing edge. Playback skips it.
- **The playing track:** a speaker icon (the other rows have a music note) and an accent-coloured name, also when you
  browse away and come back. Clicking the title in the practice bar shows it: it selects the queue's folder in the
  sidebar and scrolls to the track.

### 1.4 The practice bar (bottom)

**Height:**
- **With no file,** the bar is one line: the transport buttons, dimmed, and "Double-click a file to play it". The list
  gets the room.
- **By itself,** the bar fits its loops: one line for the hint when there are none, then one more line per loop, up to
  four. With more loops, the list scrolls inside the bar.
- **Drag the divider** above the bar to make it taller or shorter. From then on, the bar keeps your height
  (remembered). Double-click the divider to go back to fitting. The track list always keeps at least three rows.

**From top to bottom:**

1. **Title:** the file name on its own line, then its folder path, dimmed ("02 At the Station ·
   Japanese Course › Lesson 1"). Clicking it shows the track in the list (§1.3).
2. **Playback:**
   - Previous, Play/Pause and Next (Play/Pause is the larger one, 36 pt);
   - **a plain playback slider**, with the elapsed time on its left and the remaining time on its right
     ("0:42", "−1:28", monospaced digits). It fills the free width. Clicking or dragging it moves the playhead, like
     clicking the waveform; dragging it never makes a loop. Focused, ←/→ move 5 s. It's updated only as often as it
     needs to be, so it costs no CPU worth measuring;
   - Speed **[−] 0.8× [+]**;
   - the volume slider.
3. **Waveform (96 pt), the scrubber:**
   - the playhead;
   - each loop as a tinted band with its number and repeat count ("2 ×3", "2 ∞"; just "2" for one play);
   - **the loop playing now,** also during its pauses: its own colour (orange, or blue when the accent
     colour is warm), a solid outline and a ▶ before its number, so it reads without colour too. The loop list's ▶
     number takes the same colour;
   - loops that are off, grey (every band is grey while the Loops switch is off);
   - a thin overview strip below, only when zoomed in. Its space is always kept, so zooming doesn't move anything.
4. **Loops for this file:**
   - the **Loops** switch, standing alone at the left, not grouped with anything (dimmed until the file has a loop);
   - **Pause between loops [−] 2 s [+]** (dimmed with fewer than two loops);
   - on the right, the status line (§2.3).
5. **The loop list: every loop of the file, one line each, in time order** (the same order and numbers as the
   waveform):
   - **On** checkbox;
   - the loop's number;
   - its part of the file ("0:31.2 – 0:35.8");
   - **Plays [−] 3 [+]**, with **[ ] Forever** beside it (Forever dims the number);
   - **Pause between plays [−] 1 s [+]**;
   - a **Delete** button (a trash icon, help tag "Delete Loop 2").
   - **Layout:** small column titles sit above the lines, so each line holds only values and controls, and the
     values line up down the columns. Rows are 30 pt. A stepper's number can also be clicked and typed, and
     − / + repeat while held.
   - **Marks:** the playing loop has a ▶, and a loop that's off is dimmed.
   - **Selection, both ways:** clicking a line or a band selects that loop in both places. Selecting a loop scrolls
     its line into view, and its band if you're zoomed in. Every line can be edited directly, selected or not.
   - **No loops:** the list area shows the hint (§3).

**No text is ever clipped:**
- every label and value gets room for its longest form ("Pause between plays", "−88:88", "1.25×", "99", "Forever",
  "88:88.8 – 88:88.8");
- only the title line can shorten, in the middle, so the lesson number stays visible ("02 At the Sta…ation"); the
  folder path shortens first;
- the full name is in a help tag and is what VoiceOver reads.

**Speed:**
- steps: 0.5× · 0.6× · 0.7× · 0.8× · 0.9× · 1× · 1.1× · 1.25× · 1.5×;
- the voice keeps its natural pitch;
- also in Controls › Speed.

**Volume:** the app's own slider. The Mac's volume keys still work as usual.

## 2. Loops

### 2.1 How loops play (the user's rule; required)
- **Each loop plays a number of times** (1–99) or **forever**, with **its own pause between plays** (0–60 s).
- **From one loop to the next**, the file's **pause between loops** (0–60 s) applies.
- **Order:** loops play in the order they start in the file.
- **Loops that are off** are skipped, with no pause for them.
- **With the Loops switch on and at least one loop on, playback never leaves the loops** (decision 43):
  - it stays in the loop you're in; before or between loops it goes to the next one, and after the last one to
    the first. A seek into a loop starts it at play 1; a seek to before a loop plays on into it; a seek after the
    last loop goes to the first;
  - it jumps from loop to loop;
  - after the last play of the last loop that's on, the file's pause between loops applies, then the first loop
    that's on starts again at play 1, every count starting over, and so on (a single loop repeats with itself);
  - it ends only when you stop, pause, pick another file or turn the loops off: the file never plays to its end
    on its own, and the next file never starts on its own;
  - a file that has loops on starts at its first loop (a relaunch keeps the place it was at);
  - Next Loop on the last loop goes to the first.
- **While playing:** turning the switch off plays on from where you are, then the next file. Turning the loop that's
  playing off, or deleting it, goes on to the next loop that's on, after the last to the first; with none left on,
  the file plays straight through.
- **With the switch off, or every loop off or deleted:** the file plays straight through, then the next file. The
  loops are kept.
- **Timing is exact:** the engine schedules every play and pause on the sample, also after a speed change or a move of
  the playhead.
- **The user's example:** loops X, Y, Z, each played 3 times, 1 s between plays, 2 s between loops. It plays
  X·1s·X·1s·X · 2s · Y·1s·Y·1s·Y · 2s · Z·1s·Z·1s·Z · 2s · X·1s·X… and so on.

### 2.2 Making and changing loops
- **Make one:** drag across the waveform, at least half a second. **The loop exists as soon as you let go**, with
  no Add button. It becomes selected, Loops turns on, and playback jumps to its start (playing if it
  was playing). ⌘Z undoes it. A shorter drag, or a click, just moves the playhead.
- **With the keyboard:** Controls › Loops › Start Loop Here (⌥⌘[; it marks 0.2 s before the playhead, for reaction
  time), then End Loop Here (⌥⌘]).
- **Select:** click its band in the waveform or its line in the list. Double-click either one to play the loop from
  its start. Esc deselects it.
- **Adjust:** drag a loop's edge to change where it starts or ends, or drag its middle to move it.
- **Zoom and move:**
  - pinch, or ⌘-scroll, to zoom (or Controls › Zoom In, Zoom Out, Zoom to Fit, which zoom around the playhead);
  - two-finger scroll to move along the file;
  - when zoomed in, the view follows the playhead; after you scroll away, a **Follow** button brings it back.
- **Change how it repeats:** use its line in the list: Plays, Forever and Pause between plays. Every change can be
  undone with ⌘Z.
- **Turn one off:** untick its **On**, or right-click its band or line › Turn Off.
- **Delete:** its trash button, ⌫ for the selected loop, or right-click › Delete. There's no confirmation; ⌘Z brings
  the loop back.
- **Defaults:** a new loop takes the values you set last. The first time, that's 3 times with 1 s between plays. A
  file's pause between loops starts at the last one you set (2 s the first time).
- **Numbering:** loops are numbered by position: Loop 1 is the earliest in the file. Loops may overlap.
- **Next and Previous Loop** (§4): Previous Loop restarts the loop playing when you're more than 2 s into it.

### 2.3 Status line (right end of the Loops row)
| What's happening | Text |
|---|---|
| Playing a loop | Loop 2 · 1 of 3 |
| A loop set to Forever | Loop 2 · play 4 · forever |
| Pause between plays | Loop 2 · 1 of 3 · next in 1 s |
| Pause between loops (after the last, before the first) | Loop 3 next in 2 s |
| Marked a start with the keyboard | Loop start set · press ⌥⌘] at the end |
| End Loop Here less than half a second after the start | Too short · press ⌥⌘] a bit later (for 3 s; the start stays marked) |
| Playing up to a loop (after a seek) | Loop 2 next |
| The file has loops, but the switch is off (or every loop is) | Loops are off |

These are the exact words ("s", not "sec"). The seconds count down in whole seconds, rounded up. The status line is
reserved space, so it never shifts the controls around it. Tests check the start of the text and "next in", not the
number of seconds.

## 3. Every state and its words

Quoted text is the app's wording; the app itself uses curly apostrophes (’).

| State | What you see |
|---|---|
| First launch, no folders | The sidebar is empty apart from **+**. In the middle: a big button **Add a Folder with Your Audio Files**, then "or drag a folder here". No practice bar yet. |
| Dragging a folder over the window or the sidebar | An accent outline and "Drop to add this folder". Dropping a folder on the app's Dock icon adds it too. The new folder is selected. |
| Dropping files instead of a folder | A friendly line for a few seconds: "Drop the folder that holds your files, not the files themselves." Nothing else changes: the Mac only lets the app read what you drop. |
| Folders added, none selected | "Select a folder". |
| A folder is selected, nothing played yet | The bar is one line: the transport buttons, dimmed, and "Double-click a file to play it". |
| The list is still being read | Rows appear as they're found; "Reading… 1,240 files" shows above the list until it's done. |
| The selected folder has no audio files, even in subfolders | "No audio files in this folder". |
| A sidebar folder is gone (moved, renamed, drive unplugged) | Its sidebar row is dimmed with "Folder not found". Selecting it shows "Can't find “Japanese Course”" · "It may have been moved or renamed, or its drive isn't connected." · **Locate…** · **Remove from Sidebar**. Locate… brings the folder's selection, queue and open folders along; a folder that's in the sidebar already (or inside one) is used, not added twice. |
| The Mac no longer lets the app read a sidebar folder | Its sidebar row is dimmed with "Folder not found". Selecting it shows "Add “Japanese Course” again to keep using it" · **Locate…** · **Remove from Sidebar** |
| A subfolder can't be read | It's skipped, in the sidebar and in the list. |
| The waveform is still being drawn | A flat line with a soft shimmer. Clicking to move the playhead already works. |
| The waveform can't be drawn | "The waveform can’t be shown because the file couldn’t be read." (or "…couldn’t be found.", "…for this audio format.") |
| A file can't be played | Its row is greyed: "Can't play this file". Playback skips it at once. |
| The sound output won't start again (slow AirPods) | Playback pauses on the file, which isn't marked "Can't play this file"; Play tries again. |
| A file was moved or deleted while playing or waiting its turn | The next track plays, and the list refreshes. |
| The saved loops can't be read (a damaged file) | Once: "Your saved loops couldn't be opened, so the app started fresh. The old file was kept." with OK. The damaged file is set aside as State-2.1-unreadable.json (-unreadable-2.json and so on if there's one already), never replaced by the next save. If it can't be moved, it stays, and nothing is saved that session. |
| The file has no loops | The loop list's one line: "Drag across the waveform to make a loop" |
| Playing / pause countdown | The status line (§2.3) |
| A new version is out (checked about 10 s after launch, at most once a day) | A window with what's new: **Skip This Version**, **Remind Me Later**, **Download** (opens the release's DMG). |

## 4. Menus and keys

- **App menu:** About, Check for Updates…, Hide, Quit. There's no Settings item.
- **File:**
  - Add Folder… ⌘O;
  - Remove from Sidebar ⌫ (a sidebar folder you added is selected);
  - Close ⌘W.
  - There's no Open Recent and no Back: the sidebar replaces them.
- **View:** Show/Hide Sidebar ⌃⌘S.
- **Edit:** Undo and Redo (for loop changes) and the standard items.
- **Controls:**
  - Play/Pause: Space
  - Next File: ⌘→
  - Previous File: ⌘←
  - Back 5 Seconds: ⌥⌘←
  - Forward 5 Seconds: ⌥⌘→
  - **Loops ▸**
    - Turn Loops On/Off: ⌃⌘L
    - Start Loop Here: ⌥⌘[
    - End Loop Here: ⌥⌘]
    - Next Loop: ⇧⌘→
    - Previous Loop: ⇧⌘←
    - Delete Loop: ⌫ (a loop is selected)
  - **Speed ▸**
    - Slower: ⌘−
    - Faster: ⌘=
    - Normal Speed: ⌘0
    - the steps, with a checkmark on the current one
  - Zoom In, Zoom Out, Zoom to Fit (the waveform). **No shortcuts:** ⌘−, ⌘= and ⌘0 are speed only.
- **Window and Help:** the standard menus.
- **In the sidebar:** ↑/↓ select a folder (its tracks show at once); → opens and ← closes it; ⌥-click on a triangle
  opens or closes everything under it; ⌫ removes a folder you added.
- **In the list:** ↑/↓ select; Return plays the track; Space plays or pauses.
- **On the playback slider** (Tab moves to it): ←/→ move 5 s.
- **In the waveform** (Tab moves to it): ←/→ move the playhead 1 s; Esc deselects. Tab and ⇧Tab move through every
  bar control.
- **Media keys and AirPods:** play/pause, next and previous (by file). Now Playing shows the file name and the folder,
  and can move the playhead and change the speed. Unplugging headphones pauses playback.

## 5. VoiceOver

| Control | Label | Value or extra |
|---|---|---|
| Sidebar folder | "Lesson 1" (an outline row, expanded or collapsed) | ", playing" / ", folder not found" |
| Track row | "02 At the Station" | ", playing" / ", can't play this file" |
| Title line | "02 At the Station" (a button: shows it in the list) | "in Japanese Course, Lesson 1" |
| Transport | Previous File · Play or Pause (what a press does) · Next File | |
| Playback slider | Position, adjustable | "0:42 of 2:10". Increment and decrement move 5 s |
| Time | Elapsed · Remaining | "0:42" · "1:28" |
| Speed | Speed (with Slower and Faster buttons) | "0.8 times" |
| Volume | Volume | percent |
| Waveform | Waveform (a group) | "0:42 of 2:10, 3 loops" |
| Playhead (in the waveform) | Playhead, adjustable | "0:42 of 2:10". Increment and decrement move 5 s |
| Each loop (in the waveform) | "Loop 2, 0:31 to 0:35, plays 3 times, on" ("forever", "off") | "playing" while it plays (also in its pauses). Press selects it |
| Loops switch | Loops | on / off |
| Pause between loops | Pause between loops | "2 seconds" |
| A loop's line | "Loop 2, 0:31 to 0:35" (row) · Loop 2 on · Loop 2, plays · Loop 2, play forever · Loop 2, pause between plays · Delete Loop 2 | "3" · "1 second" |

**Other controls:** the sidebar's + is "Add Folder"; the divider is "Practice bar height" (adjustable); the overview
strip is "Visible part"; the waveform's Follow button is "Follow Playhead".

**Announcements:** "Loop 2 made", "Loop 2 deleted", "Loop 2 on" / "Loop 2 off", "Start marked at 0:42" (⌥⌘[),
"Showing 0:30 to 0:45" after a zoom from the keyboard or the menu, and "Loop 2" when playback moves to
another loop (not every countdown tick).

## 6. What's remembered
On a relaunch, the app comes back exactly where you left off:
- **The sidebar:** your folders (security-scoped bookmarks) and which folders are open.
- **The selected folder** and where the list was scrolled.
- **Each sidebar folder's list,** saved in the app's Caches after every read (decision 45). At launch it shows at
  once, then the folder is read again in the background, and only the folders whose modification date changed are
  read again (adding, removing or renaming an item changes its folder's date), so files added, removed or renamed
  while the app was closed show up then. The files' sizes are read again too. A missing or damaged saved list just
  means a full read, without a message. Nothing watches folders while the app runs.
- **The queue's folder, the track and the place in it.** The app reopens there, paused; it never starts playing by
  itself. With Loops on, it reopens at the loop you were in (or the track's first loop), ready to practise. The track
  comes back first, straight from what was saved, before any folder is read, however big the sidebar folders are:
  its name, place, waveform and loops show, and Play works. The bar has its shape for it from the first frame (the
  name, and room for its saved loops), from what was saved alone; Play pressed before the track is loaded plays it once
  it is. The queue's list joins it when it comes (the cached list, then the one read), leaving the track and its place
  as they are. Next pressed before then (and the track's end) waits for the list, then happens. A track that's gone
  isn't restored, without a message: the bar goes back to empty (DEFAULT TAKEN: it may show the name for a moment).
- **Each file's loops and loop settings, and its Loops switch,** and the values new loops start with. Saved in one
  small file in the app's container (State-2.1.json). If
  a course folder is moved, a file's loops follow it by file name and size.
- **Speed, volume, the window's size, the sidebar's width and the bar's height** (the window's size and the bar's
  height are in the app's user defaults).

**From the earlier versions (2.0 and 1.x, under the old name):** AB Loop Player 2.1 is a new app, with its own bundle ID and certificate,
so it starts fresh: folders are added again, and loops and settings start over. Nothing of the old app's is read or
changed, and both can be installed side by side.

## 7. For the builders and the UI suite

**Accessibility identifiers:**
- Sidebar: `sidebar.list` (an outline; rows found by name), `sidebar.add` (the + button). The empty state:
  `empty.addFolder`. The missing-folder state: `folder.locate`, `folder.remove`.
- The track list: `tracks.list`; its rows are `tracks.row`, found by name; the reading line is `tracks.reading`.
- The bar: `bar.title` (the title line's button), `bar.previous`, `bar.playPause` (labelled with what a press does:
  "Play" or "Pause"), `bar.next`, `bar.position` (the playback slider, value "0:42 of 2:10"), `bar.elapsed`,
  `bar.remaining`, `bar.slower`, `bar.speed` (value "0.8 times", as in §5), `bar.faster`,
  `bar.volume`.
- The waveform: `bar.waveform` (a group); `bar.playhead` (its adjustable child); `bar.waveform.loop.N` (one child per
  loop, N counted from 0 in time order; pressing it selects the loop); `loops.waveform.follow`,
  `loops.waveform.minimap`.
- Loops: `loops.toggle`, `loops.pauseBetween` (value "2 seconds"; the field shows "2 s"), `loops.status`.
- Each loop's line (N counted from 0 in time order, the same N as `bar.waveform.loop.N`; a loop that starts past the
  file's end is only in the list, so the waveform skips its N):
  - `loops.row.N` (the line);
  - `loops.row.N.enabled`, `loops.row.N.part` (value "0:31.2 – 0:35.8");
  - `loops.row.N.times` (value), `loops.row.N.forever`, `loops.row.N.pause` (value), `loops.row.N.delete`;
  - the steppers' buttons: `loops.row.N.times.less` / `.more` and `loops.row.N.pause.less` / `.more`;
  - likewise `bar.slower` / `bar.faster` for speed and `loops.pauseBetween.less` / `.more`.
- `loops.hint` (the no-loops line), `bar.hint` (the no-file line) and `bar.divider` (the divider above the bar).
- The update window: `update.download`, `update.later`, `update.skip` and the other `update.*` items.

**Test hooks (DEBUG builds only):**
- **`-SMPTestFolder <path>`:** the app copies that folder into a fresh place in its own container and adds it to the
  sidebar as if the user had chosen it (selected). The UI-test runner is sandboxed and can't write fixtures or
  /private/tmp, so tests change files only through the app.
- **`-SMPScratchState <name>`:** state that survives a relaunch, kept apart from real use.
- **`-SMPEphemeralDefaults`:** a throwaway store for every other test.
- The other launch arguments (the soak, the update check, appearance, the hang watchdog) are in
  `App/Sources/App/LaunchEnvironment.swift`.

**Fixtures:** `scripts/make-fixtures.sh` makes `Course`: files of 24–30 s whose names only sort right naturally
("1", "2", "10"), a Japanese name, a file that isn't audio and one that isn't listed, and `Lesson 1` with a subfolder of
its own, so the recursive order shows. With `FIXTURE_BIG=1` it also makes `Big` (1,000 files in about 100 folders),
and with `FIXTURE_HUGE=1` `Huge` (10,000 files), for the scanning budgets (§8).

**UI suite:** eight end-to-end flows; the details underneath are core and app tests.
`docs/v2-tests.md` maps every test to the behavior it covers.
1. The first launch (the empty state).
2. The sidebar: the course's tree, a subfolder's list, the recursive list in its order, and playing across subfolders.
3. Next and Previous through the list, skipping an unplayable file; the playback slider seeks.
4. Drag makes a loop (⌘Z removes it), and its line edits it: plays, forever, pause, on/off, delete and undo.
5. The user's example values, with the countdown.
6. Speed.
7. Every control has a label for VoiceOver (an accessibility audit).
8. A relaunch restores the sidebar folders and what's open (→ opens a folder first), the selection, the queue, the
   track and its place, the loops and the speed.

There's also the opt-in perf test (§8).

## 8. Lean and fast

The app does as little as possible, so it starts at once and runs cool. These are the budgets, for the Release build
on mbp2, measured at the gate.

| Budget | How it's measured |
|---|---|
| Relaunch to the last track restored ≤ 0.5 s, whatever the size of the sidebar folders (its name, place, waveform and loops showing, Play working) | Probe row: relaunch with the tests session's Documents-like fixture (~100k folders, ~1M files, ~1k audio) in the sidebar, cold and warm; the app's log line "Restored the last file N ms after launch (loading it: N ms)" (from the app's models being made), with the window's first frame from the launch test |
| Cold launch to a usable window < 0.5 s, also with several sidebar folders | Opt-in UI perf test `PracticePerfTests.testColdLaunch` (`SMP_PERF=1`, `XCTApplicationLaunchMetric`, median of 5, on its own scratch state with the course in the sidebar); gate step: the Release app's first window with several sidebar folders, median of 5 |
| 1,000 files nested in about 100 folders listed < 100 ms (warm); 10,000 within 1 s, rows appearing as they're found | Opt-in core perf tests on the recursive scanner (made in a temporary folder). Gate step: drop `Big` and `Huge` (`FIXTURE_BIG=1` / `FIXTURE_HUGE=1 scripts/make-fixtures.sh`) on the running app and read its log line "Listed N files in N ms (N folders at the top)" |
| Selecting a folder never stalls the main thread > 16 ms | The scan runs off the main thread, is cancelled when its folder is read again, and hands rows over in batches. Gate step: the action probe selects folders (below) |
| Idle CPU 0% (paused: no timers, polling or animation) | Gate step: a file paused for 60 s, `top -l 60 -s 1 -pid <pid>`. Mean ≤ 0.1% |
| Playing ≤ 2% CPU, playhead and playback slider included | Same, while playing with loops on (the playhead's display link runs only while playing; the slider updates no more often than it moves a point) |
| The cached list visible ≤ 0.5 s at a relaunch, whatever the size of the sidebar folder; what changed while the app was closed (a file added, deleted or renamed, a folder moved) shows once the folder's read again | Probe row: relaunch with the Documents-like fixture, the app's log line "Showed the saved read of a sidebar folder: N files, N ms", then "Listed N files in N ms"; the read after a relaunch re-reads only changed folders (~0.1 s of CPU for the fixture's ~40,000 folders). Core test `FolderListingTests.theCacheKeepsTheListAndTheNextReadFindsWhatChanged` |
| Memory < 60 MB, also with a huge sidebar folder | Gate step: `footprint <pid>` after a minute of playing with loops; the relaunch probe row with the Documents-like fixture |
| No main-thread stall > 16 ms, from the first idle after launch (the first layout counts toward launch) | Every action ≤ 16 ms, at p90 and max, with no exceptions: loop jumps, double-clicks on a loop's line, the Loops switch, file changes (Next, Previous, a double-click, the next file starting by itself) and selecting a folder. Gate step: the self-driving action probe on the Release build (the app posts its own key and mouse events; each run-loop busy period is timed; no XCTest, whose accessibility queries stall the app by themselves). The hang watchdog (`-SMPHangWatchdog 16`) logs stalls in the soak; it samples every 100 ms, so it can miss short ones |

How the app keeps to them:
- at launch the window shows once the sidebar folders' saved lists are in (at most 100 ms after the start; at once
  without them), so its first frame has the tree and the list and their first layout is launch's; the last file is
  restored meanwhile, as soon as it's ready;
- folders are read off the main thread, cancellably, and the list fills in batches; each read is saved, and the next
  one re-reads only the folders whose date changed;
- the audio graph is made off the main thread, and audio I/O runs in 128-frame cycles, so the player's stops and starts
  (a loop jump, a seek, the next file) wait only briefly on the main thread;
- nothing runs while paused;
- waveform peaks are bounded and cached on disk;
- one JSON file is written atomically, at most once a second.

## 9. Not in 2.1
Library sections, playlists, multiple queues, search, shuffle and repeat modes, tags and artwork, lyrics, the queue
and Now Playing panels, the equalizer, sleep timer, YouTube downloads, a settings window and loop names. Browsing the
whole disk, sorting the track list's columns, live folder watching and Open Recent. Loop windows, popovers and sheets
(§1).
