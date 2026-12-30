// macOS calls the ui package doesn't cover: the menu bar item, keeping awake, app icons and launching.
// Closing the lid is a root setting, so src/lid/helper.m changes it and this file only asks.
// Everything here runs on the main thread. Menu choices reach Blood as codes through a pipe.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <ServiceManagement/ServiceManagement.h>
#include "mac.h"
#include "power.h"
#include <objc/runtime.h>
#include <fcntl.h>
#include <malloc/malloc.h>
#include <unistd.h>
#include <xpc/xpc.h>

// Codes, matched in main.blood. MENU_AWAKE + minutes keeps the Mac awake, 0 minutes until turned off.
// MENU_LID + minutes does so with the lid closed too.
enum { MENU_OPEN = 1, MENU_SLEEP = 2, MENU_QUIT = 3, MENU_SETTINGS = 4, MENU_CLIPS = 5, MENU_SETUP = 6, MENU_TEXT = 7, MENU_TEXTS = 8, MENU_MINI = 9, MENU_DICTATE = 20, MENU_AWAKE = 1000, MENU_LID = 100000 };

static int g_pipe[2] = { -1, -1 };
static NSStatusItem *g_item;
/// The menu of the item, which the panel shows too.
static NSMenu *g_menu;
static id g_target;
static bool g_awake;
static int64_t g_until;
static IOPMAssertionID g_assertions[2];

// LID_WAITS is for the user to allow the helper in System Settings.
static enum { LID_NONE, LID_STARTS, LID_WAITS, LID_HELD } g_lid;
static xpc_connection_t g_helper;
/// Why the last request ended or failed, for the menu. CODE_LID comes with a new one, to say it at once.
static NSString *g_note;

NSString *text(const uint8_t *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
}

uint64_t g_language;
NSString *say(NSString *en, NSString *uk, NSString *ru) { return g_language == 1 ? uk : g_language == 2 ? ru : en; }

/// Whether the menu shows the mini mode as chosen.
static bool g_mini;
void mac_set_mini(uint64_t on) { g_mini = on; }

void choose_code(uint32_t code) { (void)!write(g_pipe[1], &code, sizeof(code)); }

static NSString *awake_title(void) {
    if (!g_awake) return say(@"Sleep is allowed", @"Сон дозволено", @"Сон разрешён");
    if (g_until == 0) return say(@"Awake until you turn it off", @"Не засинає, поки не вимкнеш", @"Не засыпает, пока не выключишь");
    int64_t minutes = MAX(1, (g_until - time(NULL) + 59) / 60);
    if (minutes < 60) return [NSString stringWithFormat:say(@"Awake for %lld more min", @"Не засинає ще %lld хв", @"Не засыпает ещё %lld мин"), minutes];
    return [NSString stringWithFormat:say(@"Awake for %lld h %lld min", @"Не засинає ще %lld год %lld хв", @"Не засыпает ещё %lld ч %lld мин"), minutes / 60, minutes % 60];
}

@interface MenuTarget : NSObject <NSMenuDelegate>
@end

