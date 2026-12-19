#include "DSP.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

constexpr int kChannels = 2;

constexpr double kCrossfadeSeconds = 0.015;
constexpr double kLimiterAttackSeconds = 0.003;
constexpr double kLimiterReleaseSeconds = 0.1;
// A changed chain runs off-mix until its slowest pole decays to -80 dB, so the
// crossfade never exposes its start-up transient.
constexpr double kSettleLevel = 1e-4;
constexpr double kMaxSettleSeconds = 0.2;

struct StereoFrame {
  double channel[kChannels]{};

  bool isFinite() const {
    return std::isfinite(channel[0]) && std::isfinite(channel[1]);
  }
};

int settleFrames(const DSPBiquad &section, double sampleRate) {
  double discriminant = section.a1 * section.a1 - 4 * section.a2;
  double radius = discriminant < 0
                      ? std::sqrt(section.a2)
                      : (std::abs(section.a1) + std::sqrt(discriminant)) / 2;
  if (radius <= 0 || radius >= 1)
    return 0;
  double seconds = std::log(kSettleLevel) / std::log(radius) / sampleRate;
  return int(std::min(kMaxSettleSeconds, seconds) * sampleRate);
}

struct FilterChain {
  DSPBiquad coefficients[DSPMaxBands]{};
  // Transposed direct form II state: [band][channel][z1, z2].
  double state[DSPMaxBands][kChannels][2]{};
  double channelGain[kChannels]{1, 1};
  int bandCount = 0;
  double ceiling = 0;
  int settleFrames = 0;

  StereoFrame process(StereoFrame frame) {
    for (int band = 0; band < bandCount; band++) {
      const DSPBiquad &c = coefficients[band];
      for (int ch = 0; ch < kChannels; ch++) {
        double *z = state[band][ch];
        double x = frame.channel[ch], y = c.b0 * x + z[0];
        z[0] = c.b1 * x - c.a1 * y + z[1];
        z[1] = c.b2 * x - c.a2 * y;
        frame.channel[ch] = y;
      }
    }
    for (int ch = 0; ch < kChannels; ch++)
      frame.channel[ch] *= channelGain[ch];
    return frame;
  }

  // Leading bands with unchanged coefficients keep their state, so a gain or
  // balance edit does not restart the EQ's low-frequency history.
  int inheritUnchangedState(const FilterChain &previous) {
    int shared = 0;
    for (int band = 0; band < std::min(previous.bandCount, bandCount); ++band) {
      if (std::memcmp(&previous.coefficients[band], &coefficients[band],
                      sizeof(DSPBiquad)))
        break;
      std::memcpy(state[band], previous.state[band], sizeof(state[band]));
      ++shared;
    }
    return shared;
  }

  void clearState() { std::memset(state, 0, sizeof(state)); }
};

// Windowed-sinc interpolator for the three intermediate phases of 4x
// oversampling, used to estimate inter-sample peaks.
struct Interpolator {
  static constexpr int taps = 32;
  static constexpr int phases = 3;
  double kernel[phases][taps]{};

  Interpolator() {
    constexpr int center = taps / 2 - 1;
    for (int phase = 0; phase < phases; phase++) {
      double total = 0;
      for (int i = 0; i < taps; i++) {
        double x = M_PI * (i - center - (phase + 1) * .25);
        double blackman = .42 + .5 * std::cos(x / (taps / 2)) +
                          .08 * std::cos(x / (taps / 4));
        total += kernel[phase][i] = std::sin(x) / x * blackman;
      }
      for (double &k : kernel[phase])
        k /= total;
    }
  }

