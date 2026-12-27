// Checks of dictation without a microphone: sound files, stand-ins for the servers and a clipboard of its own.
// Usage: voice-check PART FOLDER [SONIOX_PORT CLAUDE_PORT]
#import <AppKit/AppKit.h>
#include <libproc.h>
#include "../src/mac.h"

extern uint64_t g_model_idle_s;
extern NSString *g_ear_path, *g_soniox_url, *g_claude_url, *g_codex_path;
int32_t mac_start(void);
void voice_start(void), voice_finish(void), voice_cancel(void), ask_cancel(uint64_t);
uint32_t voice_next(void), ask_next(void);
uint64_t voice_field(uint64_t at), voice_has_model(const uint8_t *, size_t);
void clip_reply(uint8_t *out, size_t len), clip_start(const uint8_t *, size_t), clip_aim(void), clip_type(const uint8_t *, size_t);
void voice_fetch_model(const uint8_t *, size_t), voice_hear_file(NSString *, bool, NSString *, NSString *);
void ask_prepare(uint64_t, uint64_t, const uint8_t *, size_t, const uint8_t *, size_t, const uint8_t *, size_t), ask_send(uint64_t, const uint8_t *, size_t), ask_look(const uint8_t *, size_t);
uint64_t ask_field(void), ask_codex(void), ask_codex_plan(void), ask_codex_models(void);
// Matched in ask.m.
enum { FOR_VOICE = 0, FOR_TEXT = 1, BY_CLAUDE_KEY = 1, BY_CODEX = 2 };
#define BYTES(s) (const uint8_t *)(s).UTF8String, strlen((s).UTF8String)

static int g_bad;
static void check(bool ok, NSString *what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String); fflush(stdout); g_bad += !ok; }
static double now(void) { return NSProcessInfo.processInfo.systemUptime; }
static void turn(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static NSString *taken(uint64_t size) {
    NSMutableData *data = [NSMutableData dataWithLength:size];
    clip_reply(data.mutableBytes, data.length);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static NSString *field(uint64_t at) { return taken(voice_field(at)); }

/// Everything said until the end or for `seconds`: the last event, its text, and all text that is final.
static uint32_t g_last;
static NSString *g_why, *g_all;
static NSMutableArray<NSString *> *g_guesses;
static void await(double seconds) {
    double until = now() + seconds;
    NSMutableString *all = [NSMutableString new];
    g_last = 0; g_why = @""; g_guesses = [NSMutableArray new];
    while (now() < until) {
        turn(0.01);
        for (uint32_t event; (event = voice_next());) {
            g_last = event;
            g_why = field(1);
            if (event == VOICE_HEARD) [g_guesses addObject:field(2)];
            if (event == VOICE_HEARD || event == VOICE_SAID) [all appendString:g_why];
            g_all = all;
            if (event == VOICE_OVER || event == VOICE_FAILED || event == VOICE_SAID_ALL || event == VOICE_PLACED || event == VOICE_LEFT || (event == VOICE_LOADED && [g_why isEqual:@"100"])) return;
        }
    }
    g_last = 0;
}

/// Megabytes the recognizer takes, or 0 when it isn't running.
static double memory(void) {
    pid_t children[64];
    int count = proc_listchildpids(getpid(), children, sizeof(children));
    for (int i = 0; i < count; i++) {
        char name[64] = "";
        proc_name(children[i], name, sizeof(name));
        struct rusage_info_v4 usage;
        if (strcmp(name, "blouncher-ear") == 0 && proc_pid_rusage(children[i], RUSAGE_INFO_V4, (rusage_info_t *)&usage) == 0) return usage.ri_phys_footprint / 1048576.0;
    }
    return 0;
}

static NSString *spoken(NSString *folder, NSString *voice, NSString *words) {
    NSString *path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%lu.wav", voice, (unsigned long)words.hash]];
    NSTask *say = [NSTask launchedTaskWithLaunchPath:@"/usr/bin/say" arguments:@[@"-v", voice, @"-o", path, @"--data-format=LEF32@16000", words]];
    [say waitUntilExit];
    return path;
}

static void check_local(NSString *folder) {
    NSString *model = [folder stringByAppendingPathComponent:@"../../speech/en-ru-uk"];
    if (!voice_has_model(BYTES(model))) {
        voice_fetch_model(BYTES(model));
        await(300);
        check(g_last == VOICE_LOADED, @"the model is downloaded and genuine");
    }
    check(voice_has_model(BYTES(model)), @"the model is there");
    g_model_idle_s = 2;
    struct { NSString *voice, *language, *words; NSArray<NSString *> *must; } all[] = {
        { @"Milena", @"ru", @"Привет! Я завтра не успею доделать отчёт, давай перенесём встречу на среду.", @[@"завтра", @"отчёт", @"среду"] },
        { @"Lesya", @"uk", @"Доброго дня! Завтра о десятій ранку зустрічаємося в офісі.", @[@"доброго дня", @"зустрічаємося"] },
        { @"Samantha", @"en", @"Please send me the final report before noon on Friday.", @[@"final report", @"friday"] },
    };
    for (size_t i = 0; i < 3; i++) {
        NSString *path = spoken(folder, all[i].voice, all[i].words);
        double from = now();
        voice_hear_file(path, false, model, all[i].language);
        await(60);
        double took = now() - from, length = [[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize] / 64000.0;
        bool ok = g_last == VOICE_OVER;
        for (NSString *word in all[i].must) ok &= [g_all.lowercaseString containsString:word];
        check(ok, [NSString stringWithFormat:@"%@: «%@» %.1f s of speech in %.2f s", all[i].voice, g_all, length, took]);
        check([g_guesses filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 1"]].count > 2, @"  guesses come on the way");
    }
    printf("     the recognizer takes %.0f MB\n", memory());
    NSString *path = spoken(folder, all[0].voice, all[0].words);
    voice_hear_file(path, false, model, @"ru");
    voice_cancel();
    await(1);
    check(g_last == 0, @"a cancelled recording says nothing");
    turn(3);
    check(memory() == 0, @"after a while the recognizer is gone");
    voice_hear_file(path, false, folder, @"ru");
    await(5);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"Speech recognition did not start"], g_why);
}

static void check_soniox(NSString *folder) {
    NSString *path = spoken(folder, @"Milena", @"Раз, два, три, четыре, пять.");
    setenv("BLOUNCHER_KEY_SONIOX", "good", 1);
    voice_hear_file(path, true, folder, @"ru,en");
    await(5);
    NSString *sent = [g_all componentsSeparatedByString:@" "].lastObject;
    check(g_last == VOICE_OVER && [g_all hasPrefix:@"Привет, мир. stt-rt-v5 ru+en "], [NSString stringWithFormat:@"Soniox hears: %@", g_all]);
    NSInteger expected = [[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize] / 2;
    check(labs(sent.integerValue - expected) < 4096, @"all of the sound is sent");
    check([g_guesses containsObject:@"Привет"], @"guesses come on the way");
    setenv("BLOUNCHER_KEY_SONIOX", "bad", 1);
    voice_hear_file(path, true, folder, @"ru");
    await(5);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"Soniox did not accept the key"], g_why);
    setenv("BLOUNCHER_KEY_SONIOX", "drop", 1);
    voice_hear_file(path, true, folder, @"ru");
    await(5);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"No connection to Soniox"] && [g_all isEqual:@"Привет,"], [g_why stringByAppendingString:@", what was heard stays"]);
    setenv("BLOUNCHER_KEY_SONIOX", "silent", 1);
    voice_hear_file(path, true, folder, @"ru");
    await(15);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"Soniox did not answer"], g_why);
}

