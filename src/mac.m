// macOS calls the ui package doesn't cover: the menu bar item, keeping awake, app icons and launching.
// Closing the lid is a root setting, so src/lid/helper.m changes it and this file only asks.
// Everything here runs on the main thread. Menu choices reach Blood as codes through a pipe.
#import <AppKit/AppKit.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <ServiceManagement/ServiceManagement.h>
#include "power.h"
#include <objc/runtime.h>
#include <fcntl.h>
#include <unistd.h>
#include <xpc/xpc.h>

// Codes, matched in main.blood. MENU_AWAKE + minutes keeps the Mac awake, 0 minutes until turned off.
// MENU_LID + minutes does so with the lid closed too.
enum { MENU_OPEN = 1, MENU_SLEEP = 2, MENU_QUIT = 3, MENU_SETTINGS = 4, MENU_AWAKE = 1000, MENU_LID = 100000 };

static int g_pipe[2] = { -1, -1 };
static NSStatusItem *g_item;
static id g_target;
static bool g_awake;
static int64_t g_until;
static IOPMAssertionID g_assertions[2];

// LID_WAITS is for the user to allow the helper in System Settings.
static enum { LID_NONE, LID_STARTS, LID_WAITS, LID_HELD } g_lid;
static xpc_connection_t g_helper;
/// Why the last request ended or failed, for the menu.
static NSString *g_note;

static NSString *text(const uint8_t *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
}

int64_t mac_now(void) { return (int64_t)time(NULL); }

static void choose_code(uint32_t code) { (void)!write(g_pipe[1], &code, sizeof(code)); }

static NSString *awake_title(void) {
    if (!g_awake) return @"Сон разрешён";
    if (g_until == 0) return @"Не засыпает, пока не выключишь";
    int64_t minutes = MAX(1, (g_until - mac_now() + 59) / 60);
    if (minutes < 60) return [NSString stringWithFormat:@"Не засыпает ещё %lld мин", minutes];
    return [NSString stringWithFormat:@"Не засыпает ещё %lld ч %lld мин", minutes / 60, minutes % 60];
}

@interface MenuTarget : NSObject <NSMenuDelegate>
@end

@implementation MenuTarget
- (void)choose:(NSMenuItem *)sender {
    if (sender.tag == MENU_SETTINGS) [SMAppService openSystemSettingsLoginItems];
    else choose_code((uint32_t)sender.tag);
}
- (void)add:(NSString *)title code:(NSInteger)code to:(NSMenu *)menu {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(choose:) keyEquivalent:@""];
    item.target = self;
    item.tag = code;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    [self add:@"Открыть" code:MENU_OPEN to:menu];
    menu.itemArray.lastObject.keyEquivalent = @" ";
    menu.itemArray.lastObject.keyEquivalentModifierMask = NSEventModifierFlagOption;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:awake_title() action:nil keyEquivalent:@""];
    if (g_lid == LID_HELD) [menu addItemWithTitle:@"Крышку можно закрыть" action:nil keyEquivalent:@""];
    if (g_lid == LID_WAITS) [self add:@"Для закрытой крышки нужно разрешение…" code:MENU_SETTINGS to:menu];
    if (g_note) [menu addItemWithTitle:g_note action:nil keyEquivalent:@""];
    if (g_awake) [self add:@"Разрешить сон" code:MENU_SLEEP to:menu];
    [self add:@"Не засыпать 30 минут" code:MENU_AWAKE + 30 to:menu];
    [self add:@"Не засыпать 1 час" code:MENU_AWAKE + 60 to:menu];
    [self add:@"Не засыпать 2 часа" code:MENU_AWAKE + 120 to:menu];
    [self add:@"Не засыпать, пока не выключу" code:MENU_AWAKE to:menu];
    if (power_has_lid()) {
        NSMenu *lid = [NSMenu new];
        [self add:@"1 час" code:MENU_LID + 60 to:lid];
        [self add:@"2 часа" code:MENU_LID + 120 to:lid];
        [self add:@"Пока не выключу" code:MENU_LID to:lid];
        [menu addItemWithTitle:@"С закрытой крышкой" action:nil keyEquivalent:@""].submenu = lid;
    }
    [menu addItem:NSMenuItem.separatorItem];
    [self add:@"Завершить Blouncher" code:MENU_QUIT to:menu];
}
@end

// The ui package answers "cancel" to every quit request and quits by itself a moment later.
// macOS reads that as a refusal and stops logging out. Nothing here is unsaved, so agree at once.
static NSApplicationTerminateReply quit_now(id self, SEL _cmd, NSApplication *app) {
    (void)self; (void)_cmd; (void)app;
    return NSTerminateNow;
}

