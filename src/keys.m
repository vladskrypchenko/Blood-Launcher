// Hotkeys: holding them, naming them and recording new ones. Everything here runs on the main thread.
#import <Carbon/Carbon.h>
#import <objc/runtime.h>
#include "mac.h"

/// The slots of prefs.blood: the apps, the clipboard history, dictation, the selected text, its history, then the languages to translate into,
/// then the apps and commands of marks.blood.
/// Two more are held while recording speech.
enum { SLOTS = 47, SLOT_VOICE = 2, SLOT_TARGETS = 5, SLOT_MARKS = 15, KEY_ENTER = 100, KEY_ESCAPE = 101, KEY_SIGN = 'blnc' };
/// A key held longer than this ends the recording of speech when it is let go.
static const double HOLD_S = 0.4;

static struct { UInt32 code, mods; EventHotKeyRef held; NSString *title; } g_keys[SLOTS];
static EventHotKeyRef g_enter, g_escape;
static double g_down_at;
static bool g_recording;

static OSStatus on_key(EventHandlerCallRef next, EventRef event, void *context) {
    (void)next; (void)context;
    EventHotKeyID key;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key) != noErr) return eventNotHandledErr;
    if (key.signature != KEY_SIGN) return eventNotHandledErr;
    bool down = GetEventKind(event) == kEventHotKeyPressed;
    if (key.id == KEY_ENTER || key.id == KEY_ESCAPE) { if (down) voice_tell(key.id == KEY_ENTER ? VOICE_ENTER : VOICE_ESCAPE, nil, nil); return noErr; }
    static const uint32_t CODES[SLOT_TARGETS] = { CODE_APPS, CODE_CLIPS, 0, CODE_TEXT, CODE_TEXTS };
    if (key.id < SLOT_TARGETS && key.id != SLOT_VOICE) { if (down) choose_code(CODES[key.id]); return noErr; }
    if (key.id >= SLOT_MARKS) { if (down) choose_code(CODE_MARK + key.id - SLOT_MARKS); return noErr; }
    // 0 is to dictate, and the languages follow.
    NSString *which = @(key.id == SLOT_VOICE ? 0 : key.id - SLOT_TARGETS + 1).stringValue;
    if (down) { g_down_at = GetEventTime(event); voice_tell(VOICE_KEY, which, nil); }
    else if (GetEventTime(event) - g_down_at > HOLD_S) voice_tell(VOICE_KEY_UP, which, nil);
    return noErr;
}

static EventHotKeyRef hold_key(UInt32 code, UInt32 mods, UInt32 id, OptionBits options) {
    static bool ready;
    if (!ready) {
        ready = true;
        EventTypeSpec kinds[2] = { { kEventClassKeyboard, kEventHotKeyPressed }, { kEventClassKeyboard, kEventHotKeyReleased } };
        InstallApplicationEventHandler(on_key, 2, kinds, NULL, NULL);
    }
    EventHotKeyRef key = NULL;
    EventHotKeyID name = { KEY_SIGN, id };
    return RegisterEventHotKey(code, mods, name, GetApplicationEventTarget(), options, &key) == noErr ? key : NULL;
}

static void let_go(EventHotKeyRef *key) {
    if (*key) UnregisterEventHotKey(*key);
    *key = NULL;
}

/// Takes the keys that aren't held yet. Returns those another app holds, a bit for each.
/// macOS refuses only when the other app asked to be the only one too, so a key can still be shared unnoticed.
uint64_t keys_hold(void) {
    uint64_t taken = 0;
    for (UInt32 i = 0; i < SLOTS; i++) {
        if (g_recording || !g_keys[i].mods) continue;
        if (!g_keys[i].held) g_keys[i].held = hold_key(g_keys[i].code, g_keys[i].mods, i, kEventHotKeyExclusive);
        if (!g_keys[i].held) taken |= 1ull << i;
    }
    return taken;
}

/// Changes the hotkey of slot `at`, to none without `mods`. keys_hold then takes it.
void keys_set(uint64_t at, uint64_t code, uint64_t mods) {
    if (at >= SLOTS || (g_keys[at].code == code && g_keys[at].mods == mods)) return;
    let_go(&g_keys[at].held);
    g_keys[at].code = (UInt32)code;
    g_keys[at].mods = (UInt32)mods;
}

/// Names the translation in `slot` for the menu, or removes it when the name is empty.
void keys_set_target(uint64_t slot, const uint8_t *bytes, size_t len) {
    @autoreleasepool { if (slot < SLOTS) g_keys[slot].title = len ? text(bytes, len) : nil; }
}

