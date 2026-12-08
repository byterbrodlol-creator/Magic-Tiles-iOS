#include "analysis.hpp"
#include <numeric>

namespace phonon {
namespace {
constexpr int64_t second=1000000;
constexpr float silenceFloor=0.000018f;
float similarity(const std::array<float,12>& a,const std::array<float,12>& b) {
    float xy=0,xx=0,yy=0;
    for(size_t i=0;i<a.size();++i){xy+=a[i]*b[i];xx+=a[i]*a[i];yy+=b[i]*b[i];}
    return xx>0 && yy>0 ? xy/std::sqrt(xx*yy) : 0;
}
struct Segment {
    int64_t start=0;
    int id=0,motif=-1;
    float energy=0,intensity=0;
    std::array<float,12> chroma{};
};
struct Rhythm {
    double period=0,anchor=0,quality=0;
};
Rhythm trackRhythm(const std::vector<PhEvent>& attacks,size_t from,size_t to) {
    if(to-from<4)return {};
    constexpr int first=280,last=1100;
    std::array<float,last-first+1> histogram{};
    for(size_t i=from;i<to;++i){
        for(size_t j=i+1;j<to && attacks[j].time_us-attacks[i].time_us<=4'400'000;++j){
            const double interval=double(attacks[j].time_us-attacks[i].time_us)/1000;
            const float weight=std::sqrt(attacks[i].importance*attacks[j].importance);
            for(int multiple=1;multiple<=4;++multiple){
                const int lag=int(std::lround(interval/multiple));
                if(lag<first || lag>last)continue;
                for(int d=-12;d<=12;++d){
                    if(lag+d>=first && lag+d<=last)
                        histogram[lag+d-first]+=weight*(1-std::abs(d)/13.f)/(1.f+0.38f*(multiple-1));
                }
            }
        }
    }
    int chosen=first;
    float best=0;
    for(int lag=first;lag<=last;++lag){
        const float base=histogram[lag-first];
        const float prior=1.f-0.18f*float(std::abs(std::log2(lag/500.0)));
        if(base*prior>best){best=base*prior;chosen=lag;}
    }
    if(best<1.3f)return {};
    const double period=chosen*1000.;
    std::array<double,48> phases{};
    double sum=0;
    for(size_t i=from;i<to;++i){
        const double phase=std::fmod(attacks[i].time_us,period)/period;
        const int bucket=std::clamp(int(phase*phases.size()),0,int(phases.size()-1));
        const double mass=0.15+attacks[i].importance;
        for(int d=-2;d<=2;++d)phases[(bucket+d+phases.size())%phases.size()]+=mass*(1-std::abs(d)/3.);
        sum+=mass;
    }
    const auto peak=std::max_element(phases.begin(),phases.end());
    const double quality=*peak/std::max(0.01,sum);
    if(quality<0.24)return {};
    return {period,(double(peak-phases.begin())+0.5)*period/phases.size(),quality};
}
bool isAttack(const PhEvent& e) {return e.type<=PH_CHORD_CHANGE;}
}

void Analyzer::fuse() {
    const auto duration=micros(fed);
    const int frameCount=int(frames.size());
    std::vector<PhEvent> attacks, rests;
    const auto atFrame=[&](int64_t us){
        return std::clamp(int(std::llround(us*0.000001*PH_SAMPLE_RATE/hop)),0,frameCount-1);
    };
    // True gaps are explicit duration events. Relative flux is used for
    // quiet music, while this low fixed floor only recognizes near-zero PCM.
    int firstSilent=-1;
    for(int i=0;i<=frameCount;++i){
        if(i<frameCount && frames[i].rms<=silenceFloor){
            if(firstSilent<0)firstSilent=i;
        }else if(firstSilent>=0){
            const auto start=micros(frames[firstSilent].sample);
            const auto end=i==frameCount?duration:micros(frames[i].sample);
            if(end-start>=85000)rests.push_back({start,end-start,0,1,0,-1,PH_SILENCE,-1,-1,0,-1,PH_SOURCE_DSP,0});
            firstSilent=-1;
        }
    }

    // Local threshold and peak picking. Refractory grouping keeps the most
    // salient detection while allowing drum rolls on physically separate peaks.
    double mean=0, absolute=0;
    for(int i=0;i<frameCount;++i){
        const Frame& f=frames[i];
        const float flux=f.flux;
        const double threshold=std::max(0.075,0.12+mean*1.72+absolute*1.35);
        const float localLevel=std::max(f.rms,frames[std::min(frameCount-1,i+2)].rms);
        bool peak=true;
        for(int k=std::max(0,i-2);k<std::min(frameCount,i+3);++k){
            if(frames[k].flux>flux || (k<i && frames[k].flux==flux)){peak=false;break;}
        }
        mean+=(flux-mean)*0.041;
        absolute+=(std::abs(flux-mean)-absolute)*0.041;
        if(!peak || flux<threshold || localLevel<0.000075f)continue;
        int offset=std::max(0,i-2);
        for(int j=offset+1;j<=std::min(frameCount-1,i+3);++j){
            if(frames[j].step>frames[offset].step)offset=j;
        }
        int64_t time=micros(frames[offset].sample);
        if(frames[offset].step<1.8f)time=micros(f.sample);
        const float strength=clip(float(0.23+0.29*std::log1p(flux)+0.026*std::max(0.f,db(localLevel)+34)));
        const float confidence=clip(float(0.39+0.17*(flux/threshold-1)));
        auto h=std::lower_bound(harmony.begin(),harmony.end(),f.sample+440,[](const Harmony& value,int64_t sample){
            return value.sample<sample;
        });
        int pitch=-1,type=PH_TRANSIENT;
        int64_t hold=0;
        if(h!=harmony.end() && h->energy>0){
            const float ratio=h->harmonic/h->energy;
            if(ratio>0.58f && h->pitch>=0){
                pitch=h->pitch;
                type=(pitch<49)?PH_BASS_ONSET:PH_MELODY_ONSET;
                auto tail=h;
                while(tail!=harmony.end() && tail->pitch>=0 && std::abs(tail->pitch-pitch)<=1 &&
                      tail->harmonic>=h->harmonic*0.17f && tail->sample-h->sample<=PH_SAMPLE_RATE*2)
                    ++tail;
                if(tail!=h)hold=std::max<int64_t>(0,micros((tail-1)->sample)-time);
            }else if(ratio<0.45f)type=PH_PERCUSSION;
        }
        // Preserve the timestamp; weight the evidence according to the
        // corroborating attack envelope and the HPSS component.
        const float attack=clip(frames[offset].step/18.f);
        const float spectralSupport=h==harmony.end() || h->energy<=0 ? 0.f :
            (type==PH_PERCUSSION ? h->percussive : h->harmonic)/h->energy;
        const float registerWeight=(f.band<=1 && attack>.45f) ? .035f:
            (f.band>=4 && type==PH_PERCUSSION ? .025f:0.f);
        const float importance=clip(0.52f*strength+0.39f*confidence+
                                    0.06f*attack+0.06f*spectralSupport+registerWeight);
        PhEvent event{time,hold,strength,confidence,importance,-1,type,pitch,f.band,0,-1,PH_SOURCE_DSP,1};
        if(!attacks.empty() && time-attacks.back().time_us<28000){
            if(event.importance>attacks.back().importance)attacks.back()=event;
        }else attacks.push_back(event);
    }
    auto insideGap=[&](int64_t time){
        auto it=std::upper_bound(rests.begin(),rests.end(),time,[](int64_t t,const PhEvent& e){return t<e.time_us;});
        return it!=rests.begin() && time<(it-1)->time_us+(it-1)->duration_us;
    };
    attacks.erase(std::remove_if(attacks.begin(),attacks.end(),[&](const PhEvent& e){return insideGap(e.time_us);}),attacks.end());
    const size_t dspCount=attacks.size();
    std::vector<PhEvent> supplementary;
    for(size_t i=0;i<neural.size();){
        const size_t begin=i++;
        while(i<neural.size() && neural[i].time_us-neural[begin].time_us<=26000)++i;
        const auto best=std::max_element(neural.begin()+begin,neural.begin()+i,[](auto a,auto b){return a.confidence<b.confidence;});
        if(best->time_us<0||best->time_us>=duration||insideGap(best->time_us))continue;
        auto at=std::lower_bound(attacks.begin(),attacks.begin()+dspCount,best->time_us,[](auto a,int64_t t){return a.time_us<t;});
        if(at!=attacks.begin() && (at==attacks.begin()+dspCount||best->time_us-(at-1)->time_us<at->time_us-best->time_us))--at;
        int voices=1;
        for(size_t j=begin;j<i;++j){
            const int interval=std::abs(best->pitch-neural[j].pitch);
            if(interval>=3 && interval!=12 && interval!=19 && interval!=24 && neural[j].confidence>=0.68f)voices++;
        }
        if(at!=attacks.begin()+dspCount && std::abs(at->time_us-best->time_us)<=42000){
            // Preserve the actual spectral timestamp and retain the independent
            // model evidence as pitch, duration and polyphonic support.
            at->sources|=PH_SOURCE_NEURAL;
            at->pitch=best->pitch;
            at->duration_us=std::min(duration-at->time_us,std::max(at->duration_us,best->duration_us));
            at->confidence=clip(at->confidence+0.16f*best->confidence);
            at->importance=clip(at->importance+0.12f*best->confidence);
            at->voices=std::max(at->voices,uint32_t(voices));
            if(voices>=2)at->type=PH_CHORD_CHANGE;
        }else if(best->confidence>=0.74f && frames[atFrame(best->time_us)].rms>0.0002f){
            // Require waveform support even for very confident new notes.
            PhEvent item=*best;
            item.duration_us=std::min(item.duration_us,duration-item.time_us);
            item.importance*=0.84f;
            item.voices=uint32_t(voices);
            if(voices>=2)item.type=PH_CHORD_CHANGE;
            supplementary.push_back(item);
        }
    }
    attacks.insert(attacks.end(),supplementary.begin(),supplementary.end());
    std::sort(attacks.begin(),attacks.end(),[](auto a,auto b){return a.time_us<b.time_us;});

    std::vector<PhEvent> distinct;
    for(const auto &event:attacks){
        if(!distinct.empty()){
            const auto &last=distinct.back();
            const auto interval=event.time_us-last.time_us;
            const auto currentFrame=atFrame(event.time_us),previousFrame=atFrame(last.time_us);
            const auto peakEnergy=[&](int index){
                float rms=0;
                for(int q=index; q<std::min(frameCount,index+4); ++q)rms=std::max(rms,frames[q].rms);
                return rms;
            };
            const bool repetition=interval<=90000 && event.pitch>=0 && last.pitch>=0 &&
                std::abs(event.pitch-last.pitch)<=1 && frames[currentFrame].step<5.5f;
            const bool reflection=interval<=95000 && event.confidence<0.58f &&
                event.band==last.band && peakEnergy(currentFrame)<0.14f*peakEnergy(previousFrame);
            if(repetition || reflection){
                if(repetition && (event.sources&PH_SOURCE_NEURAL) && !(last.sources&PH_SOURCE_NEURAL)){
                    distinct.back()=event;
                }
                continue;
            }
        }
        distinct.push_back(event);
    }
    attacks.swap(distinct);

    // Compare short feature blocks and use changes in energy, chroma and
    // event rate as structural novelty. Motifs are assigned only against
    // comparable earlier material, with a fixed recent history window.
    constexpr int64_t block=2*second;
    std::vector<Segment> blocks(size_t((duration+block-1)/block));
    std::vector<int> counts(blocks.size());
    for(size_t i=0;i<blocks.size();++i)blocks[i].start=i*block;
    for(const auto &h:harmony){
        const auto index=size_t(micros(h.sample)/block);
        auto &data=blocks[index];
        for(size_t n=0;n<data.chroma.size();++n)data.chroma[n]+=h.chroma[n];
        data.energy+=h.energy;
        ++counts[index];
    }
    for(const auto &e:attacks)blocks[size_t(e.time_us/block)].intensity+=e.importance;
    int section=0,nextMotif=0;
    for(size_t i=0;i<blocks.size();++i){
        auto &current=blocks[i];
        current.energy/=std::max(1,counts[i]);
        if(i){
            const auto &last=blocks[i-1];
            const float novelty=0.68f*(1-similarity(current.chroma,last.chroma))+
                0.19f*std::abs(std::log((0.05f+current.energy)/(0.05f+last.energy)))+
                0.13f*std::abs(current.intensity-last.intensity)/(1+std::max(current.intensity,last.intensity));
            if(novelty>0.56f && (current.energy>0.013f || last.energy>0.013f))++section;
        }
        current.id=section;
        for(size_t j=i>96?i-96:0;j+2<=i;++j){
            const auto &old=blocks[j];
            if(current.energy<0.01f || current.intensity<0.4f || similarity(current.chroma,old.chroma)<0.90f ||
                std::abs(current.intensity-old.intensity)>0.34f*(1+current.intensity))continue;
            if(blocks[j].motif<0)blocks[j].motif=nextMotif++;
            current.motif=blocks[j].motif;
            break;
        }
    }

    constexpr int64_t rhythmWindow=4*second;
    std::vector<Rhythm> rhythm;
    size_t i=0,j=0;
    double average=0,weights=0;
    for(int64_t start=0;start<duration;start+=rhythmWindow){
        while(i<attacks.size()&&attacks[i].time_us<std::max<int64_t>(0,start-second))++i;
        while(j<attacks.size()&&attacks[j].time_us<start+rhythmWindow+second)++j;
        const auto result=trackRhythm(attacks,i,j);
        rhythm.push_back(result);
        if(result.period>0){average+=60e6/result.period*result.quality;weights+=result.quality;}
    }
    if(weights>0)bpm=average/weights;
    for(auto &e:attacks){
        const auto &s=blocks[size_t(e.time_us/block)];
        auto const &r=rhythm[size_t(e.time_us/rhythmWindow)];
        if(r.period>0){
            double phase=(e.time_us-r.anchor)/r.period;
            phase-=std::floor(phase);
            e.beat_phase=float(phase);
            const double nearest=std::min(phase,1-phase);
            if(nearest<0.055)e.importance=clip(e.importance+float(r.quality)*0.075f);
        }
        e.section=s.id;e.motif=s.motif;
        e.importance=clip(e.importance+0.018f*std::min(s.intensity,4.f));
    }
    const auto attackLimit=attacks.size();
    events=std::move(attacks);
    events.insert(events.end(),rests.begin(),rests.end());
    // Export sparse, stable dominant-pitch observations (~80 ms), not
    // additional attacks. Reuse the existing annotation kind and ABI.
    for(size_t k=1;k+1<harmony.size();k+=4){
        const auto& h=harmony[k];
        const auto time=micros(h.sample);
        if(time<0||time>=duration||insideGap(time)||h.pitch<0||h.pitch>127||h.energy<.0003f)continue;
        const float confidence=h.harmonic/h.energy;
        if(confidence<.60f || frames[atFrame(time)].rms<.0002f)continue;
        const auto stable=[&](const Harmony& other){
            return other.pitch>=0 && std::abs(other.pitch-h.pitch)<=1 &&
                other.energy>=.0003f && other.harmonic/other.energy>=.60f;
        };
        if(!stable(harmony[k-1]) && !stable(harmony[k+1]))continue;
        const auto& s=blocks[size_t(time/block)];
        events.push_back({time,0,clip(h.energy),clip(confidence),0,-1,
            PH_SUSTAINED_NOTE,h.pitch,-1,s.id,s.motif,PH_SOURCE_DSP,0});
    }
    for(size_t k=1;k<blocks.size();++k)if(blocks[k].id!=blocks[k-1].id){
        const auto &s=blocks[k];
        events.push_back({s.start,0,clip(s.energy),0.66f,0,-1,PH_SECTION,-1,-1,s.id,s.motif,PH_SOURCE_DSP,0});
    }
    // Grid events are annotations only. No generator code can turn them
    // into tiles. A periodic strong accent marks a tentative downbeat.
    size_t accentCursor=0;
    for(size_t w=0;w<rhythm.size();++w){
        const auto &r=rhythm[w];
        if(r.quality<0.42)continue;
        const auto start=int64_t(w)*rhythmWindow;
        double beat=r.anchor+std::ceil((start-r.anchor)/r.period)*r.period;
        std::array<double,4> accents{};
        std::array<int,4> countsPerBeat{};
        while(accentCursor<attackLimit && events[accentCursor].time_us<start)++accentCursor;
        for(size_t k=accentCursor;k<attackLimit&&events[k].time_us<start+rhythmWindow;++k){
            const auto &event=events[k];
            const double index=(event.time_us-beat)/r.period;
            const int near=int(std::lround(index));
            if(near>=0 && std::abs(near-index)<0.075){
                const int slot=near%4;
                accents[slot]+=event.importance*(event.band<=1 && event.band>=0?1.18:1.0);
                ++countsPerBeat[slot];
            }
        }
        for(int k=0;k<4;++k)accents[k]/=std::max(1,countsPerBeat[k]);
        const int down=int(std::max_element(accents.begin(),accents.end())-accents.begin());
        const double background=(std::accumulate(accents.begin(),accents.end(),0.)-accents[down])/3;
        const bool strongDownbeat=countsPerBeat[down]>=2 && background>0 && accents[down]>1.24*background;
        int group=0;
        for(;beat<std::min(duration,start+rhythmWindow);beat+=r.period,++group){
            const auto time=int64_t(std::llround(beat));
            if(time<0||time>=duration||insideGap(time))continue;
            const auto &s=blocks[size_t(time/block)];
            events.push_back({time,0,0,float(r.quality),0,0,strongDownbeat && group%4==down ?PH_DOWNBEAT:PH_BEAT,-1,-1,s.id,s.motif,PH_SOURCE_GRID,0});
        }
    }
    std::stable_sort(events.begin(),events.end(),[](const PhEvent& a,const PhEvent& b){
        return a.time_us!=b.time_us?a.time_us<b.time_us:(isAttack(a)!=isAttack(b)?isAttack(a):a.type<b.type);
    });
}
}
