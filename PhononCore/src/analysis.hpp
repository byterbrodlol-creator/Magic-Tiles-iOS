#pragma once
#include "phonon.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <vector>

namespace phonon {
constexpr int shortSize = 512, longSize = 2048, hop = 110, harmonicStride = 4;
constexpr int64_t sampleLimit = int64_t(PH_SAMPLE_RATE) * 60 * 45;
constexpr double tau = 6.2831853071795864769;
inline int64_t micros(double sample) { return std::llround(sample * 1000000.0 / PH_SAMPLE_RATE); }
inline float clip(float x) { return std::clamp(x, 0.0f, 1.0f); }
inline float db(float x) { return 20 * std::log10(std::max(x, 1e-8f)); }

template<size_t N> class Spectrum {
public:
    Spectrum() {
        for (size_t i = 0; i < N; ++i) {
            size_t rev = 0;
            for (size_t n = N, j = i; n > 1; n /= 2, j /= 2) rev = (rev << 1) | (j & 1);
            reverse[i] = rev;
            window[i] = 0.5f - 0.5f * std::cos(tau * i / N);
        }
        for (size_t i = 0; i < N / 2; ++i) rotation[i] = std::polar(1.f, float(-tau * i / N));
    }
    template<typename Read> std::array<float, N / 2 + 1> power(Read read) {
        for (size_t i = 0; i < N; ++i) buffer[reverse[i]] = read(i) * window[i];
        for (size_t span = 2; span <= N; span *= 2) {
            const size_t half = span / 2;
            for (size_t base = 0; base < N; base += span) {
                for (size_t k = 0; k < half; ++k) {
                    const auto a = buffer[base + k], b = buffer[base + k + half] * rotation[k * N / span];
                    buffer[base + k] = a + b;
                    buffer[base + k + half] = a - b;
                }
            }
        }
        std::array<float,N / 2 + 1> result{};
        for (size_t i = 0; i < result.size(); ++i) result[i] = std::abs(buffer[i]) * (4.f / N);
        return result;
    }
private:
    std::array<size_t,N> reverse{};
    std::array<float,N> window{};
    std::array<std::complex<float>,N/2> rotation{};
    std::array<std::complex<float>,N> buffer{};
};

struct Frame {
    int64_t sample;
    float flux, rms, step;
    int band;
};
struct Harmony {
    int64_t sample;
    std::array<float,12> chroma{};
    float harmonic = 0, percussive = 0, energy = 0;
    int pitch = -1;
};
struct NoteTrack {
    int64_t from = -1, last = 0;
    float peak = 0, onset = 0, prev = 0;
};
class Analyzer {
public:
    bool push(const float *pcm, int count);
    bool infer(int64_t start, const float *onsets, const float *notes);
    bool loadPredictions(const PhEvent *events, int count);
    void resetNeural();
    bool finish();
    std::vector<PhEvent> events, neural;
    double bpm = 0;
private:
    using LongFrame = std::array<float,longSize/2+1>;
    float sample(int64_t index) const;
    void spectral(bool flush);
    void analyzeHarmony(int64_t center, LongFrame magnitudes);
    void closeTrack(int pitch);
    void fuse();
    Spectrum<shortSize> shortFFT;
    Spectrum<longSize> longFFT;
    std::deque<std::pair<int64_t,LongFrame>> longFrames;
    std::vector<float> signal;
    std::vector<Frame> frames;
    std::vector<Harmony> harmony;
    std::array<float,shortSize / 2 + 1> previous{};
    std::array<float,6> bandFloor{};
    std::array<NoteTrack,PH_MODEL_PITCHES> tracked{};
    int64_t offset=0, fed=0, next=0, prediction=-3840;
    float lastRMS=0, dc=0;
    bool closed=false, cachedNeural=false;
};

std::vector<PhNote> makeChart(const PhEvent *events,int count,int64_t duration,PhChartOptions options);
bool validate(const PhNote *notes,int count,int64_t duration,PhChartOptions options);
bool validOptions(PhChartOptions options);
}
