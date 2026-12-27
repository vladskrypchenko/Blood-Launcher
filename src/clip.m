// The clipboard: noticing copies, putting an entry back, and pasting it into the app in front.
// Everything runs on the main thread but reading and writing pictures. Blood hears of copies through the pipe.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <ImageIO/ImageIO.h>
#import <NaturalLanguage/NaturalLanguage.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Vision/Vision.h>
#include "mac.h"

// Kinds, matched in kind.blood.
enum { KIND_TEXT = 0, KIND_IMAGE = 1, KIND_FILE = 2 };

static const NSUInteger MAX_TEXT = 32000, MAX_FILES = 32, MAX_HTML = 256 * 1024;

/// Marks what this app put on the clipboard, so it isn't recorded again.
static NSPasteboardType const OWN = @"dev.blouncher.own";

static NSPasteboard *g_board;
static NSInteger g_count;
static dispatch_source_t g_timer;
static NSString *g_images;
static dispatch_queue_t g_disk, g_pictures;
/// Copies Blood hasn't taken yet: kind, text, note, app.
static NSMutableArray<NSArray *> *g_copies;
static NSArray *g_copy;
static NSData *g_reply;
static pid_t g_target;
/// While our own ⌘C is on its way, what comes to the clipboard isn't the user's copy.
static bool g_grabbing;

NSString *clip_text(void) { return [g_board stringForType:NSPasteboardTypeString]; }

uint64_t reply(NSString *text) {
    g_reply = [text ?: @"" dataUsingEncoding:NSUTF8StringEncoding];
    return g_reply.length;
}

void clip_reply(uint8_t *out, size_t len) { [g_reply getBytes:out length:MIN(len, g_reply.length)]; }

// MARK: Noticing copies

static bool under(NSString *path, NSString *folder) { return [path hasPrefix:[folder stringByAppendingString:@"/"]]; }

/// Folders whose files soon vanish: the copy must keep the content itself instead.
static bool is_passing(NSString *path, NSString *app, bool pictured) {
    NSString *home = NSHomeDirectory();
    for (NSString *folder in @[@"/tmp", @"/private/tmp", @"/var/tmp", @"/private/var/tmp", @"/var/folders", @"/private/var/folders", [home stringByAppendingString:@"/Library/Caches"]]) {
        if (under(path, folder)) return true;
    }
    return pictured && app.length && under(path, [NSString stringWithFormat:@"%@/Library/Containers/%@", home, app]);
}

/// Paths come back with accents composed, as they are typed, or search would miss them.
static NSArray<NSString *> *copied_files(NSPasteboard *board, NSString *app, bool pictured) {
    NSMutableArray<NSString *> *all = [NSMutableArray new];
    for (NSPasteboardItem *item in board.pasteboardItems) {
        NSString *link = [item stringForType:NSPasteboardTypeFileURL];
        NSString *path = link ? [NSURL URLWithString:link].filePathURL.path : nil;
        if (path) [all addObject:path];
        if (all.count == 4096) break;
    }
    if (!all.count && ![board.types containsObject:NSPasteboardTypeFileURL]) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Wdeprecated-declarations"
        NSArray *old = [board propertyListForType:NSFilenamesPboardType];
        #pragma clang diagnostic pop
        if ([old isKindOfClass:NSArray.class]) for (id each in old) if ([each isKindOfClass:NSString.class]) [all addObject:each];
    }
    NSMutableArray<NSString *> *files = [NSMutableArray new];
    for (NSString *path in all) {
        if (files.count == MAX_FILES) break;
        if (!is_passing(path, app, pictured) && [NSFileManager.defaultManager fileExistsAtPath:path]) [files addObject:path.precomposedStringWithCanonicalMapping];
    }
    return files;
}

static bool is_blank(NSString *text) { return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0; }

/// Characters as a reader counts them. The quick test spares counting in short texts.
static bool is_short(NSString *text) {
    if (text.length <= MAX_TEXT) return true;
    if (text.length > MAX_TEXT * 16) return false;
    __block NSUInteger count = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences | NSStringEnumerationSubstringNotRequired
                          usingBlock:^(NSString *s, NSRange r, NSRange e, BOOL *stop) { (void)s; (void)r; (void)e; if (++count > MAX_TEXT) *stop = YES; }];
    return count <= MAX_TEXT;
}

