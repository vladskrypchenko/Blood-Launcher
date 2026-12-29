// Newer versions: looking for one on GitHub, fetching it, and putting it in the place of the running app.
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#include <spawn.h>
#include "mac.h"

// Matched in update.blood.
enum { UPDATE_NONE = 0, UPDATE_FOUND = 1, UPDATE_LOADING = 2, UPDATE_PLACING = 3, UPDATE_READY = 4, UPDATE_FAILED = 5 };

/// Not more often than this, in seconds, and sooner when GitHub couldn't be reached.
static const NSTimeInterval LOOK_EVERY = 6 * 3600, LOOK_AGAIN = 600;
extern char **environ;

// Everything here belongs to the main thread.
static uint64_t g_state, g_percent;
static NSString *g_version, *g_sha256, *g_why;
static NSDate *g_look_after;

/// Where releases are. A folder of a test can stand in for GitHub; what comes from it still has to be signed by us.
static NSString *releases(void) { return NSProcessInfo.processInfo.environment[@"BLOUNCHER_RELEASES"] ?: @"https://github.com/vladskrypchenko/Blood-Launcher/releases"; }

static NSURL *asset(NSString *version) { return [NSURL URLWithString:[NSString stringWithFormat:@"%@/download/v%@/Blouncher-%@-arm64.zip", releases(), version, version]]; }

static NSString *running_version(void) { return NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @""; }

static void turn(uint64_t state, NSString *why) {
    g_state = state;
    g_why = why;
    choose_code(CODE_UPDATE);
}

static void failed(NSString *why) { dispatch_async(dispatch_get_main_queue(), ^{ turn(UPDATE_FAILED, why); }); }

/// The newest version and the SHA-256 of its archive, out of the list of checksums that every release has.
static bool read_sums(NSString *sums, NSString **version, NSString **sha256) {
    NSRegularExpression *line = [NSRegularExpression regularExpressionWithPattern:@"^([0-9a-f]{64}) [ *]Blouncher-([0-9]{1,4}\\.[0-9]{1,4}\\.[0-9]{1,4})-arm64\\.zip$" options:NSRegularExpressionAnchorsMatchLines error:nil];
    NSTextCheckingResult *found = sums ? [line firstMatchInString:sums options:0 range:NSMakeRange(0, sums.length)] : nil;
    if (!found) return false;
    *sha256 = [sums substringWithRange:[found rangeAtIndex:1]];
    *version = [sums substringWithRange:[found rangeAtIndex:2]];
    return true;
}

/// Asks for the newest version, unless that was done lately. CODE_UPDATE tells when there is a newer one.
void update_look(void) {
    @autoreleasepool {
        if (g_state != UPDATE_NONE && g_state != UPDATE_FOUND) return;
        if (g_look_after.timeIntervalSinceNow > 0) return;
        g_look_after = [NSDate dateWithTimeIntervalSinceNow:LOOK_AGAIN];
        NSURLSession *session = private_session(nil, NSOperationQueue.mainQueue);
        NSURL *sums = [NSURL URLWithString:[releases() stringByAppendingString:@"/latest/download/SHA256SUMS"]];
        [[session dataTaskWithURL:sums completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSString *version = nil, *sha256 = nil;
            bool here = !error && (![response isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse *)response).statusCode == 200);
            if (!here || !read_sums([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding], &version, &sha256)) return;
            g_look_after = [NSDate dateWithTimeIntervalSinceNow:LOOK_EVERY];
            if (g_state != UPDATE_NONE && g_state != UPDATE_FOUND) return;
            if ([version compare:running_version() options:NSNumericSearch] != NSOrderedDescending) return;
            g_version = version;
            g_sha256 = sha256;
            turn(UPDATE_FOUND, nil);
        }] resume];
        [session finishTasksAndInvalidate];
    }
}

uint64_t update_state(void) { return g_state; }
uint64_t update_percent(void) { return g_percent; }
uint64_t update_version(void) { @autoreleasepool { return reply(g_version ?: @""); } }
uint64_t update_why(void) { @autoreleasepool { return reply(g_why ?: @""); } }

// MARK: Putting it in place

/// What a new version has to be signed with: our identifier, by the team that signed this one. Nothing for a build signed ad hoc.
static SecRequirementRef ours(void) {
    SecCodeRef code = NULL;
    SecStaticCodeRef file = NULL;
    CFDictionaryRef facts = NULL;
    SecRequirementRef out = NULL;
    if (SecCodeCopySelf(kSecCSDefaultFlags, &code) == errSecSuccess && SecCodeCopyStaticCode(code, kSecCSDefaultFlags, &file) == errSecSuccess
        && SecCodeCopySigningInformation(file, kSecCSSigningInformation, &facts) == errSecSuccess) {
        NSString *team = ((__bridge NSDictionary *)facts)[(id)kSecCodeInfoTeamIdentifier], *name = NSBundle.mainBundle.bundleIdentifier;
        NSString *rule = [NSString stringWithFormat:@"anchor apple generic and identifier \"%@\" and certificate leaf[subject.OU] = \"%@\"", name, team];
        if (team.length && name.length) SecRequirementCreateWithString((__bridge CFStringRef)rule, kSecCSDefaultFlags, &out);
    }
    if (facts) CFRelease(facts);
    if (file) CFRelease(file);
    if (code) CFRelease(code);
    return out;
}

/// Whether the app at `at` is whole and signed as `rule` says.
static bool is_signed(NSURL *at, SecRequirementRef rule) {
    SecStaticCodeRef file = NULL;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)at, kSecCSDefaultFlags, &file) != errSecSuccess) return false;
    OSStatus status = SecStaticCodeCheckValidity(file, kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures, rule);
    CFRelease(file);
    return status == errSecSuccess;
}

