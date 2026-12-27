// Asking a language model: Claude by subscription through Claude Code or by API key, or ChatGPT by subscription through Codex.
// All tell the same: pieces of the answer, then its end. Dictation and selected text ask apart, so neither stops the other.
// Also the access keys in the Keychain.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include "mac.h"

/// The first words need seconds, so silence this long means they aren't coming.
static const double WAIT_S = 45;
/// Ways to reach a model, matched in models.blood.
enum { BY_CLAUDE_CODE = 0, BY_CLAUDE_KEY = 1, BY_CODEX = 2 };
/// Who asks, matched in models.blood. Dictation hears through voice_tell, selected text through ask_next.
enum { FOR_VOICE = 0, FOR_TEXT = 1, ASKERS = 2 };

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

static NSMutableArray<NSArray *> *g_news;
static NSArray *g_event;

/// One request at a time and what it takes. All of this runs on the main queue.
@interface Asker : NSObject
@property uint64_t who, way;
/// Every request has a number, so a cancelled one can't speak.
@property uint64_t number;
@property bool asked, over;
@property double heard_at;
@property NSMutableData *rest;
@property NSString *model, *rules, *folder, *message, *thread;
/// What went wrong before it was asked.
@property NSString *why;
@property bool plain;
@property NSTask *tool;
@property NSFileHandle *tool_in;
@property NSURLSessionTask *task;
@end

static Asker *asker(uint64_t who) {
    static Asker *all[ASKERS];
    who = MIN(who, ASKERS - 1);
    if (!all[who]) { all[who] = [Asker new]; all[who].who = who; }
    return all[who];
}

static double now(void) { return NSProcessInfo.processInfo.systemUptime; }

@implementation Asker
- (void)tell:(uint32_t)event text:(NSString *)text {
    if (self.who == FOR_VOICE) { voice_tell(event, text, nil); return; }
    if (!g_news) g_news = [NSMutableArray new];
    [g_news addObject:@[@(event), text ?: @""]];
    choose_code(CODE_ANSWER);
}
- (void)end:(NSString *)why {
    if (!self.asked) self.why = why;
    if (self.over || !self.asked) return;
    self.over = true;
    [self tell:why ? VOICE_FAILED : VOICE_SAID_ALL text:why];
}
- (void)say:(NSString *)piece { if (!self.over && self.asked && piece.length) [self tell:VOICE_SAID text:piece]; }
- (void)send:(NSDictionary *)line {
    NSMutableData *data = [[NSJSONSerialization dataWithJSONObject:line options:0 error:nil] mutableCopy];
    [data appendBytes:"\n" length:1];
    if (![self.tool_in writeData:data error:nil]) [self end:[self quit]];
}
- (NSString *)quit {
    return self.way == BY_CODEX ? say(@"Codex quit without an answer", @"Codex закрився, не відповівши", @"Codex закрылся, не ответив")
        : say(@"Claude Code quit without an answer", @"Claude Code закрився, не відповівши", @"Claude Code закрылся, не ответив");
}
/// Starts over. What an older request still has to say is lost.
- (void)drop {
    self.number++;
    self.asked = self.over = false;
    self.rest = nil;
    self.message = self.thread = self.why = nil;
    [self.task cancel];
    self.task = nil;
    self.tool.terminationHandler = nil;
    ((NSPipe *)self.tool.standardOutput).fileHandleForReading.readabilityHandler = nil;
    if (self.tool.running) [self.tool terminate];
    self.tool = nil;
    self.tool_in = nil;
}

