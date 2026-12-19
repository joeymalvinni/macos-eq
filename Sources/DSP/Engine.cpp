#include "DSP.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <vector>

namespace {
constexpr int bands = 64, taps = 32;
struct Frame {
  double v[2]{};
};
struct Bank {
  Section c[bands]{};
  double z[bands][2][2]{};
  double gain[2]{1, 1};
  int count = 0;
  double ceiling = 0;
  int settle = 0;
  Frame run(Frame x) {
    for (int i = 0; i < count; i++) {
      const auto &b = c[i];
      for (int ch = 0; ch < 2; ch++) {
        auto &s = z[i][ch];
        double a = x.v[ch], y = b.b0 * a + s[0];
        s[0] = b.b1 * a - b.a1 * y + s[1];
        s[1] = b.b2 * a - b.a2 * y;
        x.v[ch] = y;
      }
    }
    for (int j = 0; j < 2; j++)
      x.v[j] *= gain[j];
    return x;
  }
};
} // namespace
struct Bus {
  std::atomic<float> target{1}, peak{0};
  double gain = 1, goal = 1, delta = 0;
  int remaining = 0;
  void prepare(int length, bool initial) {
    double value = target.load(std::memory_order_relaxed);
    if (initial)
      gain = goal = value;
    if (value != goal) {
      goal = value;
      remaining = length;
      delta = (goal - gain) / length;
    }
  }
  double advance() {
    if (remaining > 0) {
      gain += delta;
      if (--remaining == 0)
        gain = goal;
    }
    return gain;
  }
};
// The UI retains the last FFT window so subsequent reads can overlap it.
// If the UI stalls, drop visual samples until it catches up. Never wait for it.
struct SpectrumBuffer {
  static constexpr unsigned capacity = 65536;
  struct Sample {
    float l, r;
  } samples[capacity]{};
  std::atomic<bool> enabled{false};
  std::atomic<unsigned> write{0}, read{0};

