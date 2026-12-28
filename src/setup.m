// What the settings screen asks macOS: permissions, starting at login, and whether an access key is good.
#import <AVFAudio/AVFAudio.h>
#import <ServiceManagement/ServiceManagement.h>
#include "mac.h"
#include <dlfcn.h>
#include <fcntl.h>
#include "power.h"

// Matched in prefs.blood. MAY_SOME is for some apps only.
enum { MAY_NOT = 0, MAY = 1, MAY_WAITS = 2, MAY_NO_USE = 3, MAY_SOME = 4 };
enum { FACT_MIC = 0, FACT_ACCESS = 1, FACT_LID = 2, FACT_LOGIN = 3 };

static uint64_t service_state(SMAppService *service) {
    if (service.status == SMAppServiceStatusEnabled) return MAY;
    return service.status == SMAppServiceStatusRequiresApproval ? MAY_WAITS : MAY_NOT;
}

static SMAppService *lid_service(void) { return [SMAppService daemonServiceWithPlistName:@LID_SERVICE ".plist"]; }

/// The settings window, while it is open.
static NSWindow *settings_window(void) {
    for (NSWindow *each in NSApp.windows) if (![each isKindOfClass:NSPanel.class] && each.styleMask & NSWindowStyleMaskTitled && each.visible) return each;
    return nil;
}

/// Since macOS 27.3 the user can allow this for some apps only, and AXIsProcessTrusted is true even for one.
/// The options that ask about certain apps are looked up by name, for the SDK of the build may be older.
static NSString *option(const char *name) {
    CFStringRef *found = dlsym(RTLD_DEFAULT, name);
    return found ? (__bridge NSString *)*found : nil;
}

bool may_control(NSString *app) {
    if (!AXIsProcessTrusted()) return false;
    NSString *all = option("kAXTrustedCheckTargetAllApplications"), *one = option("kAXTrustedCheckOptionTargetBundleIdentifier");
    if (!all || !one || AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ all: @YES })) return true;
    return app && AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ one: app });
}

uint64_t setup_fact(uint64_t fact) {
    @autoreleasepool {
        switch (fact) {
            case FACT_MIC: return AVAudioApplication.sharedInstance.recordPermission == AVAudioApplicationRecordPermissionGranted ? MAY : MAY_NOT;
            case FACT_ACCESS: {
                uint64_t state = may_control(nil) ? MAY : AXIsProcessTrusted() ? MAY_SOME : MAY_NOT;
                // The steps have been followed, so their window no longer has to stay above everything.
                if (state != MAY_NOT) settings_window().level = NSNormalWindowLevel;
                return state;
            }
            case FACT_LID: return power_has_lid() ? service_state(lid_service()) : MAY_NO_USE;
            case FACT_LOGIN: return service_state(SMAppService.mainAppService);
        }
        return MAY_NOT;
    }
}

static void open_pane(NSString *anchor) {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:anchor]]];
}

/// Puts the window with the steps beside System Settings, once that is there, and keeps it in view while the user follows them.
static void stay_beside(int tries) {
    NSWindow *ours = settings_window();
    if (!ours || !tries) return;
    ours.level = NSFloatingWindowLevel;
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *each in all) {
        pid_t pid = [each[(id)kCGWindowOwnerPID] intValue];
        CGRect theirs;
        if ([each[(id)kCGWindowLayer] intValue] || ![[NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier isEqual:@"com.apple.systempreferences"]) continue;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)each[(id)kCGWindowBounds], &theirs) || theirs.size.height < 300) continue;
        // Quartz counts from the top of the first screen, AppKit from its bottom.
        CGFloat top = NSMaxY(NSScreen.screens[0].frame) - theirs.origin.y;
        NSScreen *screen = NSScreen.mainScreen;
        for (NSScreen *one in NSScreen.screens) if (NSPointInRect(NSMakePoint(CGRectGetMidX(theirs), top - 100), one.frame)) screen = one;
        NSRect room = screen.visibleFrame, frame = ours.frame;
        CGFloat left = CGRectGetMinX(theirs) - NSMinX(room), right = NSMaxX(room) - CGRectGetMaxX(theirs);
        frame.origin.x = right >= left ? MIN(CGRectGetMaxX(theirs) + 12, NSMaxX(room) - NSWidth(frame)) : MAX(CGRectGetMinX(theirs) - 12 - NSWidth(frame), NSMinX(room));
        frame.origin.y = MAX(NSMinY(room), MIN(top, NSMaxY(room)) - NSHeight(frame));
        [ours setFrame:frame display:YES animate:YES];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ stay_beside(tries - 1); });
}