static NSString *rich_text(NSPasteboard *board) {
    for (NSArray *way in @[@[NSPasteboardTypeRTF, NSRTFTextDocumentType], @[NSPasteboardTypeHTML, NSHTMLTextDocumentType]]) {
        NSData *data = [board dataForType:way[0]];
        if (!data.length || (way[0] == NSPasteboardTypeHTML && data.length > MAX_HTML)) continue;
        NSDictionary *how = @{ NSDocumentTypeDocumentAttribute: way[1], NSCharacterEncodingDocumentAttribute: @(NSUTF8StringEncoding) };
        NSString *text = [[NSAttributedString alloc] initWithData:data options:how documentAttributes:nil error:nil].string;
        if (text && !is_blank(text) && is_short(text)) return text;
    }
    return nil;
}

/// Hands copies to Blood after pictures still being saved, so the order stays the order of copying.
static void record(NSArray<NSArray *> *copies) {
    dispatch_async(g_disk, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [g_copies addObjectsFromArray:copies];
            choose_code(CODE_COPIED);
        });
    });
}

static NSString *size_of_image(CGImageSourceRef source) {
    NSDictionary *facts = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    NSNumber *w = facts[(id)kCGImagePropertyPixelWidth], *h = facts[(id)kCGImagePropertyPixelHeight];
    if (!w || !h) return @"";
    bool turned = [facts[(id)kCGImagePropertyOrientation] intValue] >= 5;
    return [NSString stringWithFormat:@"%@ × %@", turned ? h : w, turned ? w : h];
}

static void record_image(NSData *data, bool is_png, NSString *app) {
    NSString *path = [NSString stringWithFormat:@"%@/%@.png", g_images, NSUUID.UUID.UUIDString];
    dispatch_async(g_disk, ^{
        CGImageSourceRef source = CGImageSourceCreateWithData((CFDataRef)data, NULL);
        NSString *size = source ? size_of_image(source) : @"";
        NSData *png = is_png ? data : nil;
        if (source && !png) {
            NSMutableData *out = [NSMutableData new];
            CGImageDestinationRef to = CGImageDestinationCreateWithData((CFMutableDataRef)out, (CFStringRef)UTTypePNG.identifier, 1, NULL);
            CGImageDestinationAddImageFromSource(to, source, 0, NULL);
            if (CGImageDestinationFinalize(to)) png = out;
            CFRelease(to);
        }
        if (source) CFRelease(source);
        NSError *error = nil;
        if (!size.length || ![png writeToFile:path options:NSDataWritingAtomic error:&error]) {
            fprintf(stderr, "blouncher: copied image not saved: %s\n", error.localizedDescription.UTF8String ?: "unreadable");
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [g_copies addObject:@[@(KIND_IMAGE), path, size, app]];
            choose_code(CODE_COPIED);
        });
    });
}

/// Records what was copied since the last look, unless it is marked as secret or passing.
static void look(void) {
    if (!g_board || g_grabbing || g_board.changeCount == g_count) return;
    g_count = g_board.changeCount;
    NSArray *skipped = @[OWN, @"org.nspasteboard.ConcealedType", @"org.nspasteboard.TransientType", @"com.apple.is-sensitive"];
    if ([g_board availableTypeFromArray:skipped]) return;
    NSString *app = NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier ?: @"";
    NSPasteboardType picture = [g_board availableTypeFromArray:@[NSPasteboardTypePNG, NSPasteboardTypeTIFF]];
    NSArray<NSString *> *files = copied_files(g_board, app, picture != nil);
    if (files.count) {
        NSMutableArray *copies = [NSMutableArray new];
        // The first file copied ends up on top.
        for (NSString *path in files.reverseObjectEnumerator) [copies addObject:@[@(KIND_FILE), path, @"", app]];
        record(copies);
        return;
    }
    NSString *text = [g_board stringForType:NSPasteboardTypeString];
    if (text && !is_blank(text)) {
        if (is_short(text)) record(@[@[@(KIND_TEXT), text, @"", app]]);
        return;
    }
    NSData *data = picture ? [g_board dataForType:picture] : nil;
    if (data.length) { record_image(data, [picture isEqual:NSPasteboardTypePNG], app); return; }
    NSString *rich = rich_text(g_board);
    if (rich) record(@[@[@(KIND_TEXT), rich, @"", app]]);
}

static void watch(bool on) {
    if (g_timer) dispatch_source_cancel(g_timer);
    g_timer = nil;
    if (!on) return;
    g_count = g_board.changeCount;
    g_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(g_timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2, NSEC_PER_SEC / 10);
    dispatch_source_set_event_handler(g_timer, ^{ @autoreleasepool { look(); } });
    dispatch_activate(g_timer);
}

