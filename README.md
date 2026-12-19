# Volume Control

A native menu bar equalizer for macOS 15 and later, with Liquid Glass on macOS 26. Audio processing uses a private Core Audio tap and runs locally.

## Menu bar app

Build with Xcode 26 and open the app from the project root.

```sh
Tools/build-app.sh
open ".build/Volume Control.app"
```

The build script signs locally by default. Set `SIGN_IDENTITY` to use your own signing identity. To keep the app, copy the generated bundle to your Applications folder. Click the menu bar icon to open or dismiss the panel. Right-click and choose **Menu Bar Icon** to switch between Wave (default) and Equalizer. The choice persists across launches. Right-click the icon for processing, the mixer, EQ and IEM bypass, headphone selection, boost reset, and Quit.

1. Quit eqMac and choose the physical stereo output. Volume Control opens with processing off. Choose your headphones, then press power and allow macOS system audio capture if prompted.
2. The speaker slider and mute button control the Mac's output where available. Click the Wave + icon for Boost. It resets to 100% each time processing stops. 500% multiplies quiet signal amplitudes by five before limiting. Start low. Right-click Wave + to reset boost.
3. Double-click the graph or press **+** to insert a band. Drag in both directions and scroll over a point to adjust Q. Select a point to edit its exact values. Click empty space to close the editor. Right-click a point to edit, bypass, change filter type, reset gain, or delete it. Right-click the graph background to add a band at the pointer, change scale, or toggle the spectrum. The **•••** menu includes a band list for overlapping filters, graph scales of ±6, ±12 and ±24 dB, and Reset EQ. Arrow keys nudge a focused point. Hold Shift for larger steps. Delete removes it.
4. Choose a headphone correction or import AutoEq from the headphones menu. The blue line shows the combined filter response before the overall preamp and volume. Click **EQ** or **IEM** to hear either layer separately. The dashed curve retains the full response as a reference. Comparisons keep the same preamp and preserve your edits. Editing a layer enables it again. The two layers share up to 64 filters. Your most recent settings are stored per output, with the wired jack initially set to Zero:3 and Warm. Choose the actual IEM manually when swapping on the same jack.
5. The sliders icon opens the app mixer. Click it again to return to the EQ. A custom app level splits that app into its own tap, which can cause a short interruption. Subsequent changes ramp in the audio callback before the shared EQ. Up to 31 app groups can be mixed separately. The remaining apps share one stereo stream. Right-click an app row to mute it or reset its level. Mixer settings are session-only.

The moving spectrum behind the EQ curve shows the processed sound from bass to treble, before system volume. Toggle it in **•••**. It fades out in silence. A blue power button means the engine is running. With power off you can still edit the curve. The menu bar icon dims when processing is off.

Changing outputs or sleeping stops processing. Direct sound can resume at a different level. Turn processing back on after confirming the device. The app and command-line host share a session lock.

## Command-line host

From the project root with Xcode and Swift 6 installed, build and test with these commands.

```sh
swift test -c release
.build/release/eq status
```

Quit eqMac, select the physical headphone output and start at a comfortable low volume. The first capture may prompt for system audio permission. The host keeps playback in memory and writes no audio files.

```sh
.build/release/eq probe
.build/release/eq zero3 > listening.json
.build/release/eq run listening.json
```

The probe runs flat for three seconds with protection off. The last command processes playback until Control-C or an output change. Edit and save the JSON to update playback. Invalid edits leave the previous settings active. The host refuses eqMac, virtual and aggregate outputs. Restart after switching devices and choose the appropriate settings file. The analog jack cannot identify an IEM model.

Use `chu2`, `chu3` or `zero3` in the second command to select your passive wired IEM. Generate other settings with `eq flat`, `eq graphic`, or `eq import path/to/ParametricEQ.txt` using the same executable path. Without a file, `eq run` starts flat at unity with the limiter disengaged. Keep files containing boost specific to the intended output.

## Controls

- `trim` applies −24 to +13.9794 dB (500% amplitude at maximum, 100% at unity) independently of the macOS volume keys. Positive trim forces peak protection. Sustained limiting reduces dynamics.
- `profile` holds the headphone correction. `bands` holds personal EQ. Up to 64 filters in total may use `peak`, `lowShelf`, `highShelf`, `lowPass` or `highPass`. Each has `enabled`, `hz`, `db` and `q`. Pass filters ignore gain.
- Omit `manualPreamp` for automatic headroom based on combined response and the profile recommendation. `bypassEQ` bypasses both EQ layers while keeping their preamp. `balance` goes from −1 (left) to +1 (right). `muted` silences the processed stream.
- `protection` defaults to false. Positive trim or net gain forces the stereo-linked limiter on. Set `ceilingDB` from −6 to −0.1 dB, default −1.1. Existing JSON files with `protection: true` still opt into limiting. Regenerate them or set the field to false for the new defaults. EQ without boost retains a 0 dB overshoot guard. Flat unity leaves the samples unchanged after latency alignment.

## Integration

Use one control thread for Route creation, update and stop. The private tap targets stream zero and excludes the host. A C++ callback processes Float32 stereo with double-precision biquads. New filters settle off-mix for up to 200 ms before a 15 ms crossfade. Gain-only changes retain filter state. Retry a busy update after the transition.

The host reports timing gaps and unexpected shutdowns through stderr and the macOS log. A terminal bell accompanies unexpected stops on an interactive terminal. Direct audio can resume louder when preamp attenuation disappears. Session peak is a held 4× post-processing estimate.

The Presets API saves profiles by output UID without session boost. Settings.matched applies gated K-weighted matching to at least 400 ms of supplied stereo audio before limiting. It turns down the louder chain. Live bypass keeps gain constant but does not perform loudness analysis.

See [audio measurements and driver decision](AUDIO.md) for the profile sources, validation limits, isolated wired tap check and offline stress test. [Design goals](FEATURES.md) include future work.