@implementation MenuTarget
- (void)choose:(NSMenuItem *)sender {
    if (sender.tag == MENU_SETTINGS) [SMAppService openSystemSettingsLoginItems];
    else choose_code((uint32_t)sender.tag);
}
- (void)reopen:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    (void)event; (void)reply;
    choose_code(MENU_OPEN);
}
- (void)add:(NSString *)title code:(NSInteger)code to:(NSMenu *)menu {
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(choose:) keyEquivalent:@""];
    item.target = self;
    item.tag = code;
}
/// The same, with the hotkey of `slot` beside it, or with a word that another app holds it.
- (void)add:(NSString *)title code:(NSInteger)code to:(NSMenu *)menu slot:(uint64_t)slot taken:(uint64_t)taken {
    bool busy = taken >> slot & 1;
    [self add:busy ? [title stringByAppendingString:say(@" (shortcut is taken)", @" (сполучення зайняте)", @" (сочетание занято)")] : title code:code to:menu];
    if (!busy) keys_show(menu.itemArray.lastObject, slot);
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    uint64_t taken = keys_hold();
    [self add:say(@"Open", @"Відкрити", @"Открыть") code:MENU_OPEN to:menu slot:0 taken:taken];
    [self add:say(@"Clipboard History", @"Історія буфера", @"История буфера") code:MENU_CLIPS to:menu slot:1 taken:taken];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenu *voice = [NSMenu new];
    [self add:say(@"Dictate", @"Диктувати", @"Диктовать") code:MENU_DICTATE to:voice slot:2 taken:taken];
    if (keys_target(5)) [voice addItem:NSMenuItem.separatorItem];
    for (uint64_t slot = 5; keys_target(slot); slot++) [self add:keys_target(slot) code:MENU_DICTATE + (NSInteger)slot - 4 to:voice slot:slot taken:taken];
    [menu addItemWithTitle:say(@"Dictation", @"Диктування", @"Диктовка") action:nil keyEquivalent:@""].submenu = voice;
    [self add:say(@"Selected Text", @"Виділений текст", @"Выделенный текст") code:MENU_TEXT to:menu slot:3 taken:taken];
    [self add:say(@"Text History", @"Історія текстів", @"История текстов") code:MENU_TEXTS to:menu slot:4 taken:taken];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:awake_title() action:nil keyEquivalent:@""];
    if (g_lid == LID_HELD) [menu addItemWithTitle:say(@"You can close the lid", @"Кришку можна закрити", @"Крышку можно закрыть") action:nil keyEquivalent:@""];
    if (g_lid == LID_WAITS) [self add:say(@"The closed lid needs your permission…", @"Для закритої кришки потрібен дозвіл…", @"Для закрытой крышки нужно разрешение…") code:MENU_SETTINGS to:menu];
    if (g_note) [menu addItemWithTitle:g_note action:nil keyEquivalent:@""];
    if (g_awake) [self add:say(@"Allow Sleep", @"Дозволити сон", @"Разрешить сон") code:MENU_SLEEP to:menu];
    [self add:say(@"Keep Awake for 30 Minutes", @"Не засинати 30 хвилин", @"Не засыпать 30 минут") code:MENU_AWAKE + 30 to:menu];
    [self add:say(@"Keep Awake for 1 Hour", @"Не засинати 1 годину", @"Не засыпать 1 час") code:MENU_AWAKE + 60 to:menu];
    [self add:say(@"Keep Awake for 2 Hours", @"Не засинати 2 години", @"Не засыпать 2 часа") code:MENU_AWAKE + 120 to:menu];
    [self add:say(@"Keep Awake Until I Turn It Off", @"Не засинати, поки не вимкну", @"Не засыпать, пока не выключу") code:MENU_AWAKE to:menu];
    if (power_has_lid()) {
        NSMenu *lid = [NSMenu new];
        [self add:say(@"1 Hour", @"1 година", @"1 час") code:MENU_LID + 60 to:lid];
        [self add:say(@"2 Hours", @"2 години", @"2 часа") code:MENU_LID + 120 to:lid];
        [self add:say(@"Until I Turn It Off", @"Поки не вимкну", @"Пока не выключу") code:MENU_LID to:lid];
        [menu addItemWithTitle:say(@"With the Lid Closed", @"Із закритою кришкою", @"С закрытой крышкой") action:nil keyEquivalent:@""].submenu = lid;
    }
    [menu addItem:NSMenuItem.separatorItem];
    [self add:say(@"Mini Mode", @"Міні-режим", @"Мини-режим") code:MENU_MINI to:menu];
    menu.itemArray.lastObject.keyEquivalent = @"m";
    menu.itemArray.lastObject.state = g_mini ? NSControlStateValueOn : NSControlStateValueOff;
    [self add:say(@"Settings…", @"Параметри…", @"Настройки…") code:MENU_SETUP to:menu];
    menu.itemArray.lastObject.keyEquivalent = @",";
    [self add:say(@"Quit Blouncher", @"Завершити Blouncher", @"Завершить Blouncher") code:MENU_QUIT to:menu];
}
@end

