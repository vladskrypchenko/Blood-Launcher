// Asking Claude to translate, with the user's Claude subscription through its command line tool or with an API key.
// Both tell the same: pieces of the answer, then its end. Also the access keys in the Keychain.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include "mac.h"

/// The answer needs seconds, so silence this long means it isn't coming.
static const uint64_t WAIT_S = 30;
/// Haiku answers first and is good enough for messages. Thinking only made it later.
static NSString *const MODEL = @"claude-haiku-5-5";

/// Every request has a number, so a cancelled one can't speak.
static uint64_t g_request;

// MARK: Keys

static NSDictionary *item_of(NSString *name) {
    return @{ (id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: @"dev.blouncher.app", (id)kSecAttrAccount: name };
}

NSString *secret(NSString *name) {
    // Only so that tests need no Keychain.
    const char *given = getenv([NSString stringWithFormat:@"BLOUNCHER_KEY_%@", name.uppercaseString].UTF8String);
    if (given) return @(given);
    NSMutableDictionary *ask = [item_of(name) mutableCopy];
    ask[(id)kSecReturnData] = @YES;
    CFTypeRef found = NULL;
    if (SecItemCopyMatching((CFDictionaryRef)ask, &found) != errSecSuccess) return nil;
    return [[NSString alloc] initWithData:CFBridgingRelease(found) encoding:NSUTF8StringEncoding];
}

bool keep_secret(NSString *name, NSString *value) {
    SecItemDelete((CFDictionaryRef)item_of(name));
    if (!value.length) return true;
    NSMutableDictionary *item = [item_of(name) mutableCopy];
    item[(id)kSecValueData] = [value dataUsingEncoding:NSUTF8StringEncoding];
    item[(id)kSecAttrLabel] = [@"Blouncher: " stringByAppendingString:name];
    return SecItemAdd((CFDictionaryRef)item, NULL) == errSecSuccess;
}

bool has_secret(NSString *name) {
    return getenv([NSString stringWithFormat:@"BLOUNCHER_KEY_%@", name.uppercaseString].UTF8String) || SecItemCopyMatching((CFDictionaryRef)item_of(name), NULL) == errSecSuccess;
}

// MARK: The answer

/// Takes an answer line by line, as either way of asking sends it. All of this runs on the main queue.
@interface Answer : NSObject
@property uint64_t number;
@property NSMutableData *rest;
@property bool over;
@end

static Answer *g_answer;

@implementation Answer
- (void)end:(NSString *)why {
    if (self.over || self.number != g_request) return;
    self.over = true;
    voice_tell(why ? VOICE_FAILED : VOICE_SAID_ALL, why, nil);
}
- (void)event:(NSDictionary *)event {
    NSString *type = event[@"type"];
    if ([type isEqual:@"stream_event"]) { [self event:event[@"event"]]; return; }
    if ([type isEqual:@"content_block_delta"]) {
        NSDictionary *delta = event[@"delta"];
        if ([delta[@"type"] isEqual:@"text_delta"] && !self.over) voice_tell(VOICE_SAID, delta[@"text"], nil);
    } else if ([type isEqual:@"message_delta"]) {
        NSString *reason = event[@"delta"][@"stop_reason"];
        if ([reason isEqual:@"refusal"]) [self end:say(@"Claude refused to translate this", @"Claude відмовився це перекладати", @"Claude отказался это переводить")];
        else if ([reason isEqual:@"max_tokens"]) [self end:say(@"The translation came out too long", @"Переклад вийшов задовгим", @"Перевод вышел слишком длинным")];
    } else if ([type isEqual:@"message_stop"]) {
        [self end:nil];
    } else if ([type isEqual:@"error"]) {
        [self end:[self reason:event]];
    } else if ([type isEqual:@"result"] && [event[@"is_error"] boolValue]) {
        NSString *said = [event[@"result"] isKindOfClass:NSString.class] ? event[@"result"] : @"";
        fprintf(stderr, "blouncher: claude: %s\n", said.UTF8String);
        [self end:[said rangeOfString:@"login" options:NSCaseInsensitiveSearch].length ? say(@"Claude Code is not signed in. Run claude in Terminal", @"Claude Code не ввійшов в акаунт. Запусти claude у Терміналі", @"Claude Code не вошёл в аккаунт. Запусти claude в Терминале") : say(@"Claude did not answer", @"Claude не відповів", @"Claude не ответил")];
    }
}
- (NSString *)reason:(NSDictionary *)event {
    NSDictionary *error = [event[@"error"] isKindOfClass:NSDictionary.class] ? event[@"error"] : @{};
    NSString *type = [error[@"type"] description] ?: @"", *message = [error[@"message"] description] ?: @"";
    fprintf(stderr, "blouncher: Claude: %s: %s\n", type.UTF8String, message.UTF8String);
    if ([type isEqual:@"authentication_error"] || [type isEqual:@"permission_error"]) return say(@"Claude did not accept the key", @"Claude не прийняв ключ", @"Claude не принял ключ");
    if ([type isEqual:@"billing_error"] || [message containsString:@"credit balance"]) return say(@"The Claude API account is out of money", @"На рахунку Claude API закінчилися гроші", @"На счёте Claude API закончились деньги");
    if ([type isEqual:@"rate_limit_error"]) return say(@"The Claude limit is used up, try later", @"Ліміт Claude вичерпано, спробуй пізніше", @"Лимит Claude исчерпан, попробуй позже");
    if ([type isEqual:@"overloaded_error"]) return say(@"Claude is overloaded, try again", @"Claude перевантажений, спробуй ще раз", @"Claude перегружен, попробуй ещё раз");
    return say(@"Claude answered with an error", @"Claude відповів помилкою", @"Claude ответил ошибкой");
}
- (void)take:(NSData *)data {
    if (!self.rest) self.rest = [NSMutableData new];
    [self.rest appendData:data];
    const char *bytes = self.rest.bytes, *end = bytes + self.rest.length, *from = bytes, *line;
    while (from < end && (line = memchr(from, '\n', (size_t)(end - from)))) {
        // The API puts "data: " before the same JSON.
        if (line - from > 6 && memcmp(from, "data: ", 6) == 0) from += 6;
        if (from < line && *from == '{') {
            NSDictionary *event = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:from length:(size_t)(line - from)] options:0 error:nil];
            if ([event isKindOfClass:NSDictionary.class]) [self event:event];
        }
        from = line + 1;
    }
    [self.rest replaceBytesInRange:NSMakeRange(0, (size_t)(from - bytes)) withBytes:NULL length:0];
}
@end

