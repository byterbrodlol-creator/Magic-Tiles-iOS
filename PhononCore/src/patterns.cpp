#include "analysis.hpp"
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
           e.importance<thresholds[size_t(opt.difficulty)]||e.voices==0)continue;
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
    std::vector<double> best(candidates.size()+1);
    std::vector<size_t> previous(candidates.size()+1);
    const int64_t gap=space(opt);
    size_t cursor=0;
    for(size_t i=0;i<candidates.size();++i){
        const auto &e=*candidates[i];
        while(cursor<i && candidates[cursor]->time_us<=e.time_us-gap)++cursor;
        const double strength=e.importance+(e.voices>=2 ? 0.05 : 0.0);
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
struct Memory {
    std::vector<int> lanes;
    int64_t last=-1;
    size_t position=0;
    bool mirror=false;
};
}
bool validOptions(PhChartOptions o){
    return o.difficulty>=0&&o.difficulty<=3&&std::isfinite(o.speed)&&o.speed>=0.25&&o.speed<=2&&
        std::isfinite(o.height)&&o.height>=0.12&&o.height<=0.4;
}

std::vector<PhNote> makeChart(const PhEvent *events,int count,int64_t duration,PhChartOptions opt){
    const auto chosen=select(events,count,duration,opt);
    std::vector<PhNote> notes;
    std::map<int,Memory> motifs;
    std::array<int,4> use{},lastFour{};
    int previousMask=0,countInRun=0,lastLane=-1,priorLane=-1,previousPitch=-1;
    int64_t previousTime=-2*sec,previousHold=0;
    bool previousChord=false;
    const int64_t gap=space(opt);
    for(size_t i=0;i<chosen.size();++i){
        const auto &e=*chosen[i];
        if(e.time_us-previousTime<previousHold+gap)continue;
        const bool rapid=e.time_us-previousTime<270000;
        countInRun=rapid?countInRun+1:0;
        const bool shortRepeat=rapid && e.pitch>=0 && e.pitch==previousPitch;
        int preferred=-1;
        Memory *memory=nullptr;
        if(e.motif>=0){
            memory=&motifs[e.motif];
            if(memory->last<0||e.time_us-memory->last>630000){
                memory->position=0;
                memory->mirror=memory->last>=0 && (mix(opt.seed+uint64_t(e.time_us))&3)==0;
            }
            if(memory->position<memory->lanes.size()){
                preferred=memory->lanes[memory->position];
                if(memory->mirror)preferred=3-preferred;
            }
            memory->last=e.time_us;
        }
        const bool chord=opt.difficulty>=2 && e.voices>=2 && e.confidence>=0.71f &&
            e.importance>=0.68f && !previousChord && (!rapid || countInRun<=1);
        int lane=-1,mask=0;
        bool paired=false;
        for(int preferredPair=int(chord);preferredPair>=0 && lane<0;--preferredPair){
            double best=-std::numeric_limits<double>::infinity();
            for(int l=0;l<(preferredPair?2:4);++l){
                const int m=(1<<l)|(preferredPair?(1<<(l+2)):0);
                if(m&previousMask)continue;
                double score=-0.42*use[l]-0.54*lastFour[l];
                if(preferredPair)score-=0.42*use[l+2]+0.54*lastFour[l+2];
                if(preferred==l)score+=2.05;
                if(lastLane>=0){
                    const bool alternate=(lastLane/2)!=(l/2);
                    if(rapid)score+=alternate?1.12:-0.8;
                    if(!alternate)score-=std::abs(l-lastLane)*0.18;
                    if(l==priorLane&&!shortRepeat)score-=countInRun>3?1.45:0.65;
                }
                if(e.pitch>=0&&previousPitch>=0&&lastLane>=0){
                    const int direction=(e.pitch>previousPitch)-(e.pitch<previousPitch);
                    score+=direction*(l>lastLane?0.34:-0.34);
                }
                score+=double(mix(opt.seed^uint64_t(e.time_us)^uint64_t(l+1))&255)*0.0016;
                if(score>best){best=score;lane=l;mask=m;paired=preferredPair!=0;}
            }
        }
        if(lane<0)continue;
        const auto next=i+1<chosen.size()?chosen[i+1]->time_us:duration;
        const auto spare=std::min(duration-e.time_us,next-e.time_us-gap);
        int64_t hold=0;
        if(e.duration_us>=270000 && e.confidence>=holdThreshold[size_t(opt.difficulty)] && spare>=270000 &&
           (!paired || (e.voices>=2 && e.duration_us>=500000 && e.confidence>=0.84f && opt.difficulty==3))){
            hold=std::min({e.duration_us,spare,int64_t(e.importance>0.81f?1200000:720000)});
        }
        PhNote result{e.time_us,hold,lane,int(paired),0,0,0,0};
        if(hold>=440000 && opt.difficulty>=1 && (e.sources&PH_SOURCE_NEURAL) &&
           e.beat_phase>=0 && e.importance>=0.67f && e.pitch>=0){
            const int step=paired ? (lane==0?1:-1):lane==0?1:lane==3?-1:(e.pitch>=previousPitch?1:-1);
            result.bend_count=hold>=580000?3:2;
            result.bend1=step;
            result.bend2=0;
        }
        notes.push_back(result);
        if(paired){result.lane+=2;notes.push_back(result);}
        if(memory){
            if(memory->position==memory->lanes.size() && memory->position<24)memory->lanes.push_back(lane);
            ++memory->position;
        }
        for(int l=0;l<4;++l){
            if(mask&(1<<l)){++use[l];lastFour[l]+=4;}
            else if(lastFour[l]>0)--lastFour[l];
        }
        if(i%32==31){for(auto &u:use)u/=2;}
        previousMask=mask;previousChord=paired;previousTime=e.time_us;previousHold=hold;
        priorLane=lastLane;lastLane=lane;previousPitch=e.pitch;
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
