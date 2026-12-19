#include "DSP.h"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
int main() {
  constexpr int n = 256, rate = 44100;
  float in[2 * n], out[2 * n];
  auto e = engineCreate(rate);
  DSPBiquad filters[6];
  for (int i = 0; i < 6; i++) {
    double w = 2 * M_PI * (100 << i) / rate, alpha = sin(w) / 2,
           a = pow(10., (i % 2 ? 3 : -3) / 40.), inv = 1 / (1 + alpha / a);
    filters[i] = {(1 + alpha * a) * inv, -2 * cos(w) * inv,
                  (1 - alpha * a) * inv, -2 * cos(w) * inv,
                  (1 - alpha / a) * inv};
  }
  unsigned seed = 42;
  double peak = 0;
  auto start = std::chrono::steady_clock::now();
  for (int j = 0; j < rate * 3600; j += n) {
    if (j % (n * 172) == 0 &&
        !configureEngine(e, filters, 5 + ((j / (n * 172)) % 2), 2, 2, .88))
      return 1;
    for (auto &a : in) {
      seed = 1664525 * seed + 1013904223;
      a = float(int(seed)) / 2147483648.f;
    }
    renderStereo(e, in, out, n);
    for (auto v : out) {
      if (!std::isfinite(v) || fabs(v) > 1)
        return 2;
      peak = std::max(peak, fabs(double(v)));
    }
  }
  auto info = readStats(e);
  printf("frames %llu, sample max %.6f, 4x peak %.6f, wall seconds %.3f\n",
         info.frames, peak, info.peak,
         std::chrono::duration<double>(std::chrono::steady_clock::now() - start)
             .count());
  engineDelete(e);
  return info.peak > 0.882f ? 3 : 0;
}