static NSString *sha256_of(NSData *data) {
    uint8_t sum[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, sum);
    NSMutableString *out = [NSMutableString new];
    for (size_t i = 0; i < sizeof(sum); i++) [out appendFormat:@"%02x", sum[i]];
    return out;
}

static NSString *damaged(void) { return say(@"The update came damaged. Nothing was changed", @"Оновлення завантажилося з помилкою. Нічого не змінено", @"Обновление скачалось с ошибкой. Ничего не изменилось"); }

/// Unpacks the archive beside the app, checks it and swaps the two. Returns why not, or nil.
static NSString *place(NSURL *archive, NSString *version, NSString *sha256) {
    NSURL *app = NSBundle.mainBundle.bundleURL;
    NSFileManager *files = NSFileManager.defaultManager;
    if (![sha256_of([NSData dataWithContentsOfURL:archive]) isEqual:sha256]) return damaged();
    NSURL *room = [files URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:app create:YES error:nil];
    if (!room) return say(@"There is no room for the update", @"Для оновлення бракує місця", @"Для обновления не хватает места");
    NSTask *unpack = [NSTask new];
    unpack.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ditto"];
    unpack.arguments = @[@"-x", @"-k", archive.path, room.path];
    NSString *why = nil;
    if ([unpack launchAndReturnError:nil]) [unpack waitUntilExit];
    NSURL *fresh = [room URLByAppendingPathComponent:@"Blouncher.app"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[fresh URLByAppendingPathComponent:@"Contents/Info.plist"]];
    SecRequirementRef rule = ours();
    // The version too, or an old release could be passed off as a new one.
    if (!rule || !is_signed(fresh, rule) || ![info[@"CFBundleShortVersionString"] isEqual:version]) why = damaged();
    NSError *error = nil;
    if (!why && ![files replaceItemAtURL:app withItemAtURL:fresh backupItemName:nil options:NSFileManagerItemReplacementUsingNewMetadataOnly resultingItemURL:nil error:&error]) {
        fprintf(stderr, "blouncher: update: %s\n", error.localizedDescription.UTF8String);
        why = say(@"macOS did not let the app be replaced", @"macOS не дала замінити програму", @"macOS не дала заменить приложение");
    }
    if (rule) CFRelease(rule);
    [files removeItemAtURL:room error:nil];
    return why;
}

/// Opens the app again as soon as this process is gone. The new one says that it is new.
static void open_after(void) {
    NSMutableArray<NSString *> *words = [@[@"/bin/sh", @"-c", @"while /bin/kill -0 $0 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open -n \"$@\"", @(getpid()).stringValue] mutableCopy];
    // What sets a copy for tests apart has to stay with it.
    NSDictionary<NSString *, NSString *> *all = NSProcessInfo.processInfo.environment;
    for (NSString *name in all) if ([name hasPrefix:@"BLOUNCHER_"]) [words addObjectsFromArray:@[@"--env", [NSString stringWithFormat:@"%@=%@", name, all[name]]]];
    [words addObjectsFromArray:@[NSBundle.mainBundle.bundlePath, @"--args", @"--updated"]];
    char *args[words.count + 1];
    for (NSUInteger i = 0; i < words.count; i++) args[i] = (char *)words[i].fileSystemRepresentation;
    args[words.count] = NULL;
    pid_t pid;
    posix_spawn(&pid, args[0], NULL, NULL, args, environ);
}

@interface Update : NSObject <NSURLSessionDownloadDelegate>
@end

@implementation Update
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)more totalBytesWritten:(int64_t)done totalBytesExpectedToWrite:(int64_t)all {
    (void)session; (void)task; (void)more;
    uint64_t percent = all > 0 ? (uint64_t)MIN(100, done * 100 / all) : 0;
    dispatch_async(dispatch_get_main_queue(), ^{ if (g_state == UPDATE_LOADING && percent != g_percent) { g_percent = percent; choose_code(CODE_UPDATE); } });
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)at {
    (void)session;
    if ([task.response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)task.response).statusCode != 200) { failed(damaged()); return; }
    __block NSString *version, *sha256;
    dispatch_sync(dispatch_get_main_queue(), ^{ version = g_version; sha256 = g_sha256; turn(UPDATE_PLACING, nil); });
    // The file goes away when this returns, so the work is done here. The queue is the session's own.
    NSString *why = place(at, version, sha256);
    if (why) failed(why);
    else dispatch_async(dispatch_get_main_queue(), ^{ open_after(); turn(UPDATE_READY, nil); });
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session; (void)task;
    if (error) failed(say(@"The update was not downloaded. Check the internet", @"Оновлення не завантажилося. Перевір інтернет", @"Обновление не скачалось. Проверь интернет"));
}
@end

/// Fetches the version that was found and puts it in place. At UPDATE_READY the app has only to quit.
/// Where it can't replace itself, it opens the page with the download. Returns whether it stays here.
uint64_t update_start(void) {
    @autoreleasepool {
        if (g_state != UPDATE_FOUND && g_state != UPDATE_FAILED) return 1;
        NSString *app = NSBundle.mainBundle.bundlePath;
        NSFileManager *files = NSFileManager.defaultManager;
        SecRequirementRef rule = ours();
        bool can = rule && [files isWritableFileAtPath:app] && [files isWritableFileAtPath:app.stringByDeletingLastPathComponent];
        if (rule) CFRelease(rule);
        if (!can) { [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[releases() stringByAppendingString:@"/latest"]]]; return 0; }
        g_percent = 0;
        turn(UPDATE_LOADING, nil);
        NSURLSession *session = private_session([Update new], nil);
        [[session downloadTaskWithURL:asset(g_version)] resume];
        [session finishTasksAndInvalidate];
        return 1;
    }
}