// Claude, in the events of its API. Claude Code wraps the same ones.
- (void)claude:(NSDictionary *)event {
    NSString *type = event[@"type"];
    if ([type isEqual:@"stream_event"]) { [self claude:event[@"event"]]; return; }
    if ([type isEqual:@"content_block_delta"]) {
        NSDictionary *delta = event[@"delta"];
        if ([delta[@"type"] isEqual:@"text_delta"]) [self say:delta[@"text"]];
    } else if ([type isEqual:@"message_delta"]) {
        NSString *reason = event[@"delta"][@"stop_reason"];
        if ([reason isEqual:@"refusal"]) [self end:say(@"Claude refused to do this", @"Claude відмовився це робити", @"Claude отказался это делать")];
        else if ([reason isEqual:@"max_tokens"]) [self end:say(@"The answer came out too long", @"Відповідь вийшла задовгою", @"Ответ вышел слишком длинным")];
    } else if ([type isEqual:@"message_stop"]) {
        [self end:nil];
    } else if ([type isEqual:@"error"]) {
        [self end:[self reason:event]];
    } else if ([type isEqual:@"result"] && [event[@"is_error"] boolValue]) {
        NSString *said = [event[@"result"] isKindOfClass:NSString.class] ? event[@"result"] : @"";
        fprintf(stderr, "blouncher: claude: %s\n", said.UTF8String);
        [self end:[said rangeOfString:@"login" options:NSCaseInsensitiveSearch].length ? say(@"Claude Code is not signed in. Run claude in Terminal", @"Claude Code не ввійшов в акаунт. Запусти claude у Терміналі", @"Claude Code не вошёл в аккаунт. Запусти claude в Терминале")
            : [said rangeOfString:@"limit" options:NSCaseInsensitiveSearch].length ? say(@"The Claude limit is used up, try later", @"Ліміт Claude вичерпано, спробуй пізніше", @"Лимит Claude исчерпан, попробуй позже")
            : say(@"Claude did not answer", @"Claude не відповів", @"Claude не ответил")];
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

// ChatGPT, in the messages of `codex app-server`: a thread is started ahead, and the request is its only turn.
- (void)start_thread {
    NSMutableDictionary *how = [@{ @"model": self.model, @"ephemeral": @YES, @"approvalPolicy": @"never", @"sandbox": @"read-only", @"baseInstructions": self.rules, @"developerInstructions": @"" } mutableCopy];
    // Without the user's own instructions, plugins and tools. An older Codex doesn't know these and is asked again without them.
    if (!self.plain) [how addEntriesFromDictionary:@{ @"isolatedDynamicTools": @YES, @"dynamicTools": @[], @"environments": @[] }];
    [self send:@{ @"id": self.plain ? @3 : @2, @"method": @"thread/start", @"params": how }];
}
- (void)start_turn {
    if (!self.thread || !self.message) return;
    NSString *message = self.message;
    self.message = nil;
    [self send:@{ @"id": @4, @"method": @"turn/start", @"params": @{ @"threadId": self.thread, @"effort": @"low", @"input": @[@{ @"type": @"text", @"text": message }] } }];
}
- (void)codex:(NSDictionary *)event {
    NSString *method = event[@"method"];
    NSDictionary *params = [event[@"params"] isKindOfClass:NSDictionary.class] ? event[@"params"] : @{};
    if ([method isEqual:@"item/agentMessage/delta"]) [self say:params[@"delta"]];
    else if ([method isEqual:@"turn/completed"]) {
        NSDictionary *error = params[@"turn"][@"error"];
        [self end:[error isKindOfClass:NSDictionary.class] ? [self codex_reason:error] : [params[@"turn"][@"status"] isEqual:@"completed"] ? nil : [self quit]];
    }
    else if (!method && event[@"id"]) {
        NSDictionary *error = [event[@"error"] isKindOfClass:NSDictionary.class] ? event[@"error"] : nil;
        NSInteger number = [event[@"id"] integerValue];
        if (error && number == 2) { self.plain = true; [self start_thread]; }
        else if (error) [self end:[self codex_reason:error]];
        else if (number == 2 || number == 3) { self.thread = event[@"result"][@"thread"][@"id"]; [self start_turn]; }
    }
}
- (NSString *)codex_reason:(NSDictionary *)error {
    NSString *kind = [error[@"codexErrorInfo"] description] ?: @"", *message = [error[@"message"] description] ?: @"";
    fprintf(stderr, "blouncher: codex: %s: %s\n", kind.UTF8String, message.UTF8String);
    bool (^about)(NSString *) = ^bool(NSString *what) { return [kind rangeOfString:what options:NSCaseInsensitiveSearch].length || [message rangeOfString:what options:NSCaseInsensitiveSearch].length; };
    if (about(@"unauthorized") || about(@"not logged in") || about(@"log in")) return say(@"Codex is not signed in to ChatGPT. Settings → AI Accounts", @"Codex не ввійшов у ChatGPT. Параметри → Акаунти ШІ", @"Codex не вошёл в ChatGPT. Настройки → Аккаунты ИИ");
    if (about(@"LimitExceeded") || about(@"usage limit")) return say(@"The ChatGPT limit is used up, try later", @"Ліміт ChatGPT вичерпано, спробуй пізніше", @"Лимит ChatGPT исчерпан, попробуй позже");
    if (about(@"modelNotFound") || about(@"model is not supported") || about(@"does not exist")) return say(@"This model is no longer there. Choose another in Settings", @"Цієї моделі більше немає. Обери іншу в параметрах", @"Этой модели больше нет. Выбери другую в настройках");
    if (about(@"overloaded")) return say(@"ChatGPT is overloaded, try again", @"ChatGPT перевантажений, спробуй ще раз", @"ChatGPT перегружен, попробуй ещё раз");
    if (about(@"ConnectionFailed") || about(@"Disconnected") || about(@"FailedAttempts")) return say(@"No connection to ChatGPT", @"Немає зв'язку з ChatGPT", @"Нет связи с ChatGPT");
    return say(@"ChatGPT answered with an error", @"ChatGPT відповів помилкою", @"ChatGPT ответил ошибкой");
}

/// Takes an answer line by line, as all of them send it.
- (void)take:(NSData *)data {
    self.heard_at = now();
    if (!self.rest) self.rest = [NSMutableData new];
    // Whatever a line leads to may start this over.
    NSMutableData *rest = self.rest;
    uint64_t number = self.number;
    [rest appendData:data];
    const char *bytes = rest.bytes, *end = bytes + rest.length, *from = bytes, *line;
    while (from < end && (line = memchr(from, '\n', (size_t)(end - from)))) {
        // The API puts "data: " before the same JSON.
        if (line - from > 6 && memcmp(from, "data: ", 6) == 0) from += 6;
        if (from < line && *from == '{') {
            NSDictionary *event = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:from length:(size_t)(line - from)] options:0 error:nil];
            if ([event isKindOfClass:NSDictionary.class]) { if (self.way == BY_CODEX) [self codex:event]; else [self claude:event]; }
            if (number != self.number) return;
        }
        from = line + 1;
    }
    [rest replaceBytesInRange:NSMakeRange(0, (size_t)(from - bytes)) withBytes:NULL length:0];
}
@end

