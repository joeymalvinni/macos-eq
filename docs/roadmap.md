# Roadmap

## Available today

- Menu bar EQ with five presets, editable filters, spectrum and per-output settings.
- Three optional in-ear monitor corrections, AutoEq parametric text import and independent bypass for each layer.
- Per-app mixer, hardware volume controls where supported, boost and stereo peak limiting.
- A command-line host with live JSON updates and a universal disk image build.

## Before the first public release

- [ ] Confirm the terms for distributing the three fitted headphone presets with the [measurement sources](audio.md#iem-corrections). The repository contains filter settings and source links. It does not contain downloaded measurement files.
- [ ] Test a signed and notarized installer on a clean Mac. Check first launch, permission denial and recovery, replacement of an older version, and removal.
- [ ] Test wired playback on macOS 15 and Intel hardware. Record results for USB and Bluetooth separately.
- [ ] Check volume changes, unplugging, sleep, forced quit, a long listening session, calls, media playback and alerts. Document any sources that bypass the tap.
- [ ] Publish a versioned disk image and checksum. Link the installer from the README and update the release status in the [installation guide](installation.md).

## Possible next steps

- Named custom presets, profile search and favorites for headphones sharing one jack.
- A loudness-matched comparison mode. The current switches keep preamp gain fixed.
- Independent left and right EQ, and a simpler bass, midrange and treble view.
- A Homebrew cask and in-app updates once signed releases are available.

The [audio engineering notes](audio.md#when-to-reconsider-a-driver) describe the evidence needed before considering a virtual driver.

[Home](../README.md)