  double peak(const StereoFrame *history, int length, int newest) const {
    const StereoFrame &latest = history[newest];
    double high =
        std::max(std::fabs(latest.channel[0]), std::fabs(latest.channel[1]));
    StereoFrame interpolated[phases]{};
    int index = newest;
    for (int i = 0; i < taps; i++) {
      const StereoFrame &sample = history[index];
      for (int phase = 0; phase < phases; phase++)
        for (int ch = 0; ch < kChannels; ch++)
          interpolated[phase].channel[ch] += kernel[phase][i] * sample.channel[ch];
      if (--index < 0)
        index = length - 1;
    }
    for (const StereoFrame &frame : interpolated)
      for (double value : frame.channel)
        high = std::max(high, std::fabs(value));
    return high;
  }
};

// Stereo-linked look-ahead true-peak limiter.
struct Limiter {
  const int attackFrames;
  const double releaseCoefficient;
  std::vector<StereoFrame> delayLine;
  int delayPosition = 0;
  // Every peak still in the look-ahead line falls inside the current or the
  // previous window, so a slightly smaller second peak still holds the gain
  // down. This keeps per-frame work bounded.
  double windowGain = 1, previousWindowGain = 1;
  int windowPosition = 0;
  double envelope = 1;
  std::vector<double> attenuation;
  double attenuationSum = 0;
  int attenuationPosition = 0;

  explicit Limiter(double sampleRate)
      : attackFrames(int(sampleRate * kLimiterAttackSeconds)),
        releaseCoefficient(std::exp(-1 / (sampleRate * kLimiterReleaseSeconds))),
        delayLine(attackFrames + Interpolator::taps),
        attenuation(attackFrames) {}

  int latency() const { return int(delayLine.size()); }

  StereoFrame process(StereoFrame input, double ceiling,
                      const Interpolator &interpolator) {
    StereoFrame output = delayLine[delayPosition];
    delayLine[delayPosition] = input;
    const double high =
        ceiling > 0 ? interpolator.peak(delayLine.data(), latency(), delayPosition)
                    : 0;
    if (++delayPosition == latency())
      delayPosition = 0;

    double target = ceiling > 0 && high > ceiling ? ceiling / high : 1;
    windowGain = std::min(windowGain, target);
    envelope = std::min({previousWindowGain, windowGain,
                         1 - (1 - envelope) * releaseCoefficient});
    if (++windowPosition == latency() + Interpolator::taps) {
      previousWindowGain = windowGain;
      windowGain = 1;
      windowPosition = 0;
    }

    attenuationSum -= attenuation[attenuationPosition];
    attenuation[attenuationPosition] = 1 - envelope;
    attenuationSum += attenuation[attenuationPosition];
    if (++attenuationPosition == attackFrames)
      attenuationPosition = 0;

    double gain = std::clamp(1 - attenuationSum / attackFrames, 0., 1.);
    for (double &value : output.channel)
      value *= gain;
    return output;
  }
};

struct PeakMeter {
  StereoFrame history[Interpolator::taps]{};
  int position = 0;
  double held = 0;

  void add(StereoFrame frame, const Interpolator &interpolator) {
    history[position] = frame;
    held = std::max(held, interpolator.peak(history, Interpolator::taps, position));
    position = (position + 1) % Interpolator::taps;
  }
};

struct MixBus {
  std::atomic<float> targetGain{1}, peak{0};
  double gain = 1, rampGoal = 1, rampStep = 0;
  int rampRemaining = 0;

  void beginCallback(int rampFrames, bool firstCallback) {
    double target = targetGain.load(std::memory_order_relaxed);
    if (firstCallback)
      gain = rampGoal = target;
    if (target != rampGoal) {
      rampGoal = target;
      rampRemaining = rampFrames;
      rampStep = (rampGoal - gain) / rampFrames;
    }
  }

  double nextGain() {
    if (rampRemaining > 0) {
      gain += rampStep;
      if (--rampRemaining == 0)
        gain = rampGoal;
    }
    return gain;
  }
};