// MARK: Claude by API key

/// Where the API is. Tests put their own server here.
NSString *g_claude_url = @"https://api.anthropic.com/v1/messages";

@interface Api : NSObject <NSURLSessionDataDelegate>
@end

@implementation Api
static Asker *whose(NSURLSessionTask *task) {
    for (uint64_t who = 0; who < ASKERS; who++) if (asker(who).task == task) return asker(who);
    return nil;
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session;
    [whose(task) take:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session;
    Asker *of = whose(task);
    // An error comes as one JSON object without a line end.
    [of take:[NSData dataWithBytes:"\n" length:1]];
    [of end:error ? say(@"No connection to Claude", @"Немає зв'язку з Claude", @"Нет связи с Claude") : say(@"Claude broke off", @"Claude обірвав відповідь", @"Claude оборвал ответ")];
}
@end

static NSURLSession *api(void) {
    static NSURLSession *session;
    if (!session) session = private_session([Api new], NSOperationQueue.mainQueue);
    return session;
}

static void ask_api(Asker *of, NSString *message) {
    NSString *key = secret(@"anthropic");
    if (!key) { [of end:say(@"No Claude key. Add it in Settings", @"Немає ключа Claude. Додай його в параметрах", @"Нет ключа Claude. Добавь его в настройках")]; return; }
    NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:g_claude_url]];
    ask.HTTPMethod = @"POST";
    [ask setValue:key forHTTPHeaderField:@"x-api-key"];
    [ask setValue:CLAUDE_VERSION forHTTPHeaderField:@"anthropic-version"];
    [ask setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    NSMutableDictionary *body = [@{
        @"model": of.model, @"max_tokens": @16000, @"stream": @YES, @"output_config": @{ @"effort": @"low" },
        @"system": of.rules, @"messages": @[@{ @"role": @"user", @"content": message }],
    } mutableCopy];
    // Thinking only makes Haiku later. The larger models refuse to go without it.
    if ([of.model containsString:@"haiku"]) body[@"thinking"] = @{ @"type": @"disabled" };
    ask.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    of.task = [api() dataTaskWithRequest:ask];
    [of.task resume];
}

