// Checks src/clip.m, and through build/copies-check src/copies.blood, on clipboards of its own. The user's clipboard is never read or written.
#import "../src/mac.h"
#import <objc/runtime.h>

void clip_start(const uint8_t *folder, size_t len);
uint64_t clip_changed(void);
void clip_reply(uint8_t *out, size_t len);
uint64_t clip_look(uint64_t html);
uint64_t clip_pack(const uint8_t *bytes, size_t len);
void clip_dress(uint64_t html, const uint8_t *bytes, size_t len);
uint64_t clip_write(uint64_t kind, uint64_t plain, const uint8_t *bytes, size_t len);
void clip_draw(uint64_t request, uint64_t side, const uint8_t *bytes, size_t len);
uint64_t clip_picture(uint32_t *w, uint32_t *h);
void clip_read_words(const uint8_t *bytes, size_t len);
uint64_t clip_words(void);
uint64_t clip_grabbed(void);
void clip_copy_selected(void);
void clip_aim(void);
void clip_type(const uint8_t *bytes, size_t len);
uint64_t clip_is_from(const uint8_t *bytes, size_t len);
void clip_enlarge(const uint8_t *bytes, size_t len);
uint64_t clip_enlarged(void);

static int g_bad, g_all;
static NSPasteboard *board;

static void check(NSString *what, bool ok) {
    g_all++;
    if (!ok) { g_bad++; printf("FAILED %s\n", what.UTF8String); }
}

static NSString *taken(uint64_t size) {
    NSMutableData *data = [NSMutableData dataWithLength:size];
    clip_reply(data.mutableBytes, size);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static bool wait_for(bool (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!ready()) {
        if (end.timeIntervalSinceNow < 0) return false;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    return true;
}

/// Keeps its promise only when asked, and remembers that it was.
@interface Promise : NSObject <NSPasteboardItemDataProvider>
@property bool asked;
@end
@implementation Promise
- (void)pasteboard:(NSPasteboard *)from item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type { (void)from; self.asked = true; [item setString:@"made" forType:type]; }
@end

static void type_in(NSString *what) { clip_type((const uint8_t *)what.UTF8String, strlen(what.UTF8String)); }

static void pass_time(double seconds) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

/// What copies-check has said about this clipboard, by lines.
static NSMutableArray<NSString *> *g_heard;

/// Starts copies-check, which watches the clipboard as the app does.
static NSTask *watcher(NSString *name, NSString *folder) {
    g_heard = [NSMutableArray new];
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"build/copies-check"];
    task.arguments = @[@"log", folder];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"BLOUNCHER_PASTEBOARD"] = name;
    task.environment = env;
    NSPipe *out = [NSPipe pipe];
    task.standardOutput = out;
    NSMutableData *rest = [NSMutableData new];
    out.fileHandleForReading.readabilityHandler = ^(NSFileHandle *from) {
        NSData *data = from.availableData;
        if (!data.length) { from.readabilityHandler = nil; return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            [rest appendData:data];
            for (NSRange end; (end = [rest rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, rest.length)]).length;) {
                [g_heard addObject:[[NSString alloc] initWithData:[rest subdataWithRange:NSMakeRange(0, end.location)] encoding:NSUTF8StringEncoding]];
                [rest replaceBytesInRange:NSMakeRange(0, NSMaxRange(end)) withBytes:NULL length:0];
            }
        });
    };
    [task launchAndReturnError:nil];
    check(@"copies-check started", wait_for(^bool { return [g_heard containsObject:@"ready"]; }));
    [g_heard removeAllObjects];
    return task;
}

/// Copies `items` and checks what gets recorded, as "kind text", in order.
static void copy(NSString *name, NSArray<NSDictionary<NSString *, id> *> *items, NSArray<NSString *> *wanted) {
    NSMutableArray *made = [NSMutableArray new];
    for (NSDictionary *each in items) {
        NSPasteboardItem *item = [NSPasteboardItem new];
        for (NSString *type in each) {
            if ([each[type] isKindOfClass:NSData.class]) [item setData:each[type] forType:type];
            else [item setString:each[type] forType:type];
        }
        [made addObject:item];
    }
    [board clearContents];
    [board writeObjects:made];
    // "seen" says that the copy was looked at. A picture comes later, and one that isn't kept would too.
    wait_for(^bool { return [g_heard containsObject:@"seen"] && g_heard.count > wanted.count; });
    pass_time(wanted.count ? 0.05 : 0.2);
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *line in g_heard) if (![line isEqual:@"seen"]) [out addObject:[line hasPrefix:@"1 "] ? [NSString stringWithFormat:@"%@ %@", [line componentsSeparatedByString:@" /"][0], line.pathExtension] : line];
    if (![out isEqual:wanted]) printf("  %s: got %s\n", name.UTF8String, out.count ? [out componentsJoinedByString:@" | "].UTF8String : "nothing");
    check(name, [out isEqual:wanted]);
    [g_heard removeAllObjects];
}