// The reader keeps the last window unread so the next read can overlap it.
// When the reader stalls, new samples are dropped rather than waiting.
// Single producer, single consumer. The renderer never waits: it overwrites
// the oldest samples, and the reader discards a copy the renderer lapped.
struct SpectrumBuffer {
  static constexpr unsigned long long capacity = 2 * DSPMaxSpectrumFrames;
  struct Sample {
    std::atomic<float> left{0}, right{0};
  } samples[capacity];
  std::atomic<bool> enabled{false};
  // `reserved` is advanced before a block is written and `written` after it.
  std::atomic<unsigned long long> reserved{0}, written{0}, readStart{0};

  void push(const float *left, const float *right, int stride, int count) {
    if (!enabled.load(std::memory_order_acquire) || count <= 0)
      return;
    unsigned long long end = written.load(std::memory_order_relaxed);
    unsigned long long n = (unsigned long long)count;
    if (n > capacity) {
      const unsigned long long skipped = n - capacity;
      left += skipped * stride;
      right += skipped * stride;
      end += skipped;
      n = capacity;
    }
    reserved.store(end + n, std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    for (unsigned long long i = 0; i < n; ++i) {
      Sample &sample = samples[(end + i) % capacity];
      sample.left.store(left[i * stride], std::memory_order_relaxed);
      sample.right.store(right[i * stride], std::memory_order_relaxed);
    }
    written.store(end + n, std::memory_order_release);
  }

  void restart() {
    readStart.store(written.load(std::memory_order_acquire),
                    std::memory_order_relaxed);
  }

  // Copies the newest `count` frames once that many have arrived since the
  // last restart. Consecutive reads may overlap.
  bool read(float *left, float *right, int count) {
    const unsigned long long end = written.load(std::memory_order_acquire);
    if (end - readStart.load(std::memory_order_relaxed) < (unsigned long long)count)
      return false;
    const unsigned long long start = end - count;
    for (int i = 0; i < count; ++i) {
      const Sample &sample = samples[(start + i) % capacity];
      left[i] = sample.left.load(std::memory_order_relaxed);
      right[i] = sample.right.load(std::memory_order_relaxed);
    }
    std::atomic_thread_fence(std::memory_order_acquire);
    if (reserved.load(std::memory_order_relaxed) - start > capacity)
      return false;
    readStart.store(start, std::memory_order_relaxed);
    return true;
  }
};

struct StereoView {
  float *left = nullptr, *right = nullptr;
  int stride = 0, frames = 0;
};

// Accepts one interleaved stereo buffer or two mono buffers.
bool viewStereo(const AudioBufferList *list, StereoView &view) {
  if (!list || !list->mNumberBuffers)
    return false;
  const AudioBuffer &first = list->mBuffers[0];
  view.stride = first.mNumberChannels;
  if (!first.mData || (view.stride != 1 && view.stride != 2) ||
      list->mNumberBuffers * view.stride != kChannels)
    return false;
  view.left = (float *)first.mData;
  view.frames = first.mDataByteSize / (sizeof(float) * view.stride);
  if (view.stride == 2) {
    view.right = view.left + 1;
    return true;
  }
  const AudioBuffer &second = list->mBuffers[1];
  view.right = (float *)second.mData;
  return view.right && second.mNumberChannels == 1 &&
         second.mDataByteSize == first.mDataByteSize;
}

} // namespace

struct DSPEngine {
  const double sampleRate;
  const int crossfadeFrames;
  const int busCount;
  const Interpolator interpolator;

  // The control thread fills `pending` and then sets `pendingReady`. Only the
  // renderer touches `active` and `incoming`.
  FilterChain active, incoming, pending;
  std::atomic<bool> pendingReady{false};
  int settleRemaining = 0, crossfadeRemaining = 0;

  Limiter limiter;
  PeakMeter meter;
  MixBus buses[DSPMaxBuses];
  SpectrumBuffer spectrum;

  std::atomic<unsigned long long> frames{0}, errors{0}, discontinuities{0};
  std::atomic<float> heldPeak{0}, intervalPeak{0};
  double expectedInputTime = 0, expectedOutputTime = 0;
  bool haveTimestamps = false;

