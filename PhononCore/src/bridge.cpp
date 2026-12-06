#include "analysis.hpp"
#include <memory>

struct PhAnalysis {phonon::Analyzer state;};
namespace {
template<typename T> int32_t copy(const std::vector<T>& data,T* out,int32_t capacity){
    if(out && capacity>=int32_t(data.size()))std::copy(data.begin(),data.end(),out);
    return int32_t(data.size());
}
}
extern "C" {
int32_t ph_abi_version(){return PH_ABI_VERSION;}
PhAnalysis *ph_create(){try{return new PhAnalysis;}catch(...){return nullptr;}}
void ph_destroy(PhAnalysis *a){delete a;}
int32_t ph_push(PhAnalysis *a,const float *pcm,int32_t count){
    try{return a && a->state.push(pcm,count);}catch(...){return 0;}
}
int32_t ph_add_prediction(PhAnalysis *a,int64_t start,const float *onsets,const float *frames){
    try{return a && a->state.infer(start,onsets,frames);}catch(...){return 0;}
}
void ph_discard_predictions(PhAnalysis *a){if(a)a->state.resetNeural();}
int32_t ph_load_predictions(PhAnalysis *a,const PhEvent *events,int32_t count){
    try{return a && a->state.loadPredictions(events,count);}catch(...){return 0;}
}
int32_t ph_finish(PhAnalysis *a){
    try{return a && a->state.finish();}catch(...){return 0;}
}
int32_t ph_copy_events(const PhAnalysis *a,PhEvent *out,int32_t capacity){return a?copy(a->state.events,out,capacity):-1;}
int32_t ph_copy_predictions(const PhAnalysis *a,PhEvent *out,int32_t capacity){return a?copy(a->state.neural,out,capacity):-1;}
double ph_bpm(const PhAnalysis *a){return a?a->state.bpm:0;}
int32_t ph_chart(const PhEvent *events,int32_t count,int64_t duration,PhChartOptions o,PhNote *out,int32_t cap){
    if(count<0||count>450000||(count&&!events)||!phonon::validOptions(o)||duration<0||duration>45LL*60*1000000)return -1;
    try{
        const auto chart=phonon::makeChart(events,count,duration,o);
        return phonon::validate(chart.data(),int(chart.size()),duration,o)?copy(chart,out,cap):-1;
    }catch(...){return -1;}
}
int32_t ph_validate(const PhNote *notes,int32_t count,int64_t duration,PhChartOptions o){
    return phonon::validate(notes,count,duration,o);
}
}
