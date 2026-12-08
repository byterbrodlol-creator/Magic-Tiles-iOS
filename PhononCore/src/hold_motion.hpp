#pragma once
#include <algorithm>
#include <cstdint>
#include <cmath>
#include <vector>
#include "phonon.h"

namespace phonon {
struct HoldMotion { int count=0, step=0; int64_t duration=0; };
// Pitch samples are observations, not playable attacks. Keep only a continuous
// run anchored to the detected note, and never extrapolate through a gap.
inline HoldMotion holdMotion(const std::vector<const PhEvent*>& samples,
                             const PhEvent& attack,int64_t limit){
    if(attack.pitch<0||attack.pitch>127||limit<440000)return {};
    auto it=std::lower_bound(samples.begin(),samples.end(),attack.time_us,
        [](const PhEvent* e,int64_t t){return e->time_us<t;});
    std::vector<int> pitches;
    int64_t last=attack.time_us;
    for(;it!=samples.end() && (*it)->time_us-attack.time_us<=limit;++it){
        const auto& e=**it;
        if(e.time_us-last>140000)break;
        if(!pitches.empty() && e.time_us==last){
            if(std::abs(e.pitch-pitches.back())>1)return {};
            continue;
        }
        if(pitches.empty()){
            if(std::abs(e.pitch-attack.pitch)>2)break;
        }else if(std::abs(e.pitch-pitches.back())>7)break;
        pitches.push_back(e.pitch);
        last=e.time_us;
    }
    const int64_t length=std::min(limit,last-attack.time_us+40000);
    if(pitches.size()<5 || length<440000)return {};
    const size_t n=pitches.size();
    // Reject unstable endpoints and narrow vibrato; require a meaningful
    // two-semitone displacement supported by consecutive observations.
    if(std::abs(pitches[0]-pitches[1])>1 || std::abs(pitches[n-2]-pitches[n-1])>1)return {};
    const int first=(pitches[0]+pitches[1])/2, final=(pitches[n-2]+pitches[n-1])/2;
    auto monotone=[&](size_t a,size_t b,int sign){
        int extreme=sign*pitches[a];
        for(size_t i=a+1;i<=b;++i){
            const int p=sign*pitches[i];
            if(extreme-p>1)return false;
            extreme=std::max(extreme,p);
        }
        return true;
    };
    if(n>=7 && length>=580000){
        // Renderer bends are equally spaced: accept a reversal near the
        // middle of the playable hold, rather than invent its timing.
        for(size_t k=n/3;k+1<n-1 && k<=2*n/3;++k){
            if(std::abs(pitches[k]-pitches[k+1])>1)continue;
            const int turn=(pitches[k]+pitches[k+1])/2;
            const int sign=turn>first?1:-1;
            if(sign*(turn-first)>=2 && sign*(turn-final)>=2 &&
               monotone(0,k,sign) && monotone(k+1,n-1,-sign))
                return {3,sign,length};
        }
    }
    const int sign=final>first?1:-1;
    if(sign*(final-first)>=2 && monotone(0,n-1,sign))return {2,sign,length};
    return {};
}
}
