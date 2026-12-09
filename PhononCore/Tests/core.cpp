#include "phonon.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <vector>

using Analysis = std::unique_ptr<PhAnalysis,decltype(&ph_destroy)>;
static void check(bool result,const char* message){if(!result){std::cerr<<message<<'\n';std::exit(1);}}
static std::vector<PhEvent> analyze(const std::vector<float>& audio,int block,double& bpm) {
    Analysis a(ph_create(),ph_destroy);
    check(a && ph_abi_version()==PH_ABI_VERSION,"ABI creation");
    for(size_t i=0;i<audio.size();i+=block){
        check(ph_push(a.get(),audio.data()+i,int(std::min<size_t>(block,audio.size()-i)))==1,"PCM feed");
    }
    check(ph_finish(a.get())==1 && ph_finish(a.get())==0,"finalization");
    bpm=ph_bpm(a.get());
    std::vector<PhEvent> result(ph_copy_events(a.get(),nullptr,0));
    ph_copy_events(a.get(),result.data(),int(result.size()));
    return result;
}
int main(){
    constexpr int rate=PH_SAMPLE_RATE;
    std::vector<float> silence(rate*2,0);
    double bpm=0;
    auto quiet=analyze(silence,4096,bpm);
    check(quiet.size()==1&&quiet[0].type==PH_SILENCE&&quiet[0].duration_us==2'000'000&&bpm==0,"silence");
    std::vector<float> audio(rate*10,0);
    std::vector<int64_t> truth;
    for(int i=1;i<17;++i){
        const auto start=i*rate/2;
        truth.push_back(i*500000);
        for(int j=0;j<600;++j){
            const auto time=j/double(rate);
            audio[start+j]=float((i%3==0?0.10:0.6)*std::exp(-time*110)*std::cos(time*1980));
        }
    }
    const auto main=analyze(audio,8192,bpm);
    check(std::abs(bpm-120)<2.4,"tempo 120 BPM");
    for(auto time:truth){
        check(std::any_of(main.begin(),main.end(),[&](const auto& event){
            return event.type<=PH_CHORD_CHANGE&&std::abs(event.time_us-time)<=50000;
        }),"missed known attack");
    }
    double alternateBPM=0;
    const auto split=analyze(audio,257,alternateBPM);
    check(split.size()==main.size()&&alternateBPM==bpm,"chunk-invariant count and BPM");
    for(size_t i=0;i<main.size();++i)check(main[i].time_us==split[i].time_us &&
        main[i].type==split[i].type && main[i].importance==split[i].importance,"chunk-invariant event");
    for(int mode=0;mode<4;++mode){
        const PhChartOptions o{mode,std::array<double,4>{.43,.55,.83,1.25}[mode],0.225,42};
        const auto size=ph_chart(main.data(),int(main.size()),10'000'000,o,nullptr,0);
        check(size>0,"nonempty chart");
        std::vector<PhNote> notes(size),again(size);
        ph_chart(main.data(),int(main.size()),10'000'000,o,notes.data(),size);
        ph_chart(split.data(),int(split.size()),10'000'000,o,again.data(),size);
        check(ph_validate(notes.data(),size,10'000'000,o),"chart passed guard");
        // The Swift bridge can skip the count-only generation. The bound is
        // two notes per input event, capped by the validator's note limit.
        const auto capacity=int(std::min<size_t>(120000,main.size()*2));
        std::vector<PhNote> once(capacity);
        check(ph_chart(main.data(),int(main.size()),10'000'000,o,once.data(),capacity)==size,
              "single-pass chart count");
        for(int i=0;i<size;++i){
            const auto& a=notes[i];const auto& b=once[i];
            check(a.time_us==b.time_us&&a.hold_us==b.hold_us&&a.lane==b.lane&&a.chord==b.chord&&
                  a.bend_count==b.bend_count&&a.bend1==b.bend1&&a.bend2==b.bend2&&a.bend3==b.bend3&&
                  a.bend4==b.bend4&&a.bend5==b.bend5&&a.bend6==b.bend6&&a.bend7==b.bend7,
                  "single-pass chart must preserve every note field");
            check(notes[i].time_us==again[i].time_us&&notes[i].lane==again[i].lane&&notes[i].hold_us==again[i].hold_us,"deterministic chart");
            check(std::any_of(main.begin(),main.end(),[&](const auto& e){
                return e.type<=PH_CHORD_CHANGE && e.time_us==notes[i].time_us;
            }),"every row must have a musical event");
        }
        check(!ph_validate(notes.data(),size,10,o),"invalid duration");
        check(ph_chart(quiet.data(),1,2'000'000,o,nullptr,0)==0,"no tiles in silence");
    }
    {
        const PhChartOptions o{3,1.25,.225,42};
        PhNote invalid[]{{1'000'000,200'000,0,0,0,0,0,0},{1'260'000,0,2,0,0,0,0,0}};
        check(!ph_validate(invalid,2,2'000'000,o),"hold collision rejected");
        PhNote triple[]{{200'000,0,0,1,0,0,0,0},{200'000,0,1,1,0,0,0,0},{200'000,0,2,1,0,0,0,0}};
        check(!ph_validate(triple,3,2'000'000,o),"three fingers rejected");
    }
    {
        const PhChartOptions o{3,1.25,.225,42};
        PhEvent event{500000,740000,.9f,.92f,.9f,.03f,PH_CHORD_CHANGE,67,2,0,0,
            PH_SOURCE_DSP|PH_SOURCE_NEURAL,2};
        PhNote pair[2]{};
        check(ph_chart(&event,1,2'000'000,o,pair,2)==2,"polyphonic chord");
        check(pair[0].hold_us==740000 && pair[1].hold_us==740000 &&
              pair[0].bend_count==0 && pair[1].bend_count==0,"no invented bends on a sustained chord");
        check(ph_validate(pair,2,2'000'000,o),"paired hold guard");
        std::vector<PhEvent> moving{event};
        const int contour[]{67,67,68,70,70,69,68,67,67};
        for(int i=0;i<9;++i)moving.push_back({500000+i*80000,0,.9f,.92f,0,-1,
            PH_SUSTAINED_NOTE,contour[i],-1,0,-1,PH_SOURCE_DSP,0});
        check(ph_chart(moving.data(),int(moving.size()),2'000'000,o,pair,2)==2,"paired measured reversal");
        check(pair[0].bend_count==3 && pair[0].bend1==1 && pair[0].bend2==0 &&
              pair[1].bend_count==3 && pair[1].bend1==1,"paired zigzag follows measured direction");
        check(ph_validate(pair,2,2'000'000,o),"paired slide guard");
        PhEvent silence{450000,300000,0,1,0,-1,PH_SILENCE,-1,-1,0,-1,PH_SOURCE_DSP,0};
        const PhEvent blocked[]{silence,event};
        check(ph_chart(blocked,2,2'000'000,o,nullptr,0)==0,"silence guard blocks a conflicting input event");
    }
    {
        const PhChartOptions o{3,1.25,.225,4};
        std::vector<PhEvent> notes;
        for(int i=0;i<12;++i){
            const int phrase=i/4,step=i%4;
            const int pitch=phrase==1?79-step*3:55+phrase*7+step*3;
            notes.push_back({500000+phrase*2800000+step*420000,0,.9f,.93f,.95f,.48f,
                PH_MELODY_ONSET,pitch,3,phrase,-1,PH_SOURCE_NEURAL,1});
        }
        PhNote expected[12]{};
        check(ph_chart(notes.data(),12,9'000'000,o,expected,12)==12,"three complete musical phrases");
        check(expected[0].lane<expected[3].lane&&expected[4].lane>expected[7].lane,
            "ascending and descending notes produce corresponding lane contours");
        int recalled=0;
        for(int i=0;i<4;++i)recalled+=expected[i].lane==expected[8+i].lane;
        check(recalled>=3,"transposed motif recalls its contour with a legal boundary variation");
    }
    {
        // A non-monotonic melody is mapped from its own pitches rather than
        // looping a four-lane template. The same seed remains reproducible.
        const PhChartOptions o{3,1.25,.225,42};
        const int pitches[]{48,55,62,69,62,55,48,55};
        std::vector<PhEvent> events;
        for(int i=0;i<8;++i)events.push_back({500000+i*420000,0,.9f,.93f,.95f,.48f,
            PH_MELODY_ONSET,pitches[i],3,0,-1,PH_SOURCE_NEURAL,1});
        PhNote chart[8]{},again[8]{};
        check(ph_chart(events.data(),8,5'000'000,o,chart,8)==8,"procedural melody rows");
        check(ph_chart(events.data(),8,5'000'000,o,again,8)==8,"procedural deterministic rows");
        check(ph_validate(chart,8,5'000'000,o),"procedural melody guard");
        int matching=0;
        for(int i=0;i<8;++i){
            check(chart[i].lane==again[i].lane && chart[i].time_us==events[i].time_us,
                  "procedural melody deterministic and event aligned");
            if(i>0)matching+=(chart[i].lane-chart[i-1].lane)*(pitches[i]-pitches[i-1])>0;
        }
        check(matching>=6,"lane movement follows a changing melodic contour");
        check(chart[3].lane>chart[0].lane && chart[3].lane>chart[6].lane,
              "melody reverses direction within one phrase");
        // Identical rhythm with a different spectral register should not
        // produce the same lane schedule for unpitched attacks.
        for(auto& e:events){e.pitch=-1;e.type=PH_PERCUSSION;e.band=0;e.sources=PH_SOURCE_DSP;}
        PhNote bass[8]{},treble[8]{};
        check(ph_chart(events.data(),8,5'000'000,o,bass,8)==8,"bass chart");
        for(auto& e:events)e.band=5;
        check(ph_chart(events.data(),8,5'000'000,o,treble,8)==8,"treble chart");
        check(ph_validate(bass,8,5'000'000,o)&&ph_validate(treble,8,5'000'000,o),"spectral charts guard");
        int bassSum=0,trebleSum=0;
        for(int i=0;i<8;++i){bassSum+=bass[i].lane;trebleSum+=treble[i].lane;}
        check(bassSum<trebleSum,"spectral register influences procedural lanes");
    }
    {
        const PhChartOptions o{3,1.25,.225,42};
        const int contours[][9]={{60,60,60,60,60,60,60,60,60},
            {60,60,61,62,63,64,65,65,65},{65,65,64,63,62,61,60,60,60},
            {60,60,61,63,63,62,61,60,60},{65,65,64,62,62,63,64,65,65},
            {60,61,60,61,60,61,60,61,60}};
        const int counts[]{0,2,2,3,3,0},directions[]{0,1,-1,1,-1,0};
        for(int k=0;k<6;++k){
            std::vector<PhEvent> events{{500000,740000,.9f,.92f,.9f,.03f,
                PH_MELODY_ONSET,contours[k][0],3,0,-1,PH_SOURCE_DSP,1}};
            for(int i=0;i<9;++i)events.push_back({500000+i*80000,0,.9f,.92f,0,-1,
                PH_SUSTAINED_NOTE,contours[k][i],-1,0,-1,PH_SOURCE_DSP,0});
            PhNote note{};
            check(ph_chart(events.data(),int(events.size()),2'000'000,o,&note,1)==1,
                  "pitch observations are not playable attacks");
            check(note.hold_us>=440000 && note.bend_count==counts[k] &&
                  note.bend1==directions[k],"hold shape follows measured pitch");
            check(ph_validate(&note,1,2'000'000,o),"measured hold geometry");
            if(k==3){
                auto interrupted=events;
                for(size_t i=5;i<interrupted.size();++i)interrupted[i].time_us+=200000;
                check(ph_chart(interrupted.data(),int(interrupted.size()),2'000'000,o,&note,1)==1 &&
                      note.bend_count==0,"no extrapolated slide through a pitch gap");
                const PhChartOptions easy{0,.43,.225,42};
                check(ph_chart(events.data(),int(events.size()),2'000'000,easy,&note,1)==1 &&
                      note.bend_count==0,"easy remains straight");
            }
        }
        // Verify that the DSP actually exports the pitch observations.
        std::vector<float> tone(rate,0);
        for(int i=0;i<rate;++i)tone[i]=float(.3*std::sin(6.28318530718*440*i/rate));
        const auto observed=analyze(tone,257,bpm);
        check(std::any_of(observed.begin(),observed.end(),[](const auto& e){
            return e.type==PH_SUSTAINED_NOTE && e.duration_us==0 && e.voices==0 &&
                std::abs(e.pitch-69)<=1;
        }),"DSP exports real pitch observations");
    }
    {
        // Realistic spaced pitch observations: a long vocal phrase with
        // several reversals, competing mix observations, and weak beat attacks.
        for(int difficulty=1;difficulty<=3;++difficulty){
            const PhChartOptions o{difficulty,std::array<double,4>{.43,.55,.83,1.25}[difficulty],.225,42};
            std::vector<PhEvent> events{{500000,200000,.9f,.94f,.95f,.03f,
                PH_MELODY_ONSET,60,3,0,-1,PH_SOURCE_NEURAL,difficulty==1?1u:2u}};
            for(int i=0;i<=36;++i){
                const int phase=i%12;
                const int pitch=60+(phase<=6?phase:12-phase);
                events.push_back({500000+i*80000,0,.8f,.9f,0,-1,
                    PH_SUSTAINED_NOTE,pitch,-2,0,-1,PH_SOURCE_DSP,0});
                events.push_back({500000+i*80000,0,.8f,.9f,0,-1,
                    PH_SUSTAINED_NOTE,70,-1,0,-1,PH_SOURCE_DSP,0});
                if(i>0 && i%5==0)events.push_back({500000+i*80000,0,.5f,.8f,.60f,-1,
                    PH_PERCUSSION,-1,0,0,-1,PH_SOURCE_DSP,1});
            }
            PhNote chart[32]{};
            const auto count=ph_chart(events.data(),int(events.size()),5000000,o,chart,32);
            check(count>0 && ph_validate(chart,count,5000000,o),"long separated contour validates");
            check(chart[0].hold_us>2000000 && chart[0].bend_count>=5,"long multi-turn zigzag");
            if(difficulty>=2)check(chart[0].chord && chart[1].chord && chart[0].bend_count==chart[1].bend_count,
                "double multi-turn zigzag");
        }
        // Five observations support a short 360 ms reversal.
        const PhChartOptions o{3,1.25,.225,42};
        std::vector<PhEvent> shortPhrase{{500000,300000,.9f,.9f,.9f,0,
            PH_MELODY_ONSET,60,3,0,-1,PH_SOURCE_DSP,1}};
        const int contour[]{60,62,64,62,60};
        for(int i=0;i<5;++i)shortPhrase.push_back({500000+i*80000,0,.9f,.9f,0,-1,
            PH_SUSTAINED_NOTE,contour[i],-1,0,-1,PH_SOURCE_DSP,0});
        PhNote shortNote{};
        check(ph_chart(shortPhrase.data(),int(shortPhrase.size()),2000000,o,&shortNote,1)==1 &&
            shortNote.bend_count==3 && shortNote.hold_us>=350000 && shortNote.hold_us<580000,"short measured reversal");
    }
    {
        Analysis corrupt(ph_create(),ph_destroy);
        check(!ph_finish(corrupt.get()),"empty PCM rejected");
        check(!ph_push(corrupt.get(),nullptr,9),"missing buffer rejected");
        check(!ph_add_prediction(corrupt.get(),123,nullptr,nullptr),"invalid model rejected");
    }
    std::cout<<"Phonon C ABI, streaming, silence, timing, BPM and chart guards passed\n";
}
