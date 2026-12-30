// What macOS itself can be told to do: sound, players, Wi-Fi, the look, locking and sleeping, disks, the Trash, other apps, ending the session. And removing an app.
// Everything runs on the main thread but what may take long. Blood hears of the end of that through the pipe.
#import <AppKit/AppKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#include <dlfcn.h>
#include <fts.h>
#include <signal.h>
#include <sys/stat.h>
#include "mac.h"

// Matched in system.blood, where they are the places in the table.
enum { VOLUME_TO, MUTE, PLAY, NEXT, PREVIOUS, WIFI, LOOK, LOCK, DISPLAY_OFF, SAVER, SLEEP, TRASH, EJECT, HIDE, QUIT_ALL, RESTART, SHUT_DOWN, LOG_OUT, REMOVE = 100 };
// How it went, matched in system.blood. NO_RIGHT is for keys of ours, NO_WORD for telling another app.
enum { FAILED, DONE, NOW_ON, NOW_OFF, NO_RIGHT, NO_WORD, STILL_OPEN };

static uint64_t g_what, g_how;

static void tell(uint64_t what, uint64_t how) {
    dispatch_async(dispatch_get_main_queue(), ^{ g_what = what; g_how = how; choose_code(CODE_SYSTEM); });
}

/// How the last long one went. `what` becomes which it was.
uint64_t sys_outcome(uint64_t *what) { *what = g_what; return g_how; }

// MARK: Sound

static AudioObjectPropertyAddress of_output(AudioObjectPropertySelector what) { return (AudioObjectPropertyAddress){ what, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain }; }

static AudioDeviceID output_device(void) {
    AudioObjectPropertyAddress which = { kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioDeviceID device = 0;
    UInt32 size = sizeof(device);
    return AudioObjectGetPropertyData(kAudioObjectSystemObject, &which, 0, NULL, &size, &device) == noErr ? device : 0;
}

static bool is_muted(AudioDeviceID device) {
    AudioObjectPropertyAddress mute = of_output(kAudioDevicePropertyMute);
    UInt32 on = 0, size = sizeof(on);
    return AudioObjectGetPropertyData(device, &mute, 0, NULL, &size, &on) == noErr && on;
}

static bool set_muted(AudioDeviceID device, UInt32 on) {
    AudioObjectPropertyAddress mute = of_output(kAudioDevicePropertyMute);
    return AudioObjectSetPropertyData(device, &mute, 0, NULL, sizeof(on), &on) == noErr;
}

/// The volume in percent, 0 when muted, or 101 when the output has none, as a display often hasn't.
uint64_t sys_volume(void) {
    AudioDeviceID device = output_device();
    AudioObjectPropertyAddress volume = of_output(kAudioHardwareServiceDeviceProperty_VirtualMainVolume);
    Float32 now = 0;
    UInt32 size = sizeof(now);
    if (!device || AudioObjectGetPropertyData(device, &volume, 0, NULL, &size, &now) != noErr) return 101;
    return is_muted(device) ? 0 : (uint64_t)lroundf(now * 100);
}

uint64_t sys_set_volume(uint64_t percent) {
    AudioDeviceID device = output_device();
    AudioObjectPropertyAddress volume = of_output(kAudioHardwareServiceDeviceProperty_VirtualMainVolume);
    Float32 to = MIN(percent, 100) / 100.0f;
    if (!device || AudioObjectSetPropertyData(device, &volume, 0, NULL, sizeof(to), &to) != noErr) return FAILED;
    if (percent && is_muted(device)) set_muted(device, 0);
    return DONE;
}

static uint64_t mute(void) {
    AudioDeviceID device = output_device();
    if (!device) return FAILED;
    bool on = !is_muted(device);
    return set_muted(device, on) ? (on ? NOW_OFF : NOW_ON) : FAILED;
}

/// Presses a key for players, which goes to whichever plays, as from the keyboard.
static uint64_t press_media(int key) {
    if (!AXIsProcessTrusted()) return NO_RIGHT;
    for (int phase = 0xa; phase <= 0xb; phase++) {
        NSEvent *event = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint modifierFlags:(NSEventModifierFlags)(phase << 8) timestamp:0 windowNumber:0 context:nil
                                             subtype:NX_SUBTYPE_AUX_CONTROL_BUTTONS data1:(key << 16) | (phase << 8) data2:-1];
        CGEventPost(kCGHIDEventTap, event.CGEvent);
    }
    return DONE;
}

