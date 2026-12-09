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
int value(const PhNote& n,int i){
    const int offsets[]{0,n.bend1,n.bend2,n.bend3,n.bend4,n.bend5,n.bend6,n.bend7};
    return offsets[i];
}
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
// Motifs are learned from generated rows, never from a predefined lane sequence.
struct PhraseMemory{
    std::array<int,8> lanes;
    size_t count;
};
struct Candidate {
    std::array<PhNote,8> rows{};
    std::array<int,4> usage{};
    int mask=0, lane=-1, olderLane=-1, tail=-1, lastPair=0, repeats=0;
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
    auto chosen=select(events,count,duration,opt);
    std::vector<PhNote> notes;
    std::map<Signature,PhraseMemory> memory;
    Candidate previous;
    const int64_t gap=space(opt);
    const PhEvent* priorEvent=nullptr;
    std::vector<int64_t> rests;
    for(int i=0;i<count;++i)if(events[i].type==PH_SILENCE && events[i].time_us>=0)
        rests.push_back(events[i].time_us);
    std::sort(rests.begin(),rests.end());
    std::array<std::vector<const PhEvent*>,4> pitchTracks;
    for(int i=0;i<count;++i){
        const auto& e=events[i];
        if(e.type==PH_SUSTAINED_NOTE && e.time_us>=0 && e.time_us<duration &&
           e.pitch>=0 && e.pitch<=127 && e.confidence>=.60f && std::isfinite(e.confidence) &&
           e.duration_us==0 && e.voices==0){
            // -1 is the original mix; -2/-3/-4 are isolated pitched stems.
            const int track=e.band>=-4 && e.band<=-2?-e.band-1:0;
            pitchTracks[size_t(track)].push_back(&e);
        }
    }
    for(auto& track:pitchTracks)
        std::stable_sort(track.begin(),track.end(),[](auto a,auto b){return a->time_us<b->time_us;});
    auto motionFor=[&](const PhEvent& e,int64_t limit){
        HoldMotion best;
        double bestScore=0;
        for(size_t t=0;t<pitchTracks.size();++t){
            auto motion=holdMotion(pitchTracks[t],e,limit);
            const double score=motion.count>=2 ? (motion.count>=3?2.0:0.5)
                +0.25*motion.count+0.3*double(motion.duration)/sec+(t?0.12:0):0;
            if(score>bestScore){best=motion;bestScore=score;}
        }
        return best;
    };
    // A long phrase needs room. Reserve only measured zigzags on pitched
    // attacks, and trade weaker intervening attacks for that sustained phrase.
    // Strong independent accents, section boundaries and silence remain hard stops.
    if(opt.difficulty>0){
        std::vector<const PhEvent*> reserved;
        for(size_t i=0;i<chosen.size();){
            const auto& e=*chosen[i];
            reserved.push_back(chosen[i]);
            size_t next=i+1;
            if(e.pitch>=0 && e.confidence>=.60f && e.importance>=.68f){
                int64_t end=std::min(duration,e.time_us+maxMovingHold+gap);
                const auto rest=std::upper_bound(rests.begin(),rests.end(),e.time_us);
                if(rest!=rests.end())end=std::min(end,*rest);
                for(size_t j=i+1;j<chosen.size() && chosen[j]->time_us<end;++j){
                    const auto& a=*chosen[j];
                    if(a.section!=e.section || a.importance>=.90f ||
                       (a.type==PH_CHORD_CHANGE && a.importance>=.82f)){
                        end=a.time_us;break;
                    }
                }
                const auto motion=motionFor(e,std::min(maxMovingHold,end-e.time_us-gap));
                if(motion.count>=3){
                    while(next<chosen.size() && chosen[next]->time_us<e.time_us+motion.duration+gap &&
                          chosen[next]->time_us<end)++next;
                }
            }
            i=next;
        }
        chosen=std::move(reserved);
    }
    for(size_t start=0;start<chosen.size();){
        size_t end=start+1;
        while(end<chosen.size() && end-start<(opt.difficulty==0?4u:8u) &&
              chosen[end]->section==chosen[start]->section &&
              chosen[end]->time_us-chosen[end-1]->time_us<=850000 &&
              chosen[end]->time_us-chosen[start]->time_us<=3200000)++end;
        const Signature key=signature(chosen,start,end);
        const auto recalled=memory.find(key);
        const bool hasMemory=end-start>=3 && recalled!=memory.end();
        // Normalize the measured melodic register within the phrase. For
        // unpitched attacks, spectral band supplies a weaker spatial hint.
        int low=128,high=-1;
        for(size_t i=start;i<end;++i){
            const int pitch=chosen[i]->pitch;
            if(pitch>=0 && pitch<=127){low=std::min(low,pitch);high=std::max(high,pitch);}
        }
        Candidate initial=previous;
        initial.score=0;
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
            const auto motion=opt.difficulty>0 && e.confidence>=.55f
                ? motionFor(e,std::min(spare,maxMovingHold)):HoldMotion{};
            const auto* preceding=i>start?chosen[i-1]:priorEvent;
            const bool melodic=preceding && e.pitch>=0 && e.pitch<=127 &&
                preceding->pitch>=0 && preceding->pitch<=127 &&
                e.section==preceding->section && e.time_us-preceding->time_us<=850000;
            const int pitchDelta=melodic?e.pitch-preceding->pitch:0;
            const bool pitched=e.pitch>=0 && e.pitch<=127;
            const double target=pitched && high-low>=3
                ? 3.0*(e.pitch-low)/(high-low)
                : e.band>=0 && e.band<=5 ? 3.0*e.band/5.0 : 1.5;
            const double registerWeight=pitched && high-low>=3 ? .38 : e.band>=0 && e.band<=5 ? .13 : 0.;

            std::vector<Candidate> successors;
            successors.reserve(beam.size()*20);
            for(const auto &prior:beam){
                if(e.time_us-prior.time<prior.hold+gap)continue;
                const bool rapid=e.time_us-prior.time<300000;
                for(int lane=0;lane<4;++lane)for(int paired=0;paired<=1;++paired){
                    if(paired && (!pairOK || lane>1 || prior.lastPair))continue;
                    const int mask=(1<<lane)|(paired?(1<<(lane+2)):0);
                    if(mask&prior.mask)continue;
                    for(int style=0;style<3;++style){
                        if(style==1 && (!holdOK || (paired && (opt.difficulty<3 || e.confidence<.84f))))continue;
                        if(style==2 && (motion.count<2 || (paired &&
                           (opt.difficulty<2 || e.confidence<(opt.difficulty==2?.78f:.70f) ||
                            (opt.difficulty==2 && (motion.count<3 || e.importance<.75f))))))continue;
                        const int64_t hold=style==2?motion.duration:style?std::min({e.duration_us,spare,holdCap}):0;
                        const auto offsets=style==2?motion.offsets:std::array<int,maxBendPoints>{};
                        bool fits=true;
                        if(style==2)for(int b=0;b<motion.count;++b){
                            if(lane+offsets[b]<0 || lane+offsets[b]+(paired?2:0)>3)fits=false;
                        }
                        if(!fits)continue;
                        Candidate c=prior;
                        c.rows[row]={e.time_us,hold,lane,paired,style==2?motion.count:0,
                            offsets[1],offsets[2],offsets[3],offsets[4],offsets[5],offsets[6],offsets[7]};
                        // Search every legal lane/articulation at every attack.
                        // The audio supplies preferences, never a lane schedule.
                        const double center=lane+(paired?1.:0.);
                        c.score-=registerWeight*std::abs(center-target);
                        if(hasMemory && row<recalled->second.count && lane==recalled->second.lanes[row])c.score+=.94;
                        const uint64_t tie=mix(opt.seed^uint64_t(e.time_us)^
                            (uint64_t(mask)<<8)^uint64_t(style));
                        c.score+=1e-8*double(tie&255);
                        if(prior.lane>=0){
                            const int direction=(lane>prior.lane)-(lane<prior.lane);
                            const bool switchHand=prior.tail/2!=lane/2;
                            if(pitchDelta)c.score+=direction==0?0:
                                ((pitchDelta>0)==(direction>0)?1:-1)*.19*std::min(3,std::abs(pitchDelta));
                            if(rapid)c.score+=switchHand?.48:-.58;
                            if(!switchHand)c.score-=.14*std::abs(lane-prior.tail);
                            if(lane==prior.olderLane){
                                c.repeats=prior.repeats+1;
                                if(c.repeats>2)c.score-=.57*(c.repeats-2);
                            }else c.repeats=0;
                        }
                        if(paired)c.score+=.92+(e.voices>=3?.25:0);
                        if(style){
                            c.score+=.45+.35*double(hold)/sec;
                            if(rapid)c.score-=.13;
                            if(style==2)c.score+=motion.count>=3?1.50+.10*(motion.count-3):.72; // measured movement
                            if(row>0 && prior.rows[row-1].bend_count && style>=2)c.score-=.52;
                        }
                        for(int l=0;l<4;++l)if(mask&(1<<l)){
                            c.score-=.08*c.usage[l];
                            c.usage[l]++;
                        }
                        c.olderLane=prior.lane;c.lane=lane;c.mask=mask;c.hold=hold;c.time=e.time_us;c.lastPair=paired;
                        c.tail=lane+(style==2?offsets[motion.count-1]:0);
                        successors.push_back(c);
                    }
                }
            }
            constexpr size_t beamWidth=24;
            const auto limit=std::min(beamWidth,successors.size());
            std::partial_sort(successors.begin(),successors.begin()+limit,successors.end(),[](const auto& a,const auto& b){
                return a.score>b.score;
            });
            if(successors.size()>beamWidth)successors.resize(beamWidth);
            beam=std::move(successors);
        }
        if(!beam.empty()){
            const Candidate& winner=beam.front();
            PhraseMemory motif{{},end-start};
            for(size_t i=0;i<end-start;++i){
                auto tile=winner.rows[i];
                motif.lanes[i]=tile.lane;
                notes.push_back(tile);
                if(tile.chord){tile.lane+=2;notes.push_back(tile);}
            }
            if(end-start>=3 && memory.size()<512)memory.try_emplace(key,motif);
            previous=winner;
            priorEvent=chosen[end-1];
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
           head.hold_us>maxMovingHold||head.time_us-oldTime<oldHold+(first==0?0:gap))return false;
        while(i<count && notes[i].time_us==head.time_us)++i;
        const int width=i-first;
        if(width>2||(width==2&&oldWidth==2)||head.chord!=(width==2))return false;
        if(width==2){
            const auto &partner=notes[first+1];
            if(partner.lane-head.lane!=2||partner.chord!=1||head.hold_us!=partner.hold_us||
                head.bend_count!=partner.bend_count || head.bend_count<0 || head.bend_count>maxBendPoints)return false;
            for(int b=1;b<head.bend_count;++b)if(value(head,b)!=value(partner,b))return false;
        }
        int mask=0;
        for(int k=first;k<i;++k){
            const auto &n=notes[k];
            if(n.lane<0||n.lane>3||n.bend_count<0||n.bend_count>maxBendPoints||n.bend_count==1||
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
