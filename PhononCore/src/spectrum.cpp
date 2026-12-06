#include "analysis.hpp"
#include <limits>
#include <numeric>

namespace phonon {
namespace {
constexpr std::array<float,5> breaks{65,220,500,1650,5000};
int frequencyBand(float frequency) {
    return int(std::upper_bound(breaks.begin(), breaks.end(), frequency) - breaks.begin());
}
}

float Analyzer::sample(int64_t index) const {
    return index >= offset && index < fed ? signal[size_t(index-offset)] : 0;
}

bool Analyzer::push(const float *pcm, int count) {
    if (closed || !pcm || count < 0 || count > 32768 || fed + count > sampleLimit) return false;
    for (int i = 0; i < count; ++i) {
        const float input = std::isfinite(pcm[i]) ? std::clamp(pcm[i], -1.f, 1.f) : 0.f;
        dc += 0.0015f * (input - dc);
        signal.push_back(input - dc);
    }
    fed += count;
    spectral(false);
    const int64_t discard = std::max<int64_t>(0, next-longSize/2-offset);
    if (discard >= 8192) {
        signal.erase(signal.begin(), signal.begin() + discard);
        offset += discard;
    }
    return true;
}

void Analyzer::spectral(bool flush) {
    for (; next < fed && (flush || next + longSize / 2 <= fed); next += hop) {
        auto spectrum = shortFFT.power([&](size_t k){return sample(next-shortSize/2+int64_t(k));});
        std::array<float,6> bandFlux{}, bandLevel{};
        std::array<int,6> bins{};
        for (size_t i = 1; i < spectrum.size(); ++i) {
            const int band = frequencyBand(float(i) * PH_SAMPLE_RATE / shortSize);
            const float warped = std::log1p(160 * spectrum[i]);
            // Compare against neighbors as well as the previous bin to
            // suppress flux from narrow vibrato and sustained moving partials.
            const float base = std::max({previous[i], previous[i-1]*0.88f, i+1<previous.size()?previous[i+1]*0.88f:0.f});
            bandFlux[band] += std::max(0.f, warped-base);
            bandLevel[band] += warped;
            ++bins[band];
        }
        float flux = 0, dominant = 0;
        int band = 0;
        for (size_t b = 0; b < bins.size(); ++b) {
            const float level=bandLevel[b]/std::max(1,bins[b]);
            bandFloor[b]+= (level-bandFloor[b]) * (level>bandFloor[b]?0.018f:0.11f);
            const float rise=bandFlux[b]/std::sqrt(float(std::max(1,bins[b]))) /
                (0.32f+bandFloor[b]);
            flux += rise;
            if (rise>dominant) { dominant=rise; band=int(b); }
        }
        for (size_t i=0;i<previous.size();++i) previous[i]=std::log1p(160*spectrum[i]);
        float energy=0;
        for (int j=0;j<hop;++j) {
            const float value=sample(next-hop/2+j);
            energy += value*value;
        }
        const float rms=std::sqrt(energy/hop);
        frames.push_back({next,flux,rms,std::max(0.f,db(rms)-db(lastRMS)),band});
        lastRMS=rms;
        if ((next/hop)%harmonicStride==0) {
            auto longWindow=longFFT.power([&](size_t k){return sample(next-longSize/2+int64_t(k));});
            analyzeHarmony(next,std::move(longWindow));
        }
    }
}

void Analyzer::analyzeHarmony(int64_t center, LongFrame magnitudes) {
    longFrames.emplace_back(center,std::move(magnitudes));
    constexpr int width=9;
    if (longFrames.size()<width) return;
    const auto &current=longFrames[width/2];
    Harmony h{current.first};
    float strongest=0;
    const auto &spec=current.second;
    // Median filters across time and frequency emphasize horizontal
    // partials and vertical attacks, respectively. Soft masks form
    // harmonic and percussive spectra without reconstructing the audio.
    for (int k=2;k<int(spec.size());++k) {
        if (spec[k]<0.00006f) continue;
        std::array<float,width> time{}, freq{};
        for (int j=0;j<width;++j) {
            time[j]=longFrames[j].second[k];
            freq[j]=spec[std::clamp(k+j-width/2,0,int(spec.size())-1)];
        }
        std::nth_element(time.begin(),time.begin()+width/2,time.end());
        std::nth_element(freq.begin(),freq.begin()+width/2,freq.end());
        const float a=time[width/2], b=freq[width/2];
        const float harmonic=spec[k]*(a*a/(a*a+b*b+1e-12f));
        h.energy += spec[k];
        h.harmonic += harmonic;
        h.percussive += spec[k]-harmonic;
        if (k+1>=int(spec.size()) || harmonic<0.0001f || spec[k]<spec[k-1] || spec[k]<spec[k+1]) continue;
        const float left=std::log(std::max(spec[k-1],1e-8f)), mid=std::log(spec[k]),
                    right=std::log(std::max(spec[k+1],1e-8f));
        const float shift=std::clamp(0.5f*(left-right)/std::min(-1e-7f,left+right-2*mid),-0.5f,0.5f);
        const double hz=(k+shift)*double(PH_SAMPLE_RATE)/longSize;
        const int midi=int(std::lround(69+12*std::log2(hz/440)));
        if (hz<45 || hz>4600 || midi<0) continue;
        const float weight=std::sqrt(harmonic);
        h.chroma[midi%12]+=weight;
        if (harmonic>strongest) { strongest=harmonic; h.pitch=midi; }
    }
    const float norm=std::accumulate(h.chroma.begin(), h.chroma.end(),0.f);
    if (norm>0) for (auto &x:h.chroma) x/=norm;
    harmony.push_back(h);
    longFrames.pop_front();
}

bool Analyzer::finish() {
    if (closed || fed==0) return false;
    spectral(true);
    for (int i=0;i<PH_MODEL_PITCHES;++i) closeTrack(i);
    std::sort(neural.begin(),neural.end(),[](auto a,auto b){return a.time_us!=b.time_us?a.time_us<b.time_us:a.pitch<b.pitch;});
    fuse();
    closed=true;
    return true;
}

bool Analyzer::infer(int64_t start,const float *onsets,const float *notes) {
    if (closed || cachedNeural || start!=prediction || !onsets || !notes) return false;
    for (int i=PH_MODEL_TRIM;i<PH_MODEL_FRAMES-PH_MODEL_TRIM;++i) {
        const int64_t at=std::llround(start+i*(double(PH_MODEL_SAMPLES)/PH_MODEL_FRAMES));
        if (at<0 || at>=fed) continue;
        for (int p=0;p<PH_MODEL_PITCHES;++p) {
            auto &t=tracked[p];
            const float onset=onsets[i*PH_MODEL_PITCHES+p], frame=notes[i*PH_MODEL_PITCHES+p];
            if (!std::isfinite(onset) || !std::isfinite(frame) || onset<0 || onset>1.00001f || frame<0 || frame>1.00001f) return false;
            const bool attack=onset>=0.58f && onset>=t.prev && (t.from<0 || (at-t.from>0.075*PH_SAMPLE_RATE && t.prev<0.3f));
            if (attack) {
                closeTrack(p);
                t.from=at;
                t.last=at;
                t.onset=onset;
            }
            if (t.from>=0 && frame>=0.27f) {
                t.last=at;
                t.peak=std::max(t.peak,frame);
            }
            if (t.from>=0 && at-t.last>0.06*PH_SAMPLE_RATE) closeTrack(p);
            t.prev=onset;
        }
    }
    prediction+=PH_MODEL_HOP;
    return true;
}
void Analyzer::closeTrack(int pitch) {
    auto &t=tracked[pitch];
    if (t.from>=0 && t.last-t.from>=0.032*PH_SAMPLE_RATE && t.peak>=0.36f) {
        const float confidence=clip(0.57f*t.onset+0.43f*t.peak);
        neural.push_back({micros(t.from),micros(t.last-t.from+256),t.peak,confidence,confidence,-1,
            PH_MELODY_ONSET,pitch+21,-1,-1,-1,PH_SOURCE_NEURAL,1});
    }
    t=NoteTrack{};
}
void Analyzer::resetNeural() { neural.clear(); tracked={}; prediction=-3840; cachedNeural=false; }
bool Analyzer::loadPredictions(const PhEvent *values,int count) {
    if (closed || count<0 || count>120000 || (count && !values)) return false;
    for (int i=0;i<count;++i) {
        const auto &e=values[i];
        if(e.time_us<0||e.time_us>=micros(fed)||e.duration_us<=0||e.duration_us>45LL*60*1000000||
           !std::isfinite(e.confidence)||e.confidence<0||e.confidence>1||!std::isfinite(e.intensity)||
           e.intensity<0||e.intensity>1||e.type!=PH_MELODY_ONSET||e.sources!=PH_SOURCE_NEURAL||
           e.pitch<21||e.pitch>108) return false;
    }
    resetNeural();
    if(count) neural.assign(values,values+count);
    cachedNeural=true;
    return true;
}
}