  DSPEngine(double rate, int buses)
      : sampleRate(rate), crossfadeFrames(int(rate * kCrossfadeSeconds)),
        busCount(buses), limiter(rate) {}

  void takePendingChain() {
    incoming = pending;
    int shared = incoming.inheritUnchangedState(active);
    pendingReady.store(false, std::memory_order_release);
    // Never carry delay state into a different pole pair.
    settleRemaining = shared < incoming.bandCount ? incoming.settleFrames : 0;
    crossfadeRemaining = crossfadeFrames;
  }

  StereoFrame process(StereoFrame input) {
    if (!crossfadeRemaining && pendingReady.load(std::memory_order_acquire))
      takePendingChain();
    StereoFrame filtered = active.process(input);
    double ceiling = active.ceiling;
    if (crossfadeRemaining) {
      StereoFrame next = incoming.process(input);
      if (settleRemaining > 0) {
        --settleRemaining;
      } else {
        if (incoming.ceiling > 0 && (ceiling == 0 || incoming.ceiling < ceiling))
          ceiling = incoming.ceiling;
        double w = double(--crossfadeRemaining) / crossfadeFrames;
        w = w * w * (3 - 2 * w);
        for (int ch = 0; ch < kChannels; ch++)
          filtered.channel[ch] =
              filtered.channel[ch] * w + next.channel[ch] * (1 - w);
        if (!crossfadeRemaining)
          active = incoming;
      }
    }
    if (!filtered.isFinite()) {
      active.clearState();
      incoming.clearState();
      filtered = {};
    }
    StereoFrame output = limiter.process(filtered, ceiling, interpolator);
    meter.add(output, interpolator);
    return output;
  }
};

