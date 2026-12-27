// Checks src/clip.m on a clipboard of its own. The user's clipboard is never read or written.
#import "../src/mac.h"

void clip_start(const uint8_t *folder, size_t len);
int32_t clip_next(void);
uint64_t clip_field(uint64_t at);
void clip_reply(uint8_t *out, size_t len);
uint64_t clip_write(uint64_t kind, uint64_t plain, const uint8_t *bytes, size_t len);
void clip_draw(uint64_t request, uint64_t side, const uint8_t *bytes, size_t len);
uint64_t clip_picture(uint32_t *w, uint32_t *h);
void clip_read_words(const uint8_t *bytes, size_t len);
uint64_t clip_words(void);
uint64_t clip_file_facts(const uint8_t *bytes, size_t len);
uint64_t clip_date(int64_t at), clip_grabbed(uint64_t at), clip_language(const uint8_t *bytes, size_t len);
void clip_grab(void);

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

static void pass_time(double seconds) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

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
    NSMutableArray *out = [NSMutableArray new];
    bool (^take)(void) = ^bool {
        for (int32_t kind; (kind = clip_next()) >= 0;) {
            NSString *what = taken(clip_field(1)), *note = taken(clip_field(2));
            [out addObject:note.length ? [NSString stringWithFormat:@"%d %@ %@", kind, note, what.pathExtension] : [NSString stringWithFormat:@"%d %@", kind, what]];
        }
        return out.count >= wanted.count;
    };
    // The clipboard is looked at twice a second, so nothing after 0.7 s means it was skipped.
    if (wanted.count) wait_for(take); else pass_time(0.7);
    take();
    if (![out isEqual:wanted]) printf("  %s: got %s\n", name.UTF8String, out.count ? [out componentsJoinedByString:@" | "].UTF8String : "nothing");
    check(name, [out isEqual:wanted]);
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
        clip_start((const uint8_t *)images.UTF8String, strlen(images.UTF8String));
        pass_time(0.1);

        NSString *string = NSPasteboardTypeString, *file = NSPasteboardTypeFileURL, *png = NSPasteboardTypePNG;
        NSData *red = picture(@"", NSBitmapImageFileTypePNG, NSMakeSize(30, 20)), *tiff = picture(@"", NSBitmapImageFileTypeTIFF, NSMakeSize(40, 25));
        if (part == 1) {
        copy(@"text", @[@{ string: @"привет" }], @[@"0 привет"]);
        copy(@"blank text", @[@{ string: @" \n\t" }], @[]);
        for (NSString *secret in @[@"org.nspasteboard.ConcealedType", @"org.nspasteboard.TransientType", @"com.apple.is-sensitive"]) copy(secret, @[@{ string: @"secret", secret: @"" }], @[]);
        NSString *most = [@"" stringByPaddingToLength:32000 withString:@"я" startingAtIndex:0];
        copy(@"longest text", @[@{ string: most }], @[[@"0 " stringByAppendingString:most]]);
        copy(@"too long text", @[@{ string: [most stringByAppendingString:@"!"] }], @[]);
        } else if (part == 2) {
        copy(@"file before its name", @[@{ file: link_a, string: @"Отчёт a.txt" }], @[[@"2 " stringByAppendingString:a]]);
        copy(@"first file ends on top", @[@{ file: link_a }, @{ file: link_b }], @[[@"2 " stringByAppendingString:b], [@"2 " stringByAppendingString:a]]);
        copy(@"passing file keeps its text", @[@{ file: link_temp, string: @"inline" }], @[@"0 inline"]);
        copy(@"passing file keeps its image", @[@{ file: link_temp, png: red }], @[@"1 30 × 20 png"]);
        copy(@"missing file", @[@{ file: @"file:///nowhere/at/all" }], @[]);
        } else if (part == 3) {
        copy(@"web address", @[@{ NSPasteboardTypeURL: @"https://example.com", string: @"https://example.com" }], @[@"0 https://example.com"]);
        copy(@"tiff becomes png", @[@{ NSPasteboardTypeTIFF: tiff }], @[@"1 40 × 25 png"]);
        copy(@"text before image", @[@{ string: @"cell", png: red }], @[@"0 cell"]);
        copy(@"rtf", @[@{ NSPasteboardTypeRTF: @"{\\rtf1 rich}" }], @[@"0 rich"]);
        copy(@"html", @[@{ NSPasteboardTypeHTML: @"<b>bold</b> и текст" }], @[@"0 bold и текст"]);
        copy(@"broken image", @[@{ png: [NSData dataWithBytes:"no" length:2] }], @[]);

        } else {
        NSString *shot = [root stringByAppendingString:@"/shot.png"];
        [picture(@"Hello clipboard", NSBitmapImageFileTypePNG, NSMakeSize(420, 80)) writeToFile:shot atomically:YES];
        check(@"put text", put(0, 0, @"back") && [[board stringForType:string] isEqual:@"back"]);
        check(@"put image", put(1, 0, shot) && [board dataForType:png].length && [[board stringForType:file] hasSuffix:@"shot.png"] && ![board stringForType:string]);
        check(@"put file", put(2, 0, a) && [[NSURL URLWithString:[board stringForType:file]].path.precomposedStringWithCanonicalMapping isEqual:a] && [[board stringForType:string] isEqual:a]);
        check(@"put path", put(2, 1, a) && ![board stringForType:file] && [[board stringForType:string] isEqual:a]);
        NSInteger count = board.changeCount;
        check(@"put missing", !put(2, 0, @"/nowhere") && !put(1, 0, @"/nowhere.png") && board.changeCount == count);
        pass_time(0.7);
        check(@"own writes are not recorded", clip_next() < 0);
        [board clearContents];
        [board setString:@"just copied" forType:string];
        put(0, 0, @"over it");
        check(@"copy just before a write", wait_for(^bool { return clip_next() == 0; }) && [taken(clip_field(1)) isEqual:@"just copied"]);

        __block uint32_t w = 0, h = 0;
        clip_draw(7, 100, (const uint8_t *)shot.UTF8String, strlen(shot.UTF8String));
        check(@"image drawn small", wait_for(^bool { return clip_picture(&w, &h) == 7; }) && w == 100 && h == 19);
        clip_draw(8, 64, (const uint8_t *)a.UTF8String, strlen(a.UTF8String));
        check(@"file drawn", wait_for(^bool { return clip_picture(&w, &h) == 8; }) && w > 0 && w <= 64);
        clip_draw(9, 64, (const uint8_t *)"/nowhere", 8);
        check(@"missing file not drawn", wait_for(^bool { return clip_picture(&w, &h) == 9; }));
        clip_read_words((const uint8_t *)shot.UTF8String, strlen(shot.UTF8String));
        check(@"text in image", wait_for(^bool { return [taken(clip_words()).lowercaseString isEqual:@"hello clipboard"]; }));
        check(@"facts", [taken(clip_file_facts((const uint8_t *)shot.UTF8String, strlen(shot.UTF8String))) containsString:@"Dimensions\t420 × 80\n"]);
        check(@"date", [taken(clip_date(time(NULL))) hasPrefix:@"Today"]);
        // The app in front answers our ⌘C a moment later. Here this does it.
        [board clearContents];
        [board writeObjects:@[({ NSPasteboardItem *item = [NSPasteboardItem new]; [item setString:@"mine" forType:string]; [item setString:@"<i>mine</i>" forType:NSPasteboardTypeHTML]; item; })]];
        wait_for(^bool { return clip_next() == 0; });
        clip_grab();
        pass_time(0.1);
        [board clearContents];
        [board setString:@"выделено" forType:string];
        check(@"selected text", wait_for(^bool { return [taken(clip_grabbed(0)) isEqual:@"выделено"]; }));
        check(@"the clipboard is put back", [[board stringForType:string] isEqual:@"mine"] && [[board stringForType:NSPasteboardTypeHTML] isEqual:@"<i>mine</i>"]);
        pass_time(0.7);
        check(@"selected text is not recorded", clip_next() < 0);
        clip_grab();
        check(@"nothing selected", wait_for(^bool { return !taken(clip_grabbed(0)).length; }) && [[board stringForType:string] isEqual:@"mine"]);
        NSString *(^language)(NSString *) = ^(NSString *s) { return taken(clip_language((const uint8_t *)s.UTF8String, strlen(s.UTF8String))); };
        check(@"languages", [language(@"Please send me the report before noon.") isEqual:@"en"] && [language(@"Доброго дня! Зустрічаємося о десятій.") isEqual:@"uk"] && [language(@"Завтра не успею доделать отчёт.") isEqual:@"ru"] && [language(@"42") isEqual:@""]);

        }
        [board releaseGlobally];
        [files removeItemAtPath:temp error:nil];
        printf("clip %d: %d of %d passed\n", part, g_all - g_bad, g_all);
        return g_bad != 0;
    }
}
