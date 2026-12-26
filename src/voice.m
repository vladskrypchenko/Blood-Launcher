// The microphone and the sounds around it. Words come from speech.m.
#import <AVFAudio/AVFAudio.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#include "mac.h"

static const double RATE = 16000;
/// 50 ms, which is also how often the capsule moves.
static const UInt32 FRAMES = 800;
static const uint64_t MAX_SECONDS = 300;

// MARK: Events

static NSMutableArray<NSArray *> *g_events;
static NSArray *g_event;

void voice_tell(uint32_t event, NSString *first, NSString *second) {
    NSArray *all = @[@(event), first ?: @"", second ?: @""];
    void (^add)(void) = ^{
        if (!g_events) g_events = [NSMutableArray new];
        [g_events addObject:all];
        choose_code(CODE_VOICE);
    };
    if (NSThread.isMainThread) add(); else dispatch_async(dispatch_get_main_queue(), add);
}

/// Moves to the next event. Returns 0 when there is none.
uint32_t voice_next(void) {
    g_event = g_events.firstObject;
    if (!g_event) return 0;
    [g_events removeObjectAtIndex:0];
    return [g_event[0] unsignedIntValue];
}

/// The first or second text of the current event.
uint64_t voice_field(uint64_t at) { return reply(g_event[at]); }

// MARK: Other sound on this Mac

/// Whether recording starts and ends with a sound, and whether other sound is turned down meanwhile.
static bool g_chimes = true, g_quiets = true;
void voice_manners(uint64_t chimes, uint64_t quiets) { g_chimes = chimes; g_quiets = quiets; }

static AudioDeviceID g_quieted;
static Float32 g_volume, g_quiet;
static const AudioObjectPropertyAddress VOLUME = { kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain };

/// Turns what is playing down to a tenth, so the microphone hears the speaker and not the music.
static void quiet(void) {
    AudioObjectPropertyAddress which = { kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectPropertyAddress playing = { kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioDeviceID device = 0;
    UInt32 size = sizeof(device), runs = 0;
    if (!g_quiets || g_quieted || AudioObjectGetPropertyData(kAudioObjectSystemObject, &which, 0, NULL, &size, &device) != noErr) return;
    size = sizeof(runs);
    if (AudioObjectGetPropertyData(device, &playing, 0, NULL, &size, &runs) != noErr || !runs) return;
    size = sizeof(g_volume);
    if (AudioObjectGetPropertyData(device, &VOLUME, 0, NULL, &size, &g_volume) != noErr) return;
    Float32 low = g_volume / 10;
    if (AudioObjectSetPropertyData(device, &VOLUME, 0, NULL, sizeof(low), &low) != noErr) return;
    // The device rounds what it is given.
    size = sizeof(g_quiet);
    AudioObjectGetPropertyData(device, &VOLUME, 0, NULL, &size, &g_quiet);
    g_quieted = device;
}

/// Brings the volume back, unless the user has changed it meanwhile.
static void loud(void) {
    if (!g_quieted) return;
    Float32 now = 0;
    UInt32 size = sizeof(now);
    if (AudioObjectGetPropertyData(g_quieted, &VOLUME, 0, NULL, &size, &now) == noErr && fabsf(now - g_quiet) < 0.01f) AudioObjectSetPropertyData(g_quieted, &VOLUME, 0, NULL, sizeof(g_volume), &g_volume);
    g_quieted = 0;
}

static void play(NSString *name) {
    if (!g_chimes) return;
    NSSound *sound = [NSSound soundNamed:name];
    sound.volume = 0.35f;
    [sound stop];
    [sound play];
}

// MARK: Recording

dispatch_queue_t g_speech;
/// Starting and stopping the microphone takes a while, so it has a queue of its own. g_mic lives there.
static dispatch_queue_t g_sound;
static AudioQueueRef g_mic;
/// Changes on the main thread. Sound of an old session is skipped, so a new one never waits for it.
static _Atomic uint64_t g_session;
static bool g_recording;

static void close_mic(void) {
    if (!g_mic) return;
    AudioQueueStop(g_mic, true);
    AudioQueueDispose(g_mic, true);
    g_mic = NULL;
}

/// How loud each part of the voice is, 0 to 1, from 120 Hz to 5 kHz. Three tones stand for each part.
static void measure(const float *samples, size_t count, float *levels) {
    enum { TONES = 3 };
    for (int i = 0; i < WAVE_BARS; i++) {
        float power = 0;
        for (int j = 0; j < TONES; j++) {
            // Goertzel's way to see one tone.
            float hz = 120 * powf(5000.0f / 120, (i + (j + 0.5f) / TONES) / WAVE_BARS), turn = 2 * cosf(2 * (float)M_PI * hz / (float)RATE), one = 0, two = 0;
            for (size_t k = 0; k < count; k++) { float next = samples[k] + turn * one - two; two = one; one = next; }
            power += one * one + two * two - turn * one * two;
        }
        float db = 10 * log10f(power / TONES / (float)MAX(count * count, 1u) + 1e-12f);
        // High sounds are weaker in any voice.
        levels[i] = MIN(1, MAX(0, (db + 74 + 2.5f * i) / 40));
    }
}

/// Takes the next 50 ms of a recording from its own queue. `heard` counts samples from its start.
static void take(uint64_t session, NSData *samples, uint64_t *heard) {
    const uint64_t most = MAX_SECONDS * (uint64_t)RATE;
    size_t count = samples.length / sizeof(float);
    bool first = *heard == 0, last = *heard < most && *heard + count >= most;
    if (*heard >= most) return;
    *heard += count;
    dispatch_async(g_speech, ^{ @autoreleasepool { if (session == g_session) speech_hear(samples.bytes, count); } });
    NSMutableData *levels = [NSMutableData dataWithLength:WAVE_BARS * sizeof(float)];
    measure(samples.bytes, count, levels.mutableBytes);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (session != g_session) return;
        capsule_levels(levels.bytes);
        if (first) voice_tell(VOICE_READY, nil, nil);
        if (last) voice_tell(VOICE_LIMIT, nil, nil);
    });
}

