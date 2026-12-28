// The way to a language model and back: runs a command line tool or sends a request, and keeps what comes until Blood takes it.
// What is asked and what the answer means is in ask.blood. Also the access keys in the Keychain. All of this runs on the main thread.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include "mac.h"

/// Who asks, and how an answer ended. Matched in ask.blood.
enum { ASKERS = 4, GOES_ON = 0, ENDED = 1, LOST = 2 };

// MARK: Keys

static NSDictionary *item_of(NSString *name) {
    return @{ (id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: @"dev.blouncher.app", (id)kSecAttrAccount: name };
}

NSString *secret(NSString *name) {
    // Only so that tests need no Keychain.
    const char *given = getenv([NSString stringWithFormat:@"BLOUNCHER_KEY_%@", name.uppercaseString].UTF8String);
    if (given) return @(given);
    NSMutableDictionary *ask = [item_of(name) mutableCopy];
    ask[(id)kSecReturnData] = @YES;
    CFTypeRef found = NULL;
    if (SecItemCopyMatching((CFDictionaryRef)ask, &found) != errSecSuccess) return nil;
    return [[NSString alloc] initWithData:CFBridgingRelease(found) encoding:NSUTF8StringEncoding];
}

bool keep_secret(NSString *name, NSString *value) {
    SecItemDelete((CFDictionaryRef)item_of(name));
    if (!value.length) return true;
    NSMutableDictionary *item = [item_of(name) mutableCopy];
    item[(id)kSecValueData] = [value dataUsingEncoding:NSUTF8StringEncoding];
    item[(id)kSecAttrLabel] = [@"Blouncher: " stringByAppendingString:name];
    return SecItemAdd((CFDictionaryRef)item, NULL) == errSecSuccess;
}

bool has_secret(NSString *name) {
    return getenv([NSString stringWithFormat:@"BLOUNCHER_KEY_%@", name.uppercaseString].UTF8String) || SecItemCopyMatching((CFDictionaryRef)item_of(name), NULL) == errSecSuccess;
}

// MARK: What has come

/// One tool or one request at a time, and what it has said that nobody has taken yet.
@interface Asked : NSObject
/// Every one has a number, so a dropped one can't speak.
@property uint64_t number, over;
@property NSMutableData *come;
@property NSTask *tool;
@property NSFileHandle *tool_in;
@property NSURLSessionTask *task;
@end

@implementation Asked
- (void)take:(NSData *)data {
    if (!self.come) self.come = [NSMutableData new];
    [self.come appendData:data];
    choose_code(CODE_ANSWER);
}
- (void)end:(uint64_t)how {
    self.over = how;
    choose_code(CODE_ANSWER);
}
@end

static Asked *asked(uint64_t who) {
    static Asked *all[ASKERS];
    who = MIN(who, ASKERS - 1);
    if (!all[who]) all[who] = [Asked new];
    return all[who];
}

uint64_t ask_size(uint64_t who) { return asked(who).come.length; }

/// Moves what has come to `out`.
void ask_take(uint64_t who, uint8_t *out, size_t len) {
    Asked *of = asked(who);
    [of.come getBytes:out length:MIN(len, of.come.length)];
    of.come = nil;
}

/// Whether the answer has ended and how. Says so once, after everything has been taken.
uint64_t ask_over(uint64_t who) {
    Asked *of = asked(who);
    if (of.come.length) return GOES_ON;
    uint64_t how = of.over;
    of.over = GOES_ON;
    return how;
}

/// Stops it. What it still has to say is lost.
void ask_drop(uint64_t who) {
    @autoreleasepool {
        Asked *of = asked(who);
        of.number++;
        of.over = GOES_ON;
        of.come = nil;
        [of.task cancel];
        of.task = nil;
        of.tool.terminationHandler = nil;
        if ([of.tool.standardOutput isKindOfClass:NSPipe.class]) ((NSPipe *)of.tool.standardOutput).fileHandleForReading.readabilityHandler = nil;
        if (of.tool.running) [of.tool terminate];
        of.tool = nil;
        of.tool_in = nil;
    }
}

/// Sends CODE_ANSWER after a while, to look whether anything has come.
void ask_wake(double seconds) {
    if (seconds <= 0) { choose_code(CODE_ANSWER); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ choose_code(CODE_ANSWER); });
}

// MARK: Claude by API key

@interface Api : NSObject <NSURLSessionDataDelegate>
@end

