// Checks removing an app: src/system.m with apps made here. Usage: remove-check FOLDER, where test-remove.sh has put them.
// The Finder is never asked. What it would be told is read, and done with a folder in place of the Trash.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include "../src/mac.h"

uint64_t sys_outcome(uint64_t *what);
uint64_t sys_runs(const uint8_t *bytes, size_t len);
void sys_quit(uint64_t by_force, const uint8_t *bytes, size_t len);
uint64_t sys_twin(const uint8_t *bytes, size_t len, const uint8_t *path, size_t path_len);
void sys_measure(const uint8_t *bytes, size_t len);
uint64_t sys_sizes(void);
void sys_remove(const uint8_t *path, size_t path_len, const uint8_t *bytes, size_t len);
void clip_reply(uint8_t *out, size_t len);
int32_t mac_start(void);

#define TEXT(s) (const uint8_t *)(s).UTF8String, strlen((s).UTF8String)
enum { FAILED, DONE, NO_WORD = 5, STILL_OPEN = 6, REMOVE = 100, UNTOLD = 1000 };

static int g_bad, g_all;
static NSString *g_trash, *g_told;
/// What the stand-in for the Finder does: all of it, all but the first file, or nothing as it may not be asked.
static enum { OBEYS, FORGETS, FORBIDDEN } g_finder;

static void check(NSString *what, bool ok) { g_all++; if (!ok) { g_bad++; printf("FAILED %s\n", what.UTF8String); } }

static bool wait_for(double seconds, bool (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!ready()) {
        if (end.timeIntervalSinceNow < 0) return false;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    return true;
}

static NSString *taken(uint64_t size) {
    NSMutableData *data = [NSMutableData dataWithLength:size];
    clip_reply(data.mutableBytes, size);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static NSAppleEventDescriptor *finder(NSAppleEventDescriptor *event, SEL name, NSAppleEventSendOptions how, NSTimeInterval most, NSError **error) {
    (void)name; (void)most; (void)how;
    NSAppleEventDescriptor *files = [event paramDescriptorForKeyword:keyDirectObject];
    g_told = [NSString stringWithFormat:@"%@ %@ %ld", NSFileTypeForHFSTypeCode(event.eventClass), NSFileTypeForHFSTypeCode(event.eventID), (long)files.numberOfItems];
    if (g_finder == FORBIDDEN) { *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:errAEEventNotPermitted userInfo:nil]; return nil; }
    for (NSInteger i = g_finder == FORGETS ? 2 : 1; i <= files.numberOfItems; i++) {
        NSURL *file = [files descriptorAtIndex:i].fileURLValue;
        [NSFileManager.defaultManager moveItemAtURL:file toURL:[NSURL fileURLWithPath:[g_trash stringByAppendingPathComponent:file.lastPathComponent]] error:nil];
    }
    return [NSAppleEventDescriptor nullDescriptor];
}

/// Removes and waits for how it went.
static uint64_t remove_app(NSString *app, NSArray<NSString *> *paths) {
    uint64_t what = 0, was = sys_outcome(&what);
    (void)was;
    g_told = @"nothing";
    NSString *all = [paths componentsJoinedByString:@"\n"];
    int pipe_fd = mac_start();
    uint32_t code = 0;
    while (read(pipe_fd, &code, 4) == 4) {}
    sys_remove(TEXT(app), TEXT(all));
    __block uint32_t got = 0;
    if (!wait_for(20, ^bool { uint32_t c = 0; while (read(pipe_fd, &c, 4) == 4) if (c == CODE_SYSTEM) got = c; return got; })) return UNTOLD;
    uint64_t how = sys_outcome(&what);
    return what == REMOVE ? how : UNTOLD;
}

static bool open_app(NSString *path) {
    NSWorkspaceOpenConfiguration *how = NSWorkspaceOpenConfiguration.configuration;
    how.activates = NO;
    how.addsToRecentItems = NO;
    how.createsNewApplicationInstance = YES;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:path] configuration:how completionHandler:nil];
    return wait_for(8, ^bool { return sys_runs(TEXT(path)); });
}

