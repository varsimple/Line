#import "LINEEqualizerDSP.h"
#import <AudioToolbox/AudioToolbox.h>
#include <stdatomic.h>
#include <math.h>

#define BANDS 10
#define CHANNELS 8
typedef struct { _Atomic(float) gains[BANDS]; _Atomic(float) preamp; atomic_bool enabled; } EQSettings;
typedef struct { double b0,b1,b2,a1,a2; } Coefficients;
typedef struct { double z1,z2; } FilterMemory;
typedef struct {
    CFTypeRef owner;
    EQSettings *settings;
    AudioStreamBasicDescription format;
    Coefficients coefficients[BANDS];
    FilterMemory memory[CHANNELS][BANDS];
    float smoothed[BANDS], wet;
    double amplitude;
} EQTap;
static const double frequencies[BANDS] = {31.25,62.5,125,250,500,1000,2000,4000,8000,16000};

static void coefficients(EQTap *state, int band, double gain) {
    double rate = state->format.mSampleRate;
    double w = 2.0 * M_PI * fmin(frequencies[band], rate * 0.45) / rate;
    double a = pow(10.0, gain / 40.0), alpha = sin(w) / 2.0, c = cos(w), a0 = 1.0 + alpha / a;
    state->coefficients[band] = (Coefficients){(1 + alpha*a)/a0, -2*c/a0, (1-alpha*a)/a0, -2*c/a0, (1-alpha/a)/a0};
}
static void tapInit(MTAudioProcessingTapRef tap, void *clientInfo, void **storage) {
    EQTap *state = calloc(1, sizeof(EQTap));
    if (!state) { *storage = NULL; return; }
    state->owner = CFRetain((CFTypeRef)clientInfo);
    *storage = state;
}
static void tapFinalize(MTAudioProcessingTapRef tap) {
    EQTap *state = MTAudioProcessingTapGetStorage(tap);
    if (state) { CFRelease(state->owner); free(state); }
}
static void tapPrepare(MTAudioProcessingTapRef tap, CMItemCount frames, const AudioStreamBasicDescription *format) {
    EQTap *state = MTAudioProcessingTapGetStorage(tap);
    if (!state) return;
    state->format = *format;
    memset(state->memory, 0, sizeof(state->memory));
    state->amplitude = 1;
    for (int band=0; band<BANDS; band++) { state->smoothed[band] = 0; coefficients(state,band,0); }
}
static void tapUnprepare(MTAudioProcessingTapRef tap) {}
static double sample(EQTap *state, double dry, int channel, float wet, double amplitude) {
    double value = dry * amplitude;
    for (int band=0; band<BANDS; band++) {
        Coefficients c = state->coefficients[band];
        FilterMemory *m = &state->memory[channel][band];
        double output = c.b0 * value + m->z1;
        m->z1 = c.b1 * value - c.a1 * output + m->z2;
        m->z2 = c.b2 * value - c.a2 * output;
        if (fabs(m->z1) < 1e-20) m->z1 = 0;
        if (fabs(m->z2) < 1e-20) m->z2 = 0;
        value = output;
    }
    double result = dry + wet * (value - dry);
    return isfinite(result) ? fmax(-1.0, fmin(1.0, result)) : dry;
}
static void tapProcess(MTAudioProcessingTapRef tap, CMItemCount frames, MTAudioProcessingTapFlags flags, AudioBufferList *buffers, CMItemCount *framesOut, MTAudioProcessingTapFlags *flagsOut) {
    if (MTAudioProcessingTapGetSourceAudio(tap,frames,buffers,flagsOut,NULL,framesOut) != noErr) { *framesOut = 0; return; }
    EQTap *state = MTAudioProcessingTapGetStorage(tap);
    if (!state || !state->settings || state->format.mFormatID != kAudioFormatLinearPCM || state->format.mChannelsPerFrame > CHANNELS || state->format.mSampleRate <= 0) return;
    if (!atomic_load_explicit(&state->settings->enabled,memory_order_relaxed) && state->wet < 0.00001f) { state->wet = 0; memset(state->memory,0,sizeof(state->memory)); return; }
    BOOL floating = (state->format.mFormatFlags & kAudioFormatFlagIsFloat) != 0;
    BOOL signedPCM = (state->format.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0;
    unsigned bits = state->format.mBitsPerChannel;
    if (!((floating && (bits == 32 || bits == 64)) || (signedPCM && (bits == 16 || bits == 32)))) return;
    if (*flagsOut & kMTAudioProcessingTapFlag_StartOfStream) memset(state->memory,0,sizeof(state->memory));
    float peak = 0;
    for (int band=0; band<BANDS; band++) {
        float target = atomic_load_explicit(&state->settings->gains[band],memory_order_relaxed);
        state->smoothed[band] += 0.12f * (target - state->smoothed[band]);
        peak = fmaxf(peak,state->smoothed[band]);
        coefficients(state,band,state->smoothed[band]);
    }
    // Compensate for boosted bands without an extra fixed 3 dB cut.
    // This also keeps the output level continuous around a flat EQ setting.
    double targetAmplitude = pow(10.0,(atomic_load_explicit(&state->settings->preamp,memory_order_relaxed) - peak) / 20.0);
    float targetWet = atomic_load_explicit(&state->settings->enabled,memory_order_relaxed) ? 1 : 0;
    double wetStep = 1.0 / (state->format.mSampleRate * 0.015);
    for (CMItemCount frame=0; frame<*framesOut; frame++) {
        state->wet += fmax(-wetStep,fmin(wetStep,targetWet-state->wet));
        state->amplitude += 0.001 * (targetAmplitude-state->amplitude);
        unsigned baseChannel = 0;
        for (UInt32 b=0;b<buffers->mNumberBuffers;b++) {
            AudioBuffer *buffer = &buffers->mBuffers[b];
            unsigned channels = buffer->mNumberChannels;
            if (!buffer->mData || baseChannel + channels > CHANNELS || (frame+1)*channels*(bits/8) > buffer->mDataByteSize) { baseChannel += channels; continue; }
            for (unsigned ch=0;ch<channels;ch++) {
                size_t index = frame*channels+ch;
                double dry;
                if (floating) dry = bits == 32 ? ((float *)buffer->mData)[index] : ((double *)buffer->mData)[index];
                else dry = bits == 16 ? ((int16_t *)buffer->mData)[index]/32768.0 : ((int32_t *)buffer->mData)[index]/2147483648.0;
                double value = sample(state,dry,baseChannel+ch,state->wet,state->amplitude);
                if (floating) { if (bits == 32) ((float *)buffer->mData)[index] = value; else ((double *)buffer->mData)[index] = value; }
                else { if (bits == 16) ((int16_t *)buffer->mData)[index] = lrint(value*32767.0); else ((int32_t *)buffer->mData)[index] = llrint(value*2147483647.0); }
            }
            baseChannel += channels;
        }
    }
}
@implementation LINEEqualizerDSP { EQSettings *_settings; }
- (instancetype)init {
    if ((self = [super init])) {
        _settings = calloc(1,sizeof(EQSettings));
        for (int i=0;i<BANDS;i++) atomic_init(&_settings->gains[i],0);
        atomic_init(&_settings->preamp,0); atomic_init(&_settings->enabled,false);
    }
    return self;
}
- (void)dealloc { free(_settings); }
- (void)configureEnabled:(BOOL)enabled gains:(NSArray<NSNumber *> *)gains preamp:(float)preamp {
    for (int i=0;i<BANDS;i++) atomic_store_explicit(&_settings->gains[i],i<gains.count ? fmaxf(-12,fminf(12,gains[i].floatValue)) : 0,memory_order_relaxed);
    atomic_store_explicit(&_settings->preamp,fmaxf(-12,fminf(12,preamp)),memory_order_relaxed);
    atomic_store_explicit(&_settings->enabled,enabled,memory_order_relaxed);
}
- (MTAudioProcessingTapRef)makeTap {
    MTAudioProcessingTapCallbacks callbacks = {kMTAudioProcessingTapCallbacksVersion_0,(__bridge void *)self,tapInit,tapFinalize,tapPrepare,tapUnprepare,tapProcess};
    MTAudioProcessingTapRef tap = NULL;
    OSStatus status;
    if (@available(iOS 27.0,*)) {
        AudioStreamBasicDescription format = {0};
        format.mSampleRate = 48000; format.mFormatID = kAudioFormatLinearPCM;
        format.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
        format.mBytesPerPacket = 4; format.mFramesPerPacket = 1; format.mBytesPerFrame = 4; format.mChannelsPerFrame = 2; format.mBitsPerChannel = 32;
        CMAudioFormatDescriptionRef description = NULL;
        CMAudioFormatDescriptionCreate(kCFAllocatorDefault,&format,0,NULL,0,NULL,NULL,&description);
        status = MTAudioProcessingTapCreateWithPreferredFormat(kCFAllocatorDefault,&callbacks,kMTAudioProcessingTapCreationFlag_PostEffects,description,&tap);
        if (description) CFRelease(description);
    } else { status = MTAudioProcessingTapCreate(kCFAllocatorDefault,&callbacks,kMTAudioProcessingTapCreationFlag_PostEffects,&tap); }
    if (status != noErr || !tap) return NULL;
    EQTap *state = MTAudioProcessingTapGetStorage(tap);
    if (!state) { CFRelease(tap); return NULL; }
    state->settings = _settings;
    return tap;
}
@end
