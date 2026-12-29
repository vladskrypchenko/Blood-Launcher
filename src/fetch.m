// Downloading the models of speech and of translation: one file after another, each checked, unpacked and put in place.
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#include <zlib.h>
#include "mac.h"

@implementation Piece
+ (Piece *)of:(NSString *)from to:(NSString *)to sum:(NSString *)sum size:(int64_t)size {
    Piece *out = [Piece new];
    out.from = from;
    out.to = to;
    out.sum = sum;
    out.size = size;
    return out;
}
@end

static NSData *unpacked(NSData *data) {
    NSMutableData *out = [NSMutableData dataWithLength:data.length * 2];
    z_stream z = { .next_in = (Bytef *)data.bytes, .avail_in = (uInt)data.length };
    if (inflateInit2(&z, 16 + MAX_WBITS) != Z_OK) return nil;
    int status = Z_OK;
    while (status == Z_OK) {
        if (z.total_out == out.length) out.length *= 2;
        z.next_out = (Bytef *)out.mutableBytes + z.total_out;
        z.avail_out = (uInt)(out.length - z.total_out);
        status = inflate(&z, Z_NO_FLUSH);
    }
    out.length = z.total_out;
    inflateEnd(&z);
    return status == Z_STREAM_END ? out : nil;
}

/// A sum of 64 signs is a SHA-256. One of 40 is the name git has for the file.
static bool is_genuine(NSData *data, NSString *wanted) {
    unsigned char sum[CC_SHA256_DIGEST_LENGTH];
    size_t size = CC_SHA256_DIGEST_LENGTH;
    if (wanted.length == size * 2) CC_SHA256(data.bytes, (CC_LONG)data.length, sum);
    else {
        size = CC_SHA1_DIGEST_LENGTH;
        char head[32];
        CC_SHA1_CTX all;
        CC_SHA1_Init(&all);
        CC_SHA1_Update(&all, head, (CC_LONG)snprintf(head, sizeof(head), "blob %lu", (unsigned long)data.length) + 1);
        CC_SHA1_Update(&all, data.bytes, (CC_LONG)data.length);
        CC_SHA1_Final(sum, &all);
    }
    NSMutableString *hex = [NSMutableString new];
    for (size_t i = 0; i < size; i++) [hex appendFormat:@"%02x", sum[i]];
    return data && [hex isEqual:wanted];
}

@interface Fetch () <NSURLSessionDownloadDelegate>
@property NSArray<Piece *> *pieces;
@property NSString *url, *folder;
@property (copy) void (^tell)(int64_t, NSString *);
@property NSURLSession *session;
@property NSUInteger step;
@property int64_t percent;
@property bool stopped;
@end

@implementation Fetch
+ (Fetch *)begin:(NSArray<Piece *> *)pieces from:(NSString *)url to:(NSString *)folder tell:(void (^)(int64_t, NSString *))tell {
    Fetch *out = [Fetch new];
    out.pieces = pieces;
    out.url = url;
    out.folder = folder;
    out.tell = tell;
    out.percent = -1;
    out.session = private_session(out, nil);
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    [out next];
    return out;
}
- (void)stop {
    self.stopped = true;
    [self.session invalidateAndCancel];
}
- (void)next { [[self.session downloadTaskWithURL:[NSURL URLWithString:[self.url stringByAppendingString:self.pieces[self.step].from]]] resume]; }
- (void)say:(int64_t)percent why:(NSString *)why { dispatch_async(dispatch_get_main_queue(), ^{ if (!self.stopped) self.tell(percent, why); }); }
- (void)end:(NSString *)why {
    [self.session invalidateAndCancel];
    [self say:why ? self.percent : 100 why:why];
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)more totalBytesWritten:(int64_t)done totalBytesExpectedToWrite:(int64_t)expected {
    (void)session; (void)task; (void)more; (void)expected;
    int64_t all = 0;
    for (NSUInteger i = 0; i < self.pieces.count; i++) {
        if (i < self.step) done += self.pieces[i].size;
        all += self.pieces[i].size;
    }
    int64_t percent = MIN(99, done * 100 / all);
    if (percent <= self.percent) return;
    self.percent = percent;
    [self say:percent why:nil];
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)at {
    (void)session; (void)task;
    NSData *data = [NSData dataWithContentsOfURL:at];
    Piece *piece = self.pieces[self.step];
    if (!is_genuine(data, piece.sum)) { [self end:say(@"The model came damaged. Try again", @"Модель завантажилася з помилкою. Спробуй ще раз", @"Модель скачалась с ошибкой. Попробуй ещё раз")]; return; }
    if (![unpacked(data) writeToFile:[self.folder stringByAppendingPathComponent:piece.to] atomically:YES]) { [self end:say(@"The model was not saved. Is there room on the disk?", @"Модель не збереглася. Чи вистачає місця на диску?", @"Модель не сохранилась. Хватает ли места на диске?")]; return; }
    self.step++;
    if (self.step < self.pieces.count) [self next]; else [self end:nil];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session; (void)task;
    if (error && error.code != NSURLErrorCancelled) [self end:say(@"The model was not downloaded. Check the internet", @"Модель не завантажилася. Перевір інтернет", @"Модель не скачалась. Проверь интернет")];
}
@end

// MARK: The packs of the translator

/// Only one download at a time. Whoever waits for another pack asks again when it is over.
static Fetch *g_packs;
static int64_t g_packs_percent;
static NSString *g_packs_why;

/// Whether every file of `list` is in `folder`. Those that aren't are downloaded from `url`, unless some already are.
/// Each line of the list is a name, a sum and a size. CODE_ANSWER tells how it goes.
uint64_t packs_ready(const uint8_t *list, size_t list_len, const uint8_t *url, size_t url_len, const uint8_t *folder_bytes, size_t folder_len) {
    @autoreleasepool {
        NSString *folder = text(folder_bytes, folder_len);
        NSMutableArray<Piece *> *missing = [NSMutableArray new];
        for (NSString *line in [text(list, list_len) componentsSeparatedByString:@"\n"]) {
            NSArray<NSString *> *part = [line componentsSeparatedByString:@" "];
            if (part.count != 3 || [NSFileManager.defaultManager fileExistsAtPath:[folder stringByAppendingPathComponent:part[0]]]) continue;
            [missing addObject:[Piece of:[part[0] stringByAppendingString:@".gz"] to:part[0] sum:part[1] size:part[2].longLongValue]];
        }
        if (!missing.count) return 1;
        if (g_packs) return 0;
        g_packs_percent = 0;
        g_packs_why = nil;
        // Tests have them in a folder. What comes from it still has to have the right sums.
        NSString *from = NSProcessInfo.processInfo.environment[@"BLOUNCHER_PACKS"] ?: text(url, url_len);
        g_packs = [Fetch begin:missing from:from to:folder tell:^(int64_t percent, NSString *why) {
            g_packs_percent = percent;
            g_packs_why = why;
            if (why || percent == 100) g_packs = nil;
            choose_code(CODE_ANSWER);
        }];
        return 0;
    }
}

/// Percent of the download that is going on, or 100 when there is none.
uint64_t packs_percent(void) { return g_packs ? (uint64_t)MAX(0, MIN(99, g_packs_percent)) : 100; }

/// Why the last download failed, or "".
NSString *packs_why(void) { return g_packs_why ?: @""; }