/// Names from the Privacy pane of System Settings, in the language macOS shows it in: the pane, choosing apps, choosing all,
/// and the button that allows it. Nothing before macOS 27.3, which has only a list with switches.
uint64_t setup_steps(void) {
    @autoreleasepool {
        if (!option("kAXTrustedCheckTargetAllApplications")) return reply(@"");
        NSDictionary *all = [NSDictionary dictionaryWithContentsOfFile:@"/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable"];
        NSString *language = [NSBundle preferredLocalizationsFromArray:all.allKeys ?: @[] forPreferences:NSLocale.preferredLanguages].firstObject;
        NSArray<NSString *> *plain = @[@"System & App Protection Override", @"Choose Apps", @"Override System Protections", @"Allow System & App Protection Override"];
        NSArray<NSString *> *keys = @[@"ACCESSIBILITY", @"ACCESSIBILITY_ADD_CHOOSE_APPS", @"ACCESSIBILITY_ADD_BYPASS", @"ACCESSIBILITY_BYPASS_ALLOW"];
        NSMutableArray<NSString *> *out = [NSMutableArray new];
        for (NSUInteger i = 0; i < keys.count; i++) {
            id found = [all[language] isKindOfClass:NSDictionary.class] ? all[language][keys[i]] : nil;
            [out addObject:[found isKindOfClass:NSString.class] ? found : plain[i]];
        }
        return reply([out componentsJoinedByString:@"\n"]);
    }
}

void setup_reveal(void) { @autoreleasepool { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[NSBundle.mainBundle.bundleURL]]; } }

void setup_language(uint64_t language) { g_language = language; }

/// Brings the settings window to the front, as soon as the ui package has opened it.
void setup_front(void) {
    static void (^look)(int);
    look = ^(int tries) {
        NSWindow *ours = settings_window();
        if (!ours) { if (tries) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ look(tries - 1); }); return; }
        [NSApp activateIgnoringOtherApps:YES];
        [ours makeKeyAndOrderFront:nil];
    };
    look(50);
}

/// Asks the user for a permission the way macOS wants it, or takes them to where it is given or taken back.
void setup_ask(uint64_t fact) {
    @autoreleasepool {
        if (fact == FACT_MIC) {
            if (AVAudioApplication.sharedInstance.recordPermission != AVAudioApplicationRecordPermissionUndetermined) { open_pane(@"Privacy_Microphone"); return; }
            [AVAudioApplication requestRecordPermissionWithCompletionHandler:^(BOOL granted) { (void)granted; choose_code(CODE_SETUP); }];
        } else if (fact == FACT_ACCESS) {
            open_pane(@"Privacy_Accessibility");
            if (!AXIsProcessTrusted()) stay_beside(20);
        } else if (fact == FACT_LID) {
            SMAppService *service = lid_service();
            if (service.status != SMAppServiceStatusEnabled) [service registerAndReturnError:nil];
            [SMAppService openSystemSettingsLoginItems];
        }
    }
}

/// Starts the app at login or not. Returns whether it is so now.
uint64_t setup_login(uint64_t on) {
    @autoreleasepool {
        NSError *error = nil;
        SMAppService *app = SMAppService.mainAppService;
        if (on) [app registerAndReturnError:&error]; else [app unregisterAndReturnError:&error];
        if (error) fprintf(stderr, "blouncher: start at login: %s\n", error.localizedDescription.UTF8String);
        if (app.status == SMAppServiceStatusRequiresApproval) [SMAppService openSystemSettingsLoginItems];
        return service_state(app);
    }
}

// MARK: The settings file

static NSString *g_file;
static dispatch_source_t g_watch[2];
static uint64_t g_changes;

static void watch_file(void);

/// Tells of a change once it is over: an editor may empty the file, fill it and rename it.
static void file_changed(void) {
    uint64_t mine = ++g_changes;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (mine != g_changes) return;
        // There may be a new file under the name.
        watch_file();
        choose_code(CODE_CONFIG);
    });
}

/// Watches the file, which can be written in place, and its folder, where another can take its name.
static void watch_file(void) {
    for (int i = 0; i < 2; i++) {
        if (g_watch[i]) dispatch_source_cancel(g_watch[i]);
        g_watch[i] = nil;
        int file = open((i ? g_file.stringByDeletingLastPathComponent : g_file).fileSystemRepresentation, O_EVTONLY | O_CLOEXEC);
        if (file < 0) continue;
        g_watch[i] = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)file, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME, dispatch_get_main_queue());
        dispatch_source_set_event_handler(g_watch[i], ^{ file_changed(); });
        dispatch_source_set_cancel_handler(g_watch[i], ^{ close(file); });
        dispatch_activate(g_watch[i]);
    }
}