// MARK: Wi-Fi, the look, the screen

/// A message to a class of a framework that is loaded only now.
@protocol WiFi
+ (id<WiFi>)sharedWiFiClient;
- (id<WiFi>)interface;
- (BOOL)powerOn;
- (BOOL)setPower:(BOOL)on error:(NSError **)error;
@end

static uint64_t switch_wifi(void) {
    if (!dlopen("/System/Library/Frameworks/CoreWLAN.framework/CoreWLAN", RTLD_LAZY)) return FAILED;
    id<WiFi> card = [(Class<WiFi>)NSClassFromString(@"CWWiFiClient") sharedWiFiClient].interface;
    if (!card) return FAILED;
    bool on = !card.powerOn;
    NSError *error = nil;
    if (![card setPower:on error:&error]) { fprintf(stderr, "blouncher: Wi-Fi: %s\n", error.localizedDescription.UTF8String); return FAILED; }
    return on ? NOW_ON : NOW_OFF;
}

/// macOS has no public way that doesn't go through another app.
static uint64_t switch_look(void) {
    bool (*is_dark)(void) = dlsym(RTLD_DEFAULT, "SLSGetAppearanceThemeLegacy");
    void (*set_dark)(bool) = dlsym(RTLD_DEFAULT, "SLSSetAppearanceThemeLegacy");
    if (!is_dark || !set_dark) return FAILED;
    bool on = !is_dark();
    set_dark(on);
    return on ? NOW_ON : NOW_OFF;
}

static uint64_t lock_screen(void) {
    void *login = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY);
    int (*lock)(void) = login ? dlsym(login, "SACLockScreenImmediate") : NULL;
    return lock && lock() == 0 ? DONE : FAILED;
}

/// Once the key that asked for it is up again, which would end it at once.
static uint64_t soon(void (^what)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), what);
    return DONE;
}

static void sleep_mac(void) {
    io_connect_t power = IOPMFindPowerManagement(MACH_PORT_NULL);
    if (!power) { tell(SLEEP, FAILED); return; }
    if (IOPMSleepSystem(power) != kIOReturnSuccess) tell(SLEEP, FAILED);
    IOServiceClose(power);
}

// MARK: Disks and other apps

/// Whether the user plugged it in or opened it as an image. Disks over the network and hidden ones are not meant.
static bool is_guest(NSURL *disk) {
    NSArray *asked = @[NSURLVolumeIsLocalKey, NSURLVolumeIsRootFileSystemKey, NSURLVolumeIsInternalKey, NSURLVolumeIsEjectableKey, NSURLVolumeIsRemovableKey];
    NSDictionary<NSURLResourceKey, NSNumber *> *facts = [disk resourceValuesForKeys:asked error:nil];
    if (!facts[NSURLVolumeIsLocalKey].boolValue || facts[NSURLVolumeIsRootFileSystemKey].boolValue) return false;
    NSNumber *internal = facts[NSURLVolumeIsInternalKey];
    return facts[NSURLVolumeIsEjectableKey].boolValue || facts[NSURLVolumeIsRemovableKey].boolValue || (internal && !internal.boolValue);
}

static uint64_t eject(NSArray<NSURL *> *disks) {
    uint64_t how = DONE;
    for (NSURL *disk in disks) {
        if (!is_guest(disk)) continue;
        NSError *error = nil;
        // Another part of the same disk may have taken this one along.
        if (![NSWorkspace.sharedWorkspace unmountAndEjectDeviceAtURL:disk error:&error] && [disk checkResourceIsReachableAndReturnError:nil]) {
            fprintf(stderr, "blouncher: %s: %s\n", disk.path.UTF8String, error.localizedDescription.UTF8String);
            how = FAILED;
        }
    }
    return how;
}

/// The apps with windows, but for this one and the Finder, which is always there.
static NSArray<NSRunningApplication *> *other_apps(void) {
    NSMutableArray *all = [NSMutableArray new];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications)
        if (app.activationPolicy == NSApplicationActivationPolicyRegular && app.processIdentifier != getpid() && ![app.bundleIdentifier isEqual:@"com.apple.finder"]) [all addObject:app];
    return all;
}