@implementation Api
static Asked *whose(NSURLSessionTask *task) {
    for (uint64_t who = 0; who < ASKERS; who++) if (asked(who).task == task) return asked(who);
    return nil;
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session;
    [whose(task) take:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session;
    [whose(task) end:error ? LOST : ENDED];
}
@end

static NSURLSession *api(void) {
    static NSURLSession *session;
    if (!session) session = private_session([Api new], NSOperationQueue.mainQueue);
    return session;
}

/// Opens the connection to the server of `url`, so that the request needn't wait for it.
void ask_connect(const uint8_t *url, size_t len) {
    @autoreleasepool { [[api() dataTaskWithURL:[NSURL URLWithString:@"/" relativeToURL:[NSURL URLWithString:text(url, len)]].absoluteURL] resume]; }
}

/// Sends `body` with the key of Claude. Returns 0 when there is no key.
uint64_t ask_post(uint64_t who, const uint8_t *url, size_t url_len, const uint8_t *body, size_t body_len) {
    @autoreleasepool {
        NSString *key = secret(@"anthropic");
        if (!key) return 0;
        NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:text(url, url_len)]];
        ask.HTTPMethod = @"POST";
        [ask setValue:key forHTTPHeaderField:@"x-api-key"];
        [ask setValue:CLAUDE_VERSION forHTTPHeaderField:@"anthropic-version"];
        [ask setValue:@"application/json" forHTTPHeaderField:@"content-type"];
        ask.HTTPBody = [NSData dataWithBytes:body length:body_len];
        asked(who).task = [api() dataTaskWithRequest:ask];
        [asked(who).task resume];
        return 1;
    }
}

// MARK: The command line tools

/// Runs the tool at `path` in `folder`. Each of `words` ends with a zero. `more` is one more variable for it, like "NAME=value", or empty.
/// What a `mute` one says is dropped, and only its end is told. Returns 1 when it has started.
uint64_t ask_run(uint64_t who, const uint8_t *path_bytes, size_t path_len, const uint8_t *words, size_t words_len, const uint8_t *folder_bytes, size_t folder_len, const uint8_t *more, size_t more_len, uint64_t mute) {
    @autoreleasepool {
        NSString *path = text(path_bytes, path_len), *folder = text(folder_bytes, folder_len);
        NSTask *tool = [NSTask new];
        tool.executableURL = [NSURL fileURLWithPath:path];
        NSMutableArray<NSString *> *arguments = [[text(words, words_len) componentsSeparatedByString:@"\0"] mutableCopy];
        [arguments removeLastObject];
        tool.arguments = arguments;
        // A key in the environment would be billed instead of the subscription, so only these pass.
        NSMutableDictionary *around = [NSMutableDictionary new];
        for (NSString *name in @[@"HOME", @"USER", @"LOGNAME", @"TMPDIR", @"LANG", @"SHELL", @"CODEX_HOME"]) around[name] = NSProcessInfo.processInfo.environment[name];
        around[@"PATH"] = [NSString stringWithFormat:@"%@:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", path.stringByDeletingLastPathComponent];
        NSArray<NSString *> *one = [text(more, more_len) componentsSeparatedByString:@"="];
        if (one.count == 2) around[one[0]] = one[1];
        tool.environment = around;
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        tool.currentDirectoryURL = [NSURL fileURLWithPath:folder];
        tool.standardInput = [NSPipe pipe];
        tool.standardError = NSFileHandle.fileHandleWithNullDevice;
        Asked *of = asked(who);
        uint64_t number = of.number;
        void (^take)(NSData *) = ^(NSData *data) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (number != of.number) return;
                if (data.length) [of take:data]; else [of end:ENDED];
            });
        };
        if (mute) {
            tool.standardOutput = NSFileHandle.fileHandleWithNullDevice;
            tool.terminationHandler = ^(NSTask *done) { (void)done; take(nil); };
        } else {
            NSPipe *out = [NSPipe pipe];
            tool.standardOutput = out;
            out.fileHandleForReading.readabilityHandler = ^(NSFileHandle *from) {
                NSData *data = from.availableData;
                if (!data.length) from.readabilityHandler = nil;
                take(data);
            };
        }
        if (![tool launchAndReturnError:nil]) return 0;
        of.tool = tool;
        of.tool_in = ((NSPipe *)tool.standardInput).fileHandleForWriting;
        // Writing to a tool that has died must be an error, not the end of this app.
        fcntl(of.tool_in.fileDescriptor, F_SETNOSIGPIPE, 1);
        return 1;
    }
}

/// Tells the tool something. Returns 0 when it has died.
uint64_t ask_write(uint64_t who, const uint8_t *bytes, size_t len) {
    @autoreleasepool { return [asked(who).tool_in writeData:[NSData dataWithBytes:bytes length:len] error:nil]; }
}

/// Nothing more will be told to the tool.
void ask_close(uint64_t who) { @autoreleasepool { [asked(who).tool_in closeAndReturnError:nil]; } }
