// Turning sound into words, on this Mac with TinyASR or in the cloud with Soniox. Both say the same:
// words that are final, and a guess at the ones after them. Everything here runs on g_speech.
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#include <zlib.h>
#include "mac.h"
#include "ear/ear.h"

/// So long after the last recording the recognizer ends. Tests don't wait a minute.
uint64_t g_model_idle_s = 60;
/// How long Soniox may take to answer after the last sound.
static const uint64_t SONIOX_WAIT_S = 10;

static uint64_t g_number;
static bool g_open;

NSURLSession *private_session(id<NSURLSessionDelegate> delegate, NSOperationQueue *queue) {
    NSURLSessionConfiguration *how = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    how.URLCache = nil;
    how.timeoutIntervalForRequest = 30;
    return [NSURLSession sessionWithConfiguration:how delegate:delegate delegateQueue:queue];
}

static void fail(NSString *why) {
    speech_say(g_number, VOICE_FAILED, why, nil);
    speech_cancel();
}

// MARK: TinyASR

/// The recognizer's program. Tests, which are no app, say where it is.
NSString *g_ear_path;
static NSTask *g_ear;
static NSFileHandle *g_ear_in;
static NSString *g_ear_folder;
static NSMutableData *g_ear_rest;
/// Times it was told to begin anew and times it did. Until they meet, it still speaks of an older recording.
static uint64_t g_ear_asked, g_ear_opened, g_ear_used;
static bool g_local;

static NSString *joined(NSArray *words) { return [[words valueForKey:@"text"] componentsJoinedByString:@" "]; }

/// Tells what the recognizer has made out. Every final piece starts with a blank, as Soniox's do.
static void tell_local(NSData *json) {
    NSArray *events = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    NSMutableString *final = [NSMutableString new];
    NSString *guess = nil;
    for (NSDictionary *event in [events isKindOfClass:NSArray.class] ? events : @[]) {
        NSString *type = event[@"type"];
        if ([type isEqual:@"commit"] && [event[@"words"] count]) {
            [final appendFormat:@" %@", joined(event[@"words"])];
            guess = guess ?: @"";
        } else if ([type isEqual:@"partial"]) {
            guess = [@" " stringByAppendingString:joined([event[@"open"] ?: @[] arrayByAddingObjectsFromArray:event[@"tail"] ?: @[]])];
        }
    }
    if (final.length || guess) speech_say(g_number, VOICE_HEARD, final, guess);
}

static void ear_line(NSData *line) {
    if ([line isEqual:[NSData dataWithBytes:EAR_OPENED length:strlen(EAR_OPENED)]]) { g_ear_opened++; return; }
    if (!g_local || g_ear_opened != g_ear_asked) return;
    if ([line isEqual:[NSData dataWithBytes:EAR_OVER length:strlen(EAR_OVER)]]) { speech_say(g_number, VOICE_OVER, nil, nil); speech_cancel(); }
    else tell_local(line);
}

static void close_ear(void) {
    ((NSPipe *)g_ear.standardOutput).fileHandleForReading.readabilityHandler = nil;
    [g_ear terminate];
    g_ear = nil;
    g_ear_in = nil;
}

static void ear_tell(uint32_t kind, const void *bytes, size_t size) {
    struct ear_header header = { kind, (uint32_t)size };
    NSMutableData *data = [NSMutableData dataWithBytes:&header length:sizeof(header)];
    [data appendBytes:bytes length:size];
    // When the program has died, its silence is noticed by whoever reads it.
    [g_ear_in writeData:data error:nil];
}

