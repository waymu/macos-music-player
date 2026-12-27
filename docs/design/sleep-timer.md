# Sleep timer and "Stop After Current Song"

Status: implemented on `feature/parity`. Owner: parity. Related: `docs/research/android-features.md` §4.5, §7;
`docs/research/android-ui.md` B7, B10, B16; `docs/review/android-parity.md` (rows ST-*).

## Why

The user asked for two things the Android app doesn't really have:

1. a sleep-timer option to **wait until the last song finishes** instead of cutting it off;
2. **Stop After Current Song** as a standalone action.

Upstream still has the preference `sleep_timer_play_last` (default `false`), but nothing calls its setter or reads
its getter (`D/interactors/sleep_timer/SleepTimerInteractor.kt:63`, `DA/repositories/settings/SettingsRepositoryImpl.java:433-439`).
It was never shipped. So both features are new on macOS. They use one mechanism and one indicator.

What upstream does ship, and we keep:
- the countdown runs only while music plays, so pausing freezes it;
- at zero playback pauses (no fade) and the timer turns off;
- the last chosen duration is remembered (default 30 min), but a running timer isn't restored after a relaunch;
- the persistent "Play once" repeat mode (`RepeatMode.PLAY_COMPOSITION_ONCE`): every song stops at its end, and
  playback stays on that song, paused at 0:00 (parity PM-5). Stop After Current Song and Finish Current Song end the
  same way (below), so there is one rule for "stop at the end of this song".

## Model

One player flag does all the work:

```swift
// PlayerController
public var stopsAfterCurrentSong: Bool   // observable, not persisted
```

- While it's on, the player schedules **no gapless next item**. When the current song ends, **the same song stays
  current, paused at 0:00** (Android's "Play once", PM-5 / SLP-5). The next Play plays it again. This is the one
  stop rule: the "Stop After Each Song" repeat mode and the sleep timer's Finish Current Song use the same code path
  and end state (`PlayerController.stopsAtEndOfCurrentItem`, `finishCurrentItem()`). It doesn't depend on the repeat
  mode or on where the song is in the queue: the last song stays current too (no wrap to the first).
  - With active loops the song starts at its first loop, so that's where it stops (as Repeat One restarts it).
  - Until 2026-12 ours moved on to the next song and paused there; the deep pass (theme T1) adopted Android's rule.
- The flag clears itself when it fires. It also clears when the user turns it off. It isn't persisted: a relaunch
  never starts playing anyway.
- Skipping to another song while it's on keeps it on, so the player stops after *that* song. The rule is "stop after
  the song that's playing", and it's easy to explain.
- A song whose active loops include one set to repeat **forever** never ends on its own (the loop engine only
  reports the end of the last loop). The flag then waits, which is what the user asked for. The sleep timer doesn't
  wait in that case: it pauses right away (below), so a timer always stops playback.

The sleep timer gains one remembered preference:

```swift
// SleepTimer
public var finishesCurrentSong: Bool   // UserDefaults "sleepTimer.finishesCurrentSong", default false
```

When the countdown reaches zero:
- **off** (default, Android behaviour): pause now and turn off;
- **on**: turn off and set `player.stopsAfterCurrentSong = true`. The rest of the song plays, then playback stops on
  it, paused at 0:00.
  If nothing is loaded, or the current song's active loops repeat forever (it would never end), it pauses right
  away instead.

## UI

- **Controls menu**
  - `Stop After Current Song`: a checkmark toggle bound to the flag, placed after Repeat. It's disabled when there's
    no current song.
  - `Repeat ▸ Off / All / One / Stop After Each Song`. The persistent Android "Play once" mode keeps its behaviour.
    It gets a label that can't be confused with the one-shot toggle; it used to be called "Stop After Current Song".
  - `Sleep Timer ▸ Off · 15 Minutes … 2 Hours · Custom… · — · ✓ Finish Current Song`. The last item is a remembered
    toggle that applies to whatever timer runs.
- **Player-bar chip** (B10). It shows while a timer runs **or** the flag is on:
  - `⏲ 12:34`: countdown;
  - `⏲ End of Song`: the player will stop when this song ends. The flag can come from the timer or from the menu.
  - The popover shows "Playback stops in 12:34" / "Playback stops after this song". Its buttons are `Turn Off` and
    `Change…`. "Turn Off" also clears the flag.
- **Custom sheet** also has the `Finish current song` checkbox, so the option is visible where the timer starts.
- **Dock menu**: a `Stop After Current Song` item with a checkmark.

## Edge cases

| Case | Behaviour |
|---|---|
| Timer fires while paused | Can't happen: the countdown only runs while playing. |
| Finish option on, but the song ends within the last tick | The flag is set first, so it applies to the boundary that follows. |
| Gapless transition already scheduled when the flag turns on | Setting the flag calls `updateNextItem()`, which clears the scheduled next URL. |
| User picks a new song or album while the flag is on | It stops after that song (flag stays on until it fires). |
| User clears the queue | The flag clears too, because there is no current song. |
| Any repeat mode (Off, All, One), any position in the queue, including the last song | One rule: the song that ended stays current, paused at 0:00; the flag clears. Play plays it again, then the repeat mode applies as usual. |
| "Stop After Each Song" repeat mode plus the flag | Same end state; the flag clears, the mode stays on. |
| Forever loop | The menu toggle waits (the user chose the loop). The sleep timer pauses at zero instead of waiting. |
| A broken song, started directly (a song table's double-click or Return, a row's Play, a queue jump, a list's Play or Shuffle, Play on it as the current song) or reached by playback | One rule, as on Android (parity PM-8): it's marked and skipped, and the song after it plays. When it's the last or only song, playback stops with it current and its error in the player bar: no wrap to the first song, no dialog. Play tries it again. |
| The flag is on and the user starts a broken song | The song after it plays and the flag applies to that song, as with any song picked while the flag is on. If nothing after it can play, the broken song stays current and stopped, and the flag **stays on** until Turn Off or until the next song that plays ends. Left as is (deep pass T1, risk #7). |
| Open With (Finder) on a broken library file | The same rule: the file is marked and the song after it in the queue plays (`insertAndPlay`). |
| A broken queue row double-clicked while paused | Ours plays the song after it, as a list's double-click does. Android makes that song current but leaves it paused (parity re-check; a healthy queue row tapped while paused plays). Not matched: the failure walk would need a second play state, and `skip(to:)` also serves a list's double-click on its existing queue (`jumpToChosenSong`), which plays on Android. **P2.** |

## Tests

- `SleepTimerTests`: the finish-song option sets the flag instead of pausing, and playback ends on the same song at
  0:00; the remembered preference; without a current song it falls back to pausing.
- `PlayerControllerTests`:
  - the flag suppresses the gapless next;
  - a natural end stays on the same item at 0:00, paused, with the flag and with Stop After Each Song (which stays
    on), also at the last item of the queue (Repeat Off and All) and with loops;
  - Repeat One stays on the song;
  - the flag clears after firing and on clear-queue;
  - toggling it on re-plans the next item.
- UI tests (`ParityTests`): the Controls › Stop After Current Song toggle shows the chip and Turn Off clears it; on a
  fixture song it ends on the same title, paused at 0:00.