static void ask(NSString *key, NSString *folder) {
    setenv("BLOUNCHER_KEY_ANTHROPIC", key.UTF8String, 1);
    ask_prepare(FOR_VOICE, BY_CLAUDE_KEY, BYTES(@"claude-haiku-5-5"), BYTES(@"rules"), BYTES(folder));
    ask_send(FOR_VOICE, BYTES(@"<dictation>привет</dictation>"));
    await(5);
}

static void check_claude(NSString *folder) {
    ask(@"good", folder);
    check(g_last == VOICE_SAID_ALL && [g_all isEqual:@"Hello, “world”.\nПривіт 👋"], [@"Claude says: " stringByAppendingString:g_all]);
    ask(@"bad", folder);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"Claude did not accept the key"], g_why);
    ask(@"refuse", folder);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"Claude refused to do this"], g_why);
    ask(@"cut", folder);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"Claude broke off"], g_why);
    ask_prepare(FOR_VOICE, BY_CLAUDE_KEY, BYTES(@"claude-haiku-5-5"), BYTES(@"rules"), BYTES(folder));
    ask_send(FOR_VOICE, BYTES(@"<dictation>привет</dictation>"));
    ask_cancel(FOR_VOICE);
    await(1);
    check(g_last == 0, @"a cancelled request says nothing");
    g_claude_url = @"http://127.0.0.1:9/";
    ask(@"good", folder);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"No connection to Claude"], g_why);
}