// MARK: The command line tools

static NSString *first_there(NSArray<NSString *> *paths) {
    for (NSString *path in paths) {
        NSString *full = path.stringByExpandingTildeInPath;
        if ([NSFileManager.defaultManager isExecutableFileAtPath:full]) return full;
    }
    return nil;
}

NSString *claude_tool(void) { return first_there(@[@"~/.local/bin/claude", @"/opt/homebrew/bin/claude", @"/usr/local/bin/claude", @"~/.claude/local/claude", @"~/.bun/bin/claude"]); }

/// Tests put their own tool here. The ChatGPT app has one inside.
NSString *g_codex_path;
NSString *codex_tool(void) {
    if (g_codex_path) return g_codex_path;
    return first_there(@[@"~/.local/bin/codex", @"/opt/homebrew/bin/codex", @"/usr/local/bin/codex", @"~/.bun/bin/codex", @"/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex", @"/Applications/Codex.app/Contents/Resources/codex"]);
}

/// A tool ready to be run in `folder`, with its input and output in pipes.
static NSTask *tool_at(NSString *path, NSArray<NSString *> *arguments, NSString *folder) {
    NSTask *tool = [NSTask new];
    tool.executableURL = [NSURL fileURLWithPath:path];
    tool.arguments = arguments;
    // A key in the environment would be billed instead of the subscription, so only these pass.
    NSMutableDictionary *around = [NSMutableDictionary new];
    for (NSString *name in @[@"HOME", @"USER", @"LOGNAME", @"TMPDIR", @"LANG", @"SHELL", @"CODEX_HOME"]) around[name] = NSProcessInfo.processInfo.environment[name];
    around[@"PATH"] = [NSString stringWithFormat:@"%@:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", path.stringByDeletingLastPathComponent];
    tool.environment = around;
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    tool.currentDirectoryURL = [NSURL fileURLWithPath:folder];
    tool.standardInput = [NSPipe pipe];
    tool.standardOutput = [NSPipe pipe];
    tool.standardError = NSFileHandle.fileHandleWithNullDevice;
    return tool;
}

/// Runs the tool and hands its output to `take` on the main queue, with nil at the end. Returns its input, or nil.
static NSFileHandle *run_tool(NSTask *tool, void (^take)(NSData *data)) {
    ((NSPipe *)tool.standardOutput).fileHandleForReading.readabilityHandler = ^(NSFileHandle *from) {
        NSData *data = from.availableData;
        if (!data.length) from.readabilityHandler = nil;
        dispatch_async(dispatch_get_main_queue(), ^{ take(data.length ? data : nil); });
    };
    if (![tool launchAndReturnError:nil]) return nil;
    NSFileHandle *in = ((NSPipe *)tool.standardInput).fileHandleForWriting;
    // Writing to a tool that has died must be an error, not the end of this app.
    fcntl(in.fileDescriptor, F_SETNOSIGPIPE, 1);
    return in;
}

static NSArray<NSString *> *codex_arguments(void) {
    return @[@"app-server", @"-c", @"forced_login_method=\"chatgpt\"", @"-c", @"features.hooks=false", @"-c", @"features.plugins=false", @"-c", @"features.apps=false"];
}

static NSDictionary *codex_hello(void) {
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"0";
    return @{ @"id": @1, @"method": @"initialize", @"params": @{ @"clientInfo": @{ @"name": @"blouncher", @"title": @"Blouncher", @"version": version }, @"capabilities": @{ @"experimentalApi": @YES } } };
}

