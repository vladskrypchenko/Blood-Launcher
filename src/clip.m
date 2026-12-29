// The clipboard: watching it, putting an entry back, and pasting into the app in front. What to keep of a copy is in copies.blood.
// Everything runs on the main thread but reading and writing pictures. Blood hears of copies through the pipe.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <ImageIO/ImageIO.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Vision/Vision.h>
#include "mac.h"

// Kinds, matched in kind.blood.
enum { KIND_TEXT = 0, KIND_IMAGE = 1, KIND_FILE = 2 };

static const NSUInteger MAX_HTML = 256 * 1024;

/// Marks what this app put on the clipboard, so it isn't recorded again.
static NSPasteboardType const OWN = @"dev.blouncher.own";

static NSPasteboard *g_board;
static NSInteger g_count;
static dispatch_source_t g_timer;
static NSString *g_images;
static dispatch_queue_t g_disk, g_pictures;
/// Files of copied pictures Blood hasn't taken yet, in the order of copying. One that could not be saved is empty.
static NSMutableArray<NSString *> *g_saved;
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

// MARK: Copies

static bool is_blank(NSString *text) { return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0; }

static NSString *rich_text(NSPasteboard *board) {
    for (NSArray *way in @[@[NSPasteboardTypeRTF, NSRTFTextDocumentType], @[NSPasteboardTypeHTML, NSHTMLTextDocumentType]]) {
        NSData *data = [board dataForType:way[0]];
        if (!data.length || (way[0] == NSPasteboardTypeHTML && data.length > MAX_HTML)) continue;
        NSDictionary *how = @{ NSDocumentTypeDocumentAttribute: way[1], NSCharacterEncodingDocumentAttribute: @(NSUTF8StringEncoding) };
        NSString *text = [[NSAttributedString alloc] initWithData:data options:how documentAttributes:nil error:nil].string;
        if (text && !is_blank(text)) return text;
    }
    return nil;
}

/// The text of a copy that has only a formatted one.
uint64_t clip_rich(void) { @autoreleasepool { return reply(rich_text(g_board)); } }

NSPasteboard *clip_board(void) { return g_board; }

/// Whether something was copied since the last look, and marks it as seen. While the user is away nothing is.
uint64_t clip_changed(void) {
    if (!g_timer || g_grabbing || g_board.changeCount == g_count) return 0;
    g_count = g_board.changeCount;
    return 1;
}

/// Saves the copied picture as PNG. clip_saved gives its file when CODE_COPIED comes. Returns 0 when there is none.
uint64_t clip_save_picture(uint64_t is_png) {
    @autoreleasepool {
        NSData *data = [g_board dataForType:is_png ? NSPasteboardTypePNG : NSPasteboardTypeTIFF];
        if (!data.length) return 0;
        NSString *path = [NSString stringWithFormat:@"%@/%@.png", g_images, NSUUID.UUID.UUIDString];
        dispatch_async(g_disk, ^{
            CGImageSourceRef source = CGImageSourceCreateWithData((CFDataRef)data, NULL);
            NSData *png = is_png && source && CGImageSourceGetCount(source) ? data : nil;
            if (source && !is_png) {
                NSMutableData *out = [NSMutableData new];
                CGImageDestinationRef to = CGImageDestinationCreateWithData((CFMutableDataRef)out, (CFStringRef)UTTypePNG.identifier, 1, NULL);
                CGImageDestinationAddImageFromSource(to, source, 0, NULL);
                if (CGImageDestinationFinalize(to)) png = out;
                CFRelease(to);
            }
            if (source) CFRelease(source);
            NSError *error = nil;
            bool saved = png && [png writeToFile:path options:NSDataWritingAtomic error:&error];
            if (!saved) fprintf(stderr, "blouncher: copied image not saved: %s\n", error.localizedDescription.UTF8String ?: "unreadable");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!g_saved) g_saved = [NSMutableArray new];
                [g_saved addObject:saved ? path : @""];
                choose_code(CODE_COPIED);
            });
        });
        return 1;
    }
}

/// The file of the next picture and a line end, only the line end when it could not be saved, or nothing when there is none.
uint64_t clip_saved(void) {
    NSString *path = g_saved.firstObject;
    if (!path) return reply(nil);
    [g_saved removeObjectAtIndex:0];
    return reply([path stringByAppendingString:@"\n"]);
}