static bool open_ear(NSString *folder) {
    if (g_ear && [folder isEqual:g_ear_folder]) return true;
    if (g_ear) close_ear();
    NSTask *ear = [NSTask new];
    ear.executableURL = [NSURL fileURLWithPath:g_ear_path ?: [NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"blouncher-ear"]];
    ear.arguments = @[[folder stringByAppendingPathComponent:@"model.tzf"], [folder stringByAppendingPathComponent:@"silero_vad.onnx"]];
    ear.qualityOfService = NSQualityOfServiceUserInitiated;
    NSPipe *in = [NSPipe pipe], *out = [NSPipe pipe];
    ear.standardInput = in;
    ear.standardOutput = out;
    if (![ear launchAndReturnError:nil]) return false;
    fcntl(in.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1);
    g_ear = ear;
    g_ear_in = in.fileHandleForWriting;
    g_ear_folder = folder;
    g_ear_rest = [NSMutableData new];
    g_ear_asked = g_ear_opened = 0;
    __weak NSTask *weak = ear;
    out.fileHandleForReading.readabilityHandler = ^(NSFileHandle *from) {
        NSData *data = from.availableData;
        if (!data.length) from.readabilityHandler = nil;
        dispatch_async(g_speech, ^{ @autoreleasepool {
            if (!weak || weak != g_ear) return;
            if (!data.length) {
                close_ear();
                if (g_local) fail(say(@"Speech recognition did not start", @"Розпізнавання мовлення не запустилося", @"Распознавание речи не запустилось"));
                return;
            }
            [g_ear_rest appendData:data];
            const char *line = g_ear_rest.bytes, *end = line + g_ear_rest.length, *stop;
            NSMutableArray<NSData *> *lines = [NSMutableArray new];
            for (; line < end && (stop = memchr(line, '\n', (size_t)(end - line))); line = stop + 1) [lines addObject:[NSData dataWithBytes:line length:(size_t)(stop - line)]];
            g_ear_rest = [NSMutableData dataWithBytes:line length:(size_t)(end - line)];
            for (NSData *each in lines) ear_line(each);
        } });
    };
    return true;
}

static bool open_local(NSString *folder, NSString *language) {
    g_ear_used++;
    if (!open_ear(folder)) return false;
    g_local = true;
    g_ear_asked++;
    ear_tell(EAR_OPEN, language.UTF8String, strlen(language.UTF8String));
    return true;
}

/// Lets the program and its memory go once nobody has spoken for a while.
static void close_ear_later(void) {
    uint64_t used = g_ear_used;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(g_model_idle_s * NSEC_PER_SEC)), g_speech, ^{
        if (used == g_ear_used && !g_local && g_ear) close_ear();
    });
}

// MARK: Soniox

/// Where Soniox listens. Tests put their own server here.
NSString *g_soniox_url = @"wss://stt-rt.soniox.com/transcribe-websocket";
static NSURLSessionWebSocketTask *g_socket;

static void soniox_receive(NSURLSessionWebSocketTask *socket) {
    [socket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        dispatch_async(g_speech, ^{ @autoreleasepool {
            if (socket != g_socket) return;
            if (error) {
                NSHTTPURLResponse *answer = (NSHTTPURLResponse *)socket.response;
                fail(answer.statusCode == 401 || answer.statusCode == 403 ? say(@"Soniox did not accept the key", @"Soniox не прийняв ключ", @"Soniox не принял ключ") : say(@"No connection to Soniox", @"Немає зв'язку із Soniox", @"Нет связи с Soniox"));
                return;
            }
            NSData *data = message.data ?: [message.string dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary *said = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![said isKindOfClass:NSDictionary.class]) said = @{};
            if (said[@"error_code"] || said[@"error_message"]) {
                NSInteger code = [said[@"error_code"] integerValue];
                fprintf(stderr, "blouncher: Soniox: %ld %s\n", (long)code, [said[@"error_message"] description].UTF8String ?: "");
                fail(code == 401 || code == 403 ? say(@"Soniox did not accept the key", @"Soniox не прийняв ключ", @"Soniox не принял ключ") : code == 402 ? say(@"The Soniox account is out of money", @"На рахунку Soniox закінчилися гроші", @"На счёте Soniox закончились деньги") : [NSString stringWithFormat:say(@"Soniox: error %ld", @"Soniox: помилка %ld", @"Soniox: ошибка %ld"), (long)code]);
                return;
            }
            NSMutableString *final = [NSMutableString new], *guess = [NSMutableString new];
            for (NSDictionary *token in said[@"tokens"]) {
                NSString *piece = token[@"text"];
                // "<end>" and the like mark a pause. Nobody says them.
                if ([piece hasPrefix:@"<"] && [piece hasSuffix:@">"]) continue;
                [[token[@"is_final"] boolValue] ? final : guess appendString:piece];
            }
            speech_say(g_number, VOICE_HEARD, final, guess);
            if ([said[@"finished"] boolValue]) {
                speech_say(g_number, VOICE_OVER, nil, nil);
                speech_cancel();
                return;
            }
            soniox_receive(socket);
        } });
    }];
}