namespace {

void renderBlock(DSPEngine *e, const float *left, const float *right,
                 int inputStride, float *outLeft, float *outRight,
                 int outputStride, int count, double &blockPeak) {
  // The first chain starts immediately instead of crossfading from silence.
  if (e->frames.load() == 0 && e->pendingReady.load()) {
    e->active = e->pending;
    e->pendingReady.store(false);
  }
  for (int i = 0; i < count; i++) {
    StereoFrame input{{left[i * inputStride], right[i * inputStride]}};
    for (double &value : input.channel)
      if (!std::isfinite(value))
        value = 0;
    StereoFrame output = e->process(input);
    outLeft[i * outputStride] = output.channel[0];
    outRight[i * outputStride] = output.channel[1];
    blockPeak = std::max(blockPeak, std::max(std::abs(output.channel[0]),
                                             std::abs(output.channel[1])));
  }
  e->spectrum.push(outLeft, outRight, outputStride, count);
  e->frames.fetch_add(count);
}

void publishMeters(DSPEngine *e, double blockPeak) {
  const float peak = float(blockPeak);
  float previous = e->intervalPeak.load(std::memory_order_relaxed);
  while (peak > previous && !e->intervalPeak.compare_exchange_weak(
                                previous, peak, std::memory_order_relaxed)) {
  }
  e->heldPeak.store(e->meter.held);
}

bool mixBuses(DSPEngine *e, const AudioBufferList *in, const StereoView &out) {
  struct Channel {
    const float *data;
    int stride;
  };
  const int channelCount = kChannels * e->busCount;
  Channel channels[kChannels * DSPMaxBuses];
  int count = 0;
  for (unsigned b = 0; b < in->mNumberBuffers; ++b) {
    const AudioBuffer &buffer = in->mBuffers[b];
    int stride = buffer.mNumberChannels;
    if (stride < 1 || stride > channelCount - count || !buffer.mData ||
        buffer.mDataByteSize != size_t(out.frames) * stride * sizeof(float))
      return false;
    for (int i = 0; i < stride; i++)
      channels[count++] = {(const float *)buffer.mData + i, stride};
  }
  if (count != channelCount)
    return false;

  float peaks[DSPMaxBuses]{};
  bool firstCallback = e->frames.load() == 0;
  for (int b = 0; b < e->busCount; ++b)
    e->buses[b].beginCallback(e->crossfadeFrames, firstCallback);

  constexpr int blockFrames = 256;
  float mix[kChannels * blockFrames];
  double blockPeak = 0;
  for (int offset = 0; offset < out.frames; offset += blockFrames) {
    int length = std::min(blockFrames, out.frames - offset);
    for (int i = 0; i < length; ++i) {
      StereoFrame sum{};
      for (int b = 0; b < e->busCount; b++) {
        double gain = e->buses[b].nextGain();
        for (int ch = 0; ch < kChannels; ch++) {
          const Channel &source = channels[kChannels * b + ch];
          float sample = source.data[(offset + i) * source.stride];
          if (std::isfinite(sample)) {
            peaks[b] = std::max(peaks[b], std::abs(sample));
            sum.channel[ch] += gain * sample;
          }
        }
      }
      mix[i * 2] = sum.channel[0];
      mix[i * 2 + 1] = sum.channel[1];
    }
    renderBlock(e, mix, mix + 1, 2, out.left + offset * out.stride,
                out.right + offset * out.stride, out.stride, length, blockPeak);
  }
  publishMeters(e, blockPeak);
  for (int b = 0; b < e->busCount; b++)
    e->buses[b].peak.store(peaks[b]);
  return true;
}

void trackTimestamps(DSPEngine *e, const AudioTimeStamp *inputTime,
                     const AudioTimeStamp *outputTime, int frames) {
  bool valid = inputTime && outputTime &&
               (inputTime->mFlags & outputTime->mFlags &
                kAudioTimeStampSampleTimeValid);
  if (!valid) {
    e->haveTimestamps = false;
    return;
  }
  if (e->haveTimestamps &&
      (std::fabs(inputTime->mSampleTime - e->expectedInputTime) > .5 ||
       std::fabs(outputTime->mSampleTime - e->expectedOutputTime) > .5))
    e->discontinuities.fetch_add(1, std::memory_order_relaxed);
  e->expectedInputTime = inputTime->mSampleTime + frames;
  e->expectedOutputTime = outputTime->mSampleTime + frames;
  e->haveTimestamps = true;
}

void silence(AudioBufferList *list) {
  if (!list)
    return;
  for (unsigned i = 0; i < list->mNumberBuffers; i++) {
    AudioBuffer &buffer = list->mBuffers[i];
    if (buffer.mData)
      std::memset(buffer.mData, 0, buffer.mDataByteSize);
  }
}

OSStatus deviceIO(AudioDeviceID, const AudioTimeStamp *,
                  const AudioBufferList *input, const AudioTimeStamp *inputTime,
                  AudioBufferList *output, const AudioTimeStamp *outputTime,
                  void *context) {
  auto *e = static_cast<DSPEngine *>(context);
  if (!DSPEngineMix(e, input, output)) {
    e->errors.fetch_add(1);
    silence(output);
    return noErr;
  }
  const AudioBuffer &first = output->mBuffers[0];
  int frames = first.mDataByteSize / (sizeof(float) * first.mNumberChannels);
  trackTimestamps(e, inputTime, outputTime, frames);
  return noErr;
}

} // namespace

bool DSPBiquadIsUsable(DSPBiquad s) {
  bool finite = std::isfinite(s.b0) && std::isfinite(s.b1) &&
                std::isfinite(s.b2) && std::isfinite(s.a1) && std::isfinite(s.a2);
  // The stability triangle.
  return finite && std::fabs(s.a2) < 1 && std::fabs(s.a1) < 1 + s.a2;
}

DSPEngine *DSPEngineCreate(double sampleRate, int busCount) {
  if (!(sampleRate >= DSPMinSampleRate && sampleRate <= DSPMaxSampleRate) ||
      busCount < 1 || busCount > DSPMaxBuses)
    return nullptr;
  return new DSPEngine(sampleRate, busCount);
}