static bool there(NSString *path) { return [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] != nil; }

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) return 2;
        [NSApplication sharedApplication];
        method_setImplementation(class_getInstanceMethod(NSAppleEventDescriptor.class, @selector(sendEventWithOptions:timeout:error:)), (IMP)finder);
        NSString *root = @(argv[1]);
        NSString *(^in)(NSString *) = ^(NSString *name) { return [root stringByAppendingPathComponent:name]; };
        g_trash = in(@"trash");
        NSFileManager *files = NSFileManager.defaultManager;
        [files createDirectoryAtPath:in(@"trash") withIntermediateDirectories:YES attributes:nil error:nil];
        [files createDirectoryAtPath:in(@"files/deep") withIntermediateDirectories:YES attributes:nil error:nil];
        [[NSMutableData dataWithLength:1 << 20] writeToFile:in(@"files/deep/big") atomically:YES];
        [files createDirectoryAtPath:in(@"outside") withIntermediateDirectories:YES attributes:nil error:nil];
        [[NSMutableData dataWithLength:4 << 20] writeToFile:in(@"outside/other") atomically:YES];
        // Neither measured nor thrown away with the folder that has it.
        [files createSymbolicLinkAtPath:in(@"files/link") withDestinationPath:in(@"outside") error:nil];
        NSString *plain = in(@"Plain.app"), *stubborn = in(@"Stubborn.app"), *helper = in(@"Plain.app/Contents/Library/LoginItems/Helper.app"), *twin = in(@"copy/Plain.app");

        NSString *asked = [@[plain, in(@"files"), in(@"none"), @"/Users/nobody/Library/Containers/a.b"] componentsJoinedByString:@"\n"];
        sys_measure(TEXT(asked));
        check(@"measured", wait_for(5, ^bool { return [taken(sys_sizes()) hasPrefix:plain]; }));
        NSArray<NSString *> *sizes = [taken(sys_sizes()) componentsSeparatedByString:@"\n"];
        check(@"a size for each", sizes.count == 5 && sizes[1].longLongValue > 0 && sizes[3].longLongValue <= 0 && [sizes[4] isEqual:@"-1"]);
        check(@"links are not followed", sizes.count == 5 && sizes[2].longLongValue >= 1 << 20 && sizes[2].longLongValue < 2 << 20);

        check(@"another copy is found", [taken(sys_twin(TEXT(@"dev.blouncher.test.plain"), TEXT(plain))) hasSuffix:@"/copy/Plain.app"]);
        check(@"none for the only one", !taken(sys_twin(TEXT(@"dev.blouncher.test.stubborn"), TEXT(stubborn))).length);

        check(@"not open", !sys_runs(TEXT(plain)));
        check(@"opened", open_app(plain));
        check(@"its copy is not", !sys_runs(TEXT(twin)));
        sys_quit(0, TEXT(plain));
        check(@"quits", wait_for(5, ^bool { return !sys_runs(TEXT(plain)); }));

        check(@"one that won't quit", open_app(stubborn) && remove_app(stubborn, @[stubborn]) == STILL_OPEN && there(stubborn) && [g_told isEqual:@"nothing"]);
        sys_quit(1, TEXT(stubborn));
        check(@"is made to", wait_for(5, ^bool { return !sys_runs(TEXT(stubborn)); }));

        g_finder = FORBIDDEN;
        check(@"without permission", remove_app(stubborn, @[stubborn]) == NO_WORD && there(stubborn));
        g_finder = FORGETS;
        check(@"what stays is noticed", remove_app(stubborn, @[stubborn]) == FAILED && there(stubborn));
        g_finder = OBEYS;
        check(@"opened with its helper", open_app(plain) && open_app(helper));
        check(@"removed", remove_app(plain, @[plain, in(@"files"), in(@"none")]) == DONE && [g_told isEqual:@"'core' 'delo' 2"]);
        check(@"both have quit", !sys_runs(TEXT(plain)) && !sys_runs(TEXT(helper)));
        check(@"all of it is in the Trash", !there(plain) && !there(in(@"files")) && there(in(@"trash/Plain.app")) && there(in(@"trash/files/deep/big")));
        check(@"and nothing else", there(twin) && there(stubborn) && there(in(@"outside/other")));
        printf("remove: %d of %d passed\n", g_all - g_bad, g_all);
        return g_bad != 0;
    }
}