// MARK: By API key

/// Where the API is. Tests put their own server here.
NSString *g_claude_url = @"https://api.anthropic.com/v1/messages";

@interface Api : NSObject <NSURLSessionDataDelegate>
@end

@implementation Api
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session;
    if (task.taskDescription.longLongValue != (long long)g_request || !g_answer) return;
    [g_answer take:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session;
    if (task.taskDescription.longLongValue != (long long)g_request || !g_answer) return;
    // An error comes as one JSON object without a line end.
    [g_answer take:[NSData dataWithBytes:"\n" length:1]];
    [g_answer end:error ? say(@"No connection to Claude", @"Немає зв'язку з Claude", @"Нет связи с Claude") : say(@"Claude broke off", @"Claude обірвав відповідь", @"Claude оборвал ответ")];
}
@end

static NSURLSession *g_api;
static NSURLSessionTask *g_task;

static void ask_api(NSString *rules, NSString *message) {
    NSString *key = secret(@"anthropic");
    if (!key) { [g_answer end:say(@"No Claude key. Add it in Settings", @"Немає ключа Claude. Додай його в параметрах", @"Нет ключа Claude. Добавь его в настройках")]; return; }
    NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:g_claude_url]];
    ask.HTTPMethod = @"POST";
    [ask setValue:key forHTTPHeaderField:@"x-api-key"];
    [ask setValue:CLAUDE_VERSION forHTTPHeaderField:@"anthropic-version"];
    [ask setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    ask.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
        @"model": MODEL, @"max_tokens": @16000, @"stream": @YES,
        @"thinking": @{ @"type": @"disabled" }, @"output_config": @{ @"effort": @"low" },
        @"system": rules, @"messages": @[@{ @"role": @"user", @"content": message }],
    } options:0 error:nil];
    g_task = [g_api dataTaskWithRequest:ask];
    g_task.taskDescription = @(g_request).stringValue;
    [g_task resume];
}

// MARK: By subscription

static NSTask *g_tool;
static NSFileHandle *g_tool_in;

NSString *claude_tool(void) {
    for (NSString *path in @[@"~/.local/bin/claude", @"/opt/homebrew/bin/claude", @"/usr/local/bin/claude", @"~/.claude/local/claude", @"~/.bun/bin/claude"]) {
        NSString *full = path.stringByExpandingTildeInPath;
        if ([NSFileManager.defaultManager isExecutableFileAtPath:full]) return full;
    }
    return nil;
}

static void stop_tool(void) {
    g_tool.terminationHandler = nil;
    ((NSPipe *)g_tool.standardOutput).fileHandleForReading.readabilityHandler = nil;
    if (g_tool.running) [g_tool terminate];
    g_tool = nil;
    g_tool_in = nil;
}

