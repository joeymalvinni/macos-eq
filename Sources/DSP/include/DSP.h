#pragma once
#include <CoreAudio/CoreAudio.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct {
  double b0, b1, b2, a1, a2;
} Section;
typedef struct Engine Engine;
Engine *engineCreate(double rate);
void engineDelete(Engine *);
bool configureEngine(Engine *, const Section *, int count, double left,
                     double right, double ceiling);
// Configure the bus count before starting I/O. Gain changes are thread-safe.
enum { maxMixBuses = 32 };
bool setBusCount(Engine *, int count);
bool setBusGain(Engine *, int bus, float gain);
float busPeak(Engine *, int bus);
bool mixBuffers(Engine *, const AudioBufferList *, AudioBufferList *);
void renderStereo(Engine *, const float *input, float *output, int frames);
int latencyFrames(Engine *);
typedef struct {
  unsigned long long frames, errors, discontinuities;
  float peak, reduction;
} Stats;
float takeOutputPeak(Engine *);
// One UI consumer. Copy the latest overlapping stereo window without blocking I/O.
void enableSpectrum(Engine *, bool enabled);
bool readSpectrumWindow(Engine *, float *left, float *right, int frames);
Stats readStats(Engine *);
OSStatus installRenderer(AudioDeviceID device, Engine *,
                         AudioDeviceIOProcID *callback);
#ifdef __cplusplus
}
#endif
