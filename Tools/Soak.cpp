// One hour of 44.1 kHz noise through alternating five- and six-band chains
// with a 0.88 limiter ceiling. Fails on non-finite output, clipping, or a held
// 4x peak above the ceiling plus tolerance.
#include "DSP.h"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>

namespace {

constexpr int kBlockFrames = 256;
constexpr int kSampleRate = 44100;
constexpr int kSeconds = 3600;
constexpr int kBlocksPerChange = 172; // about one second
constexpr double kCeiling = 0.88;
constexpr float kPeakTolerance = 0.882f;

DSPBiquad alternatingBell(int index) {
  const double w = 2 * M_PI * (100 << index) / kSampleRate;
  const double alpha = std::sin(w) / 2;
  const double a = std::pow(10., (index % 2 ? 3 : -3) / 40.);
  const double scale = 1 / (1 + alpha / a);
  return {(1 + alpha * a) * scale, -2 * std::cos(w) * scale,
          (1 - alpha * a) * scale, -2 * std::cos(w) * scale,
          (1 - alpha / a) * scale};
}

} // namespace

int main() {
  DSPEngine *engine = DSPEngineCreate(kSampleRate, 1);
  DSPBiquad bells[6];
  for (int i = 0; i < 6; i++)
    bells[i] = alternatingBell(i);

  float input[2 * kBlockFrames], output[2 * kBlockFrames];
  unsigned seed = 42;
  double samplePeak = 0;
  const auto start = std::chrono::steady_clock::now();
  for (int frame = 0; frame < kSampleRate * kSeconds; frame += kBlockFrames) {
    const int block = frame / kBlockFrames;
    if (block % kBlocksPerChange == 0) {
      const int count = 5 + (block / kBlocksPerChange) % 2;
      if (DSPEngineLoad(engine, bells, count, 2, 2, kCeiling) != DSPLoadAccepted)
        return 1;
    }
    for (float &sample : input) {
      seed = 1664525 * seed + 1013904223;
      sample = float(int(seed)) / 2147483648.f;
    }
    DSPEngineRenderInterleaved(engine, input, output, kBlockFrames);
    for (float sample : output) {
      if (!std::isfinite(sample) || std::fabs(sample) > 1)
        return 2;
      samplePeak = std::max(samplePeak, std::fabs(double(sample)));
    }
  }
  const DSPStats stats = DSPEngineStats(engine);
  const double seconds =
      std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
  printf("frames %llu, sample max %.6f, 4x peak %.6f, wall seconds %.3f\n",
         stats.frames, samplePeak, stats.heldPeak, seconds);
  DSPEngineDestroy(engine);
  return stats.heldPeak > kPeakTolerance ? 3 : 0;
}