NSString *keys_target(uint64_t slot) { return slot >= SLOT_TARGETS && slot < SLOT_MARKS ? g_keys[slot].title : nil; }

/// Takes ↵ and Esc from every app while they mean something to dictation.
void voice_hold(uint64_t enter, uint64_t escape) {
    if (enter && !g_enter) g_enter = hold_key(kVK_Return, 0, KEY_ENTER, 0);
    if (!enter) let_go(&g_enter);
    if (escape && !g_escape) g_escape = hold_key(kVK_Escape, 0, KEY_ESCAPE, 0);
    if (!escape) let_go(&g_escape);
}

// MARK: Names

static bool is_function(UInt32 code) { return [@[@(kVK_F1), @(kVK_F2), @(kVK_F3), @(kVK_F4), @(kVK_F5), @(kVK_F6), @(kVK_F7), @(kVK_F8), @(kVK_F9), @(kVK_F10), @(kVK_F11), @(kVK_F12), @(kVK_F13), @(kVK_F14), @(kVK_F15), @(kVK_F16), @(kVK_F17), @(kVK_F18), @(kVK_F19), @(kVK_F20)] containsObject:@(code)]; }

/// What a key types in the layout for Latin letters, so its name doesn't change with the language.
static NSString *typed(UInt32 code) {
    TISInputSourceRef source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
    CFDataRef layout = source ? TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) : NULL;
    UniChar out[4];
    UniCharCount count = 0;
    UInt32 dead = 0;
    if (layout) UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(layout), (UInt16)code, kUCKeyActionDisplay, 0, LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 4, &count, out);
    if (source) CFRelease(source);
    return [NSString stringWithCharacters:out length:count];
}

static NSString *key_name(UInt32 code) {
    NSDictionary<NSNumber *, NSString *> *names = @{
        @(kVK_Space): @"Space", @(kVK_Return): @"↩", @(kVK_Tab): @"⇥", @(kVK_Delete): @"⌫", @(kVK_ForwardDelete): @"⌦", @(kVK_Escape): @"⎋",
        @(kVK_LeftArrow): @"←", @(kVK_RightArrow): @"→", @(kVK_UpArrow): @"↑", @(kVK_DownArrow): @"↓",
        @(kVK_PageUp): @"⇞", @(kVK_PageDown): @"⇟", @(kVK_Home): @"↖", @(kVK_End): @"↘", @(kVK_ANSI_KeypadEnter): @"⌤",
        @(kVK_F1): @"F1", @(kVK_F2): @"F2", @(kVK_F3): @"F3", @(kVK_F4): @"F4", @(kVK_F5): @"F5", @(kVK_F6): @"F6", @(kVK_F7): @"F7", @(kVK_F8): @"F8", @(kVK_F9): @"F9", @(kVK_F10): @"F10",
        @(kVK_F11): @"F11", @(kVK_F12): @"F12", @(kVK_F13): @"F13", @(kVK_F14): @"F14", @(kVK_F15): @"F15", @(kVK_F16): @"F16", @(kVK_F17): @"F17", @(kVK_F18): @"F18", @(kVK_F19): @"F19", @(kVK_F20): @"F20",
    };
    NSString *name = names[@(code)] ?: typed(code).uppercaseString;
    return name.length ? name : [NSString stringWithFormat:@"№%u", code];
}

/// The parts of a chord as they are drawn, with a blank between them: "⌥ Space".
uint64_t keys_name(uint64_t code, uint64_t mods) {
    @autoreleasepool {
        NSMutableArray<NSString *> *parts = [NSMutableArray new];
        if (mods & controlKey) [parts addObject:@"⌃"];
        if (mods & optionKey) [parts addObject:@"⌥"];
        if (mods & shiftKey) [parts addObject:@"⇧"];
        if (mods & cmdKey) [parts addObject:@"⌘"];
        [parts addObject:key_name((UInt32)code)];
        return reply([parts componentsJoinedByString:@" "]);
    }
}

void keys_show(NSMenuItem *item, uint64_t at) {
    UInt32 code = g_keys[at].code, mods = g_keys[at].mods;
    NSString *name = code == kVK_Space ? @" " : typed(code);
    if (!mods || name.length != 1 || is_function(code)) return;
    item.keyEquivalent = name;
    item.keyEquivalentModifierMask = (mods & cmdKey ? NSEventModifierFlagCommand : 0) | (mods & shiftKey ? NSEventModifierFlagShift : 0) | (mods & optionKey ? NSEventModifierFlagOption : 0) | (mods & controlKey ? NSEventModifierFlagControl : 0);
}

