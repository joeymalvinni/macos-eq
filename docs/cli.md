# Command-line tool

The optional `eq` executable processes the current default output and reloads a JSON file as you edit. The [menu bar app](../README.md) works independently. Only one of them can process audio at a time.

## Start a session

From the project root with Xcode 26, build the tool and check the selected output.

```sh
swift build -c release --product eq
.build/release/eq status
```

Lower the system volume. Select a physical stereo output, stop processing in the menu bar app and quit any audio router. The following commands create a flat configuration and start playback processing. The first command overwrites `listening.json`, so save existing edits first.

```sh
.build/release/eq flat > listening.json
.build/release/eq run listening.json
```

Allow system audio capture if prompted. Edit and save the file during playback. Invalid changes leave the last working settings active. Press Control-C to stop. Changing outputs stops processing too. **Direct playback can resume louder when attenuation ends.** Verify the output and volume before restarting.

## Other commands

Run each command with the same `.build/release/eq` path.

| Command | Result |
| --- | --- |
| `probe` | Processes flat audio for three seconds with the limiter off and prints frame, peak and error counts. |
| `run` | Processes flat audio at unity until interrupted or the output changes. |
| `graphic` | Prints ten flat bands to edit. |
| `zero3`, `chu2`, `chu3` | Prints settings for the matching wired earphones. |
| `import path/to/ParametricEQ.txt` | Converts AutoEq parametric text to settings JSON on standard output. |

## Settings reference

This example cuts 2 dB around 250 Hz. An empty object `{}` starts flat.

```json
{
  "bands": [
    { "kind": "peak", "frequency": 250, "gainDB": -2, "q": 1 }
  ]
}
```

| Field | Meaning and default |
| --- | --- |
| `bands` | Personal filters. Defaults to an empty list. |
| `profile` | Optional headphone correction. Requires a `name`. Optional `source`, `preampDB` and `bands` default to empty text, 0 and an empty list. |
| `manualPreampDB` | Omit for automatic headroom based on the complete curve and profile recommendation. Manual range is −96 to +12 dB. |
| `boostDB` | Extra gain from 0 (default) to about +13.9794 dB, equivalent to 100–500% amplitude. Keep boosted files specific to their intended output. |
| `balance` | −1 for left to +1 for right, centered at 0. |
| `isMuted` | Defaults to false. Set true to silence the processed stream. |
| `alwaysLimit` | Defaults to false. Boost or a clipping risk activates limiting automatically. |
| `ceilingDB` | Limiter ceiling from −6 to −0.1 dB, default −1.1. |

The two lists share a maximum of 64 filters. Each filter needs a `kind` and a `frequency` in Hz (10–24,000). Kinds are `peak`, `lowShelf`, `highShelf`, `lowPass` and `highPass`. Filters at or above half the output sample rate are skipped.

Optional fields are `gainDB` (−24 to +24, default 0), `q` (0.1–20, default about 0.7071) and `isEnabled` (default true). Pass filters ignore gain. Sustained limiting reduces dynamics. Filtering without boost retains a 0 dBFS overshoot guard. Flat playback at unity leaves samples unchanged after latency alignment.

[Architecture](architecture.md) · [Home](../README.md)
