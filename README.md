# Volume Control

Adjust the sound of your Mac from the menu bar. Turn down a browser without quieting your music, tune your headphones, or bring up a quiet recording. Audio stays on your Mac. No virtual audio driver is required.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/panel-dark.png">
  <img src="assets/panel-light.png" width="480" alt="Volume Control with the Warm preset selected and the 155 Hz band open for editing">
</picture>

## Install

**macOS 15 or later · Apple silicon and Intel**

If you have the Volume Control disk image, open the `.dmg`, drag **Volume Control** to **Applications**, then open the app from there. Look for the wave in the menu bar. You can eject the disk image now.

There is no public download yet. The [installation guide](docs/installation.md) covers the Mac installer, updates, removal and building from source.

> [!WARNING]
> Start with your Mac’s volume low. Boost can make quiet sounds much louder. When processing stops, normal playback can also come back louder as the EQ and volume adjustments drop out.

## First listen

1. In **System Settings → Sound**, select a physical stereo output. If you use eqMac or another audio router, quit it first.
2. Click the wave in the menu bar. Each new output starts with **Flat** EQ, **No correction** and no boost. Processing starts off.
3. Click **Power** and allow system audio capture if prompted. Volume Control uses this access to process playback in memory. It saves no recordings.
4. Play music and choose **Warm** from the preset menu to try the curve shown above. Click **EQ** to compare, or choose **Flat** to clear your personal EQ.

The power button turns blue while processing. After sleep or an output change, check your volume and click **Power** again.

## What you can adjust

- **App mixer** — click the sliders to lower or mute individual apps.
- **Equalizer** — drag points to shape the sound, scroll to adjust bandwidth and watch the live spectrum.
- **Headphones** — choose a built-in correction or import an AutoEq file. Your EQ and headphone choice are saved per output.
- **Boost** — click the wave with a plus sign to raise quiet audio. Boost resets to 100% when processing stops.

[Controls and shortcuts](docs/usage.md) · [Troubleshooting](docs/troubleshooting.md) · [Compatibility](docs/installation.md#compatibility)

## Project notes

The [command-line tool](docs/cli.md) supports live JSON edits. The [architecture guide](docs/architecture.md) describes routing and DSP. See [audio measurements](docs/audio.md) for the wired headphone tests and [roadmap](docs/roadmap.md) for work in progress.

## License and credits

[MIT](LICENSE) © 2026 Joey Malvinni. The built-in headphone filters use measurements by Boizoff and iemocean via [freqgraph](docs/audio.md#iem-corrections). You can import parametric EQ files from [AutoEq](https://github.com/jaakkopasanen/AutoEq).
