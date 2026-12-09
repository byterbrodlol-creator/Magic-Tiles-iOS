#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <cmath>
#include <vector>
#include "phonon.h"

namespace phonon {
constexpr int64_t maxMovingHold=8000000;
constexpr int maxBendPoints=8;
struct HoldMotion {
    int count=0, step=0;
    int64_t duration=0;
    std::array<int,maxBendPoints> offsets{};
};
// Independent, continuous pitch observations; do not join unrelated stems,
// extrapolate across silence, or turn one-semitone vibrato into a slide.
// A direction change needs a measured displacement of at least two semitones.
inline HoldMotion holdMotion(const std::vector<const PhEvent*>& samples,
                             const PhEvent& attack,int64_t limit){
    if(attack.pitch<0||attack.pitch>127||limit<350000)return {};
    auto it=std::lower_bound(samples.begin(),samples.end(),attack.time_us,
        [](const PhEvent* e,int64_t t){return e->time_us<t;});
    std::vector<int> pitches;
    std::vector<int64_t> times;
    int64_t last=attack.time_us;
    for(;it!=samples.end() && (*it)->time_us-attack.time_us<=limit;++it){
        const auto& e=**it;
        if(e.time_us-last>160000){
            // A gap inside a reported sustain invalidates its contour.
            if(e.time_us-attack.time_us<=attack.duration_us)return {};
            break;
        }
        if(!pitches.empty() && e.time_us==last){
            if(std::abs(e.pitch-pitches.back())>1)break;
            continue;
        }
        if(pitches.empty()){
            if(std::abs(e.pitch-attack.pitch)>3)break;
        }else if(std::abs(e.pitch-pitches.back())>8)break;
        pitches.push_back(e.pitch);
        times.push_back(e.time_us-attack.time_us);
        last=e.time_us;
    }
    int64_t length=std::min(limit,last-attack.time_us+40000);
    if(pitches.size()<5 || length<350000)return {};
    // Hysteresis follows real melodic extrema, allowing uneven timing and
    // multiple reversals, rather than a prewritten lane sequence.
    const int first=pitches.front();
    int direction=0, extreme=first;
    size_t extremeAt=0;
    std::vector<int> legs;
    std::vector<int64_t> turns;
    for(size_t i=1;i<pitches.size();++i){
        const int pitch=pitches[i];
        if(!direction){
            if(std::abs(pitch-first)>=2){direction=pitch>first?1:-1;extreme=pitch;extremeAt=i;}
        }else if(direction*(pitch-extreme)>0){
            extreme=pitch;extremeAt=i;
        }else if(direction*(extreme-pitch)>=2){
            legs.push_back(direction);
            turns.push_back(times[extremeAt]);
            direction=-direction;extreme=pitch;extremeAt=i;
        }
    }
    if(!direction)return {};
    legs.push_back(direction);
    // Geometry currently interpolates equally spaced points. Retain the
    // longest playable prefix; never compress rapid oscillations into bends.
    const int limitLegs=std::min<int>(maxBendPoints-1,int(length/150000));
    if(limitLegs<1)return {};
    if(int(legs.size())>limitLegs){
        // End on the last representable measured turn instead of discarding
        // the entire phrase. The renderer supports up to seven segments.
        length=turns[size_t(limitLegs-1)]+40000;
        legs.resize(size_t(limitLegs));
        turns.resize(size_t(limitLegs-1));
        if(length<int64_t(legs.size())*150000)return {};
    }
    if(legs.size()>1){
        int64_t previous=0;
        for(auto turn:turns){
            if(turn-previous<100000)return {};
            previous=turn;
        }
        if(length-previous<100000)return {};
    }
    HoldMotion result;
    result.count=int(legs.size())+1;result.step=legs.front();result.duration=length;
    for(size_t i=0;i<legs.size();++i)result.offsets[i+1]=result.offsets[i]+legs[i];
    return result;
}
}
