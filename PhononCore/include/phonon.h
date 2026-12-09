#ifndef MAGIC_TILES_PHONON_H
#define MAGIC_TILES_PHONON_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

enum {
    PH_ABI_VERSION = 2, PH_ANALYSIS_VERSION = 4, PH_GENERATOR_VERSION = 5,
    PH_SAMPLE_RATE = 22050, PH_MODEL_SAMPLES = 43844, PH_MODEL_FRAMES = 172,
    PH_MODEL_PITCHES = 88, PH_MODEL_TRIM = 15, PH_MODEL_HOP = 36164
};

typedef enum {
    PH_TRANSIENT, PH_PERCUSSION, PH_BASS_ONSET, PH_MELODY_ONSET,
    PH_CHORD_CHANGE, PH_SUSTAINED_NOTE, /* zero-duration dominant-pitch annotation */
    PH_BEAT, PH_DOWNBEAT,
    PH_SECTION, PH_SILENCE
} PhEventType;

enum { PH_SOURCE_DSP = 1, PH_SOURCE_NEURAL = 2, PH_SOURCE_GRID = 4 };

typedef struct {
    int64_t time_us, duration_us;
    float intensity, confidence, importance, beat_phase;
    int32_t type, pitch, band, section, motif;
    uint32_t sources, voices;
} PhEvent;

typedef struct {
    int64_t time_us, hold_us;
    int32_t lane, chord, bend_count;
    int32_t bend1, bend2, bend3, bend4, bend5, bend6, bend7;
} PhNote;

typedef struct {
    int32_t difficulty; /* 0 Easy, 1 Normal, 2 Hard, 3 Expert */
    double speed, height;
    uint64_t seed;
} PhChartOptions;

typedef struct PhAnalysis PhAnalysis;
/* Coordinate system is signed microseconds on the original timeline.
   Push mono PCM at PH_SAMPLE_RATE in consecutive blocks. Instances are owned
   and called by one worker thread. Zero return indicates rejection/failure. */
int32_t ph_abi_version(void);
PhAnalysis *ph_create(void);
void ph_destroy(PhAnalysis *analysis);
int32_t ph_push(PhAnalysis *analysis, const float *pcm, int32_t count);
/* One Basic Pitch window in time-major order, 172 × 88 float32 per tensor.
   The first window starts at -3840 samples. Window starts increase by
   PH_MODEL_HOP. NULL inference can be omitted entirely for DSP-only mode. */
int32_t ph_add_prediction(PhAnalysis *analysis, int64_t window_start,
                          const float *onsets, const float *frames);
void ph_discard_predictions(PhAnalysis *analysis);
int32_t ph_finish(PhAnalysis *analysis);
int32_t ph_copy_events(const PhAnalysis *analysis, PhEvent *out, int32_t capacity);
int32_t ph_copy_predictions(const PhAnalysis *analysis, PhEvent *out, int32_t capacity);
int32_t ph_load_predictions(PhAnalysis *analysis,const PhEvent *events,int32_t count);
double ph_bpm(const PhAnalysis *analysis);
/* Returns total count (also for NULL output) or -1 on invalid input. */
int32_t ph_chart(const PhEvent *events, int32_t count, int64_t duration_us,
                 PhChartOptions options, PhNote *out, int32_t capacity);
int32_t ph_validate(const PhNote *notes, int32_t count, int64_t duration_us,
                    PhChartOptions options);
#ifdef __cplusplus
}
#endif
#endif