/// Starts recording. Pictures go to `folder`. $BLOUNCHER_PASTEBOARD names a clipboard for tests.
void clip_start(const uint8_t *folder, size_t len) {
    @autoreleasepool {
        g_images = text(folder, len);
        [NSFileManager.defaultManager createDirectoryAtPath:g_images withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0700 } error:nil];
        g_disk = dispatch_queue_create("dev.blouncher.disk", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        g_pictures = dispatch_queue_create("dev.blouncher.pictures", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        g_copies = [NSMutableArray new];
        const char *name = getenv("BLOUNCHER_PASTEBOARD");
        g_board = name ? [NSPasteboard pasteboardWithName:@(name)] : NSPasteboard.generalPasteboard;
        // Another user's copies are none of ours.
        NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
        [center addObserverForName:NSWorkspaceSessionDidResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { (void)n; watch(false); }];
        [center addObserverForName:NSWorkspaceSessionDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { (void)n; watch(true); }];
        watch(true);
    }
}

/// Moves to the next copy. Returns its kind, or -1 when there is none.
int32_t clip_next(void) {
    g_copy = g_copies.firstObject;
    if (!g_copy) return -1;
    [g_copies removeObjectAtIndex:0];
    return [g_copy[0] intValue];
}

/// Text 1, note 2 or app 3 of the current copy.
uint64_t clip_field(uint64_t at) { return reply(g_copy[at]); }

// MARK: Putting an entry back

/// Puts an entry on the clipboard. `plain` leaves only text: for a file, its path. Returns 0 when the file is gone.
uint64_t clip_write(uint64_t kind, uint64_t plain, const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        // A copy made since the last look would be lost under this one.
        look();
        NSString *content = text(bytes, len);
        NSPasteboardItem *item = [NSPasteboardItem new];
        if (kind == KIND_IMAGE || kind == KIND_FILE) {
            NSURL *url = [NSURL fileURLWithPath:content];
            if (![url checkResourceIsReachableAndReturnError:nil]) return 0;
            if (kind == KIND_IMAGE) {
                NSData *png = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
                if (!png) return 0;
                [item setData:png forType:NSPasteboardTypePNG];
            }
            if (!plain) [item setString:url.absoluteString forType:NSPasteboardTypeFileURL];
            if (kind == KIND_FILE) [item setString:content forType:NSPasteboardTypeString];
        } else {
            [item setString:content forType:NSPasteboardTypeString];
        }
        [item setData:NSData.data forType:OWN];
        [g_board clearContents];
        bool ok = [g_board writeObjects:@[item]];
        g_count = g_board.changeCount;
        return ok;
    }
}

/// Remembers the app in front, which is where pasting goes.
void clip_aim(void) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (front.processIdentifier != getpid()) g_target = front.processIdentifier;
}

/// Whether macOS lets this app press ⌘V. When not, shows its question, which leads to the setting.
uint64_t clip_may_paste(void) {
    // With a clipboard for tests no keys are pressed: they would paste the user's own.
    if (g_board != NSPasteboard.generalPasteboard) return 1;
    @autoreleasepool { return may_control([NSRunningApplication runningApplicationWithProcessIdentifier:g_target].bundleIdentifier); }
}

/// Presses ⌘ and the key at `code` in the app `pid`, or in the one in front when 0.
static void press(CGKeyCode code, pid_t pid) {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateCombinedSessionState);
    // Keys the user still holds must not turn it into something else.
    CGEventSourceSetLocalEventsFilterDuringSuppressionState(source, kCGEventFilterMaskPermitLocalMouseEvents | kCGEventFilterMaskPermitSystemDefinedEvents, kCGEventSuppressionStateSuppressionInterval);
    for (int down = 1; down >= 0; down--) {
        CGEventRef key = CGEventCreateKeyboardEvent(source, code, down);
        CGEventSetFlags(key, kCGEventFlagMaskCommand);
        if (pid) CGEventPostToPid(pid, key);
        else CGEventPost(kCGSessionEventTap, key);
        CFRelease(key);
    }
    CFRelease(source);
}

/// Presses ⌘V in the app that was in front. With `stay` the panel keeps the keyboard, so the keys go to that app alone.
void clip_paste(uint64_t stay) {
    pid_t pid = g_target;
    if (stay) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (pid) press(9, pid); });
        return;
    }
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app && !app.active) [app activateWithOptions:0];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ press(9, 0); });
}

// MARK: Typing for the user

/// Gives the text when the app in front asks for it, which is how we know that it did.
@interface Lent : NSObject <NSPasteboardItemDataProvider>
@property NSString *text;
@property NSArray<NSPasteboardItem *> *before;
@property NSInteger count;
@end