void DSPEngineDestroy(DSPEngine *e) { delete e; }

int DSPEngineLatency(const DSPEngine *e) { return e->limiter.latency(); }

DSPLoadResult DSPEngineLoad(DSPEngine *e, const DSPBiquad *sections, int count,
                            double leftGain, double rightGain, double ceiling) {
  if (count < 0 || count > DSPMaxBands || (count > 0 && !sections) ||
      !std::isfinite(leftGain) || !std::isfinite(rightGain) ||
      !std::isfinite(ceiling) || ceiling < 0 ||
      !std::all_of(sections, sections + count, DSPBiquadIsUsable))
    return DSPLoadInvalid;
  if (e->pendingReady.load(std::memory_order_acquire))
    return DSPLoadBusy;

  FilterChain chain{};
  chain.bandCount = count;
  chain.channelGain[0] = leftGain;
  chain.channelGain[1] = rightGain;
  chain.ceiling = ceiling;
  for (int i = 0; i < count; ++i)
    chain.settleFrames =
        std::max(chain.settleFrames, settleFrames(sections[i], e->sampleRate));
  if (count)
    std::copy_n(sections, count, chain.coefficients);
  e->pending = chain;
  e->pendingReady.store(true, std::memory_order_release);
  return DSPLoadAccepted;
}

bool DSPEngineSetBusGain(DSPEngine *e, int bus, float gain) {
  if (bus < 0 || bus >= e->busCount || !std::isfinite(gain) || gain < 0 ||
      gain > 1)
    return false;
  e->buses[bus].targetGain.store(gain, std::memory_order_relaxed);
  return true;
}

float DSPEngineBusPeak(const DSPEngine *e, int bus) {
  return bus >= 0 && bus < e->busCount ? e->buses[bus].peak.load() : 0;
}

bool DSPEngineMix(DSPEngine *e, const AudioBufferList *in, AudioBufferList *out) {
  StereoView output;
  if (!viewStereo(out, output) || !in || output.frames <= 0)
    return false;
  if (e->busCount > 1)
    return mixBuses(e, in, output);
  StereoView input;
  if (!viewStereo(in, input) || input.frames != output.frames)
    return false;
  double blockPeak = 0;
  renderBlock(e, input.left, input.right, input.stride, output.left,
              output.right, output.stride, output.frames, blockPeak);
  publishMeters(e, blockPeak);
  return true;
}

void DSPEngineRenderInterleaved(DSPEngine *e, const float *in, float *out,
                                int frames) {
  double blockPeak = 0;
  renderBlock(e, in, in + 1, 2, out, out + 1, 2, frames, blockPeak);
  publishMeters(e, blockPeak);
}

OSStatus DSPEngineInstall(DSPEngine *e, AudioDeviceID device,
                          AudioDeviceIOProcID *procID) {
  return AudioDeviceCreateIOProcID(device, deviceIO, e, procID);
}

DSPStats DSPEngineStats(const DSPEngine *e) {
  return {e->frames.load(), e->errors.load(), e->discontinuities.load(),
          e->heldPeak.load()};
}

float DSPEngineTakeIntervalPeak(DSPEngine *e) {
  return e->intervalPeak.exchange(0, std::memory_order_relaxed);
}

void DSPEngineEnableSpectrum(DSPEngine *e, bool enabled) {
  if (enabled)
    e->spectrum.restart();
  e->spectrum.enabled.store(enabled, std::memory_order_release);
}

bool DSPEngineReadSpectrum(DSPEngine *e, float *left, float *right, int count) {
  if (!e->spectrum.enabled.load(std::memory_order_acquire) || count <= 0 ||
      count > DSPMaxSpectrumFrames)
    return false;
  return e->spectrum.read(left, right, count);
}