// The ui package answers "cancel" to every quit request and quits by itself a moment later.
// macOS reads that as a refusal and stops logging out. Nothing here is unsaved, so agree at once.
static NSApplicationTerminateReply quit_now(id self, SEL _cmd, NSApplication *app) {
    (void)self; (void)_cmd; (void)app;
    return NSTerminateNow;
}

/// What the icon tells: 0 nothing, 1 the Mac is kept awake, 2 with the lid closed too. CODE_LOOK comes when it changes.
static uint64_t g_look;
uint64_t mac_look(void) { return g_look; }

static void draw_status(void) {
    uint64_t look = g_lid == LID_HELD ? 2 : g_awake ? 1 : 0;
    if (look != g_look) { g_look = look; choose_code(CODE_LOOK); }
    // The same three are in the panel, matched in main.blood.
    NSString *symbol = @[@"drop.fill", @"cup.and.saucer.fill", @"laptopcomputer"][look];
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@"Blouncher"];
    image.template = YES;
    g_item.button.image = image;
    g_item.button.toolTip = g_awake ? awake_title() : @"Blouncher";
}

// The panel. Three things here were first worked out by Bloodlight (MIT, github.com/sutekimeppou/bloodlight):
// moving to the active Space, hiding at once with the keyboard's loss, and not waiting for a frame while hidden.
static NSPanel *g_panel;
static bool g_shown;

@interface PanelLayer : CAMetalLayer
@end

@implementation PanelLayer
// Until a panel just put on screen counts as visible, macOS takes no frames from it and has only three to give.
// Asking for another would stop the app for a second.
- (id<CAMetalDrawable>)nextDrawable {
    static bool asked;
    if (!g_panel.visible || g_panel.occlusionState & NSWindowOcclusionStateVisible) asked = false;
    else if (asked) return nil;
    else asked = true;
    return [super nextDrawable];
}
@end

static CALayer *metal_layer(CALayer *layer) {
    if ([layer isMemberOfClass:CAMetalLayer.class]) return layer;
    for (CALayer *inner in layer.sublayers) {
        CALayer *found = metal_layer(inner);
        if (found) return found;
    }
    return nil;
}

/// Goes through the animator even when at once, as that is what stops a fade still running.
static void fade(CGFloat to, NSTimeInterval seconds) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *how) { how.duration = seconds; g_panel.animator.alphaValue = to; }];
}

/// The panel grows into place as it fades in. It has the keyboard from the start, so nothing typed waits for this.
static void arrive(void) {
    fade(1, 0.12);
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    CALayer *layer = g_panel.contentView.layer;
    CGSize size = layer.bounds.size;
    CGPoint middle = CGPointMake(size.width * (0.5 - layer.anchorPoint.x), size.height * (0.5 - layer.anchorPoint.y));
    CATransform3D small = CATransform3DMakeTranslation(middle.x, middle.y, 0);
    small = CATransform3DScale(small, 0.965, 0.965, 1);
    small = CATransform3DTranslate(small, -middle.x, -middle.y, 0);
    CASpringAnimation *grow = [[CASpringAnimation alloc] initWithPerceptualDuration:0.24 bounce:0.18];
    grow.keyPath = @"transform";
    grow.fromValue = [NSValue valueWithCATransform3D:small];
    grow.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    grow.duration = grow.settlingDuration;
    [layer addAnimation:grow forKey:@"arrive"];
}