  void push(const float *l, const float *r, int stride, int count) {
    if (!enabled.load(std::memory_order_acquire))
      return;
    const auto end = write.load(std::memory_order_relaxed);
    const auto used = end - read.load(std::memory_order_acquire);
    const auto n = std::min(unsigned(count), capacity - used);
    for (unsigned i = 0; i < n; ++i)
      samples[(end + i) % capacity] = {l[i * stride], r[i * stride]};
    write.store(end + n, std::memory_order_release);
  }
};
struct Engine {
  SpectrumBuffer spectrum;
  int busCount = 1;
  Bus buses[maxMixBuses];
  // One control thread publishes a complete bank. Only the callback touches
  // live filter state.
  Bank current, next, mail;
  std::atomic<bool> ready{false};
  std::atomic<unsigned long long> frames{0}, errors{0}, discontinuities{0};
  double expectedInput = 0, expectedOutput = 0;
  bool haveTimestamps = false;
  std::atomic<float> peak{0}, reduction{0}, intervalPeak{0};
  int warm = 0, fade = 0, fadeLength, attack, pos = 0, windowFrames = 0;
  double windowGain = 1, priorGain = 1;
  double release, envelope = 1, sum = 0, kernel[3][taps]{};
  std::vector<Frame> delay;
  std::vector<double> attenuation;
  int index = 0;
  Frame meter[taps]{};
  int meterPos = 0;
  double heldPeak = 0;
  double sampleRate;
  Engine(double rate)
      : fadeLength(rate * .015), attack(rate * .003),
        release(exp(-1 / (rate * .1))), delay(attack + taps),
        attenuation(attack), sampleRate(rate) {
    // Windowed sinc reconstructs the three intermediate phases at 4x.
    for (int p = 0; p < 3; p++) {
      double total = 0;
      for (int i = 0; i < taps; i++) {
        double x = M_PI * (i - 15 - (p + 1) * .25);
        total += kernel[p][i] =
            sin(x) / x * (.42 + .5 * cos(x / 16) + .08 * cos(x / 8));
      }
      for (auto &k : kernel[p])
        k /= total;
    }
  }
  double reconstructedPeak(const Frame *history, int length, int newest) const {
    const auto &y = history[newest];
    double high = std::max(fabs(y.v[0]), fabs(y.v[1]));
    Frame interp[3]{};
    int k = newest;
    for (int i = 0; i < taps; i++) {
      const auto &a = history[k];
      for (int p = 0; p < 3; p++)
        for (int j = 0; j < 2; j++)
          interp[p].v[j] += kernel[p][i] * a.v[j];
      if (--k < 0)
        k = length - 1;
    }
    for (auto a : interp)
      for (double v : a.v)
        high = std::max(high, fabs(v));
    return high;
  }
  Frame process(Frame x) {
    if (!fade && ready.load(std::memory_order_acquire)) {
      next = mail;
      // A trim or balance edit must not restart the EQ's low-frequency history.
      int shared = 0;
      for (int i = 0; i < std::min(current.count, next.count); ++i) {
        if (std::memcmp(&current.c[i], &next.c[i], sizeof(Section)))
          break;
        std::memcpy(next.z[i], current.z[i], sizeof(next.z[i]));
        ++shared;
      }
      ready.store(false, std::memory_order_release);
      // A changed cascade first processes live input off-mix. Never copy
      // unrelated delay state into a different pole pair.
      warm = shared < next.count ? next.settle : 0;
      fade = fadeLength;
    }
    Frame y = current.run(x);
    double limit = current.ceiling;
    if (fade) {
      Frame n = next.run(x);
      if (warm > 0) {
        --warm;
      } else {
        if (next.ceiling > 0 && (limit == 0 || next.ceiling < limit))
          limit = next.ceiling;
        double w = double(--fade) / fadeLength;
        w = w * w * (3 - 2 * w);
        for (int j = 0; j < 2; j++)
          y.v[j] = y.v[j] * w + n.v[j] * (1 - w);
        if (!fade)
          current = next;
      }
    }
    Frame out = delay[pos];
    delay[pos] = y;
    const double high =
        limit > 0 ? reconstructedPeak(delay.data(), int(delay.size()), pos) : 0;
    if (++pos == int(delay.size()))
      pos = 0;
    // Hold across the delay, smooth the attack over 3 ms and release together
    // in stereo.
    double target = limit > 0 && high > limit ? limit / high : 1;
    // Two adjacent windows cover every peak still in the look-ahead line.
    // A slightly smaller second peak must constrain release too. This uses
    // bounded work per frame and holds for at most two windows.
    windowGain = std::min(windowGain, target);
    envelope = std::min({priorGain, windowGain, 1 - (1 - envelope) * release});
    if (++windowFrames == int(delay.size()) + taps) {
      priorGain = windowGain;
      windowGain = 1;
      windowFrames = 0;
    }
    sum -= attenuation[index];
    attenuation[index] = 1 - envelope;
    sum += attenuation[index];
    if (++index == attack)
      index = 0;
    double g = std::clamp(1 - sum / attack, 0., 1.);
    for (double &v : out.v)
      v *= g;
    // Measure post-limiter samples, including peaks spanning two callbacks.
    meter[meterPos] = out;
    heldPeak = std::max(heldPeak, reconstructedPeak(meter, taps, meterPos));
    meterPos = (meterPos + 1) % taps;
    return out;
  }
};
Engine *engineCreate(double rate) { return new Engine(rate); }
void engineDelete(Engine *e) { delete e; }
int latencyFrames(Engine *e) { return int(e->delay.size()); }
bool configureEngine(Engine *e, const Section *s, int count, double l, double r,
                     double ceiling) {
  if (count < 0 || count > bands || e->ready.load(std::memory_order_acquire))
    return false;
  Bank b{};
  b.count = count;
  b.gain[0] = l;
  b.gain[1] = r;
  b.ceiling = ceiling;
  // Estimate time to -80 dB from the slowest pole on the control thread.
  // Cap the wait for extreme Q. The existing chain stays audible throughout.
  for (int i = 0; i < count; ++i) {
    const auto &a = s[i];
    double d = a.a1 * a.a1 - 4 * a.a2;
    double radius =
        d < 0 ? std::sqrt(a.a2) : (std::abs(a.a1) + std::sqrt(d)) / 2;
    if (radius > 0 && radius < 1) {
      double seconds = std::log(1e-4) / std::log(radius) / e->sampleRate;
      b.settle = std::max(b.settle, int(std::min(.2, seconds) * e->sampleRate));
    }
  }
  if (count)
    std::copy_n(s, count, b.c);
  e->mail = b;
  e->ready.store(true, std::memory_order_release);
  return true;
}
void enableSpectrum(Engine *e, bool enabled) {
  auto &s = e->spectrum;
  if (enabled)
    s.read.store(s.write.load(std::memory_order_acquire), std::memory_order_release);
  s.enabled.store(enabled, std::memory_order_release);
}
bool readSpectrumWindow(Engine *e, float *l, float *r, int count) {
  auto &s = e->spectrum;
  if (!s.enabled.load() || count <= 0 || unsigned(count) > s.capacity / 2)
    return false;
  const auto end = s.write.load(std::memory_order_acquire);
  if (end - s.read.load(std::memory_order_relaxed) < unsigned(count))
    return false;
  const auto start = end - unsigned(count);
  for (int i = 0; i < count; ++i) {
    const auto &sample = s.samples[(start + i) % s.capacity];
    l[i] = sample.l;
    r[i] = sample.r;
  }
  s.read.store(start, std::memory_order_release);
  return true;
}
float takeOutputPeak(Engine *e) {
  return e->intervalPeak.exchange(0, std::memory_order_relaxed);
}
Stats readStats(Engine *e) {
  return {e->frames.load(), e->errors.load(), e->discontinuities.load(),
          e->peak.load(), e->reduction.load()};
}
static void render(Engine *e, const float *l, const float *r, int stride,
                   float *ol, float *orr, int os, int n) {
  double red = 0, peak = 0;
  if (e->frames.load() == 0 && e->ready.load()) {
    e->current = e->mail;
    e->ready.store(false);
  }
  for (int i = 0; i < n; i++) {
    Frame x{{l[i * stride], r[i * stride]}};
    for (auto &v : x.v)
      if (!std::isfinite(v))
        v = 0;
    Frame y = e->process(x);
    ol[i * os] = y.v[0];
    orr[i * os] = y.v[1];
    peak = std::max(peak, std::max(std::abs(y.v[0]), std::abs(y.v[1])));

    red = std::max(red, e->sum / e->attack);
  }
  e->spectrum.push(ol, orr, os, n);
  // Only the renderer raises the peak. The UI can only reset it to zero.
  if (peak > e->intervalPeak.load(std::memory_order_relaxed))
    e->intervalPeak.store(float(peak), std::memory_order_relaxed);
  e->peak.store(e->heldPeak);
  e->reduction.store(red);
  e->frames.fetch_add(n);
}
void renderStereo(Engine *e, const float *in, float *out, int n) {
  render(e, in, in + 1, 2, out, out + 1, 2, n);
}
static bool stereo(const AudioBufferList *b, float *&l, float *&r, int &stride,
                   int &n) {
  if (!b || !b->mNumberBuffers)
    return false;
  auto &a = b->mBuffers[0];
  stride = a.mNumberChannels;
  if (!a.mData || (stride != 1 && stride != 2) ||
      b->mNumberBuffers * stride != 2)
    return false;
  l = (float *)a.mData;
  n = a.mDataByteSize / (4 * stride);
  if (stride == 2)
    r = l + 1;
  else {
    auto &other = b->mBuffers[1];
    r = (float *)other.mData;
    if (!r || other.mNumberChannels != 1 ||
        other.mDataByteSize != a.mDataByteSize)
      return false;
  }
  return true;
}

