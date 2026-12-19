# How Volume Control processes audio

The Swift menu bar app and the `eq` command-line host share the same AudioEngine library. Both acquire a per-user session lock before processing so they cannot apply EQ to the same output twice.

## Signal path

1. **Capture.** A private Core Audio tap targets stream zero of the selected physical output and excludes the host to avoid feedback. The engine creates a private aggregate device for the session. Audio stays in memory.
2. **Mix.** The C++ callback reads Float32 stereo. Up to 31 groups with custom levels can use separate taps. The rest share one stereo stream. Moving an app onto a new tap requires rebuilding the route. Later level changes ramp in the callback.
3. **Filter.** The renderer uses double-precision biquads for headphone correction and personal EQ. Automatic headroom uses the complete response even while a layer is bypassed for comparison. The graph excludes broadband gain.
4. **Output.** Gain, balance, peak protection and metering follow the filters. The spectrum samples the processed signal before hardware volume. The session peak is a held 4× post-processing estimate.

## Updates and failures

Use one control thread to create, update and stop a route. New filters settle off-mix for up to 200 ms before a 15 ms crossfade. Gain-only changes retain filter state. During a transition, `Route.play` retains the latest plan and `applyPendingPlan()` hands it to the renderer when ready.

`RouteHealth` stops a session after a 1.5 s renderer stall or 0.5 s of sustained errors. The CLI reports timing gaps and unexpected stops to standard error and the macOS log. An interactive terminal also rings a bell on unexpected stops. Direct audio can resume louder if the preamp was attenuating playback.

## App launch options

`--background` suppresses the initial panel. `--resume` starts processing immediately if the built-in wired headphone jack is selected. Use the latter only after checking the stored profile and system volume. A normal launch starts with processing off.

## Regenerate the README screenshots

The debug app renders a simulated output with the Warm preset. It uses no live audio or saved preferences.

```sh
swift build --product VolumeControl
.build/debug/VolumeControl --snapshot --editor assets/panel-light.png
.build/debug/VolumeControl --snapshot --dark --editor assets/panel-dark.png
```

[Measurements and hardware checks](audio.md) · [CLI reference](cli.md) · [Home](../README.md)