/// Opens the default microphone. Runs on g_sound. Returns why it couldn't, or nil.
static NSString *open_mic(uint64_t session) {
    AudioStreamBasicDescription format = {
        .mSampleRate = RATE, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagsNativeFloatPacked,
        .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = 1, .mBitsPerChannel = 32,
    };
    close_mic();
    __block uint64_t heard = 0;
    dispatch_queue_t taking = dispatch_queue_create("dev.blouncher.mic", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    OSStatus status = AudioQueueNewInputWithDispatchQueue(&g_mic, &format, 0, taking, ^(AudioQueueRef mic, AudioQueueBufferRef buffer, const AudioTimeStamp *at, UInt32 packets, const AudioStreamPacketDescription *how) {
        (void)at; (void)packets; (void)how;
        @autoreleasepool {
            NSData *samples = [NSData dataWithBytes:buffer->mAudioData length:buffer->mAudioDataByteSize];
            AudioQueueEnqueueBuffer(mic, buffer, 0, NULL);
            take(session, samples, &heard);
        }
    });
    for (int i = 0; i < 4 && status == noErr; i++) {
        AudioQueueBufferRef buffer = NULL;
        status = AudioQueueAllocateBuffer(g_mic, FRAMES * 4, &buffer);
        if (status == noErr) status = AudioQueueEnqueueBuffer(g_mic, buffer, 0, NULL);
    }
    if (status == noErr) status = AudioQueueStart(g_mic, NULL);
    if (status == noErr) return nil;
    fprintf(stderr, "blouncher: microphone: %d\n", (int)status);
    close_mic();
    return say(@"The microphone did not start", @"Мікрофон не ввімкнувся", @"Микрофон не включился");
}

/// Hears a sound file instead of the microphone, in real time or as fast as it can. For tests.
static void open_file(uint64_t session, NSString *path, bool slowly) {
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:path] commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:nil];
    if (!file) { speech_say(session, VOICE_FAILED, @"No such sound file", nil); return; }
    AVAudioPCMBuffer *all = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:(AVAudioFrameCount)file.length];
    [file readIntoBuffer:all error:nil];
    uint64_t heard = 0;
    for (size_t at = 0; at + FRAMES <= all.frameLength && session == g_session; at += FRAMES) {
        take(session, [NSData dataWithBytes:all.floatChannelData[0] + at length:FRAMES * sizeof(float)], &heard);
        if (slowly) usleep(FRAMES * 1000000 / (useconds_t)RATE);
    }
}