static uint64_t hide_others(void) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    for (NSRunningApplication *app in [other_apps() arrayByAddingObjectsFromArray:[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.finder"]])
        if (![app isEqual:front]) [app hide];
    return DONE;
}

/// Tells an app of macOS to do something, with `object` when that is not nil. The first time macOS asks the user whether it may.
static uint64_t ask_app(NSString *app, AEEventClass kind, AEEventID what, NSAppleEventDescriptor *object, bool waits) {
    NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:kind eventID:what targetDescriptor:[NSAppleEventDescriptor descriptorWithBundleIdentifier:app]
                                                                            returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    if (object) [event setParamDescriptor:object forKeyword:keyDirectObject];
    NSError *error = nil;
    NSAppleEventDescriptor *answer = [event sendEventWithOptions:waits ? NSAppleEventSendWaitForReply : NSAppleEventSendNoReply timeout:waits ? 600 : 5 error:&error];
    if (error.code == errAEEventNotPermitted) return NO_WORD;
    int32_t wrong = [answer paramDescriptorForKeyword:keyErrorNumber].int32Value;
    if (error || wrong) fprintf(stderr, "blouncher: %s: %ld %d\n", app.UTF8String, (long)error.code, wrong);
    return error || wrong ? FAILED : DONE;
}

/// Runs what may take long, and tells how it went when that has to be said.
static uint64_t later(uint64_t what, uint64_t (^work)(void)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool {
        uint64_t how = work();
        if (how != DONE || what == EJECT || what == TRASH || what == REMOVE) tell(what, how);
    } });
    return DONE;
}

static uint64_t ask_login(uint64_t what, AEEventID event) { return later(what, ^{ return ask_app(@"com.apple.loginwindow", kCoreEventClass, event, nil, false); }); }

uint64_t sys_run(uint64_t what) {
    @autoreleasepool {
        switch (what) {
            case MUTE: return mute();
            case PLAY: return press_media(NX_KEYTYPE_PLAY);
            case NEXT: return press_media(NX_KEYTYPE_NEXT);
            case PREVIOUS: return press_media(NX_KEYTYPE_PREVIOUS);
            case WIFI: return later(what, ^{ return switch_wifi(); });
            case LOOK: return switch_look();
            case LOCK: return lock_screen();
            case DISPLAY_OFF: return soon(^{ [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/pmset"] arguments:@[@"displaysleepnow"] error:nil terminationHandler:nil]; });
            case SAVER: return soon(^{ [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:@"/System/Library/CoreServices/ScreenSaverEngine.app"] configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:nil]; });
            case SLEEP: return soon(^{ sleep_mac(); });
            case TRASH: return later(what, ^{ return ask_app(@"com.apple.finder", 'fndr', 'empt', nil, true); });
            case EJECT: return later(what, ^{ return eject([NSFileManager.defaultManager mountedVolumeURLsIncludingResourceValuesForKeys:nil options:NSVolumeEnumerationSkipHiddenVolumes]); });
            case HIDE: return hide_others();
            case QUIT_ALL: for (NSRunningApplication *app in other_apps()) [app terminate]; return DONE;
            // macOS shows its own question before these.
            case RESTART: return ask_login(what, kAEShowRestartDialog);
            case SHUT_DOWN: return ask_login(what, kAEShowShutdownDialog);
            case LOG_OUT: return ask_login(what, kAELogOut);
        }
        return FAILED;
    }
}

/// Opens System Settings at the page with this identifier.
void sys_pane(const uint8_t *bytes, size_t len) {
    @autoreleasepool { [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[@"x-apple.systempreferences:" stringByAppendingString:text(bytes, len)]]]; }
}

// MARK: Removing an app

static NSString *without_links(NSString *path) { return path.stringByResolvingSymlinksInPath; }

static bool is_there(NSString *path) { struct stat s; return !lstat(path.fileSystemRepresentation, &s); }

/// The app at `path` when it runs, or with `helpers` what runs from inside of it.
static NSArray<NSRunningApplication *> *running(NSString *path, bool helpers) {
    NSString *whole = without_links(path), *inside = [whole stringByAppendingString:@"/"];
    NSMutableArray *all = [NSMutableArray new];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        NSString *from = without_links(app.bundleURL.path ?: @"");
        if (app.processIdentifier > 0 && app.processIdentifier != getpid() && (helpers ? [from hasPrefix:inside] : [from isEqual:whole])) [all addObject:app];
    }
    return all;
}

uint64_t sys_runs(const uint8_t *bytes, size_t len) { @autoreleasepool { return running(text(bytes, len), false).count > 0; } }

