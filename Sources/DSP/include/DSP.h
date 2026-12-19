#pragma once
#include <CoreAudio/CoreAudio.h>
#ifdef __cplusplus
extern "C" {
#endif

enum {
  /// Maximum number of biquad sections in one filter chain.
  DSPMaxBands = 64,
  /// Maximum number of mixer inputs: the system mix plus excluded app groups.
  DSPMaxMixBuses = 32,
};

/// Normalized biquad coefficients (a0 == 1).
typedef struct {
  double b0, b1, b2, a1, a2;
} DSPBiquad;

typedef struct {
  unsigned long long frames, errors, discontinuities;
  /// Session maximum of the post-limiter 4x reconstructed peak, linear.
  float peak;
  /// Largest limiter gain reduction in the last callback, as 1 - gain.
  float reduction;
} DSPStats;

typedef struct DSPEngine DSPEngine;

// MARK: Lifetime

/// Returns NULL when the sample rate is not finite or outside 8 kHz to 768 kHz.
DSPEngine *engineCreate(double sampleRate);
void engineDelete(DSPEngine *);
/// Look-ahead delay added by the limiter, in frames.
int latencyFrames(DSPEngine *);

// MARK: Configuration (one control thread)

/// Publishes a complete filter chain. The renderer crossfades to it.
/// `ceiling` is the linear limiter ceiling, or 0 to disable the limiter.
/// Returns false for invalid input, or while the previous chain is still
/// pending. Retry after the current transition.
bool configureEngine(DSPEngine *, const DSPBiquad *sections, int count,
                     double leftGain, double rightGain, double ceiling);

/// Sets the number of mixer inputs. Only valid before rendering starts.
bool setBusCount(DSPEngine *, int count);
/// Thread-safe. Gain is linear in [0, 1] and ramps over 15 ms.
bool setBusGain(DSPEngine *, int bus, float gain);
float busPeak(DSPEngine *, int bus);

// MARK: Rendering

/// Mixes the input buses, then processes them into a stereo output.
/// The first input pair is the remaining system mix. Each following pair
/// belongs to one group of processes excluded from that first tap.
bool mixBuffers(DSPEngine *, const AudioBufferList *input,
                AudioBufferList *output);
/// Processes interleaved stereo. Used for offline rendering and tests.
void renderStereo(DSPEngine *, const float *input, float *output, int frames);
/// Registers the engine as the device's IO callback.
OSStatus installRenderer(AudioDeviceID device, DSPEngine *,
                         AudioDeviceIOProcID *callback);

// MARK: Metering

DSPStats readStats(DSPEngine *);
/// Maximum absolute output sample since the previous call. Single consumer.
float takeOutputPeak(DSPEngine *);

/// Spectrum capture for one UI consumer. Reads copy the latest window of
/// output samples, overlapping earlier reads, without blocking the renderer.
void enableSpectrum(DSPEngine *, bool enabled);
bool readSpectrumWindow(DSPEngine *, float *left, float *right, int frames);

#ifdef __cplusplus
}
#endif