/// CODE_CONFIG tells from now on that the file at this path may have changed.
void setup_watch(const uint8_t *bytes, size_t len) {
    @autoreleasepool { g_file = text(bytes, len); watch_file(); }
}

/// The path of the program itself, to be run with --check.
uint64_t setup_program(void) { @autoreleasepool { return reply(NSBundle.mainBundle.executablePath); } }

uint64_t setup_version(void) { @autoreleasepool { return reply(NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @""); } }

// MARK: Access keys

// Matched in prefs.blood.
enum { KEY_NONE = 0, KEY_KEPT = 1, KEY_CHECKING = 2, KEY_GOOD = 3, KEY_BAD = 4, KEY_UNSURE = 5 };

static NSMutableDictionary<NSString *, NSNumber *> *g_states;
/// Hashes of the keys kept since the start, so that what is still on the clipboard isn't offered again.
static NSMutableDictionary<NSString *, NSNumber *> *g_kept;
/// Where a key is tried. Tests have a server of their own.
NSString *g_soniox_check = @"https://api.soniox.com/v1/models", *g_claude_check = @"https://api.anthropic.com/v1/models";

/// What is known about the key kept under `name`. Only looks whether it is there, so the Keychain never asks anything.
uint64_t setup_key(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *name = text(bytes, len);
        if (!has_secret(name)) return KEY_NONE;
        return g_states[name] ? g_states[name].unsignedLongLongValue : KEY_KEPT;
    }
}

/// The key of this kind on the clipboard, or nothing. Whatever else is there stays unread by anyone.
uint64_t setup_key_offer(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *found = [clip_text() stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *shape = [text(bytes, len) isEqual:@"anthropic"] ? @"sk-ant-[A-Za-z0-9_-]{20,}" : @"(?!sk-)(?=.*[0-9])(?=.*[A-Za-z])[A-Za-z0-9_-]{32,}";
        bool fits = found.length < 400 && [[NSPredicate predicateWithFormat:@"SELF MATCHES %@", shape] evaluateWithObject:found];
        if (fits && [g_kept[text(bytes, len)] isEqual:@(found.hash)]) fits = false;
        return reply(fits ? found : @"");
    }
}

/// Asks the service whether it takes the key. That costs nothing. CODE_SETUP tells that the answer is there.
void setup_check_key(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *name = text(bytes, len), *key = secret(name);
        if (!g_states) g_states = [NSMutableDictionary new];
        if (!key) return;
        bool claude = [name isEqual:@"anthropic"];
        NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:claude ? g_claude_check : g_soniox_check]];
        ask.timeoutInterval = 10;
        if (claude) { [ask setValue:key forHTTPHeaderField:@"x-api-key"]; [ask setValue:CLAUDE_VERSION forHTTPHeaderField:@"anthropic-version"]; }
        else [ask setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
        g_states[name] = @(KEY_CHECKING);
        NSURLSession *session = private_session(nil, NSOperationQueue.mainQueue);
        [[session dataTaskWithRequest:ask completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            (void)data;
            // A newer key may have been kept meanwhile.
            if (![secret(name) isEqual:key]) return;
            NSInteger status = error ? 0 : ((NSHTTPURLResponse *)response).statusCode;
            g_states[name] = @(status == 200 ? KEY_GOOD : status == 401 || status == 403 ? KEY_BAD : KEY_UNSURE);
            choose_code(CODE_SETUP);
        }] resume];
        [session finishTasksAndInvalidate];
    }
}

/// Keeps the key in the Keychain, or forgets it when empty. Returns 1 on success.
uint64_t setup_keep_key(const uint8_t *bytes, size_t len, const uint8_t *key, size_t key_len) {
    @autoreleasepool {
        NSString *name = text(bytes, len);
        NSString *value = text(key, key_len);
        [g_states removeObjectForKey:name];
        if (!g_kept) g_kept = [NSMutableDictionary new];
        g_kept[name] = value.length ? @(value.hash) : nil;
        return keep_secret(name, value);
    }
}

/// Opens the page where the service gives keys out, or where Codex is to be had.
void setup_key_site(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *name = text(bytes, len);
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[name isEqual:@"codex"] ? @"https://chatgpt.com/download" : [name isEqual:@"anthropic"] ? @"https://platform.claude.com/settings/keys" : @"https://console.soniox.com"]];
    }
}