/// Starts the tool of this asker with no tools of its own, no settings and no memory of the talk. It waits for the message.
static void start_tool(Asker *of) {
    NSString *path = of.way == BY_CODEX ? codex_tool() : claude_tool();
    if (!path) return;
    NSTask *tool = tool_at(path, of.way == BY_CODEX ? codex_arguments() : @[@"-p", @"--model", of.model, @"--effort", @"low", @"--input-format", @"stream-json", @"--output-format", @"stream-json", @"--verbose",
        @"--include-partial-messages", @"--no-session-persistence", @"--disable-slash-commands", @"--setting-sources", @"", @"--tools", @"", @"--strict-mcp-config",
        @"--no-chrome", @"--system-prompt", of.rules], of.folder);
    if ([of.model containsString:@"haiku"]) {
        NSMutableDictionary *around = [tool.environment mutableCopy];
        around[@"MAX_THINKING_TOKENS"] = @"0";
        tool.environment = around;
    }
    uint64_t number = of.number;
    NSFileHandle *in = run_tool(tool, ^(NSData *data) {
        if (number != of.number) return;
        if (data) [of take:data]; else [of end:of.why ?: [of quit]];
    });
    if (!in) return;
    of.tool = tool;
    of.tool_in = in;
    if (of.way != BY_CODEX) return;
    [of send:codex_hello()];
    [of send:@{ @"method": @"initialized" }];
    of.plain = false;
    [of start_thread];
}

static void ask_tool(Asker *of, NSString *message) {
    if (!of.tool) {
        bool codex = of.way == BY_CODEX, there = codex ? codex_tool() != nil : claude_tool() != nil;
        [of end:codex ? (there ? say(@"Codex did not start", @"Codex не запустився", @"Codex не запустился") : say(@"Codex was not found. Settings → AI Accounts", @"Не знайшов Codex. Параметри → Акаунти ШІ", @"Не нашёл Codex. Настройки → Аккаунты ИИ"))
            : there ? say(@"Claude Code did not start", @"Claude Code не запустився", @"Claude Code не запустился") : say(@"Claude Code was not found. Settings → AI Accounts", @"Не знайшов Claude Code. Параметри → Акаунти ШІ", @"Не нашёл Claude Code. Настройки → Аккаунты ИИ")];
        return;
    }
    if (of.way == BY_CODEX) { of.message = message; [of start_turn]; return; }
    [of send:@{ @"type": @"user", @"message": @{ @"role": @"user", @"content": message } }];
    [of.tool_in closeAndReturnError:nil];
}

// MARK: All of them

/// Gets ready to ask while the user still speaks or types: starts the tool or opens the connection.
void ask_prepare(uint64_t who, uint64_t way, const uint8_t *model, size_t model_len, const uint8_t *rules, size_t rules_len, const uint8_t *folder, size_t folder_len) {
    @autoreleasepool {
        Asker *of = asker(who);
        [of drop];
        of.way = way;
        of.model = text(model, model_len);
        of.rules = text(rules, rules_len);
        of.folder = text(folder, folder_len);
        if (way != BY_CLAUDE_KEY) { start_tool(of); return; }
        NSURL *root = [NSURL URLWithString:@"/" relativeToURL:[NSURL URLWithString:g_claude_url]];
        [[api() dataTaskWithURL:root.absoluteURL] resume];
    }
}