// How letters look. The ui package draws them without the smoothing of macOS, so they come out thin and jagged,
// most of all on a display that isn't Retina. It has no setting for it, but this name is looked up here before CoreGraphics.
void CGContextSetAllowsFontSmoothing(CGContextRef context, bool allows) {
    (void)allows;
    CGContextSetShouldSmoothFonts(context, true);
}

static CGFloat (*g_scale)(NSWindow *, SEL);

/// The two windows of the ui package are drawn at Retina size everywhere; macOS brings them down to the display's own.
static CGFloat fine_scale(NSWindow *self, SEL _cmd) {
    CGFloat scale = g_scale(self, _cmd);
    bool ours = [self isMemberOfClass:NSWindow.class] || [self isMemberOfClass:objc_getClass("UiPanel")];
    return ours ? MAX(scale, 2) : scale;
}

// Before main, as the ui package asks a window for its scale while making it.
__attribute__((constructor)) static void draw_fine(void) {
    g_scale = (CGFloat (*)(NSWindow *, SEL))method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(backingScaleFactor)), (IMP)fine_scale);
}

static NSDictionary *(*g_shadow)(NSWindow *, SEL);

/// The panel's shadow without the two lines macOS draws around a dark window with it, a black one outside and
/// a light one inside. The glass has an edge of its own.
static NSDictionary *soft_shadow(NSWindow *self, SEL _cmd) {
    NSMutableDictionary *shadow = [g_shadow(self, _cmd) mutableCopy];
    for (NSString *line in @[@"RimDensityActive", @"RimDensityInactive", @"InnerRimDensityActive", @"InnerRimDensityInactive"])
        shadow[[@"com.apple.WindowShadow" stringByAppendingString:line]] = @0;
    return shadow;
}

/// AppKit has no setting for these lines. Should a macOS come without this method, they are simply back.
static void soften_shadow(NSPanel *panel) {
    SEL name = NSSelectorFromString(@"shadowParameters");
    Method method = class_getInstanceMethod(panel.class, name);
    if (!method || ![panel isMemberOfClass:objc_getClass("UiPanel")]) return;
    g_shadow = (NSDictionary *(*)(NSWindow *, SEL))method_getImplementation(method);
    if (class_addMethod(panel.class, name, (IMP)soft_shadow, method_getTypeEncoding(method))) [panel invalidateShadow];
}

static void prepare_panel(NSPanel *panel) {
    g_panel = panel;
    soften_shadow(panel);
    // The ui package keeps AppKit's 250 ms fade when a panel hides, and has no setting for it.
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    // In every Space, as the ui package sets it, macOS loses a hidden panel once an app leaves full screen.
    panel.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;
    CALayer *layer = metal_layer(panel.contentView.layer);
    if (layer) object_setClass(layer, PanelLayer.class);
    // The glass turns grey as soon as another window has the keyboard, a moment before Blood hides the panel.
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:NSWindowDidResignKeyNotification object:panel queue:nil usingBlock:^(NSNotification *n) { (void)n; fade(0, 0); }];
    [center addObserverForName:NSWindowDidBecomeKeyNotification object:panel queue:nil usingBlock:^(NSNotification *n) { (void)n; if (g_shown && g_panel.alphaValue == 0) fade(1, 0); }];
    panel.alphaValue = 0;
}

/// The ui package's own menu has ⌘M as Minimize. The panel can't be minimized and needs the key for its mini mode.
static void hold_minimize(bool ours) {
    for (NSMenuItem *top in NSApp.mainMenu.itemArray)
        for (NSMenuItem *item in top.submenu.itemArray)
            if (item.action == @selector(performMiniaturize:)) item.keyEquivalent = ours ? @"" : @"m";
}

static void give_back(void) {
    malloc_zone_pressure_relief(NULL, 0);
}