static void watch(bool on) {
    if (g_timer) dispatch_source_cancel(g_timer);
    g_timer = nil;
    if (!on) return;
    g_count = g_board.changeCount;
    g_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(g_timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2, NSEC_PER_SEC / 10);
    dispatch_source_set_event_handler(g_timer, ^{ if (!g_grabbing && g_board.changeCount != g_count) choose_code(CODE_COPIED); });
    dispatch_activate(g_timer);
}

/// Starts watching. CODE_COPIED tells that something was copied. Pictures go to `folder`. $BLOUNCHER_PASTEBOARD names a clipboard for tests.
void clip_start(const uint8_t *folder, size_t len) {
    @autoreleasepool {
        g_images = text(folder, len);
        [NSFileManager.defaultManager createDirectoryAtPath:g_images withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0700 } error:nil];
        g_disk = dispatch_queue_create("dev.blouncher.disk", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        g_pictures = dispatch_queue_create("dev.blouncher.pictures", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        const char *name = getenv("BLOUNCHER_PASTEBOARD");
        g_board = name ? [NSPasteboard pasteboardWithName:@(name)] : NSPasteboard.generalPasteboard;
        // Another user's copies are none of ours.
        NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
        [center addObserverForName:NSWorkspaceSessionDidResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { (void)n; watch(false); }];
        [center addObserverForName:NSWorkspaceSessionDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { (void)n; watch(true); }];
        watch(true);
    }
}

// MARK: Putting an entry back

/// Puts an entry on the clipboard. `plain` leaves only text: for a file, its path. Returns 0 when the file is gone.
uint64_t clip_write(uint64_t kind, uint64_t plain, const uint8_t *bytes, size_t len) {
    @autoreleasepool {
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

/// Whether this is the user's clipboard and not one for tests.
uint64_t clip_is_real(void) { return g_board == NSPasteboard.generalPasteboard; }

/// Remembers the app in front, which is where pasting goes.
void clip_aim(void) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (front.processIdentifier != getpid()) g_target = front.processIdentifier;
}

int32_t clip_target(void) { return g_target; }

/// Whether macOS lets this app press ⌘V. When not, shows its question, which leads to the setting.
uint64_t clip_may_paste(void) {
    // With a clipboard for tests no keys are pressed: they would paste the user's own.
    if (g_board != NSPasteboard.generalPasteboard) return 1;
    @autoreleasepool { return may_control([NSRunningApplication runningApplicationWithProcessIdentifier:g_target].bundleIdentifier); }
}

/// For key presses of our own. Keys the user still holds must not turn them into something else.
static CGEventSourceRef own_keys(void) {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateCombinedSessionState);
    CGEventSourceSetLocalEventsFilterDuringSuppressionState(source, kCGEventFilterMaskPermitLocalMouseEvents | kCGEventFilterMaskPermitSystemDefinedEvents, kCGEventSuppressionStateSuppressionInterval);
    return source;
}

/// Presses ⌘ and the key at `code` in the app `pid`, or in the one in front when 0.
static void press(CGKeyCode code, pid_t pid) {
    CGEventSourceRef source = own_keys();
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

/// Whether an app has only promised this, to make it when asked. Asking for it from here can hang or fail, and it can't be put back.
static bool is_promised(NSPasteboardType type) {
    return [type.lowercaseString containsString:@"promise"];
}

/// Whether the clipboard holds what could not be put back once something else was on it. So it is too when it can't be read.
static bool is_irreplaceable(void) {
    NSArray<NSPasteboardItem *> *items = g_board.pasteboardItems;
    if (!items) return true;
    for (NSPasteboardType type in g_board.types) if (is_promised(type)) return true;
    for (NSPasteboardItem *item in items) for (NSPasteboardType type in item.types) if (is_promised(type)) return true;
    return false;
}

static const NSUInteger MOST_KEYED = 1000;

/// Whether `content` can come as key presses: not too long, and nothing in it would act as a key, like a line end.
static bool can_be_keyed(NSString *content) {
    return content.length <= MOST_KEYED && [content rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound
        && [content rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location == NSNotFound;
}

/// Types `content` as key presses, some letters with each, and leaves the clipboard alone.
static void key_in(NSString *content) {
    if (g_board != NSPasteboard.generalPasteboard) return;
    CGEventSourceRef source = own_keys();
    for (NSUInteger at = 0, end; at < content.length; at = end) {
        // macOS takes 20 at most. Halves of one letter stay together.
        end = MIN(at + 16, content.length);
        if (end < content.length && CFStringIsSurrogateHighCharacter([content characterAtIndex:end - 1])) end--;
        unichar some[16];
        [content getCharacters:some range:NSMakeRange(at, end - at)];
        for (int down = 1; down >= 0; down--) {
            CGEventRef key = CGEventCreateKeyboardEvent(source, 0, down);
            CGEventSetFlags(key, 0);
            CGEventKeyboardSetUnicodeString(key, end - at, some);
            CGEventPost(kCGSessionEventTap, key);
            CFRelease(key);
        }
    }
    CFRelease(source);
}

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

// MARK: Taking the selected text

static NSString *g_grabbed;

/// A copy of what is on the clipboard, without what is only promised.
static NSArray<NSPasteboardItem *> *kept_items(void) {
    NSMutableArray<NSPasteboardItem *> *all = [NSMutableArray new];
    for (NSPasteboardItem *item in g_board.pasteboardItems) {
        NSPasteboardItem *kept = [NSPasteboardItem new];
        for (NSPasteboardType type in item.types) {
            NSData *data = is_promised(type) ? nil : [item dataForType:type];
            if (data) [kept setData:data forType:type];
        }
        if (kept.types.count) [all addObject:kept];
    }
    return all;
}

static void grabbed(NSString *found) {
    g_grabbing = false;
    g_grabbed = found;
    choose_code(CODE_GRABBED);
}

/// Waits for the app to answer our ⌘C, then puts back what was on the clipboard.
static void await_copy(NSInteger before, NSArray<NSPasteboardItem *> *kept, int tries) {
    if (g_board.changeCount == before) {
        if (tries) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ await_copy(before, kept, tries - 1); }); return; }
        grabbed(nil);
        return;
    }
    NSString *found = [g_board stringForType:NSPasteboardTypeString] ?: rich_text(g_board);
    [g_board clearContents];
    if (kept.count) [g_board writeObjects:kept];
    g_count = g_board.changeCount;
    grabbed(found);
}

/// Presses ⌘C once nothing the user has copied is left to be seen.
static void copy_selected(int tries) {
    if (g_board.changeCount != g_count && tries) {
        choose_code(CODE_COPIED);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ copy_selected(tries - 1); });
        return;
    }
    g_grabbing = true;
    NSArray *kept = kept_items();
    NSInteger before = g_board.changeCount;
    if (clip_is_real()) press(8, 0);
    await_copy(before, kept, 25);
}