static Lent *g_lent;

@implementation Lent
- (void)pasteboard:(NSPasteboard *)board item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type {
    (void)board;
    [item setString:self.text forType:type];
    if (g_lent != self) return;
    g_lent = nil;
    voice_tell(VOICE_PLACED, nil, nil);
    // Some apps ask twice.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (g_board.changeCount != self.count) return;
        [g_board clearContents];
        if (self.before.count) [g_board writeObjects:self.before];
        g_count = g_board.changeCount;
    });
}
@end

static AXUIElementRef focused(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    // An app that hangs must not hang this one.
    AXUIElementSetMessagingTimeout(app, 0.15f);
    CFTypeRef field = NULL;
    AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute, &field);
    CFRelease(app);
    if (field) AXUIElementSetMessagingTimeout(field, 0.15f);
    return (AXUIElementRef)field;
}

static NSString *ax_text(AXUIElementRef element, CFStringRef what) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, what, &value) != kAXErrorSuccess) return nil;
    id found = CFBridgingRelease(value);
    return [found isKindOfClass:NSString.class] ? found : nil;
}

/// Up to 1000 characters before the cursor, or "" when the app doesn't tell.
static NSString *before_cursor(AXUIElementRef field) {
    CFTypeRef chosen = NULL, value = NULL;
    CFRange range;
    if (AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute, &chosen) != kAXErrorSuccess) return @"";
    bool ok = CFGetTypeID(chosen) == AXValueGetTypeID() && AXValueGetValue(chosen, kAXValueTypeCFRange, &range) && range.location > 0;
    CFRelease(chosen);
    if (!ok) return @"";
    CFRange wanted = CFRangeMake(MAX(0, range.location - 1000), MIN(1000, range.location));
    AXValueRef ask = AXValueCreate(kAXValueTypeCFRange, &wanted);
    AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute, ask, &value);
    CFRelease(ask);
    id found = CFBridgingRelease(value);
    return [found isKindOfClass:NSString.class] ? found : @"";
}

/// Remembers the app in front and tells about the place of the cursor: 1 for a password field, else 0.
/// clip_place_text then gives the app 0, the window 1 and the text before the cursor 2.
static NSArray<NSString *> *g_place;
uint64_t clip_place(void) {
    @autoreleasepool {
        clip_aim();
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:g_target];
        g_place = @[app.localizedName ?: @"", @"", @""];
        if (!AXIsProcessTrusted()) return 0;
        AXUIElementRef field = focused(g_target);
        if (!field) return 0;
        bool hidden = [ax_text(field, kAXSubroleAttribute) isEqual:(__bridge NSString *)kAXSecureTextFieldSubrole];
        CFTypeRef window = NULL;
        AXUIElementCopyAttributeValue(field, kAXWindowAttribute, &window);
        NSString *title = window ? ax_text(window, kAXTitleAttribute) : nil;
        if (window) CFRelease(window);
        g_place = @[g_place[0], title ?: @"", hidden ? @"" : before_cursor(field)];
        CFRelease(field);
        return hidden;
    }
}

uint64_t clip_place_text(uint64_t at) { return reply(g_place[at]); }

// MARK: Taking the selected text

/// What is selected, where it is on the screen, counted from the top left as Quartz does, and why there is nothing: "rights" or "secret".
static NSString *g_grabbed, *g_grab_note;
static CGRect g_grab_at;

static NSArray<NSPasteboardItem *> *kept_items(void) {
    NSMutableArray<NSPasteboardItem *> *all = [NSMutableArray new];
    for (NSPasteboardItem *item in g_board.pasteboardItems) {
        NSPasteboardItem *kept = [NSPasteboardItem new];
        for (NSPasteboardType type in item.types) {
            NSData *data = [item dataForType:type];
            if (data) [kept setData:data forType:type];
        }
        if (kept.types.count) [all addObject:kept];
    }
    return all;
}

static void grabbed(NSString *found) {
    // Longer than this it would take the model too long, and the end would be lost anyway.
    if (found.length > MAX_TEXT) found = [found substringWithRange:[found rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, MAX_TEXT)]];
    g_grabbed = found && !is_blank(found) ? found : @"";
    choose_code(CODE_GRABBED);
}