bool setBusCount(Engine *e, int count) {
  if (count < 1 || count > maxMixBuses || e->frames.load())
    return false;
  e->busCount = count;
  return true;
}
bool setBusGain(Engine *e, int bus, float value) {
  if (bus < 0 || bus >= e->busCount || !std::isfinite(value) || value < 0 ||
      value > 1)
    return false;
  e->buses[bus].target.store(value, std::memory_order_relaxed);
  return true;
}
float busPeak(Engine *e, int bus) {
  return bus >= 0 && bus < e->busCount ? e->buses[bus].peak.load() : 0;
}
// The first input is the remaining system mix. Each following pair belongs
// to one group of processes excluded from that first tap.
bool mixBuffers(Engine *e, const AudioBufferList *in, AudioBufferList *out) {
  float *ol, *orr;
  int os, n;
  if (!stereo(out, ol, orr, os, n) || !in || n <= 0)
    return false;
  if (e->busCount == 1) {
    float *l, *r;
    int s, m;
    if (!stereo(in, l, r, s, m) || m != n)
      return false;
    render(e, l, r, s, ol, orr, os, n);
    return true;
  }
  struct Channel {
    const float *data;
    int stride;
  };
  Channel channels[2 * maxMixBuses];
  int count = 0;
  for (unsigned b = 0; b < in->mNumberBuffers; ++b) {
    const AudioBuffer &buf = in->mBuffers[b];
    int stride = buf.mNumberChannels;
    if (stride < 1 || stride > 2 * e->busCount - count || !buf.mData ||
        buf.mDataByteSize != size_t(n) * stride * sizeof(float))
      return false;
    for (int i = 0; i < stride; i++)
      channels[count++] = {(const float *)buf.mData + i, stride};
  }
  if (count != e->busCount * 2)
    return false;
  float peak[maxMixBuses]{};
  bool initial = e->frames.load() == 0;
  for (int b = 0; b < e->busCount; ++b)
    e->buses[b].prepare(e->fadeLength, initial);
  constexpr int block = 256;
  float mix[2 * block];
  for (int offset = 0; offset < n; offset += block) {
    int len = std::min(block, n - offset);
    for (int i = 0; i < len; ++i) {
      Frame sum{};
      for (int b = 0; b < e->busCount; b++) {
        double gain = e->buses[b].advance();
        for (int j = 0; j < 2; j++) {
          auto ch = channels[2 * b + j];
          float sample = ch.data[(offset + i) * ch.stride];
          if (std::isfinite(sample)) {
            peak[b] = std::max(peak[b], std::abs(sample));
            sum.v[j] += gain * sample;
          }
        }
      }
      mix[i * 2] = sum.v[0];
      mix[i * 2 + 1] = sum.v[1];
    }
    render(e, mix, mix + 1, 2, ol + offset * os, orr + offset * os, os, len);
  }
  for (int b = 0; b < e->busCount; b++)
    e->buses[b].peak.store(peak[b]);
  return true;
}
static OSStatus io(AudioDeviceID, const AudioTimeStamp *,
                   const AudioBufferList *in, const AudioTimeStamp *inputTime,
                   AudioBufferList *out, const AudioTimeStamp *outputTime,
                   void *context) {
  auto *e = (Engine *)context;
  if (mixBuffers(e, in, out)) {
    auto &first = out->mBuffers[0];
    int n = first.mDataByteSize / (sizeof(float) * first.mNumberChannels);
    if (inputTime && outputTime &&
        (inputTime->mFlags & outputTime->mFlags &
         kAudioTimeStampSampleTimeValid)) {
      if (e->haveTimestamps &&
          (fabs(inputTime->mSampleTime - e->expectedInput) > .5 ||
           fabs(outputTime->mSampleTime - e->expectedOutput) > .5))
        e->discontinuities.fetch_add(1, std::memory_order_relaxed);
      e->expectedInput = inputTime->mSampleTime + n;
      e->expectedOutput = outputTime->mSampleTime + n;
      e->haveTimestamps = true;
    } else
      e->haveTimestamps = false;

  } else {
    e->errors.fetch_add(1);
    if (out)
      for (unsigned i = 0; i < out->mNumberBuffers; i++) {
        auto &b = out->mBuffers[i];
        if (b.mData)
          memset(b.mData, 0, b.mDataByteSize);
      }
  }
  return noErr;
}
OSStatus installRenderer(AudioDeviceID device, Engine *e,
                         AudioDeviceIOProcID *callback) {
  return AudioDeviceCreateIOProcID(device, io, e, callback);
}
