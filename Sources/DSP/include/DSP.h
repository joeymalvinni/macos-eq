#pragma once
#include <CoreAudio/CoreAudio.h>
#ifdef __cplusplus
extern "C" {
#endif

enum {
  DSPMaxBands = 64,
  DSPMaxBuses = 32,
  DSPMinSampleRate = 32000,
  DSPMaxSampleRate = 384000,
  DSPMaxSpectrumFrames = 32768,
};

// Normalized biquad coefficients, a0 == 1.
typedef struct {
  double b0, b1, b2, a1, a2;
} DSPBiquad;

// Finite coefficients with both poles inside the unit circle.
bool DSPBiquadIsUsable(DSPBiquad);

typedef CF_CLOSED_ENUM(int, DSPLoadResult){
    DSPLoadAccepted,
    DSPLoadBusy,
    DSPLoadInvalid,
};

typedef struct {
  unsigned long long frames, errors, discontinuities;
  float heldPeak;
} DSPStats;

typedef struct DSPEngine DSPEngine;

// Returns NULL for an unsupported sample rate or bus count. Bus 0 carries the
// remaining system mix, and each further bus carries one separately mixed app.
DSPEngine *DSPEngineCreate(double sampleRate, int busCount);
void DSPEngineDestroy(DSPEngine *);
int DSPEngineLatency(const DSPEngine *);

// Call from one control thread. While the previous chain is still pending the
// result is DSPLoadBusy. A ceiling of 0 disables the limiter.
DSPLoadResult DSPEngineLoad(DSPEngine *, const DSPBiquad *sections, int count,
                            double leftGain, double rightGain, double ceiling);
bool DSPEngineSetBusGain(DSPEngine *, int bus, float gain);
float DSPEngineBusPeak(const DSPEngine *, int bus);

bool DSPEngineMix(DSPEngine *, const AudioBufferList *input,
                  AudioBufferList *output);
void DSPEngineRenderInterleaved(DSPEngine *, const float *input, float *output,
                                int frames);
OSStatus DSPEngineInstall(DSPEngine *, AudioDeviceID device,
                          AudioDeviceIOProcID *procID);

DSPStats DSPEngineStats(const DSPEngine *);
float DSPEngineTakeIntervalPeak(DSPEngine *);

// A single consumer reads the latest window of output samples. Reads may
// overlap earlier ones and never block the renderer.
void DSPEngineEnableSpectrum(DSPEngine *, bool enabled);
bool DSPEngineReadSpectrum(DSPEngine *, float *left, float *right, int frames);

#ifdef __cplusplus
}
#endif
