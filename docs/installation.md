# Install Volume Control

## Install from a disk image

You need a Mac running macOS 15 or later. The disk image contains the complete app. You can install it with Finder, without Xcode or Terminal.

No public installer has been published yet. When a release is available, choose the file ending in `.dmg` under **Releases → Assets** on the project’s GitHub page. The source code archives are for developers.

1. Double-click the downloaded disk image in **Downloads**.
2. Drag **Volume Control** onto the **Applications** folder in the window.
3. In Finder, eject the Volume Control disk image. Open **Applications → Volume Control**.
4. Click the wave in your Mac’s menu bar to reopen the panel at any time.

## First run

Turn your Mac’s volume down. Select a physical stereo output under **System Settings → Sound**. Quit any audio router such as eqMac. Leave **Flat** and **No correction** selected for a neutral start.

Click **Power**. When macOS asks, allow system audio capture. The app needs to receive the sound your Mac is playing to adjust it. Processing happens in memory and the app saves no recordings. A blue button means processing is active. Play something and try a preset.

**Before stopping processing, check the volume.** Playback can become louder when the app stops attenuating it. The app stops processing after sleep or an output change. Check the device and volume before restarting it.

[Learn the controls](usage.md) · [Fix a permission or playback problem](troubleshooting.md)

## Compatibility

- The universal installer includes Apple silicon and Intel builds targeting macOS 15 or later. The panel uses Liquid Glass on macOS 26.
- The [documented audio test](audio.md#built-in-headphone-test) used the built-in wired headphone jack at 44.1 kHz on macOS 26.3. USB and Bluetooth outputs, Intel hardware and macOS 15 still need separate playback tests.
- The app processes physical stereo outputs at 32–384 kHz. It rejects virtual and aggregate outputs. Apps playing through a different device can bypass the EQ.

## Update

Lower the volume, right-click the menu bar icon and choose **Quit Volume Control**. Open the new disk image, drag the app into **Applications** and choose **Replace**. Eject the image and reopen the app. EQ settings are saved separately for each output. Check your headphone choice when you reconnect a different pair to the same jack.

## Uninstall

Right-click the menu bar icon and choose **Quit Volume Control**. Move the app from Applications to the Trash. No audio driver needs removal. Your saved preferences can remain for a later reinstall. You can also [revoke audio capture access](troubleshooting.md#i-denied-audio-access).

---

## Build from source

For developers, use Xcode 26 with the macOS 26 SDK, even when targeting macOS 15. Open Xcode once to finish setup. From the root of the source tree, run the following commands.

```sh
Tools/build-app.sh
open ".build/Volume Control.app"
```

The script signs locally by default. Set `SIGN_IDENTITY` to the name of a signing identity to use it instead. To keep the app, quit it and drag the bundle from `.build` to Applications. To reveal it in Finder, run `open -R ".build/Volume Control.app"`.

Use `swift test -c release` for the test suite. See the [CLI guide](cli.md) for the separate `eq` executable.

## Package a disk image

Maintainers need Xcode 26 and [uv](https://docs.astral.sh/uv/getting-started/installation/) for the pinned dmgbuild tool. The version and build number come from [the app property list](../Tools/App.plist).

```sh
Tools/build-dmg.sh
```

This creates a universal, locally signed preview named `.build/Volume-Control-<version>-local.dmg` and its SHA-256 checksum. Use it to check the Finder layout and test the copy locally. Keep it out of public releases. A downloaded copy can be blocked by macOS.

### Prepare a public release

Update the version and build number, run the tests and review the [release checklist](roadmap.md#before-the-first-public-release). Use a **Developer ID Application** certificate and a [notarytool keychain profile](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow). Set both environment variables to your own values.

```sh
export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
export NOTARY_PROFILE="your-keychain-profile"
Tools/build-dmg.sh --release
```

This command sends the signed disk image to Apple for notarization. It enables the hardened runtime, timestamps the signatures, waits for notarization, staples the ticket and checks the image with Gatekeeper. See [Apple’s distribution guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution).

After a successful run, test the resulting `.build/Volume-Control-<version>.dmg` on a separate Mac and check first-launch permissions. Attach that file and its `.sha256` to a versioned release when ready. The script does not publish anything to GitHub.

[Home](../README.md)