void sys_quit(uint64_t by_force, const uint8_t *bytes, size_t len) {
    @autoreleasepool { for (NSRunningApplication *app in running(text(bytes, len), false)) if (by_force) [app forceTerminate]; else [app terminate]; }
}

/// Another copy of the app with this identifier than the one at `path`, for clip_reply.
uint64_t sys_twin(const uint8_t *bytes, size_t len, const uint8_t *path_bytes, size_t path_len) {
    @autoreleasepool {
        NSString *path = without_links(text(path_bytes, path_len));
        for (NSURL *each in [NSWorkspace.sharedWorkspace URLsForApplicationsWithBundleIdentifier:text(bytes, len)]) {
            NSString *other = without_links(each.path);
            if (![other isEqual:path] && ![other containsString:@"/.Trash"] && is_there(other)) return reply(other);
        }
        return reply(nil);
    }
}

/// What a file or a folder takes on the disk. macOS asks the user before anyone looks into a container, so that stays unknown.
static int64_t size_of(NSString *path) {
    if ([path containsString:@"/Library/Containers/"]) return -1;
    char *roots[] = { (char *)path.fileSystemRepresentation, NULL };
    FTS *walk = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    if (!walk) return -1;
    int64_t all = 0;
    for (FTSENT *each; (each = fts_read(walk));) if (each->fts_info == FTS_F || each->fts_info == FTS_SL || each->fts_info == FTS_SLNONE) all += each->fts_statp->st_blocks * 512;
    fts_close(walk);
    return all;
}

static NSString *g_sizes;

/// Measures files, a path to a line. CODE_SIZES tells that sys_sizes has them.
void sys_measure(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSArray<NSString *> *paths = [text(bytes, len) componentsSeparatedByString:@"\n"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool {
            NSMutableString *out = [paths[0] mutableCopy];
            for (NSString *path in paths) [out appendFormat:@"\n%lld", size_of(path)];
            dispatch_async(dispatch_get_main_queue(), ^{ g_sizes = out; choose_code(CODE_SIZES); });
        } });
    }
}

/// The first of the paths measured, and then the size of each on a line, less than 0 when unknown.
uint64_t sys_sizes(void) { return reply(g_sizes); }

/// Whether all of them are gone within `seconds`.
static bool quits(NSArray<NSNumber *> *pids, double seconds) {
    for (double left = seconds; ; left -= 0.1) {
        bool any = false;
        for (NSNumber *pid in pids) any = any || !kill(pid.intValue, 0);
        if (!any) return true;
        if (left <= 0) return false;
        usleep(100000);
    }
}

/// The Finder does it, so that it asks for the password when it has to, and can put everything back.
static uint64_t throw_away(NSArray<NSString *> *paths) {
    NSAppleEventDescriptor *files = [NSAppleEventDescriptor listDescriptor];
    for (NSString *path in paths) if (is_there(path)) [files insertDescriptor:[NSAppleEventDescriptor descriptorWithFileURL:[NSURL fileURLWithPath:path]] atIndex:0];
    if (!files.numberOfItems) return DONE;
    uint64_t how = ask_app(@"com.apple.finder", kAECoreSuite, kAEDelete, files, true);
    if (how == NO_WORD) return how;
    for (NSString *path in paths) if (is_there(path)) { fprintf(stderr, "blouncher: still there: %s\n", path.UTF8String); how = FAILED; }
    return how;
}

/// Quits the app at `path` and moves `paths`, one to a line, to the Trash. sys_outcome tells how it went.
void sys_remove(const uint8_t *path_bytes, size_t path_len, const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *path = text(path_bytes, path_len);
        NSArray<NSString *> *paths = [text(bytes, len) componentsSeparatedByString:@"\n"];
        NSMutableArray *apps = [NSMutableArray new], *helpers = [NSMutableArray new];
        for (NSRunningApplication *app in running(path, false)) { [apps addObject:@(app.processIdentifier)]; [app terminate]; }
        for (NSRunningApplication *app in running(path, true)) [helpers addObject:@(app.processIdentifier)];
        later(REMOVE, ^{
            // It may be asking what to do with an unsaved document.
            if (!quits(apps, 10)) return (uint64_t)STILL_OPEN;
            if (!quits(helpers, 1)) { for (NSNumber *pid in helpers) kill(pid.intValue, SIGTERM); quits(helpers, 3); }
            return throw_away(paths);
        });
    }
}