static void watch(Asker *of, uint64_t number) {
    double left = of.heard_at + WAIT_S - now();
    if (number != of.number || of.over) return;
    if (left <= 0) { [of end:of.way == BY_CODEX ? say(@"ChatGPT did not answer", @"ChatGPT не відповів", @"ChatGPT не ответил") : say(@"Claude did not answer", @"Claude не відповів", @"Claude не ответил")]; return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((left + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ watch(of, number); });
}

/// Sends the message. Pieces of the answer come as VOICE_SAID, then VOICE_SAID_ALL or VOICE_FAILED.
void ask_send(uint64_t who, const uint8_t *message, size_t len) {
    @autoreleasepool {
        Asker *of = asker(who);
        of.asked = true;
        of.heard_at = now();
        if (of.why) { [of end:of.why]; return; }
        if (of.way == BY_CLAUDE_KEY) ask_api(of, text(message, len)); else ask_tool(of, text(message, len));
        watch(of, of.number);
    }
}

void ask_cancel(uint64_t who) { @autoreleasepool { [asker(who) drop]; } }

/// Moves to the next event for selected text. Returns 0 when there is none.
uint32_t ask_next(void) {
    g_event = g_news.firstObject;
    if (!g_event) return 0;
    [g_news removeObjectAtIndex:0];
    return [g_event[0] unsignedIntValue];
}

uint64_t ask_field(void) { return reply(g_event[1]); }

// MARK: What Codex can do

// Matched in models.blood.
enum { CODEX_NONE = 0, CODEX_GOOD = 1, CODEX_LOOKING = 2, CODEX_OUT = 3 };
static uint64_t g_codex;
/// Lines "id<tab>name" of the models of this ChatGPT account, and its plan.
static NSString *g_codex_models, *g_codex_plan;
static NSTask *g_look;

/// Asks Codex who is signed in and which models there are. CODE_SETUP tells that the answer is there.
void ask_look(const uint8_t *folder, size_t len) {
    @autoreleasepool {
        if (g_look) return;
        NSString *path = codex_tool();
        if (!path) { g_codex = CODEX_NONE; return; }
        if (g_codex != CODEX_GOOD) g_codex = CODEX_LOOKING;
        NSTask *tool = tool_at(path, codex_arguments(), text(folder, len));
        NSMutableData *rest = [NSMutableData new];
        __block int left = 2;
        __block bool good = false;
        void (^over)(void) = ^{
            if (g_look != tool) return;
            g_look = nil;
            ((NSPipe *)tool.standardOutput).fileHandleForReading.readabilityHandler = nil;
            if (tool.running) [tool terminate];
            g_codex = good ? CODEX_GOOD : CODEX_OUT;
            choose_code(CODE_SETUP);
        };
        g_look = tool;
        NSFileHandle *in = run_tool(tool, ^(NSData *data) {
            if (!data) { over(); return; }
            [rest appendData:data];
            for (NSRange line; (line = [rest rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, rest.length)]).location != NSNotFound;) {
                NSDictionary *event = [NSJSONSerialization JSONObjectWithData:[rest subdataWithRange:NSMakeRange(0, line.location)] options:0 error:nil];
                [rest replaceBytesInRange:NSMakeRange(0, NSMaxRange(line)) withBytes:NULL length:0];
                NSInteger number = [event isKindOfClass:NSDictionary.class] && !event[@"method"] ? [event[@"id"] integerValue] : 0;
                NSDictionary *result = [event[@"result"] isKindOfClass:NSDictionary.class] ? event[@"result"] : @{};
                if (number == 2) {
                    NSDictionary *account = [result[@"account"] isKindOfClass:NSDictionary.class] ? result[@"account"] : @{};
                    good = [account[@"type"] isEqual:@"chatgpt"];
                    g_codex_plan = [account[@"planType"] isKindOfClass:NSString.class] ? account[@"planType"] : nil;
                } else if (number == 3) {
                    NSMutableArray *lines = [NSMutableArray new];
                    for (NSDictionary *each in result[@"data"]) if (![each[@"hidden"] boolValue] && each[@"model"]) [lines addObject:[NSString stringWithFormat:@"%@\t%@", each[@"model"], each[@"displayName"] ?: each[@"model"]]];
                    if (lines.count) g_codex_models = [lines componentsJoinedByString:@"\n"];
                } else continue;
                if (--left == 0) { over(); return; }
            }
        });
        if (!in) { over(); return; }
        NSMutableData *all = [NSMutableData new];
        for (NSDictionary *line in @[codex_hello(), @{ @"method": @"initialized" }, @{ @"id": @2, @"method": @"account/read", @"params": @{} }, @{ @"id": @3, @"method": @"model/list", @"params": @{} }]) {
            [all appendData:[NSJSONSerialization dataWithJSONObject:line options:0 error:nil]];
            [all appendBytes:"\n" length:1];
        }
        [in writeData:all error:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), over);
    }
}

uint64_t ask_codex(void) { return codex_tool() ? g_codex : CODEX_NONE; }
uint64_t ask_codex_plan(void) { return reply(g_codex_plan); }
uint64_t ask_codex_models(void) { return reply(g_codex_models); }

/// Signs Codex in to ChatGPT: it opens the browser and waits there. Then looks again.
void ask_codex_login(const uint8_t *folder, size_t len) {
    @autoreleasepool {
        static NSTask *login;
        NSString *path = codex_tool(), *place = text(folder, len);
        if (!path) { [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://chatgpt.com/download"]]; return; }
        if (login.running) [login terminate];
        login = tool_at(path, @[@"login"], place);
        login.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        login.terminationHandler = ^(NSTask *done) {
            (void)done;
            dispatch_async(dispatch_get_main_queue(), ^{ NSData *bytes = [place dataUsingEncoding:NSUTF8StringEncoding]; ask_look(bytes.bytes, bytes.length); });
        };
        [login launchAndReturnError:nil];
    }
}