/// macOS keeps a closed window with a toolbar for good, its view keeps the layer, and that has 20 MB of pictures.
static void empty_closed(NSWindow *window) {
    CALayer *layer = metal_layer(window.contentView.layer);
    if (!layer || [window isKindOfClass:NSPanel.class]) return;
    NSArray<NSView *> *views = [window.contentView.subviews arrayByAddingObject:window.contentView];
    // The ui package is still at it.
    dispatch_async(dispatch_get_main_queue(), ^{
        [layer removeFromSuperlayer];
        for (NSView *view in views) if (metal_layer(view.layer) == layer || view.layer == layer) view.layer = [CALayer layer];
        window.toolbar = nil;
        window.contentView = [NSView new];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ give_back(); });
    });
}

/// Lets the panel be seen or not, apart from being on screen. A panel just opened still has its last picture.
void mac_set_shown(uint64_t shown) {
    g_shown = shown;
    hold_minimize(shown);
    if (shown) arrive();
    else {
        fade(0, 0);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (!g_shown) give_back(); });
    }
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
        keys_start();
        g_target = [MenuTarget new];
        g_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        g_menu = [NSMenu new];
        g_menu.delegate = g_target;
        g_item.menu = g_menu;
        draw_status();
        for (NSWindow *window in NSApp.windows) {
            if ([window isKindOfClass:NSPanel.class]) prepare_panel((NSPanel *)window);
        }
        [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *n) { empty_closed(n.object); }];
        // Opening the app while it runs shows the panel.
        [NSAppleEventManager.sharedAppleEventManager setEventHandler:g_target andSelector:@selector(reopen:reply:) forEventClass:kCoreEventClass andEventID:kAEReopenApplication];
        return g_pipe[0];
    }
}

/// Shows or hides the item in the menu bar.
void mac_set_icon(uint64_t shown) { g_item.visible = shown != 0; }

// Where a menu opens, matched in main.blood.
enum { AT_POINTER = 0, AT_DROP = 1, AT_FOOTER = 2 };

/// Opens `menu` at a place of the panel, once Blood has finished its turn: the menu runs a loop of its own until it closes.
static void open_menu(NSMenu *menu, uint64_t place) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSPoint at = NSEvent.mouseLocation;
        if (place != AT_POINTER && g_panel.visible) {
            NSRect frame = g_panel.frame;
            [menu update];
            // Right edges in line, under the drop or over the footer.
            at = NSMakePoint(NSMaxX(frame) - 12 - menu.size.width, place == AT_DROP ? NSMaxY(frame) - 50 : NSMinY(frame) + 42 + menu.size.height);
        }
        [menu popUpMenuPositioningItem:nil atLocation:at inView:nil];
    });
}

/// The menu of the menu bar, under the drop in the panel.
void mac_menu(void) { @autoreleasepool { open_menu(g_menu, AT_DROP); } }

@interface Picker : NSObject
@end
@implementation Picker
- (void)pick:(NSMenuItem *)item { choose_code(CODE_PICK + (uint32_t)item.tag); }
@end

/// Shows a menu of `lines`. CODE_PICK and the number of the line come when one is chosen, counting only those that can be.
/// "#Title" is a heading and "-" a line between. "✓" at the start checks a line. After a tab comes its shortcut, like "⌘↵".
void mac_pick(const uint8_t *bytes, size_t len, uint64_t place) {
    @autoreleasepool {
        static Picker *picker;
        if (!picker) picker = [Picker new];
        NSMenu *menu = [NSMenu new];
        NSInteger count = 0;
        for (NSString *line in [text(bytes, len) componentsSeparatedByString:@"\n"]) {
            if (!line.length) continue;
            if ([line isEqual:@"-"]) { [menu addItem:NSMenuItem.separatorItem]; continue; }
            if ([line hasPrefix:@"#"]) { [menu addItem:[NSMenuItem sectionHeaderWithTitle:[line substringFromIndex:1]]]; continue; }
            NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
            bool on = [parts[0] hasPrefix:@"✓"];
            NSMenuItem *item = [menu addItemWithTitle:on ? [parts[0] substringFromIndex:1] : parts[0] action:@selector(pick:) keyEquivalent:@""];
            item.target = picker;
            item.tag = count++;
            item.state = on;
            NSEventModifierFlags held = 0;
            NSString *keys = parts.count > 1 ? parts[1] : @"";
            for (; keys.length > 1; keys = [keys substringFromIndex:1]) {
                unichar sign = [keys characterAtIndex:0];
                held |= sign == u'⌘' ? NSEventModifierFlagCommand : sign == u'⇧' ? NSEventModifierFlagShift : sign == u'⌥' ? NSEventModifierFlagOption : NSEventModifierFlagControl;
            }
            NSDictionary *named = @{ @"↵": @"\r", @"↑": @"\uF700", @"↓": @"\uF701", @"⌫": @"\b" };
            item.keyEquivalent = named[keys] ?: keys.lowercaseString;
            item.keyEquivalentModifierMask = held;
        }
        open_menu(menu, place);
    }
}

