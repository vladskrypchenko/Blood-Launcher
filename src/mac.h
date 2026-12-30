// Shared by the Objective-C files.
#pragma once
#import <AppKit/AppKit.h>

// Codes sent to Blood through the pipe, matched in main.blood. The menu's own are in mac.m.
enum { CODE_COPIED = 10, CODE_PICTURE = 11, CODE_WORDS = 12, CODE_EDITED = 13, CODE_VOICE = 14, CODE_APPS = 15, CODE_CLIPS = 16, CODE_CHORD = 17, CODE_SETUP = 18, CODE_ANSWER = 19, CODE_LID = 39, CODE_TEXT = 40, CODE_TEXTS = 41, CODE_GRABBED = 42, CODE_LOOK = 43, CODE_CONFIG = 44, CODE_UPDATE = 45, CODE_RATES = 46, CODE_SECRET = 47, CODE_SYSTEM = 48, CODE_SIZES = 49, CODE_MARK = 50, CODE_PICK = 100 };

/// The text in the language of the app: English, Ukrainian or Russian. The same as Lang.say in lang.blood.
NSString *say(NSString *en, NSString *uk, NSString *ru);
extern uint64_t g_language;
/// Whether macOS lets us press ⌘V in the app with this bundle identifier, or nil for all apps.
bool may_control(NSString *app);

void choose_code(uint32_t code);
NSString *text(const uint8_t *bytes, size_t len);

/// Keeps `text` for Blood to read with clip_reply. Returns its size.
uint64_t reply(NSString *text);

/// Runs `draw` on w x h pixels and leaves them in `out` as straight-alpha RGBA.
bool draw_pixels(uint8_t *out, size_t w, size_t h, void (^draw)(CGContextRef ctx));

// What happens during dictation, in order. Blood takes events with voice_next. Matched in voice.blood.
enum {
    VOICE_KEY = 1,       // a hotkey went down: its number
    VOICE_KEY_UP = 2,    // it was held for a while and let go
    VOICE_ENTER = 3,
    VOICE_ESCAPE = 4,
    VOICE_READY = 5,     // the microphone is on
    VOICE_HEARD = 6,     // text that is final, text that may still change
    VOICE_OVER = 7,      // everything said has been heard
    VOICE_FAILED = 8,    // why
    VOICE_LOADED = 9,    // percent of the model downloaded, 100 when it is ready
    VOICE_PLACED = 12,   // the app in front took the text
    VOICE_LEFT = 13,     // it didn't, so the text stays on the clipboard
    VOICE_LIMIT = 14,    // the recording is as long as it may be
};

/// Adds an event. Runs on any thread.
void voice_tell(uint32_t event, NSString *first, NSString *second);

/// The secret kept under `name` in the Keychain, or nil. An empty one is forgotten.
NSString *secret(NSString *name);
bool has_secret(NSString *name);
bool keep_secret(NSString *name, NSString *value);

#define CLAUDE_VERSION @"2026-10-21"

/// The text on the clipboard, or nil.
NSString *clip_text(void);

/// A session that writes nothing to disk.
NSURLSession *private_session(id<NSURLSessionDelegate> delegate, NSOperationQueue *queue);

/// A file to download: its place under the address, its name here, its sum and its size.
@interface Piece : NSObject
@property NSString *from, *to, *sum;
@property int64_t size;
+ (Piece *)of:(NSString *)from to:(NSString *)to sum:(NSString *)sum size:(int64_t)size;
@end

/// A download of packed files into a folder. `tell` runs on the main thread: how far it is, 100 at the end, or why it failed.
@interface Fetch : NSObject
+ (Fetch *)begin:(NSArray<Piece *> *)pieces from:(NSString *)url to:(NSString *)folder tell:(void (^)(int64_t percent, NSString *why))tell;
- (void)stop;
@end

/// Takes the hotkeys that are free. Returns those another app holds, a bit for each.
uint64_t keys_hold(void);
/// Sees key events before the ui package does. Runs once.
void keys_start(void);
/// Shows the hotkey of `slot` beside a menu item.
void keys_show(NSMenuItem *item, uint64_t slot);
/// What the menu calls the translation in `slot`, or nil when there is none.
NSString *keys_target(uint64_t slot);

// What turns sound into words. All calls come from one serial queue. Every session has a number,
// and what a finished or cancelled one still says is dropped by speech_say.
bool speech_open(bool cloud, NSString *folder, NSString *languages, uint64_t session);
void speech_hear(const float *samples, size_t count);
void speech_finish(void);
void speech_cancel(void);
void speech_say(uint64_t session, uint32_t event, NSString *first, NSString *second);
extern dispatch_queue_t g_speech;

/// Bars of the wave, from low sounds to high ones.
enum { WAVE_BARS = 7 };
/// Shows how loud each of them is now, 0 to 1. Runs on the main thread.
void capsule_levels(const float *levels);