/// Starts the tool with no tools of its own, no settings and no memory of the talk. It waits for the message.
static void start_tool(NSString *rules, NSString *folder) {
    stop_tool();
    NSString *path = claude_tool();
    if (!path) return;
    NSTask *tool = [NSTask new];
    tool.executableURL = [NSURL fileURLWithPath:path];
    tool.arguments = @[@"-p", @"--model", MODEL, @"--effort", @"low", @"--input-format", @"stream-json", @"--output-format", @"stream-json", @"--verbose",
        @"--include-partial-messages", @"--no-session-persistence", @"--disable-slash-commands", @"--setting-sources", @"", @"--tools", @"", @"--strict-mcp-config",
        @"--no-chrome", @"--system-prompt", rules];
    // A key in the environment would be billed instead of the subscription, so only these pass.
    NSMutableDictionary *around = [NSMutableDictionary new];
    for (NSString *name in @[@"HOME", @"USER", @"LOGNAME", @"TMPDIR", @"LANG", @"SHELL"]) around[name] = NSProcessInfo.processInfo.environment[name];
    around[@"PATH"] = [NSString stringWithFormat:@"%@:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", path.stringByDeletingLastPathComponent];
    around[@"MAX_THINKING_TOKENS"] = @"0";
    tool.environment = around;
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    tool.currentDirectoryURL = [NSURL fileURLWithPath:folder];
    NSPipe *in = [NSPipe pipe], *out = [NSPipe pipe];
    tool.standardInput = in;
    tool.standardOutput = out;
    tool.standardError = NSFileHandle.fileHandleWithNullDevice;
    uint64_t number = g_request;
    out.fileHandleForReading.readabilityHandler = ^(NSFileHandle *from) {
        NSData *data = from.availableData;
        if (!data.length) from.readabilityHandler = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (number != g_request) return;
            if (data.length) [g_answer take:data];
            else [g_answer end:say(@"Claude Code quit without an answer", @"Claude Code закрився, не відповівши", @"Claude Code закрылся, не ответив")];
        });
    };
    if (![tool launchAndReturnError:nil]) return;
    // Writing to a tool that has died must be an error, not the end of this app.
    fcntl(in.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1);
    g_tool = tool;
    g_tool_in = in.fileHandleForWriting;
}

static void ask_tool(NSString *message) {
    if (!g_tool) { [g_answer end:claude_tool() ? say(@"Claude Code did not start", @"Claude Code не запустився", @"Claude Code не запустился") : say(@"Claude Code was not found. Install it or add a Claude API key", @"Не знайшов Claude Code. Встанови його або додай ключ Claude API", @"Не нашёл Claude Code. Установи его или добавь ключ Claude API")]; return; }
    NSDictionary *line = @{ @"type": @"user", @"message": @{ @"role": @"user", @"content": message } };
    NSMutableData *data = [[NSJSONSerialization dataWithJSONObject:line options:0 error:nil] mutableCopy];
    [data appendBytes:"\n" length:1];
    if (![g_tool_in writeData:data error:nil]) { [g_answer end:say(@"Claude Code quit without an answer", @"Claude Code закрився, не відповівши", @"Claude Code закрылся, не ответив")]; return; }
    [g_tool_in closeAndReturnError:nil];
}

// MARK: Both

static bool g_by_key;
static NSString *g_rules;

/// Gets ready to translate while the user still speaks: starts the tool or opens the connection.
void claude_prepare(uint64_t by_key, const uint8_t *rules, size_t rules_len, const uint8_t *folder, size_t folder_len) {
    @autoreleasepool {
        g_request++;
        g_answer = [Answer new];
        g_answer.number = g_request;
        g_by_key = by_key;
        g_rules = text(rules, rules_len);
        if (!by_key) { start_tool(g_rules, text(folder, folder_len)); return; }
        if (!g_api) g_api = private_session([Api new], NSOperationQueue.mainQueue);
        NSURL *root = [NSURL URLWithString:@"/" relativeToURL:[NSURL URLWithString:g_claude_url]];
        [[g_api dataTaskWithURL:root.absoluteURL] resume];
    }
}

/// Sends the message. Pieces of the answer come as VOICE_SAID, then VOICE_SAID_ALL or VOICE_FAILED.
void claude_ask(const uint8_t *message, size_t len) {
    @autoreleasepool {
        Answer *answer = g_answer;
        if (g_by_key) ask_api(g_rules, text(message, len)); else ask_tool(text(message, len));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(WAIT_S * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [answer end:say(@"Claude did not answer in half a minute", @"Claude не відповів за пів хвилини", @"Claude не ответил за полминуты")]; });
    }
}

void claude_cancel(void) {
    @autoreleasepool {
        g_request++;
        g_answer = nil;
        [g_task cancel];
        g_task = nil;
        stop_tool();
    }
}
