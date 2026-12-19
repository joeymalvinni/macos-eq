# macOS headphone EQ and volume control

Build a local menu bar app for music, video and quiet recordings. Start with stereo wired headphones on macOS 26.3. Keep normal Mac volume keys working. Use the current output rate, which was 44.1 kHz on both the physical and eqMac outputs during inspection.

## What to carry over

The [eqMac feature list](https://eqmac.app/) describes the tiers below. The installed v1.9.2 interface also includes peak limiter and preamp controls. Their internal algorithms and exact availability were not verified.

| eqMac feature | Published tier | Replacement decision |
| --- | --- | --- |
| System volume, boost above 100%, balance | Free | First release |
| Bass, mids and treble | Free | Later as three linked filter controls |
| Ten fixed bands | Free | First release as a preset in the same EQ engine |
| Variable frequency, gain, bandwidth, filter type, graph and analyzer | Pro | Ship editable filters and curve first. Defer live spectrum |
| Headphone profiles and automatic presets | Free and Pro | First release with model search, local profiles and AutoEq parametric text import |
| Independent left and right EQ | Pro | Later if needed |
| App mixer | Pro | Planned after EQ. Separate per-app levels from master volume and boost |
| Spatial effects, Audio Units | Pro | Outside initial scope |

## First release

1. **Menu bar.** Show output, mute, balance, boost, preset, EQ bypass and peak levels. Provide a single reset to flat EQ and zero boost. Keep a separate control to stop processing and release the audio route.
2. **Volume.** Leave hardware volume under macOS control. Add a separate software trim from −24 to +13.9794 dB (5×), default 0 dB. Allow fine steps of 0.1 dB. Ramp all gain changes. Start unknown devices at zero boost and never transfer headphone boost to speakers.
3. **EQ.** Start flat. Support adding, removing and bypassing individual bands. Include peaking, low/high shelves and low/high passes. Offer numeric frequency, gain and Q where applicable, plus draggable handles on a logarithmic frequency axis. Show the combined response including preamp. Recompute for the device rate and keep frequencies below Nyquist.
4. **Headroom.** Default to automatic preamp attenuation equal to the positive peak of the combined EQ response in dB. Refine the search near narrow peaks. Show the applied trim and allow manual override. Keep intentional volume boost separate. The curve estimate alone cannot guarantee transient peaks stay in range.
5. **Peak protection.** Use a stereo-linked look-ahead limiter with oversampled true-peak detection, initially targeting −1 dBTP. Show gain reduction in dB and warn on sustained limiting. Allow transparent monitoring with protection disengaged at unity and flat EQ. Keep protection on during positive boost. Never normalize tracks automatically.
6. **Presets.** Save named curves and preamp mode by output UID. Keep boost separate from EQ presets. Include a level-matched A/B comparison using measured loudness over the same audio passage so louder settings do not win by default.

## Headphone calibration in the first release

- Search a local catalog by brand, model and variant. Show measurement source, target curve and recommended preamp. Check redistribution rights for each source before bundling data. Support importing [AutoEq](https://github.com/jaakkopasanen/AutoEq) parametric text files, validating all filters before activating a profile.
- Keep model correction separate from personal EQ. Let users adjust bass and treble or bypass correction without losing their edits. Offer a level-matched comparison. A model profile estimates typical response, and fit and pad wear can change the result.
- Use the profile preamp once. In automatic mode use the more conservative of that trim and the attenuation required by the combined correction and personal EQ. Recheck headroom after every edit.
- Remember a profile per identifiable output. For a shared analog jack, offer a favorites picker and a flat option on reconnect. Never assume which headphones are plugged in. Test switching between two models on the same jack and unplugging to speakers.

## Audio engine and build order

- **Prove routing first.** Prototype a Swift menu bar app with a private [Core Audio process tap and aggregate device](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps). Exclude the app itself, mute the original path only while tapped, and render to the physical output. Explain the system audio recording permission. Keep samples in memory and discard them after processing. Test with eqMac fully stopped to avoid double processing.
- **Verify unity playback before adding gain.** Check for duplicate audio, feedback, hardware volume being applied twice, drift and dropouts. Confirm quit, force quit, permission denial, unplug and sleep/wake restore ordinary playback. Check music streaming, browser video, calls and alerts individually. Document any sources that bypass processing.
- **Add DSP.** Process floating-point samples through preamp, cascaded minimum-phase biquads, trim and balance, then limiter and output meter. Use double-precision coefficients and filter state. Keep allocation, locks, logging and UI work out of the render callback. Crossfade filter changes. Avoid unnecessary sample-rate conversion.
- **Add controls and persistence** once the signal path passes offline tests. Start with headphones and built-in speakers. Validate USB and Bluetooth independently before claiming support.

## Quality checks before daily use

| Test | Proposed pass condition |
| --- | --- |
| Offline flat path, protection off, unity | Sample-for-sample identity after latency alignment |
| Frequency sweeps at 44.1, 48 and 96 kHz | Within 0.1 dB of the designed response in the passband |
| Quiet −20 dBFS sine with +6 dB boost | −14 dBFS peak with no limiter action |
| Full-scale, intersample peaks and overlapping EQ boosts | Independent true-peak meter reads at most −0.9 dBTP with protection on. No hard clipping or stereo image shifts |
| Live playback | Measure added wired latency, aim below 20 ms. Zero dropouts in a one-hour run. No clicks during edits or route changes |

## Starting point for listening tests

The saved eqMac Advanced manual preset had these gains in band order, in dB.

`−11.18, +0.41, −1.20, +1.70, +1.06, +2.74, +2.09, +5.11, +1.77, 0.00`

Global gain was 0 dB and automatic global gain adjustment was off. This is a reference for comparison. Verify center frequencies, bandwidths and summed response before calling a recreation equivalent. The inspection did not test playback for clipping.