// MARK: Recording

// What was pressed while recording, matched in prefs.blood.
enum { PRESSED_CHORD = 1, PRESSED_WEAK = 2, PRESSED_RESERVED = 3, PRESSED_ESCAPE = 4, PRESSED_BACKSPACE = 5 };
static uint64_t g_pressed, g_pressed_code, g_pressed_mods;

/// Whether macOS itself answers to this chord, as Spotlight does to ⌘Space. Then no app ever gets it.
static bool is_reserved(UInt32 code, UInt32 mods) {
    CFArrayRef all = NULL;
    if (CopySymbolicHotKeys(&all) != noErr) return false;
    for (NSDictionary *key in (__bridge_transfer NSArray *)all) {
        if (![key[(id)kHISymbolicHotKeyEnabled] boolValue] || [key[(id)kHISymbolicHotKeyCode] unsignedIntValue] != code) continue;
        if (([key[(id)kHISymbolicHotKeyModifiers] unsignedIntValue] & (cmdKey | shiftKey | optionKey | controlKey)) == mods) return true;
    }
    return false;
}

/// While on, the next chord goes to keys_pressed instead of doing what it does. CODE_CHORD tells that there is one.
void keys_record(uint64_t on) {
    if (g_recording == (on != 0)) return;
    g_recording = on;
    // Held keys never reach the panel, so they could not be chosen again.
    if (on) for (UInt32 i = 0; i < SLOTS; i++) let_go(&g_keys[i].held);
    else keys_hold();
}

static void press(NSEvent *event) {
    NSEventModifierFlags flags = event.modifierFlags;
    UInt32 code = event.keyCode, mods = (flags & NSEventModifierFlagCommand ? cmdKey : 0) | (flags & NSEventModifierFlagShift ? shiftKey : 0) | (flags & NSEventModifierFlagOption ? optionKey : 0) | (flags & NSEventModifierFlagControl ? controlKey : 0);
    if (event.isARepeat) return;
    g_pressed_code = code;
    g_pressed_mods = mods;
    if (!mods && code == kVK_Escape) g_pressed = PRESSED_ESCAPE;
    else if (!mods && code == kVK_Delete) g_pressed = PRESSED_BACKSPACE;
    // A bare letter, or one with Shift, is needed for typing. A bare F key belongs to the keyboard's own controls.
    else if (!(mods & (cmdKey | optionKey | controlKey))) g_pressed = PRESSED_WEAK;
    else g_pressed = is_reserved(code, mods) ? PRESSED_RESERVED : PRESSED_CHORD;
    choose_code(CODE_CHORD);
}

/// What was pressed last, and the chord itself.
uint64_t keys_pressed(uint32_t *code, uint32_t *mods) {
    *code = (uint32_t)g_pressed_code;
    *mods = (uint32_t)g_pressed_mods;
    return g_pressed;
}

// MARK: Events

static IMP g_next_event, g_base_letters;

// The ui package takes key events off the queue itself, past any monitor, so this is where recording gets them.
static NSEvent *next_event(NSApplication *app, SEL sel, NSEventMask mask, NSDate *until, NSRunLoopMode mode, BOOL dequeue) {
    NSEvent *event = ((NSEvent *(*)(id, SEL, NSEventMask, NSDate *, NSRunLoopMode, BOOL))g_next_event)(app, sel, mask, until, mode, dequeue);
    if (!g_recording || !dequeue || event.type != NSEventTypeKeyDown) return event;
    press(event);
    return nil;
}

// The ui package knows a chord by its letter in the current layout, so ⌘C was ⌘С in the Russian one and did nothing.
static NSString *base_letters(NSEvent *event, SEL sel, NSEventModifierFlags flags) {
    NSString *found = ((NSString *(*)(id, SEL, NSEventModifierFlags))g_base_letters)(event, sel, flags);
    bool chord = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption);
    if (!chord || flags || !found.length || [found characterAtIndex:0] < 128) return found;
    NSString *latin = typed(event.keyCode);
    return latin.length ? latin : found;
}

void keys_start(void) {
    g_next_event = method_setImplementation(class_getInstanceMethod(NSApp.class, @selector(nextEventMatchingMask:untilDate:inMode:dequeue:)), (IMP)next_event);
    g_base_letters = method_setImplementation(class_getInstanceMethod(NSEvent.class, @selector(charactersByApplyingModifiers:)), (IMP)base_letters);
}