static NSData *picture(NSString *words, NSBitmapImageFileType type, NSSize size) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)size.width pixelsHigh:(NSInteger)size.height
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSColor.whiteColor set];
    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    [words drawAtPoint:NSMakePoint(10, 10) withAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:36], NSForegroundColorAttributeName: NSColor.blackColor }];
    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:type properties:@{}];
}

static uint64_t put(uint64_t kind, uint64_t plain, NSString *what) { return clip_write(kind, plain, (const uint8_t *)what.UTF8String, strlen(what.UTF8String)); }

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        int part = atoi(argv[2]);
        NSString *name = [@"dev.blouncher.test." stringByAppendingString:NSUUID.UUID.UUIDString], *root = @(argv[1]);
        setenv("BLOUNCHER_PASTEBOARD", name.UTF8String, 1);
        board = [NSPasteboard pasteboardWithName:name];
        NSFileManager *files = NSFileManager.defaultManager;
        NSString *a = [root stringByAppendingString:@"/Отчёт a.txt"], *b = [root stringByAppendingString:@"/b.txt"], *temp = [NSString stringWithFormat:@"%@blouncher-test-%d.txt", NSTemporaryDirectory(), part];
        for (NSString *path in @[a, b, temp]) [files createFileAtPath:path contents:[NSData dataWithBytes:"text" length:4] attributes:nil];
        NSString *link_a = [NSURL fileURLWithPath:a].absoluteString, *link_b = [NSURL fileURLWithPath:b].absoluteString, *link_temp = [NSURL fileURLWithPath:temp].absoluteString;
        NSString *images = [root stringByAppendingString:@"/images"];
        NSTask *task = nil;
        if (part < 4) task = watcher(name, images);
        else { clip_start((const uint8_t *)images.UTF8String, strlen(images.UTF8String)); pass_time(0.1); }

        NSString *string = NSPasteboardTypeString, *file = NSPasteboardTypeFileURL, *png = NSPasteboardTypePNG;
        NSData *red = picture(@"", NSBitmapImageFileTypePNG, NSMakeSize(30, 20)), *tiff = picture(@"", NSBitmapImageFileTypeTIFF, NSMakeSize(40, 25));
        if (part == 1) {
        copy(@"text", @[@{ string: @"привет" }], @[@"0 привет"]);
        copy(@"blank text", @[@{ string: @" \n\t" }], @[]);
        for (NSString *secret in @[@"org.nspasteboard.ConcealedType", @"org.nspasteboard.TransientType", @"com.apple.is-sensitive", @"org.nspasteboard.AutoGeneratedType", @"com.agilebits.onepassword"]) copy(secret, @[@{ string: @"secret", secret: @"" }], @[]);
        NSString *most = [@"" stringByPaddingToLength:32000 withString:@"я" startingAtIndex:0];
        copy(@"longest text", @[@{ string: most }], @[[@"0 " stringByAppendingString:most]]);
        // Put together here, so that nothing takes this file for a leak.
        NSString *key = [@"gh" stringByAppendingString:@"p_a8Kd03mZqX7vR2bN9cTf5HjW1yPs6GuE4LoB"];
        copy(@"a key", @[@{ string: [NSString stringWithFormat:@"TOKEN=%@", key] }], @[]);
        copy(@"a key in formatted text", @[@{ NSPasteboardTypeRTF: [NSString stringWithFormat:@"{\\rtf1 %@}", key] }], @[]);
        copy(@"too long text", @[@{ string: [most stringByAppendingString:@"!"] }], @[]);
        } else if (part == 2) {
        copy(@"file before its name", @[@{ file: link_a, string: @"Отчёт a.txt" }], @[[@"2 " stringByAppendingString:a]]);
        copy(@"first file ends on top", @[@{ file: link_a }, @{ file: link_b }], @[[@"2 " stringByAppendingString:b], [@"2 " stringByAppendingString:a]]);
        copy(@"passing file keeps its text", @[@{ file: link_temp, string: @"inline" }], @[@"0 inline"]);
        copy(@"passing file keeps its image", @[@{ file: link_temp, png: red }], @[@"1 30 × 20 png"]);
        copy(@"missing file", @[@{ file: @"file:///nowhere/at/all" }], @[]);
        } else if (part == 3) {
        copy(@"web address", @[@{ NSPasteboardTypeURL: @"https://example.com", string: @"https://example.com" }], @[@"4 https://example.com"]);
        copy(@"tiff becomes png", @[@{ NSPasteboardTypeTIFF: tiff }], @[@"1 40 × 25 png"]);
        copy(@"text before image", @[@{ string: @"cell", png: red }], @[@"0 cell"]);
        copy(@"rtf", @[@{ NSPasteboardTypeRTF: @"{\\rtf1 rich}" }], @[@"0 rich +rtf"]);
        copy(@"html", @[@{ NSPasteboardTypeHTML: @"<b>bold</b> и текст" }], @[@"0 bold и текст +html"]);
        copy(@"text with formatting", @[@{ string: @"bold", NSPasteboardTypeRTF: @"{\\rtf1 \\b bold}", NSPasteboardTypeHTML: @"<b>bold</b>" }], @[@"0 bold +rtf +html"]);
        NSString *hidden = [@"gh" stringByAppendingString:@"p_a8Kd03mZqX7vR2bN9cTf5HjW1yPs6GuE4LoB"];
        copy(@"a key hidden in the formatting", @[@{ string: @"docs", NSPasteboardTypeHTML: [NSString stringWithFormat:@"<a href='https://a.b/?t=%@'>docs</a>", hidden] }], @[@"0 docs"]);
        copy(@"too much formatting", @[@{ string: @"big", NSPasteboardTypeHTML: [@"<b>big</b>" stringByPaddingToLength:600000 withString:@" " startingAtIndex:0] }], @[@"0 big"]);
        copy(@"broken image", @[@{ png: [NSData dataWithBytes:"no" length:2] }], @[]);

        } else {
        NSString *shot = [root stringByAppendingString:@"/shot.png"];
        [picture(@"Hello clipboard", NSBitmapImageFileTypePNG, NSMakeSize(420, 80)) writeToFile:shot atomically:YES];
        check(@"put text", put(0, 0, @"back") && [[board stringForType:string] isEqual:@"back"]);
        NSData *looks[2];
        [board clearContents];
        [board writeObjects:@[({ NSPasteboardItem *item = [NSPasteboardItem new]; [item setString:@"{\\rtf1 \\b back}" forType:NSPasteboardTypeRTF]; [item setString:@"<b>back</b>" forType:NSPasteboardTypeHTML]; item; })]];
        for (int html = 0; html < 2; html++) {
            NSMutableData *raw = [NSMutableData dataWithLength:clip_look(html)];
            clip_reply(raw.mutableBytes, raw.length);
            NSMutableData *packed = [NSMutableData dataWithLength:clip_pack(raw.bytes, raw.length)];
            clip_reply(packed.mutableBytes, packed.length);
            looks[html] = packed;
        }
        for (int html = 0; html < 2; html++) clip_dress(html, looks[html].bytes, looks[html].length);
        check(@"put text with formatting", put(0, 0, @"back") && [[board stringForType:string] isEqual:@"back"] && [[board stringForType:NSPasteboardTypeRTF] isEqual:@"{\\rtf1 \\b back}"] && [[board stringForType:NSPasteboardTypeHTML] isEqual:@"<b>back</b>"]);
        check(@"formatting is not left for the next text", put(0, 0, @"next") && ![board dataForType:NSPasteboardTypeRTF] && ![board dataForType:NSPasteboardTypeHTML]);
        check(@"put image", put(1, 0, shot) && [board dataForType:png].length && [[board stringForType:file] hasSuffix:@"shot.png"] && ![board stringForType:string]);
        check(@"put file", put(2, 0, a) && [[NSURL URLWithString:[board stringForType:file]].path.precomposedStringWithCanonicalMapping isEqual:a] && [[board stringForType:string] isEqual:a]);
        check(@"put path", put(2, 1, a) && ![board stringForType:file] && [[board stringForType:string] isEqual:a]);
        NSInteger count = board.changeCount;
        check(@"put missing", !put(2, 0, @"/nowhere") && !put(1, 0, @"/nowhere.png") && board.changeCount == count);
        check(@"own writes are not recorded", !clip_changed());
        [board clearContents];
        check(@"a copy is told of once", clip_changed() && !clip_changed());

        __block uint32_t w = 0, h = 0;
        clip_draw(7, 100, (const uint8_t *)shot.UTF8String, strlen(shot.UTF8String));
        check(@"image drawn small", wait_for(^bool { return clip_picture(&w, &h) == 7; }) && w == 100 && h == 19);
        clip_draw(8, 64, (const uint8_t *)a.UTF8String, strlen(a.UTF8String));
        check(@"file drawn", wait_for(^bool { return clip_picture(&w, &h) == 8; }) && w > 0 && w <= 64);
        clip_draw(9, 64, (const uint8_t *)"/nowhere", 8);
        check(@"missing file not drawn", wait_for(^bool { return clip_picture(&w, &h) == 9; }));

        NSString *front = NSWorkspace.sharedWorkspace.frontmostApplication.bundleURL.path;
        check(@"the app a copy comes from", clip_is_from((const uint8_t *)front.UTF8String, strlen(front.UTF8String)) && !clip_is_from((const uint8_t *)"/nowhere.app", 12));

        // Behind all other windows, so that nobody is bothered.
        method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(orderFrontRegardless)), imp_implementationWithBlock(^(NSWindow *window) { window.ignoresMouseEvents = YES; [window orderBack:nil]; }));
        NSWindow *(^easel)(void) = ^NSWindow *{ for (NSWindow *each in NSApp.windows) if (each.visible) return each; return nil; };
        clip_enlarge((const uint8_t *)shot.UTF8String, strlen(shot.UTF8String));
        check(@"image looked at", wait_for(^bool { return clip_enlarged(); }) && !easel().canBecomeKeyWindow && easel().contentView.layer.contents && [easel().title isEqual:@"shot.png"]);
        clip_enlarge((const uint8_t *)a.UTF8String, strlen(a.UTF8String));
        check(@"then a file", wait_for(^bool { return [easel().title isEqual:a.lastPathComponent]; }) && easel().frame.size.width <= NSScreen.mainScreen.visibleFrame.size.width);
        clip_enlarge((const uint8_t *)shot.UTF8String, strlen(shot.UTF8String));
        clip_enlarge(NULL, 0);
        pass_time(0.3);
        check(@"what comes too late is not shown", !clip_enlarged());
        clip_read_words((const uint8_t *)shot.UTF8String, strlen(shot.UTF8String));
        check(@"text in image", wait_for(^bool { return [taken(clip_words()).lowercaseString isEqual:@"hello clipboard"]; }));
        // The app in front answers our ⌘C a moment later. Here this does it.
        [board clearContents];
        [board writeObjects:@[({ NSPasteboardItem *item = [NSPasteboardItem new]; [item setString:@"mine" forType:string]; [item setString:@"<i>mine</i>" forType:NSPasteboardTypeHTML]; item; })]];
        clip_copy_selected();
        pass_time(0.06);
        check(@"a copy nobody has seen yet is still there", [[board stringForType:string] isEqual:@"mine"] && clip_changed());
        pass_time(0.1);
        [board clearContents];
        [board setString:@"выделено" forType:string];
        check(@"what comes for our ⌘C is not a copy", !clip_changed());
        check(@"selected text", wait_for(^bool { return [taken(clip_grabbed()) isEqual:@"выделено"]; }));
        check(@"the clipboard is put back", [[board stringForType:string] isEqual:@"mine"] && [[board stringForType:NSPasteboardTypeHTML] isEqual:@"<i>mine</i>"]);
        check(@"nor is putting it back", !clip_changed());
        clip_copy_selected();
        check(@"nothing selected", wait_for(^bool { return !taken(clip_grabbed()).length; }) && [[board stringForType:string] isEqual:@"mine"]);

        // Dictated text goes through the clipboard and gives it back.
        clip_aim();
        type_in(@"сказано");
        check(@"text comes through the clipboard", [[board stringForType:string] isEqual:@"сказано"]);
        check(@"which is then put back", wait_for(^bool { return [[board stringForType:string] isEqual:@"mine"] && [[board stringForType:NSPasteboardTypeHTML] isEqual:@"<i>mine</i>"]; }) && !clip_changed());
        // What an app has only promised can't be given back, so the clipboard isn't touched, nor the app asked.
        Promise *promise = [Promise new];
        NSPasteboardItem *promised = [NSPasteboardItem new];
        [promised setDataProvider:promise forTypes:@[@"com.apple.pasteboard.promised-file-url"]];
        [promised setString:@"photo" forType:string];
        [board clearContents];
        [board writeObjects:@[promised]];
        count = board.changeCount;
        type_in(@"сказано 👍🏽");
        pass_time(0.1);
        check(@"promised files stay on the clipboard", board.changeCount == count && !promise.asked);
        // A line end would act as a key.
        type_in(@"раз\nдва");
        check(@"text of more lines still goes through it", [[board stringForType:string] isEqual:@"раз\nдва"]);
        check(@"and nobody is asked for the files", wait_for(^bool { return [[board stringForType:string] isEqual:@"photo"]; }) && !promise.asked);

        }
        [task terminate];
        [board releaseGlobally];
        [files removeItemAtPath:temp error:nil];
        printf("clip %d: %d of %d passed\n", part, g_all - g_bad, g_all);
        return g_bad != 0;
    }
}