/// Asks about selected text, and waits for the end. What is said meanwhile to dictation stays where it is.
static void ask_text(NSString *model, NSString *folder) {
    ask_prepare(FOR_TEXT, BY_CODEX, BYTES(model), BYTES(@"rules"), BYTES(folder));
    ask_send(FOR_TEXT, BYTES(@"<text>привет</text>"));
    NSMutableString *all = [NSMutableString new];
    g_last = 0; g_all = all;
    for (double until = now() + 8; now() < until && g_last != VOICE_FAILED && g_last != VOICE_SAID_ALL;) {
        turn(0.01);
        for (uint32_t event; (event = ask_next());) {
            g_last = event;
            g_why = taken(ask_field());
            if (event == VOICE_SAID) [all appendString:g_why];
        }
    }
}

static void check_chatgpt(NSString *folder) {
    g_codex_path = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:@"scripts/codex-stand-in.py"];
    setenv("BLOUNCHER_KEY_ANTHROPIC", "good", 1);
    ask_prepare(FOR_VOICE, BY_CLAUDE_KEY, BYTES(@"claude-haiku-5-5"), BYTES(@"rules"), BYTES(folder));
    ask_send(FOR_VOICE, BYTES(@"<dictation>привет</dictation>"));
    ask_text(@"gpt-6-luna", folder);
    check(g_last == VOICE_SAID_ALL && [g_all isEqual:@"Hello, світе 👋"], [@"ChatGPT says: " stringByAppendingString:g_all]);
    await(5);
    check(g_last == VOICE_SAID_ALL && [g_all isEqual:@"Hello, “world”.\nПривіт 👋"], @"dictation has its own answer meanwhile");
    ask_text(@"old", folder);
    check(g_last == VOICE_SAID_ALL && [g_all isEqual:@"Hello, світе 👋"], @"an older Codex answers too");
    ask_text(@"limit", folder);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"The ChatGPT limit is used up, try later"], g_why);
    ask_text(@"quit", folder);
    check(g_last == VOICE_FAILED && [g_why isEqual:@"Codex quit without an answer"], g_why);
    ask_look(BYTES(folder));
    for (double until = now() + 8; now() < until && ask_codex() != 1;) turn(0.01);
    check(ask_codex() == 1 && [taken(ask_codex_plan()) isEqual:@"plus"] && [taken(ask_codex_models()) isEqual:@"gpt-6-luna\tGPT-6 Luna"], @"the plan and the models of the account");
}

static void check_typing(NSString *folder) {
    setenv("BLOUNCHER_PASTEBOARD", "dev.blouncher.voice-test", 1);
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"dev.blouncher.voice-test"];
    [board clearContents];
    NSPasteboardItem *rich = [NSPasteboardItem new];
    [rich setString:@"было" forType:NSPasteboardTypeString];
    [rich setString:@"<b>было</b>" forType:NSPasteboardTypeHTML];
    [board writeObjects:@[rich]];
    clip_start(BYTES(folder));
    clip_aim();
    clip_type(BYTES(@"сказано"));
    // The app in front reads the clipboard from another process.
    NSTask *app = [NSTask launchedTaskWithLaunchPath:NSProcessInfo.processInfo.arguments[0] arguments:@[@"read", folder]];
    await(5);
    [app waitUntilExit];
    check(g_last == VOICE_PLACED && app.terminationStatus == 0, @"the app in front gets the text");
    turn(0.6);
    check([[board stringForType:NSPasteboardTypeString] isEqual:@"было"] && [[board stringForType:NSPasteboardTypeHTML] isEqual:@"<b>было</b>"], @"then the clipboard is as it was");
    clip_type(BYTES(@"некуда"));
    await(5);
    check(g_last == VOICE_LEFT && [g_why isEqual:@"field"] && [[board stringForType:NSPasteboardTypeString] isEqual:@"некуда"], @"text nobody took stays on the clipboard");
    [board releaseGlobally];
}

int main(int count, char **arguments) {
    @autoreleasepool {
        NSString *part = @(arguments[1]), *folder = @(arguments[2]);
        if ([part isEqual:@"read"]) return ![[[NSPasteboard pasteboardWithName:@"dev.blouncher.voice-test"] stringForType:NSPasteboardTypeString] isEqual:@"сказано"];
        [NSApplication sharedApplication];
        voice_start();
        g_ear_path = @"build/blouncher-ear";
        if (count > 4) {
            g_soniox_url = [NSString stringWithFormat:@"ws://127.0.0.1:%s/", arguments[3]];
            g_claude_url = [NSString stringWithFormat:@"http://127.0.0.1:%s/v1/messages", arguments[4]];
        }
        if ([part isEqual:@"local"]) check_local(folder);
        if ([part isEqual:@"soniox"]) check_soniox(folder);
        if ([part isEqual:@"claude"]) check_claude(folder);
        if ([part isEqual:@"chatgpt"]) check_chatgpt(folder);
        if ([part isEqual:@"typing"]) check_typing(folder);
        return g_bad > 0;
    }
}