void voice_start(void) {
    // Quitting in the middle of a recording must not leave the Mac quiet.
    atexit(loud);
    g_sound = dispatch_queue_create("dev.blouncher.sound", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    g_speech = dispatch_queue_create("dev.blouncher.speech", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
}

static void begin(bool cloud, NSString *folder, NSString *languages) {
    uint64_t session = g_session;
    g_recording = true;
    quiet();
    // The microphone and the recognizer start side by side. What is said meanwhile waits in g_speech.
    dispatch_async(g_speech, ^{ @autoreleasepool { speech_open(cloud, folder, languages, session); } });
    dispatch_async(g_sound, ^{ @autoreleasepool {
        if (session != g_session) return;
        // $BLOUNCHER_SOUND names a file for tests.
        const char *file = getenv("BLOUNCHER_SOUND");
        if (file) { open_file(session, @(file), true); return; }
        NSString *why = open_mic(session);
        if (why) speech_say(session, VOICE_FAILED, why, nil);
    } });
}

/// Starts recording. Events tell the rest. `folder` holds the model, `languages` are codes like "ru,en".
void voice_listen(uint64_t cloud, const uint8_t *folder, size_t folder_len, const uint8_t *languages, size_t languages_len) {
    @autoreleasepool {
        NSString *where = text(folder, folder_len), *which = text(languages, languages_len);
        uint64_t session = ++g_session;
        AVAudioApplication *app = AVAudioApplication.sharedInstance;
        if (app.recordPermission == AVAudioApplicationRecordPermissionGranted || getenv("BLOUNCHER_SOUND")) { begin(cloud, where, which); return; }
        if (app.recordPermission == AVAudioApplicationRecordPermissionUndetermined) {
            [AVAudioApplication requestRecordPermissionWithCompletionHandler:^(BOOL granted) {
                // The answer took a while and no key is waiting any more, so nothing is recorded yet.
                speech_say(session, VOICE_FAILED, granted ? say(@"The microphone is allowed. Press again and speak", @"Мікрофон дозволено. Натисни ще раз і говори", @"Микрофон разрешён. Нажми ещё раз и говори") : say(@"Dictation needs the microphone", @"Без мікрофона диктування не працює", @"Без микрофона диктовка не работает"), nil);
            }];
            return;
        }
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]];
        voice_tell(VOICE_FAILED, say(@"Allow the microphone: Settings → Permissions", @"Дозволь мікрофон: Параметри → Дозволи", @"Разреши микрофон: Настройки → Доступы"), nil);
    }
}

/// Stops the microphone. VOICE_OVER comes once all that was said is heard.
void voice_finish(void) {
    if (!g_recording) return;
    g_recording = false;
    uint64_t session = g_session;
    // A key is often pressed on the last syllable, and the sound of it is still on its way.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), g_sound, ^{
        // Cancelled, and perhaps already recording anew.
        if (session != g_session) return;
        close_mic();
        dispatch_async(g_speech, ^{ @autoreleasepool { if (session == g_session) speech_finish(); } });
        dispatch_async(dispatch_get_main_queue(), ^{ if (session == g_session) { loud(); play(@"Pop"); } });
    });
}

/// Drops the recording and everything it would still say.
void voice_cancel(void) {
    g_session++;
    g_recording = false;
    dispatch_async(g_sound, ^{ close_mic(); });
    dispatch_async(g_speech, ^{ @autoreleasepool { speech_cancel(); } });
    loud();
}

void speech_say(uint64_t session, uint32_t event, NSString *first, NSString *second) {
    dispatch_async(dispatch_get_main_queue(), ^{ if (session == g_session) voice_tell(event, first, second); });
}

/// The sound that says "speak". It comes when the microphone is on.
void voice_chime(void) { @autoreleasepool { play(@"Tink"); } }

void voice_hear_file(NSString *path, bool cloud, NSString *folder, NSString *languages) {
    uint64_t session = ++g_session;
    dispatch_async(g_speech, ^{ @autoreleasepool { speech_open(cloud, folder, languages, session); } });
    dispatch_async(g_sound, ^{ @autoreleasepool {
        open_file(session, path, false);
        dispatch_async(g_speech, ^{ @autoreleasepool { if (session == g_session) speech_finish(); } });
    } });
}
