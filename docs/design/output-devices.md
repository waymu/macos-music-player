# Pause when headphones are disconnected

Status: implemented on `feature/parity`. Row SE-17 in `docs/review/android-parity.md`.

Android pauses on "audio becoming noisy": headphones unplugged, or a Bluetooth device disconnected
(`pause_on_audio_device_remove`, default on). We used to pause when, after any route change, the output *was the
built-in speaker*. That has two failure modes:

- **AirPods removed while a display or USB speaker takes over:** no pause, so the music plays out loud.
- **Any engine configuration change while already on speakers** (sample rate, another device appearing):
  a spurious pause.

**Now:**
- The controller remembers the previous `OutputRoute`: the device id, plus whether it was personal listening
  (the built-in headphone jack, Bluetooth or Bluetooth LE).
- It pauses only when the previous route was personal and the route changed, whatever takes over.
- Speakers → headphones keeps playing. A configuration change on the same speakers keeps playing.
- The setting "Pause when headphones are disconnected" still gates it.