static CGRect selected_area(AXUIElementRef field) {
    CFTypeRef range = NULL, area = NULL;
    CGRect out = CGRectNull;
    if (AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute, &range) != kAXErrorSuccess) return out;
    if (AXUIElementCopyParameterizedAttributeValue(field, kAXBoundsForRangeParameterizedAttribute, range, &area) == kAXErrorSuccess && CFGetTypeID(area) == AXValueGetTypeID()) {
        if (!AXValueGetValue(area, kAXValueTypeCGRect, &out) || out.size.width < 1 || out.size.height < 1) out = CGRectNull;
    }
    if (area) CFRelease(area);
    CFRelease(range);
    return out;
}

/// Waits for the app to answer our ⌘C, then puts back what was on the clipboard.
static void await_copy(NSInteger before, NSArray<NSPasteboardItem *> *kept, int tries) {
    if (g_board.changeCount == before) {
        if (tries) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ await_copy(before, kept, tries - 1); }); return; }
        g_grabbing = false;
        grabbed(nil);
        return;
    }
    NSString *found = [g_board stringForType:NSPasteboardTypeString] ?: rich_text(g_board);
    [g_board clearContents];
    if (kept.count) [g_board writeObjects:kept];
    g_count = g_board.changeCount;
    g_grabbing = false;
    grabbed(found);
}

/// Takes the text selected in the app in front: asks the app, and when it doesn't tell, presses ⌘C there and puts the clipboard back.
/// CODE_GRABBED comes when it is known. clip_grabbed then gives the text 0 and why there is none 1.
void clip_grab(void) {
    @autoreleasepool {
        if (g_grabbing) return;
        // Tests have a clipboard of their own, and the app in front is none of their business.
        bool real = g_board == NSPasteboard.generalPasteboard;
        g_grab_note = !real ? @"" : clip_place() ? @"secret" : clip_may_paste() ? @"" : @"rights";
        g_grab_at = CGRectNull;
        if (g_grab_note.length) { grabbed(nil); return; }
        AXUIElementRef field = real ? focused(g_target) : NULL;
        if (field) {
            NSString *told = ax_text(field, kAXSelectedTextAttribute);
            g_grab_at = selected_area(field);
            CFRelease(field);
            if (told && !is_blank(told)) { grabbed(told); return; }
        }
        g_grabbing = true;
        // The panel may have been open a moment ago. The keyboard has to be back with the app.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSApp.keyWindow ? 80 : 0) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            g_grabbing = false;
            look();
            g_grabbing = true;
            NSArray *kept = kept_items();
            NSInteger before = g_board.changeCount;
            if (real) press(8, 0);
            await_copy(before, kept, 25);
        });
    }
}

uint64_t clip_grabbed(uint64_t at) { return reply(at ? g_grab_note : g_grabbed); }

/// Where a width x height panel goes beside the selected text: under it, or over it when there is no room. Returns 0 when nobody told where that is.
uint64_t clip_beside(float width, float height, float *x, float *y) {
    @autoreleasepool {
        if (CGRectIsNull(g_grab_at)) return 0;
        // Quartz counts from the top of the first screen, AppKit from its bottom.
        CGFloat floor = NSMaxY(NSScreen.screens[0].frame), top = floor - CGRectGetMinY(g_grab_at), bottom = floor - CGRectGetMaxY(g_grab_at);
        NSPoint middle = NSMakePoint(CGRectGetMidX(g_grab_at), (top + bottom) / 2);
        for (NSScreen *each in NSScreen.screens) {
            if (!NSPointInRect(middle, each.frame)) continue;
            NSRect room = NSInsetRect(each.visibleFrame, 8, 8);
            CGFloat under = bottom - 10 - height, over = top + 10;
            *x = (float)round(MIN(MAX(NSMinX(room), CGRectGetMinX(g_grab_at)), NSMaxX(room) - width));
            *y = (float)round(under >= NSMinY(room) ? under : over + height <= NSMaxY(room) ? over : NSMinY(room));
            return 1;
        }
        return 0;
    }
}

/// The language the text is most likely in, by its code: "en", "uk", or nothing when it is hard to say.
uint64_t clip_language(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *found = [NLLanguageRecognizer dominantLanguageForString:text(bytes, len) ?: @""];
        if ([found isEqual:NLLanguageUndetermined]) found = nil;
        if ([found isEqual:@"nb"]) found = @"no";
        return reply([found componentsSeparatedByString:@"-"].firstObject);
    }
}

/// Copies text as the user would, so it gets into the history too.
static void copy_text(NSString *content) {
    look();
    [g_board clearContents];
    [g_board setString:content forType:NSPasteboardTypeString];
}

void clip_copy(const uint8_t *bytes, size_t len) { @autoreleasepool { copy_text(text(bytes, len)); } }

