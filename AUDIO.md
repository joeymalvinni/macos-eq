# Audio engineering notes

## Routing decision

Keep the private, device-specific Core Audio tap for wired stereo. It delivered an exact digital copy of the test signal when sub-tap drift correction was disabled. Retain hardware volume keys and keep boost as an independent software gain. A virtual driver would solve a routing requirement such as an output other apps can select. The measurement gives us no fidelity reason to install one.

Both designs use Core Audio's hardware abstraction layer (HAL). Apple's [tap example](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) describes capturing process output through an aggregate device. Its [virtual driver example](https://developer.apple.com/documentation/coreaudio/creating-an-audio-server-driver-plug-in) publishes a new audio device. For a purely virtual endpoint Apple [recommends AudioServerPlugIn](https://developer.apple.com/videos/play/wwdc2021/10190/?time=218). AudioDriverKit is intended for hardware drivers.

| Concern | Private tap in this engine | Virtual output alternative |
| --- | --- | --- |
| Signal path | Selected device stream → private tap → DSP → same physical output. Renderer excluded to avoid feedback. | Apps select virtual output → plug-in → queue → DSP → physical output. A separate renderer must deliver the processed audio. |
| Scope | Playback routed to the selected stereo stream. Apps using another output escape the tap. Test protected sources individually. | Apps must target the virtual output. Clients explicitly choosing hardware still bypass it. |
| Timing | Physical device is the aggregate clock source. Verify the tap, input and output rates. Check callback sample timestamps for gaps. | Publish consistent host/sample timestamps. Keep virtual and hardware clocks aligned, bound queue depth, handle underruns and overruns. Independent clocks may require adaptive rate conversion. |
| Volume | Hardware keys stay with the physical device. Gain and balance apply in software. | Can expose volume and mute controls for devices without usable hardware controls. Must prevent double attenuation and restore the original output. |
| Distribution | macOS system audio permission. The host creates and removes private devices at runtime. | Install and update a system HAL plug-in, manage signatures, audio service lifecycle, uninstall and recovery when the renderer exits. |
| Failure | With [mutedWhenTapped](https://developer.apple.com/documentation/coreaudio/catapmutebehavior) direct audio can resume on teardown. Losing preamp attenuation can make playback louder. | A virtual device may stay selected with no active renderer, leaving the user with silence. Provide a watchdog and restore the prior output only if the user hasn't already chosen another. |
| Delay | Fixed DSP buffer of 164 frames at 44.1 kHz, about 3.72 ms. HAL, device and application buffering add to this. | Same DSP delay plus transport and scheduling. Measure round-trip delay before claiming an improvement. |

### What changed on this Mac

Apple describes [drift correction as resampling](https://support.apple.com/guide/audio-midi-setup/ams094c7edb4/mac). Equal nominal rates alone do not prove a shared clock. This engine taps stream zero of the very device it uses as aggregate primary. Previously it requested correction unconditionally. The built-in route now requests it off. Other transports retain their earlier setting until they can be tested. The host rejects mismatched tap rates and non-stereo aggregate formats. It logs timestamp discontinuities separately from malformed buffers.

On macOS 26.3, with eqMac temporarily stopped and the built-in wired headphone output at 44.1 kHz, the diagnostic played two seconds of deterministic stereo noise per setting at a peak no higher than −72 dBFS. An isolated tap read only the test player. It aligned the samples at integer-frame resolution by correlation, then subtracted the original without changing gain. The aggregate output buffers were silent. No audio was saved.

| Requested sub-tap drift correction | Frames | Unequal scalar samples | Residual relative to input |
| --- | ---: | ---: | ---: |
| On | 88,200 | 176,400 of 176,400 | −10.64 dB |
| Off | 88,200 | 0 of 176,400 | exact null |

This is a source-to-tap measurement. The residual includes any fractional delay and filtering of wideband noise. It does not measure audible distortion, analog noise, hardware gain, or DAC output. It does not establish why the OS changed the samples. The production tap excludes the renderer instead of including a single source. Its earlier three-second smoke test processed 134,144 frames with no layout errors. Neither test establishes an end-to-end digital null.

### Reproduce the check

Run from the project root after building. Select the wired jack with eqMac stopped. The diagnostic does not change devices, system volume or eqMac state. It exits with a failure if the uncorrected path doesn't null. macOS may ask for capture permission.

```sh
swiftc -O Tools/CheckRoute.swift -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Info.plist -o .build/check-route
.build/check-route
```

### When to reconsider a driver

First reproduce a specific problem on a supported device. For timing problems, record the device rate, callback gaps, latency and stimulus residual with both drift settings. Use a digital loopback interface to capture the rendered output for sample comparison. Use an independently calibrated analog input for noise, THD+N, frequency response and round-trip latency. An analog loopback cannot establish bit identity. Also check volume keys, separate alerts, sleep/wake, device switches and long listening sessions. These hardware checks remain open.

If users need a selectable endpoint, global software volume on fixed-output hardware or persistent routing across apps, prototype a minimal stereo AudioServerPlugIn. Keep the filter bank in the existing renderer. In the [driver I/O callback](https://developer.apple.com/documentation/coreaudio/audioserverplugindriverinterface/doiooperation) use a bounded preallocated ring, avoid locks and process IPC outside the real-time callback. Instrument queue depth and clock drift. Test crash recovery and uninstall alongside the same null, latency and soak tests before adopting it.

## IEM corrections

The presets assume passive 3.5 mm earphones. A USB-C DSP cable can apply its own tuning. The analog jack supplies no model identity. Pick the profile explicitly.

- [7Hz × Crinacle Zero:3](https://freqgraph.com/7hz/zero-3) retains the existing five broad filters based on Boizoff's three IEC 711 traces.
- [Moondrop CHU II](https://freqgraph.com/moondrop/chu-ii) uses three Boizoff IEC 711 curves. The page labels its target as an over-ear curve, so that target was excluded.
- [Moondrop CHU III](https://freqgraph.com/moondrop/chu-3) uses one iemocean and two Boizoff IEC 711 curves. Its Harman in-ear 2019 v2 target is the reference for both Moondrop fits.

I read the plotted left/right averages on a log-frequency axis, normalized each trace and the target at 500 Hz and took the median target-minus-measurement difference at each frequency. The filters approximate that difference before preamp. At 44.1 kHz the RMS fit residual across 93 points spaced 1/12 octave from 20 Hz to about 4.06 kHz was 0.16 dB for CHU II and 0.20 dB for CHU III. Those figures describe agreement with the plotted curves, not the accuracy achievable in a particular ear. Several traces come from the same reviewer and represent different ear tips. Above 4 kHz the corrections intentionally undershoot the plotted boosts and avoid narrow resonance cancellation.

## DSP checks

The stereo matcher uses [ITU-R BS.1770-5](https://www.itu.int/rec/R-REC-BS.1770/en) K-weighting, 400 ms blocks with 100 ms hops, a −70 LUFS absolute gate and a relative gate 10 LU below the first pass. The filter constants follow the rate-dependent formulation in [FFmpeg's EBU R128 implementation](https://www.ffmpeg.org/doxygen/7.1/ebur128_8c_source.html). Regression values came from a separate FFmpeg run with a two-second 60 Hz left sine at 0.2 amplitude and 4 kHz right sine at 0.1. Results were −17.1, −17.1 and −17.2 LUFS at 44.1, 48 and 96 kHz respectively. This is a cross-check, not formal meter certification.

Run the accelerated offline stress check with the following commands.

```sh
clang++ -std=c++17 -O3 -ISources/DSP/include Tools/Soak.cpp Sources/DSP/Engine.cpp -framework CoreAudio -o .build/soak
.build/soak
```

It sends 158,760,192 stereo frames of deterministic full-band noise through five or six filters, switching every 172 blocks of 256 frames, with 2× gain and a 0.88 linear limiter target. The previous release logic forgot a smaller peak during hold. Tracking adjacent windows reduced the 4× estimated session peak from 0.931442 to 0.880147. The test fails above 0.882 or on nonfinite or clipped samples. This exercises an hour of signal offline. It cannot detect live scheduling stalls.

## Panel and live filter check

The previous display built a second filter plan containing only the personal bands, so changing IEMs left the plot unchanged. The panel now draws the same plan it submits to the renderer. The plot shows filter shape, excluding broadband gain. A dashed trace preserves the combined shape during independent bypass. The two comparisons keep the preamp fixed and do not perform perceptual loudness matching.

The wired check uses a separate player that generates a continuous −80 dBFS, 80 Hz sine. The app isolates that process and reads the peak of the rendered samples after the filters settle. No audio is written. To reproduce, compile the check tool as above, build Volume Control, quit the running instance and select wired headphones. In one terminal run the following and leave it running.

```sh
echo $$
exec .build/check-route --tone
```

In another terminal replace PID with the number printed by the first shell.

```sh
".build/Volume Control.app/Contents/MacOS/Volume Control" --check-response PID
```

Stop the tone with Return. The diagnostic checks the current curve, both switches, and each bundled profile. It fails for a deviation above 0.1 dB, an unexpected baseline, or a renderer error or gap. The measurement ends at the digital output buffer. It does not measure the jack, earphones, or acoustic fit.
