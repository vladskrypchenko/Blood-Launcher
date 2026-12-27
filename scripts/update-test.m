// A stand-in for the app that updates itself with src/update.m. scripts/test-update.sh makes the versions.
#import "../src/mac.h"

void update_look(void);
uint64_t update_state(void), update_start(void), update_why(void);
void clip_reply(uint8_t *out, size_t len);

static bool wait_past(uint64_t least, double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (update_state() < least && end.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    return update_state() >= least;
}

int main(int count, char **words) {
    @autoreleasepool {
        // Opened again after the update: says so, with its version and what was passed on.
        if (count > 1 && !strcmp(words[1], "--updated")) {
            NSDictionary *all = NSProcessInfo.processInfo.environment;
            NSString *said = [NSString stringWithFormat:@"opened %@\n", NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"]];
            return ![said writeToFile:all[@"BLOUNCHER_SAID"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        update_look();
        if (!wait_past(1, 2)) { puts("nothing newer"); return 0; }
        if (!update_start()) { puts("opened the page"); return 0; }
        // 4 is ready and 5 is failed.
        if (!wait_past(4, 20)) { puts("stuck"); return 1; }
        size_t size = update_why();
        NSMutableData *why = [NSMutableData dataWithLength:size];
        clip_reply(why.mutableBytes, size);
        if (update_state() == 4) puts("placed"); else printf("%.*s\n", (int)size, (const char *)why.bytes);
    }
    return 0;
}