static void soniox_send(NSURLSessionWebSocketMessage *message) {
    // A failure to send shows up in soniox_receive too.
    [g_socket sendMessage:message completionHandler:^(NSError *error) { (void)error; }];
}

static bool open_soniox(NSString *languages) {
    static NSURLSession *session;
    if (!session) session = private_session(nil, nil);
    NSString *key = secret(@"soniox");
    if (!key) { fail(say(@"No Soniox key. Add it in Settings", @"Немає ключа Soniox. Додай його в параметрах", @"Нет ключа Soniox. Добавь его в настройках")); return false; }
    NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:g_soniox_url]];
    // Between two messages there may be a long silence.
    ask.timeoutInterval = 400;
    [ask setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    g_socket = [session webSocketTaskWithRequest:ask];
    [g_socket resume];
    NSDictionary *how = @{
        @"model": @"stt-rt-v5", @"audio_format": @"pcm_s16le", @"sample_rate": @16000, @"num_channels": @1,
        @"enable_endpoint_detection": @YES, @"language_hints": [languages componentsSeparatedByString:@","],
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:how options:0 error:nil];
    soniox_send([[NSURLSessionWebSocketMessage alloc] initWithString:[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]]);
    soniox_receive(g_socket);
    return true;
}

static void hear_soniox(const float *samples, size_t count) {
    NSMutableData *pcm = [NSMutableData dataWithLength:count * 2];
    int16_t *out = pcm.mutableBytes;
    for (size_t i = 0; i < count; i++) out[i] = (int16_t)(MAX(-1.0f, MIN(1.0f, samples[i])) * 32767);
    soniox_send([[NSURLSessionWebSocketMessage alloc] initWithData:pcm]);
}

// MARK: Both

/// Gets ready to hear. `languages` are codes like "ru,en".
bool speech_open(bool cloud, NSString *folder, NSString *languages, uint64_t session) {
    speech_cancel();
    g_number = session;
    g_open = cloud ? open_soniox(languages) : open_local(folder, languages);
    if (!g_open && !cloud) fail(say(@"Speech recognition did not start", @"Розпізнавання мовлення не запустилося", @"Распознавание речи не запустилось"));
    return g_open;
}

void speech_hear(const float *samples, size_t count) {
    if (!g_open) return;
    if (g_socket) hear_soniox(samples, count);
    else ear_tell(EAR_SOUND, samples, count * sizeof(float));
}

void speech_finish(void) {
    if (!g_open) return;
    if (g_socket) {
        // An empty text ends the sound. An empty piece of sound would not.
        soniox_send([[NSURLSessionWebSocketMessage alloc] initWithString:@""]);
        NSURLSessionWebSocketTask *socket = g_socket;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SONIOX_WAIT_S * NSEC_PER_SEC)), g_speech, ^{ if (socket == g_socket) fail(say(@"Soniox did not answer", @"Soniox не відповів", @"Soniox не ответил")); });
        return;
    }
    ear_tell(EAR_FINISH, NULL, 0);
}