static void draw_status(void) {
    NSString *symbol = g_lid == LID_HELD ? @"laptopcomputer" : g_awake ? @"cup.and.saucer.fill" : @"command";
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@"Blouncher"];
    image.template = YES;
    g_item.button.image = image;
    g_item.button.toolTip = g_awake ? awake_title() : @"Blouncher";
}

/// Adds the menu bar item. Returns the descriptor that becomes readable on a menu choice, or -1.
int32_t mac_start(void) {
    @autoreleasepool {
        if (pipe(g_pipe) != 0) return -1;
        for (int i = 0; i < 2; i++) {
            fcntl(g_pipe[i], F_SETFL, O_NONBLOCK);
            fcntl(g_pipe[i], F_SETFD, FD_CLOEXEC);
        }
        SEL quit = @selector(applicationShouldTerminate:);
        Method reply = class_getInstanceMethod([(NSObject *)NSApp.delegate class], quit);
        if (reply) method_setImplementation(reply, (IMP)quit_now);
        g_target = [MenuTarget new];
        g_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        NSMenu *menu = [NSMenu new];
        menu.delegate = g_target;
        g_item.menu = menu;
        draw_status();
        // The ui package keeps AppKit's 250 ms fade when a panel hides, and has no setting for it.
        for (NSWindow *window in NSApp.windows) {
            if ([window isKindOfClass:NSPanel.class]) window.animationBehavior = NSWindowAnimationBehaviorNone;
        }
        return g_pipe[0];
    }
}

/// The next menu code, or 0 when there is none.
uint32_t mac_next_choice(void) {
    uint32_t code = 0;
    return read(g_pipe[0], &code, sizeof(code)) == sizeof(code) ? code : 0;
}

static void lid_over(int64_t reason) {
    if (g_helper) xpc_connection_cancel(g_helper);
    g_helper = nil;
    g_lid = LID_NONE;
    switch (reason) {
        case LID_TIME: g_note = nil; break;
        case LID_BATTERY: g_note = @"Сон разрешён: батарея почти разряжена"; break;
        case LID_HEAT: g_note = @"Сон разрешён: Mac перегрелся"; break;
        case LID_TAKEN: g_note = @"Крышка: сон уже отключила другая программа"; break;
        default: g_note = @"Закрывать крышку нельзя: помощник не ответил";
    }
    if (reason == LID_TIME || reason == LID_BATTERY || reason == LID_HEAT) choose_code(MENU_SLEEP);
    draw_status();
}

/// Asks the helper to hold sleep off until g_until. The hold ends with the connection.
static void lid_ask(bool retry) {
    if (!g_helper) {
        xpc_connection_t helper = xpc_connection_create_mach_service(LID_SERVICE, dispatch_get_main_queue(), XPC_CONNECTION_MACH_SERVICE_PRIVILEGED);
        if (xpc_connection_set_peer_team_identity_requirement(helper, LID_SERVICE) != 0) { xpc_connection_cancel(helper); lid_over(LID_FAILED); return; }
        __weak xpc_connection_t weak = helper;
        xpc_connection_set_event_handler(helper, ^(xpc_object_t event) {
            if (!g_helper || g_helper != weak) return;
            // While a request is open, its own reply says what went wrong.
            if (xpc_get_type(event) == XPC_TYPE_DICTIONARY) lid_over(xpc_dictionary_get_int64(event, "ended"));
            else if (g_lid == LID_HELD) lid_over(LID_FAILED);
        });
        xpc_connection_activate(helper);
        g_helper = helper;
    }
    xpc_connection_t helper = g_helper;
    xpc_object_t message = xpc_dictionary_create_empty();
    xpc_dictionary_set_int64(message, "until", g_until);
    xpc_connection_send_message_with_reply(helper, message, dispatch_get_main_queue(), ^(xpc_object_t reply) {
        if (g_helper != helper) return;
        if (xpc_get_type(reply) == XPC_TYPE_DICTIONARY) {
            int64_t status = xpc_dictionary_get_int64(reply, "status");
            if (status != LID_OK) { lid_over(status); return; }
            g_lid = LID_HELD;
            draw_status();
        } else if (reply == XPC_ERROR_CONNECTION_INTERRUPTED && retry) {
            // The helper was just exiting because nobody used it. macOS starts it again.
            lid_ask(false);
        } else {
            lid_over(LID_FAILED);
        }
    });
}

