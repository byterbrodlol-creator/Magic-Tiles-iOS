#include "analysis.hpp"
#include "hold_motion.hpp"
#include <map>
#include <limits>

namespace phonon {
namespace {
constexpr int64_t sec=1000000;
const std::array<float,4> thresholds{.59f,.48f,.38f,.29f};
const std::array<float,4> holdThreshold{.75f,.63f,.60f,.57f};
int64_t space(PhChartOptions options){
    return int64_t(std::ceil((options.height+0.012)/options.speed*sec));
}
uint64_t mix(uint64_t a){
    a=(a^(a>>30))*0xbf58476d1ce4e5b9ULL;
    a=(a^(a>>27))*0x94d049bb133111ebULL;
    return a^(a>>31);
}
int value(const PhNote& n,int i){return i==0?0:i==1?n.bend1:i==2?n.bend2:n.bend3;}
std::vector<const PhEvent*> select(const PhEvent *events,int count,int64_t duration,PhChartOptions opt){
    std::vector<const PhEvent*> candidates,silences;
    for(int i=0;i<count;++i){
        const auto &e=events[i];
        if(e.type==PH_SILENCE && e.time_us>=0 && e.time_us<duration && e.duration_us>0 &&
           e.duration_us<=duration-e.time_us)silences.push_back(&e);
    }
    std::sort(silences.begin(),silences.end(),[](auto a,auto b){return a->time_us<b->time_us;});
    for(int i=0;i<count;++i){
        const auto &e=events[i];
        if(e.time_us<0||e.time_us>=duration||e.type<PH_TRANSIENT||e.type>PH_CHORD_CHANGE||
           !std::isfinite(e.importance)||!std::isfinite(e.confidence)||e.confidence<.35f||
           e.voices==0)continue;
        candidates.push_back(&e);
    }
    std::stable_sort(candidates.begin(),candidates.end(),[](auto a,auto b){return a->time_us<b->time_us;});
    size_t rest=0;
    int64_t silentUntil=-1;
    candidates.erase(std::remove_if(candidates.begin(),candidates.end(),[&](const PhEvent* e){
        while(rest<silences.size() && silences[rest]->time_us<=e->time_us){
            silentUntil=std::max(silentUntil,silences[rest]->time_us+silences[rest]->duration_us);
            ++rest;
        }
        return e->time_us<silentUntil;
    }),candidates.end());
    // Forward/backward context preserves structural accents and changes the
    // difficulty budget gradually. Only actual attack candidates enter the DP.
    std::vector<double> weights(candidates.size());
    size_t left=0,right=0;
    for(size_t i=0;i<candidates.size();++i){
        const auto &e=*candidates[i];
        while(left<i && candidates[left]->time_us<e.time_us-850000)++left;
        while(right<candidates.size() && candidates[right]->time_us<=e.time_us+850000)++right;
        const double density=std::min(1.0,double(right-left)/12);
        const double energy=std::clamp(double(e.intensity),0.,1.);
        const bool boundary=i==0 || i+1==candidates.size() ||
            candidates[i-1]->section!=e.section || e.time_us-candidates[i-1]->time_us>900000;
        const double phase=e.beat_phase;
        const double accent=phase<0?0:phase<.08||phase>.92 ? .045:std::abs(phase-.5)<.09?.035:0;
        const double source=e.sources&PH_SOURCE_NEURAL ? .055*e.confidence:0;
        const double band=e.band>=0 && e.band<=1 ? .035 : e.band>=4 && opt.difficulty>=2 ? .03:0;
        const double threshold=thresholds[size_t(opt.difficulty)]+(opt.difficulty==0?.09:-.07)*density-.035*energy;
        weights[i]=e.importance>=threshold || (boundary && e.importance>=threshold-.10)
            ? e.importance+accent+source+band+(boundary?.10:0)+(e.voices>=2?.06:0):0;
    }
    std::vector<double> best(candidates.size()+1);
    std::vector<size_t> previous(candidates.size()+1);
    const int64_t gap=space(opt);
    size_t cursor=0;
    for(size_t i=0;i<candidates.size();++i){
        const auto &e=*candidates[i];
        while(cursor<i && candidates[cursor]->time_us<=e.time_us-gap)++cursor;
        const double strength=weights[i];
        const double include=best[cursor]+strength;
        if(include>best[i]+1e-8){best[i+1]=include;previous[i+1]=cursor;}
        else{best[i+1]=best[i];previous[i+1]=i+1;}
    }
    std::vector<const PhEvent*> chosen;
    for(size_t i=candidates.size();i>0;){
        if(previous[i]==i){--i;continue;}
        chosen.push_back(candidates[i-1]);
        i=previous[i];
    }
    std::reverse(chosen.begin(),chosen.end());
    return chosen;
}
// Each family is a complete lane contour. The beam resolves conflicting
// transitions and articulations while evaluating its fit over a whole phrase.
constexpr std::array<std::array<int,4>,8> contours{{
    {{0,1,2,3}},{{3,2,1,0}},{{0,3,1,2}},{{0,2,0,2}},
    {{1,3,1,3}},{{0,2,1,3}},{{1,2,3,0}},{{0,1,3,2}}
}};
struct PhraseMemory{
    int family;
    std::array<int,8> lanes;
    size_t count;
};
struct Candidate {
    std::array<PhNote,8> rows{};
    std::array<int,4> usage{};
    int mask=0, lane=-1, tail=-1, lastPair=0, repeats=0;
    int64_t time=-2*sec,hold=0;
    double score=0;
};
using Signature=std::vector<int>;
Signature signature(const std::vector<const PhEvent*>& events,size_t begin,size_t end){
    Signature key;
    key.push_back(int(end-begin));
    const auto first=events[begin]->pitch;
    const auto base=end-begin>1?std::max<int64_t>(1,events[begin+1]->time_us-events[begin]->time_us):1;
    for(size_t i=begin;i<end;++i){
        const auto &e=*events[i];
        const int pitch=first>=0&&e.pitch>=0?std::clamp(e.pitch-first,-24,24):100+(e.band+1);
        const int rhythm=i==begin?0:int(std::min<int64_t>(16,((e.time_us-events[i-1]->time_us)*4+base/2)/base));
        key.push_back(pitch);key.push_back(rhythm);
    }
    return key;
}
}
bool validOptions(PhChartOptions o){
    return o.difficulty>=0&&o.difficulty<=3&&std::isfinite(o.speed)&&o.speed>=0.25&&o.speed<=2&&
        std::isfinite(o.height)&&o.height>=0.12&&o.height<=0.4;
}

std::vector<PhNote> makeChart(const PhEvent *events,int count,int64_t duration,PhChartOptions opt){
    const auto chosen=select(events,count,duration,opt);
    std::vector<PhNote> notes;
    std::map<Signature,PhraseMemory> memory;
    Candidate previous;
    const int64_t gap=space(opt);
    int lastFamily=-1,sameFamily=0;
    std::vector<int64_t> rests;
    for(int i=0;i<count;++i)if(events[i].type==PH_SILENCE && events[i].time_us>=0)
        rests.push_back(events[i].time_us);
    std::sort(rests.begin(),rests.end());
    std::vector<const PhEvent*> pitchSamples;
    for(int i=0;i<count;++i){
        const auto& e=events[i];
        if(e.type==PH_SUSTAINED_NOTE && e.time_us>=0 && e.time_us<duration &&
           e.pitch>=0 && e.pitch<=127 && e.confidence>=.60f && std::isfinite(e.confidence) &&
           e.duration_us==0 && e.voices==0)pitchSamples.push_back(&e);
    }
    std::stable_sort(pitchSamples.begin(),pitchSamples.end(),[](auto a,auto b){return a->time_us<b->time_us;});
    for(size_t start=0;start<chosen.size();){
        size_t end=start+1;
        while(end<chosen.size() && end-start<(opt.difficulty==0?4u:8u) &&
              chosen[end]->section==chosen[start]->section &&
              chosen[end]->time_us-chosen[end-1]->time_us<=850000 &&
              chosen[end]->time_us-chosen[start]->time_us<=3200000)++end;
        const Signature key=signature(chosen,start,end);
        const auto recalled=memory.find(key);
        const bool hasMemory=end-start>=3 && recalled!=memory.end();
        Candidate winner;winner.score=-std::numeric_limits<double>::infinity();
        int winningFamily=-1;
        int rises=0,falls=0,offbeat=0;
        for(size_t i=start;i<end;++i){
            if(i>start && chosen[i]->pitch>=0 && chosen[i-1]->pitch>=0){
                rises+=chosen[i]->pitch>chosen[i-1]->pitch;
                falls+=chosen[i]->pitch<chosen[i-1]->pitch;
            }
            const auto phase=chosen[i]->beat_phase;
            offbeat+=phase>=.20f && phase<=.80f;
        }
        for(int family=0;family<int(contours.size());++family){
            if(opt.difficulty==0 && (family==2 || family>=6))continue;
            Candidate initial=previous;
            initial.score=0;
            if(family==0)initial.score+=.24*(rises-falls);
            if(family==1)initial.score+=.24*(falls-rises);
            if(family>=5)initial.score+=.09*offbeat;
            if(hasMemory && recalled->second.family==family)initial.score+=1.1;
            if(family==lastFamily && !hasMemory)initial.score-=.38*std::min(sameFamily,3);
            // The seed only resolves otherwise equivalent full phrases.
            initial.score+=1e-7*double(mix(opt.seed^uint64_t(chosen[start]->time_us)^uint64_t(family))&255);
            std::vector<Candidate> beam{initial};
            for(size_t i=start;i<end;++i){
                const auto &e=*chosen[i];
                const size_t row=i-start;
                const auto next=i+1<chosen.size()?chosen[i+1]->time_us:duration;
                const auto rest=std::upper_bound(rests.begin(),rests.end(),e.time_us);
                const auto tail=rest==rests.end()?duration:*rest;
                const auto spare=std::min(tail-e.time_us,next-e.time_us-gap);
                const bool pairOK=opt.difficulty>=2 && e.voices>=2 && e.confidence>=.70f && e.importance>=.62f;
                const bool holdOK=e.duration_us>=270000 && e.confidence>=holdThreshold[size_t(opt.difficulty)] && spare>=270000;
                const int64_t holdCap=e.importance>.81f?1200000:720000;
                const auto motion=holdOK && opt.difficulty>0
                    ? holdMotion(pitchSamples,e,std::min(spare,holdCap)):HoldMotion{};
                const int target=contours[size_t(family)][row%4];
                std::vector<Candidate> successors;
                successors.reserve(beam.size()*20);
                for(const auto &prior:beam){
                    if(e.time_us-prior.time<prior.hold+gap)continue;
                    const bool rapid=e.time_us-prior.time<300000;
                    for(int lane=0;lane<4;++lane)for(int paired=0;paired<=1;++paired){
                        if(paired && (!pairOK || lane>1 || prior.lastPair))continue;
                        const int mask=(1<<lane)|(paired?(1<<(lane+2)):0);
                        if(mask&prior.mask)continue;
                        for(int style=0;style<4;++style){
                            if(style && (!holdOK || (paired && (opt.difficulty<3 || e.confidence<.84f))))continue;
                            if(style>=2 && motion.count!=style)continue;
                            const int64_t hold=style>=2?motion.duration:style?std::min({e.duration_us,spare,holdCap}):0;
                            const int pitchDelta=i>start && e.pitch>=0 && chosen[i-1]->pitch>=0 ? e.pitch-chosen[i-1]->pitch:0;
                            const int step=style>=2?motion.step:0;
                            if(style>=2 && (lane+step<0 || lane+step+(paired?2:0)>3))continue;
                            Candidate c=prior;
                            c.rows[row]={e.time_us,hold,lane,paired,style>=2?style:0,step,0,0};
                            c.score+=lane==target?.66:-.15*std::abs(lane-target);
                            if(hasMemory && row<recalled->second.count && lane==recalled->second.lanes[row])c.score+=.74;
                            if(prior.lane>=0){
                                const int direction=(lane>prior.lane)-(lane<prior.lane);
                                const bool switchHand=prior.tail/2!=lane/2;
                                if(pitchDelta)c.score+=((pitchDelta>0)==(direction>0)?1:-1)*.19*std::min(3,std::abs(pitchDelta));
                                if(rapid)c.score+=switchHand?.48:-.58;
                                if(!switchHand)c.score-=.14*std::abs(lane-prior.tail);
                                if(row>=2 && lane==prior.rows[row-2].lane){
                                    c.repeats=prior.repeats+1;
                                    if(c.repeats>2)c.score-=.57*(c.repeats-2);
                                }else c.repeats=0;
                            }
                            if(paired)c.score+=.92+(e.voices>=3?.25:0);
                            if(style){
                                c.score+=.45+.35*double(hold)/sec;
                                if(rapid)c.score-=.13;
                                if(style>=2)c.score+=.60; // verified pitch motion, not a lane family
                                if(row>0 && prior.rows[row-1].bend_count && style>=2)c.score-=.52;
                            }
                            for(int l=0;l<4;++l)if(mask&(1<<l)){
                                c.score-=.08*c.usage[l];
                                c.usage[l]++;
                            }
                            c.lane=lane;c.mask=mask;c.hold=hold;c.time=e.time_us;c.lastPair=paired;
                            c.tail=lane+(style==2?step:0);
                            successors.push_back(c);
                        }
                    }
                }
                const auto limit=std::min<size_t>(5,successors.size());
                std::partial_sort(successors.begin(),successors.begin()+limit,successors.end(),[](const auto& a,const auto& b){
                    return a.score>b.score;
                });
                if(successors.size()>5)successors.resize(5);
                beam=std::move(successors);
            }
            if(!beam.empty() && beam.front().score>winner.score){winner=beam.front();winningFamily=family;}
        }
        if(winningFamily>=0){
            PhraseMemory motif{winningFamily,{},end-start};
            for(size_t i=0;i<end-start;++i){
                auto tile=winner.rows[i];
                motif.lanes[i]=tile.lane;
                notes.push_back(tile);
                if(tile.chord){tile.lane+=2;notes.push_back(tile);}
            }
            if(end-start>=3 && memory.size()<512)memory.try_emplace(key,motif);
            sameFamily=winningFamily==lastFamily?sameFamily+1:1;
            lastFamily=winningFamily;
            previous=winner;
            for(auto &value:previous.usage)value/=2;
        }
        start=end;
    }
    return notes;
}

bool validate(const PhNote *notes,int count,int64_t duration,PhChartOptions opt){
    if(!validOptions(opt)||count<0||count>120000||duration<0||duration>45LL*60*sec||(count>0&&!notes))return false;
    int oldMask=0,oldWidth=0;
    int64_t oldTime=-2*sec,oldHold=0;
    const int64_t gap=space(opt);
    for(int i=0;i<count;){
        const int first=i++;
        const auto &head=notes[first];
        if(head.time_us<0||head.time_us>=duration||head.hold_us<0||head.hold_us>duration-head.time_us||
           head.hold_us>1200000||head.time_us-oldTime<oldHold+(first==0?0:gap))return false;
        while(i<count && notes[i].time_us==head.time_us)++i;
        const int width=i-first;
        if(width>2||(width==2&&oldWidth==2)||head.chord!=(width==2))return false;
        if(width==2){
            const auto &partner=notes[first+1];
            if(partner.lane-head.lane!=2||partner.chord!=1||head.hold_us!=partner.hold_us||
                head.bend_count!=partner.bend_count||head.bend1!=partner.bend1||head.bend2!=partner.bend2||
                head.bend3!=partner.bend3)return false;
        }
        int mask=0;
        for(int k=first;k<i;++k){
            const auto &n=notes[k];
            if(n.lane<0||n.lane>3||n.bend_count<0||n.bend_count>4||n.bend_count==1||
               (n.bend_count>0&&n.hold_us<int64_t(n.bend_count-1)*150000))return false;
            for(int j=1;j<n.bend_count;++j){
                const auto bend=value(n,j);
                if(bend<-3||bend>3||n.lane+bend<0||n.lane+bend>3||std::abs(bend-value(n,j-1))>1)return false;
            }
            mask|=1<<n.lane;
        }
        if(mask&oldMask)return false;
        oldMask=mask;oldWidth=width;oldTime=head.time_us;oldHold=head.hold_us;
    }
    return true;
}
}