/// Types `bytes` where the cursor is, through the clipboard, and then puts back what was on it.
/// VOICE_PLACED comes when the app takes the text and VOICE_LEFT when it stays on the clipboard instead:
/// another app is in front now, macOS doesn't let us press ⌘V, or the cursor isn't in a text field.
void clip_type(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        look();
        NSString *content = text(bytes, len);
        bool same = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == g_target;
        if (!same || !clip_may_paste()) {
            copy_text(content);
            voice_tell(VOICE_LEFT, same ? @"rights" : @"moved", nil);
            return;
        }
        Lent *lent = [Lent new];
        lent.text = content;
        lent.before = kept_items();
        NSPasteboardItem *item = [NSPasteboardItem new];
        [item setDataProvider:lent forTypes:@[NSPasteboardTypeString]];
        [item setData:NSData.data forType:OWN];
        [item setData:NSData.data forType:@"org.nspasteboard.TransientType"];
        g_lent = lent;
        [g_board clearContents];
        [g_board writeObjects:@[item]];
        g_count = lent.count = g_board.changeCount;
        if (g_board == NSPasteboard.generalPasteboard) press(9, 0);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (g_lent != lent) return;
            g_lent = nil;
            // A slow app may still ask, so the text stays, now as a copy like any other.
            if (g_board.changeCount == lent.count) copy_text(content);
            voice_tell(VOICE_LEFT, @"field", nil);
        });
    }
}

// MARK: What an entry is

/// "2 KB" and the like. Folders have no size of their own.
static NSString *file_size(NSString *path) {
    NSDictionary *facts = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (!facts || [facts.fileType isEqual:NSFileTypeDirectory]) return nil;
    return [NSByteCountFormatter stringFromByteCount:(long long)facts.fileSize countStyle:NSByteCountFormatterCountStyleFile];
}

/// Lines `label<tab>value` about a file, or nothing when it is gone.
uint64_t clip_file_facts(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *path = text(bytes, len);
        if (![NSFileManager.defaultManager fileExistsAtPath:path]) return reply(nil);
        NSMutableString *out = [NSMutableString new];
        NSString *type = nil;
        [[NSURL fileURLWithPath:path] getResourceValue:&type forKey:NSURLLocalizedTypeDescriptionKey error:nil];
        [out appendFormat:@"%@\t%@\n", say(@"Type", @"Тип", @"Тип"), type ?: say(@"File", @"Файл", @"Файл")];
        CGImageSourceRef source = CGImageSourceCreateWithURL((CFURLRef)[NSURL fileURLWithPath:path], NULL);
        NSString *pixels = source ? size_of_image(source) : @"";
        if (source) CFRelease(source);
        if (pixels.length) [out appendFormat:@"%@\t%@\n", say(@"Dimensions", @"Розміри", @"Размеры"), pixels];
        NSString *size = file_size(path);
        if (size) [out appendFormat:@"%@\t%@\n", say(@"Size", @"Розмір", @"Размер"), size];
        return reply(out);
    }
}

/// The app's name, a tab and its path, or nothing when it isn't installed.
uint64_t clip_app(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSURL *url = len ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:text(bytes, len)] : nil;
        if (!url) return reply(nil);
        NSString *name = [NSFileManager.defaultManager displayNameAtPath:url.path];
        return reply([NSString stringWithFormat:@"%@\t%@", [name hasSuffix:@".app"] ? name.stringByDeletingPathExtension : name, url.path]);
    }
}

/// "Today at 14:05"
uint64_t clip_date(int64_t at) {
    @autoreleasepool {
        NSDateFormatter *format = [NSDateFormatter new];
        format.locale = [NSLocale localeWithLocaleIdentifier:say(@"en_GB", @"uk", @"ru")];
        format.doesRelativeDateFormatting = YES;
        format.dateStyle = NSDateFormatterMediumStyle;
        format.timeStyle = NSDateFormatterShortStyle;
        NSString *date = [format stringFromDate:[NSDate dateWithTimeIntervalSince1970:at]];
        return reply([[date substringToIndex:1].localizedUppercaseString stringByAppendingString:[date substringFromIndex:1]]);
    }
}

/// Where today, yesterday, this week and this month start.
void clip_days(int64_t *today, int64_t *yesterday, int64_t *week, int64_t *month) {
    @autoreleasepool {
        NSCalendar *calendar = NSCalendar.currentCalendar;
        NSDate *now = NSDate.date, *start = [calendar startOfDayForDate:now], *from = nil;
        *today = (int64_t)start.timeIntervalSince1970;
        *yesterday = (int64_t)[calendar dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:start options:0].timeIntervalSince1970;
        [calendar rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&from interval:NULL forDate:now];
        *week = (int64_t)from.timeIntervalSince1970;
        [calendar rangeOfUnit:NSCalendarUnitMonth startDate:&from interval:NULL forDate:now];
        *month = (int64_t)from.timeIntervalSince1970;
    }
}