/// Has the app in front copy what is selected there, and puts the clipboard back. clip_grabbed gives the text when CODE_GRABBED comes.
void clip_copy_selected(void) {
    // The panel may have been open a moment ago. The keyboard has to be back with the app.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSApp.keyWindow ? 80 : 0) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ copy_selected(40); });
}

uint64_t clip_grabbed(void) { return reply(g_grabbed); }

/// Copies text as the user would, so it gets into the history too.
static void copy_text(NSString *content) {
    [g_board clearContents];
    [g_board setString:content forType:NSPasteboardTypeString];
}

void clip_copy(const uint8_t *bytes, size_t len) { @autoreleasepool { copy_text(text(bytes, len)); } }

/// Types `bytes` where the cursor is, through the clipboard, and then puts back what was on it. What could not be put back stays there, and the text comes as key presses.
/// VOICE_PLACED comes when the app takes the text and VOICE_LEFT when it stays on the clipboard instead:
/// another app is in front now, macOS doesn't let us press ⌘V, or the cursor isn't in a text field.
void clip_type(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        NSString *content = text(bytes, len);
        bool same = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == g_target;
        if (!same || !clip_may_paste()) {
            copy_text(content);
            voice_tell(VOICE_LEFT, same ? @"rights" : @"moved", nil);
            return;
        }
        if (can_be_keyed(content) && is_irreplaceable()) {
            key_in(content);
            voice_tell(VOICE_PLACED, nil, nil);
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
