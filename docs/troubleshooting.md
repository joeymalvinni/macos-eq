# Troubleshooting

**Lower the system volume before switching devices or stopping processing.** If the sound changes unexpectedly, turn off processing and check the Mac’s output before trying again.

### I opened the app and nothing happened

Look for a wave or equalizer in the menu bar at the top of the screen. Volume Control has no Dock icon. Click the menu bar icon to show the panel.

### macOS cannot verify the download

Eject the disk image and check the source of the download. Use a signed, notarized release when available. Files ending in `-local.dmg` are development previews. Leave your Mac’s security settings enabled.

### I denied audio access

Go to **System Settings → Privacy & Security → Screen & System Audio Recording** and allow Volume Control to capture system audio. Follow any prompt to reopen the app, then click **Power**. See [Apple’s permission guide](https://support.apple.com/guide/mac-help/mchl2844ecab/mac).

### Power stays off or the effect disappears

- Quit other audio routers. In **System Settings → Sound → Output**, select a physical stereo device. Virtual and aggregate devices are unsupported.
- If the panel flags the sample rate, choose a supported stereo format in **Audio MIDI Setup**. The supported range is 32–384 kHz.
- If the app reports that audio is already being processed, stop the other instance or the command-line session.
- After sleep or a device change, confirm the output and level, then click **Power** again.

### The button is blue but I hear no difference

Flat EQ with no headphone correction is intentionally neutral. Try a preset and toggle **EQ**. Check that your player uses the same output as macOS. Apps routed to another device bypass processing.

### The volume slider is gray or an app is missing

Some outputs have their own volume control. Use the device’s controls when the system slider is unavailable. For the mixer, enable processing and play something in the app. Allow a moment for the list to refresh.

### My headphones sound different after switching pairs

The jack remembers the last profile used on that output. Choose **No correction** and **Flat**, then select a matching correction if desired.

[Using the app](usage.md) · [Uninstall](installation.md#uninstall) · [Home](../README.md)