void clip_reveal(const uint8_t *bytes, size_t len) {
    @autoreleasepool { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:text(bytes, len)]]]; }
}

/// Opens a link, an address or a file in its app. Returns 0 when there is nothing to open.
uint64_t clip_open(uint64_t is_file, const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *what = [text(bytes, len) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (is_file) return [NSFileManager.defaultManager fileExistsAtPath:what] && [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:what]];
        if (![what containsString:@":"]) what = [([what containsString:@"@"] ? @"mailto:" : @"https://") stringByAppendingString:what];
        NSURL *url = [NSURL URLWithString:what];
        return url && [NSWorkspace.sharedWorkspace openURL:url];
    }
}

// MARK: Pictures

/// A finished picture: request, width, height, pixels. Zero width means there is none.
static NSMutableArray<NSArray *> *g_done;
static NSData *g_pixels;

static void finish(uint64_t request, CGImageRef image) {
    size_t w = image ? CGImageGetWidth(image) : 0, h = image ? CGImageGetHeight(image) : 0;
    NSMutableData *pixels = [NSMutableData dataWithLength:w * h * 4];
    if (image && !draw_pixels(pixels.mutableBytes, w, h, ^(CGContextRef ctx) { CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image); })) w = h = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!g_done) g_done = [NSMutableArray new];
        [g_done addObject:@[@(request), @(w), @(h), pixels]];
        choose_code(CODE_PICTURE);
    });
}

/// Draws a file off the main thread, `side` pixels at most. clip_picture gives it when CODE_PICTURE comes.
void clip_draw(uint64_t request, uint64_t side, const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:text(bytes, len)];
        dispatch_async(g_pictures, ^{ @autoreleasepool {
            CGImageSourceRef source = CGImageSourceCreateWithURL((CFURLRef)url, (CFDictionaryRef)@{ (id)kCGImageSourceShouldCache: @NO });
            CGImageRef image = source ? CGImageSourceCreateThumbnailAtIndex(source, 0, (CFDictionaryRef)@{
                (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
                (id)kCGImageSourceThumbnailMaxPixelSize: @(side),
            }) : NULL;
            if (source) CFRelease(source);
            if (image) { finish(request, image); CGImageRelease(image); return; }
            QLThumbnailGenerationRequest *ask = [[QLThumbnailGenerationRequest alloc] initWithFileAtURL:url size:CGSizeMake(side, side) scale:1
                                                                             representationTypes:QLThumbnailGenerationRequestRepresentationTypeAll];
            ask.iconMode = side < 100;
            [QLThumbnailGenerator.sharedGenerator generateBestRepresentationForRequest:ask completionHandler:^(QLThumbnailRepresentation *made, NSError *error) {
                (void)error;
                finish(request, made.CGImage);
            }];
        } });
    }
}

/// Moves to the next finished picture. Returns its request, or 0 when there is none.
uint64_t clip_picture(uint32_t *w, uint32_t *h) {
    NSArray *done = g_done.firstObject;
    if (!done) { g_pixels = nil; return 0; }
    [g_done removeObjectAtIndex:0];
    *w = [done[1] unsignedIntValue];
    *h = [done[2] unsignedIntValue];
    g_pixels = done[3];
    return [done[0] unsignedLongLongValue];
}

void clip_pixels(uint8_t *out, size_t len) { [g_pixels getBytes:out length:MIN(len, g_pixels.length)]; }

// MARK: Text in pictures

static NSString *g_words;

/// Reads the text in a picture off the main thread. clip_words gives it when CODE_WORDS comes.
void clip_read_words(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:text(bytes, len)];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool {
            VNRecognizeTextRequest *ask = [VNRecognizeTextRequest new];
            ask.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
            ask.usesLanguageCorrection = YES;
            ask.automaticallyDetectsLanguage = YES;
            [[[VNImageRequestHandler alloc] initWithURL:url options:@{}] performRequests:@[ask] error:nil];
            NSMutableArray<NSString *> *lines = [NSMutableArray new];
            for (VNRecognizedTextObservation *found in ask.results) {
                NSString *line = [found topCandidates:1].firstObject.string;
                if (line) [lines addObject:line];
            }
            NSString *words = [lines componentsJoinedByString:@"\n"];
            dispatch_async(dispatch_get_main_queue(), ^{ g_words = words; choose_code(CODE_WORDS); });
        } });
    }
}