static void lid_over(int64_t reason) {
    if (g_helper) xpc_connection_cancel(g_helper);
    g_helper = nil;
    g_lid = LID_NONE;
    switch (reason) {
        case LID_TIME: g_note = nil; break;
        case LID_BATTERY: g_note = say(@"Sleep is allowed: the battery is almost empty", @"Сон дозволено: батарея майже розряджена", @"Сон разрешён: батарея почти разряжена"); break;
        case LID_HEAT: g_note = say(@"Sleep is allowed: the Mac is too hot", @"Сон дозволено: Mac перегрівся", @"Сон разрешён: Mac перегрелся"); break;
        case LID_TAKEN: g_note = say(@"Lid: another app has turned sleep off already", @"Кришка: сон уже вимкнула інша програма", @"Крышка: сон уже отключила другая программа"); break;
        default: g_note = say(@"Don't close the lid: the helper did not answer", @"Закривати кришку не можна: помічник не відповів", @"Закрывать крышку нельзя: помощник не ответил");
    }
    if (g_note) choose_code(CODE_LID);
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
        // For about half a second after that it refuses with "Operation not permitted", even once unregistering is reported done.
        int tries = 1;
        if (moved && service.status == SMAppServiceStatusEnabled && [service unregisterAndReturnError:nil]) tries = 20;
        SMAppServiceStatus status = service.status;
        while (status != SMAppServiceStatusEnabled && status != SMAppServiceStatusRequiresApproval && tries-- > 0) {
            [service registerAndReturnError:&error];
            status = service.status;
            if (status == SMAppServiceStatusNotRegistered && tries > 0) usleep(250000);
        }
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

uint64_t mac_lid_note(void) { @autoreleasepool { return reply(g_note ?: @""); } }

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

bool draw_pixels(uint8_t *out, size_t w, size_t h, void (^draw)(CGContextRef ctx)) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(out, w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return false;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    draw(ctx);
    CGContextRelease(ctx);
    for (size_t i = 0; i < w * h * 4; i += 4) {
        uint8_t a = out[i + 3];
        if (a == 0 || a == 255) continue;
        for (int c = 0; c < 3; c++) out[i + (size_t)c] = (uint8_t)MIN(255, out[i + (size_t)c] * 255 / a);
    }
    return true;
}

/// Draws the app's icon, side x side. Returns 1 on success.
uint64_t mac_icon(const uint8_t *path, size_t path_len, uint8_t *out, size_t out_len, uint64_t side) {
    @autoreleasepool {
        if (out_len < side * side * 4) return 0;
        memset(out, 0, out_len);
        NSImage *icon = [NSWorkspace.sharedWorkspace iconForFile:text(path, path_len).stringByResolvingSymlinksInPath];
        return draw_pixels(out, side, side, ^(CGContextRef ctx) {
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
            [icon drawInRect:NSMakeRect(0, 0, side, side)];
            [NSGraphicsContext restoreGraphicsState];
        });
    }
}