void speech_cancel(void) {
    g_open = false;
    NSURLSessionWebSocketTask *socket = g_socket;
    g_socket = nil;
    [socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
    if (!g_local) return;
    g_local = false;
    close_ear_later();
}

// MARK: The model

struct piece { const char *from, *to, *sha256; int64_t size; };
/// English, Russian and Ukrainian. Pinned like the library in src/tinyasr.
static const struct piece MODEL[2] = {
    { "en-ru-uk.tzf.gz", "model.tzf", "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", 33400935 },
    { "silero_vad.onnx.gz", "silero_vad.onnx", "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", 1936861 },
};
NSString *g_model_url = @"https://raw.githubusercontent.com/dkaraush/tinyasr/074a32767c4e9a1088355399156372b38ee09354/models/";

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

static bool is_genuine(NSData *data, const char *sha256) {
    unsigned char sum[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, sum);
    char hex[2 * sizeof(sum) + 1];
    for (size_t i = 0; i < sizeof(sum); i++) snprintf(hex + 2 * i, 3, "%02x", sum[i]);
    return strcmp(hex, sha256) == 0;
}

@interface Fetch : NSObject <NSURLSessionDownloadDelegate>
@property NSString *folder;
@property NSURLSession *session;
@property int step;
@property int64_t percent;
@end

static Fetch *g_fetch;

@implementation Fetch
- (void)next {
    NSString *from = [g_model_url stringByAppendingString:@(MODEL[self.step].from)];
    [[self.session downloadTaskWithURL:[NSURL URLWithString:from]] resume];
}
- (void)end:(NSString *)why {
    [self.session invalidateAndCancel];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_fetch != self) return;
        g_fetch = nil;
        voice_tell(why ? VOICE_FAILED : VOICE_LOADED, why ?: @"100", nil);
    });
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)more totalBytesWritten:(int64_t)done totalBytesExpectedToWrite:(int64_t)all {
    (void)session; (void)task; (void)more; (void)all;
    if (self.step == 1) done += MODEL[0].size;
    int64_t percent = MIN(99, done * 100 / (MODEL[0].size + MODEL[1].size));
    if (percent == self.percent) return;
    self.percent = percent;
    dispatch_async(dispatch_get_main_queue(), ^{ if (g_fetch == self) voice_tell(VOICE_LOADED, @(percent).stringValue, nil); });
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)at {
    (void)session; (void)task;
    NSData *data = [NSData dataWithContentsOfURL:at];
    if (!is_genuine(data, MODEL[self.step].sha256)) { [self end:say(@"The model came damaged. Try again", @"Модель завантажилася з помилкою. Спробуй ще раз", @"Модель скачалась с ошибкой. Попробуй ещё раз")]; return; }
    if (![unpacked(data) writeToFile:[self.folder stringByAppendingPathComponent:@(MODEL[self.step].to)] atomically:YES]) { [self end:say(@"The model was not saved. Is there room on the disk?", @"Модель не збереглася. Чи вистачає місця на диску?", @"Модель не сохранилась. Хватает ли места на диске?")]; return; }
    self.step++;
    if (self.step < 2) [self next]; else [self end:nil];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session; (void)task;
    if (error && error.code != NSURLErrorCancelled) [self end:say(@"The model was not downloaded. Check the internet", @"Модель не завантажилася. Перевір інтернет", @"Модель не скачалась. Проверь интернет")];
}
@end

/// Whether the model is in `folder`.
uint64_t voice_has_model(const uint8_t *folder, size_t len) {
    @autoreleasepool {
        for (int i = 0; i < 2; i++) {
            if (![NSFileManager.defaultManager fileExistsAtPath:[text(folder, len) stringByAppendingPathComponent:@(MODEL[i].to)]]) return 0;
        }
        return 1;
    }
}

/// Downloads the model into `folder`. VOICE_LOADED tells how far it is.
void voice_fetch_model(const uint8_t *folder, size_t len) {
    @autoreleasepool {
        if (g_fetch) return;
        g_fetch = [Fetch new];
        g_fetch.folder = text(folder, len);
        g_fetch.percent = -1;
        g_fetch.session = private_session(g_fetch, nil);
        [NSFileManager.defaultManager createDirectoryAtPath:g_fetch.folder withIntermediateDirectories:YES attributes:nil error:nil];
        [g_fetch next];
    }
}

void voice_stop_fetch(void) {
    Fetch *fetch = g_fetch;
    g_fetch = nil;
    [fetch.session invalidateAndCancel];
}