uint64_t clip_words(void) { return reply(g_words); }

// MARK: Editing

/// A plain window with the entry's text. ⌘↵ saves and Esc cancels, as the palette's own field has one line only.
@interface Editor : NSPanel <NSWindowDelegate>
@property int64_t entry;
@property NSTextView *field;
@end

static Editor *g_editor;
static int64_t g_edited;

@implementation Editor
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)finish:(int64_t)entry {
    if (g_editor != self) return;
    g_editor = nil;
    g_edited = entry;
    g_words = entry ? self.field.string.copy : @"";
    [self orderOut:nil];
    choose_code(CODE_EDITED);
}
- (void)save:(id)sender { (void)sender; [self finish:self.entry]; }
- (void)cancelOperation:(id)sender { (void)sender; [self finish:0]; }
- (BOOL)windowShouldClose:(NSWindow *)sender { (void)sender; [self finish:0]; return NO; }
// The app has no Edit menu, so the usual chords are handled here, by key position for any layout.
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSEventModifierFlags held = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift);
    if (held == (NSEventModifierFlagCommand | NSEventModifierFlagShift) && event.keyCode == 6) { [self.field.undoManager redo]; return YES; }
    if (held != NSEventModifierFlagCommand) return [super performKeyEquivalent:event];
    switch (event.keyCode) {
        case 36: case 76: [self save:nil]; return YES;
        case 0: [self.field selectAll:nil]; return YES;
        case 6: [self.field.undoManager undo]; return YES;
        case 7: [self.field cut:nil]; return YES;
        case 8: [self.field copy:nil]; return YES;
        case 9: [self.field pasteAsPlainText:nil]; return YES;
        case 13: [self finish:0]; return YES;
    }
    return [super performKeyEquivalent:event];
}
@end

/// Opens an entry's text for editing. CODE_EDITED comes when it is over.
void clip_edit(int64_t entry, const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        [g_editor orderOut:nil];
        NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskNonactivatingPanel;
        Editor *editor = [[Editor alloc] initWithContentRect:NSMakeRect(0, 0, 560, 340) styleMask:style backing:NSBackingStoreBuffered defer:NO];
        editor.releasedWhenClosed = NO;
        editor.entry = entry;
        editor.delegate = editor;
        editor.title = say(@"Edit Entry", @"Змінити запис", @"Изменить запись");
        editor.level = NSFloatingWindowLevel;
        // This app is never the active one, and panels hide without that.
        editor.hidesOnDeactivate = NO;
        editor.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        NSView *content = editor.contentView;
        NSScrollView *scroll = [NSTextView scrollableTextView];
        scroll.frame = NSMakeRect(0, 52, content.bounds.size.width, content.bounds.size.height - 52);
        scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        editor.field = scroll.documentView;
        editor.field.richText = NO;
        editor.field.allowsUndo = YES;
        editor.field.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
        editor.field.textContainerInset = NSMakeSize(10, 10);
        editor.field.automaticQuoteSubstitutionEnabled = NO;
        editor.field.automaticDashSubstitutionEnabled = NO;
        editor.field.automaticTextReplacementEnabled = NO;
        editor.field.automaticSpellingCorrectionEnabled = NO;
        editor.field.string = text(bytes, len) ?: @"";
        NSButton *save = [NSButton buttonWithTitle:[say(@"Save", @"Зберегти", @"Сохранить") stringByAppendingString:@"  ⌘↵"] target:editor action:@selector(save:)];
        NSButton *cancel = [NSButton buttonWithTitle:say(@"Cancel", @"Скасувати", @"Отмена") target:editor action:@selector(cancelOperation:)];
        CGFloat right = content.bounds.size.width - 12;
        for (NSButton *button in @[save, cancel]) {
            [button sizeToFit];
            right -= button.frame.size.width;
            [button setFrameOrigin:NSMakePoint(right, (52 - button.frame.size.height) / 2)];
            right -= 8;
            button.autoresizingMask = NSViewMinXMargin;
            [content addSubview:button];
        }
        [content addSubview:scroll];
        g_editor = editor;
        [editor center];
        [editor makeKeyAndOrderFront:nil];
        [editor makeFirstResponder:editor.field];
    }
}

/// The entry whose new text clip_words gives, or 0 when editing was cancelled.
int64_t clip_edited(void) { return g_edited; }