/// Registers the helper if needed, then asks it. macOS wants the user to allow it once in System Settings.
static void lid_start(bool open_settings) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        SMAppService *service = [SMAppService daemonServiceWithPlistName:@LID_SERVICE ".plist"];
        // macOS remembers where the app was. After a move or an update it has to be told again.
        NSString *here = [NSString stringWithFormat:@"%@ %@", NSBundle.mainBundle.bundlePath, NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"]];
        bool moved = ![[NSUserDefaults.standardUserDefaults stringForKey:@"lidHelper"] isEqual:here];
        NSError *error = nil;
        if (moved && service.status == SMAppServiceStatusEnabled) [service unregisterAndReturnError:nil];
        if (service.status != SMAppServiceStatusEnabled && service.status != SMAppServiceStatusRequiresApproval) [service registerAndReturnError:&error];
        SMAppServiceStatus status = service.status;
        if (status == SMAppServiceStatusEnabled || status == SMAppServiceStatusRequiresApproval) [NSUserDefaults.standardUserDefaults setObject:here forKey:@"lidHelper"];
        else fprintf(stderr, "blouncher: lid helper not registered, status %ld: %s\n", (long)status, error.localizedDescription.UTF8String ?: "");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (g_lid != LID_STARTS && g_lid != LID_WAITS) return;
            if (status == SMAppServiceStatusEnabled) lid_ask(true);
            else if (status == SMAppServiceStatusRequiresApproval) {
                if (open_settings) [SMAppService openSystemSettingsLoginItems];
                g_lid = LID_WAITS;
            } else lid_over(LID_FAILED);
        });
    });
}

/// Checks again whether the user allowed the helper. Returns whether the helper is still awaited.
uint64_t mac_lid_waits(void) {
    @autoreleasepool {
        if (g_lid == LID_WAITS) lid_start(false);
        return g_lid == LID_WAITS || g_lid == LID_STARTS;
    }
}

/// Holds or releases the display and system against idle sleep. Returns whether that is now true.
/// macOS drops the hold itself if the app dies. `lid` also asks to stay awake with the lid closed, which
/// starts a moment later or not at all, and the menu shows which.
uint64_t mac_set_awake(uint64_t on, int64_t until, uint64_t lid) {
    @autoreleasepool {
        for (int i = 0; i < 2; i++) {
            if (g_assertions[i]) IOPMAssertionRelease(g_assertions[i]);
            g_assertions[i] = 0;
        }
        g_awake = false;
        g_until = until;
        if (!on || !lid) {
            if (g_helper) xpc_connection_cancel(g_helper);
            g_helper = nil;
            g_lid = LID_NONE;
        }
        if (on) {
            g_note = nil;
            CFStringRef types[2] = { kIOPMAssertionTypePreventUserIdleDisplaySleep, kIOPMAssertionTypePreventUserIdleSystemSleep };
            g_awake = true;
            for (int i = 0; i < 2; i++) {
                if (IOPMAssertionCreateWithName(types[i], kIOPMAssertionLevelOn, CFSTR("Blouncher keeps the Mac awake"), &g_assertions[i]) != kIOReturnSuccess) {
                    g_assertions[i] = 0;
                    g_awake = false;
                }
            }
        }
        if (g_awake && lid) {
            if (g_helper) lid_ask(true);
            else if (g_lid == LID_NONE) { g_lid = LID_STARTS; lid_start(true); }
        }
        draw_status();
        return g_awake == (on != 0);
    }
}

uint64_t mac_battery(void) { return power_battery(); }

uint64_t mac_has_lid(void) { return power_has_lid(); }

/// Where a width x height panel goes on the pointer's screen: centered, its top a fifth of the way down.
void mac_panel_origin(float width, float height, float *x, float *y) {
    @autoreleasepool {
        NSScreen *screen = NSScreen.mainScreen;
        for (NSScreen *each in NSScreen.screens) {
            if (NSMouseInRect(NSEvent.mouseLocation, each.frame, NO)) screen = each;
        }
        NSRect area = screen.visibleFrame;
        *x = (float)round(NSMidX(area) - width / 2);
        *y = (float)round(NSMaxY(area) - NSHeight(area) / 5 - height);
    }
}

/// Draws the app's icon as side x side straight-alpha RGBA. Returns 1 on success.
uint64_t mac_icon(const uint8_t *path, size_t path_len, uint8_t *out, size_t out_len, uint64_t side) {
    @autoreleasepool {
        if (out_len < side * side * 4) return 0;
        memset(out, 0, out_len);
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(out, side, side, 8, side * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(space);
        if (!ctx) return 0;
        NSImage *icon = [NSWorkspace.sharedWorkspace iconForFile:text(path, path_len)];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
        [icon drawInRect:NSMakeRect(0, 0, side, side)];
        [NSGraphicsContext restoreGraphicsState];
        CGContextRelease(ctx);
        for (size_t i = 0; i < side * side * 4; i += 4) {
            uint8_t a = out[i + 3];
            if (a == 0 || a == 255) continue;
            for (int c = 0; c < 3; c++) out[i + (size_t)c] = (uint8_t)MIN(255, out[i + (size_t)c] * 255 / a);
        }
        return 1;
    }
}

void mac_open(const uint8_t *path, size_t path_len) {
    @autoreleasepool {
        [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:text(path, path_len)]
                                            configuration:NSWorkspaceOpenConfiguration.configuration
                                        completionHandler:nil];
    }
}
