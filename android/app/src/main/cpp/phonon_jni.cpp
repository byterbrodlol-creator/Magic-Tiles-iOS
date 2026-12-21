#include <jni.h>
#include "phonon.h"
#include <cstdint>
#include <vector>
#include <algorithm>
#include <cmath>

namespace {
struct State {
    PhAnalysis* core; std::vector<PhEvent> events;
    State():core(ph_create()){} ~State(){if(core)ph_destroy(core);}
};
State* get(jlong h){return reinterpret_cast<State*>(static_cast<intptr_t>(h));}
void error(JNIEnv* env,const char* msg){if(!env->ExceptionCheck())env->ThrowNew(env->FindClass("java/lang/IllegalStateException"),msg);}
}
#define J(name) Java_dev_magictiles_android_game_PhononBridge_##name
extern "C" JNIEXPORT jlong JNICALL J(create)(JNIEnv* env,jobject) {
    try{if(ph_abi_version()!=PH_ABI_VERSION){error(env,"Incompatible Phonon ABI");return 0;}
        auto* p=new State;if(!p->core){delete p;error(env,"Could not start Phonon");return 0;}return reinterpret_cast<intptr_t>(p);
    }catch(...){error(env,"Phonon allocation failed");return 0;}
}
extern "C" JNIEXPORT void JNICALL J(close)(JNIEnv*,jobject,jlong h){delete get(h);}
extern "C" JNIEXPORT void JNICALL J(push)(JNIEnv* env,jobject,jlong h,jfloatArray samples,jint n){
    if(!get(h)||!samples||n<1||n>env->GetArrayLength(samples)||n>65536){error(env,"Invalid PCM buffer");return;}
    jfloat* f=env->GetFloatArrayElements(samples,nullptr);if(!f)return;
    auto ok=ph_push(get(h)->core,f,n);env->ReleaseFloatArrayElements(samples,f,JNI_ABORT);if(!ok)error(env,"Phonon rejected PCM buffer");
}
extern "C" JNIEXPORT void JNICALL J(predict)(JNIEnv* env,jobject,jlong h,jlong start,jfloatArray a,jfloatArray b){
    constexpr int n=PH_MODEL_FRAMES*PH_MODEL_PITCHES;
    if(!get(h)||!a||!b||env->GetArrayLength(a)!=n||env->GetArrayLength(b)!=n){error(env,"Invalid Basic Pitch tensors");return;}
    jfloat* aa=env->GetFloatArrayElements(a,nullptr);if(!aa)return;
    jfloat* bb=env->GetFloatArrayElements(b,nullptr);
    int ok=bb && ph_add_prediction(get(h)->core,start,aa,bb);
    if(bb)env->ReleaseFloatArrayElements(b,bb,JNI_ABORT);
    env->ReleaseFloatArrayElements(a,aa,JNI_ABORT);if(!ok)error(env,"Phonon rejected prediction");
}
extern "C" JNIEXPORT void JNICALL J(discardPredictions)(JNIEnv*,jobject,jlong h){if(get(h))ph_discard_predictions(get(h)->core);}
extern "C" JNIEXPORT jdouble JNICALL J(finish)(JNIEnv* env,jobject,jlong h){
    try{auto* s=get(h);if(!s||!ph_finish(s->core)){error(env,"Phonon could not finish");return 0;}
        int n=ph_copy_events(s->core,nullptr,0);if(n<0||n>450000){error(env,"Invalid event count");return 0;}
        s->events.resize(n);ph_copy_events(s->core,s->events.data(),n);return ph_bpm(s->core);
    }catch(...){error(env,"Insufficient memory for Phonon events");return 0;}
}
extern "C" JNIEXPORT jlongArray JNICALL J(chart)(JNIEnv* env,jobject,jlong h,jint level,jdouble speed,jlong seed,jlong duration){
    try{auto* s=get(h);if(!s||level<0||level>3||duration<=0){error(env,"Invalid chart parameters");return nullptr;}
        int n=static_cast<int>(s->events.size()),cap=std::min(n*2,120000);
        PhChartOptions o{level,speed,.225,static_cast<uint64_t>(seed)};
        std::vector<PhNote> notes(cap);
        int count=ph_chart(s->events.data(),n,duration,o,notes.data(),cap);
        if(count<0||count>cap){error(env,"Invalid native chart");return nullptr;}
        jlongArray output=env->NewLongArray(count*6);if(!output)return nullptr;
        std::vector<jlong> packed(count*6);
        for(int i=0;i<count;i++){const auto& t=notes[i];
            const int bends[8]={0,t.bend1,t.bend2,t.bend3,t.bend4,t.bend5,t.bend6,t.bend7};
            uint64_t bits=0;for(int j=0;j<t.bend_count;j++)bits|=uint64_t(uint8_t(bends[j]))<<(j*8);
            int k=i*6;packed[k]=t.time_us;packed[k+1]=t.hold_us;packed[k+2]=t.lane;packed[k+3]=t.chord;packed[k+4]=t.bend_count;packed[k+5]=static_cast<jlong>(bits);
        }
        if(!packed.empty())env->SetLongArrayRegion(output,0,count*6,packed.data());return output;
    }catch(...){error(env,"Insufficient memory for Phonon chart");return nullptr;}
}
