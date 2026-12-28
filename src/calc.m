// What the calculator can't know by itself: the rates of money, the time zones of places, and how this Mac writes numbers.
#include "mac.h"

/// Rates change once a day. After a failure the source is left alone for a while.
static const NSTimeInterval RATES_EVERY = 12 * 3600, RATES_AGAIN = 60;

// MARK: Money

// Everything here belongs to the main thread.
static NSString *g_rates, *g_rates_file;
static NSDate *g_rates_until, *g_rates_after;
static bool g_rates_asked, g_rates_failed;

/// The same file from two hosts. A folder of a test can stand in for both.
static NSArray<NSString *> *sources(void) {
    NSString *test = NSProcessInfo.processInfo.environment[@"BLOUNCHER_RATES"];
    return test ? @[test] : @[@"https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json", @"https://latest.currency-api.pages.dev/v1/currencies/usd.min.json"];
}

/// The day and then "UAH 44.86" on lines of their own, or nil when this is something else.
static NSString *read_rates(NSData *data) {
    NSDictionary *all = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![all isKindOfClass:NSDictionary.class] || ![all[@"date"] isKindOfClass:NSString.class] || ![all[@"usd"] isKindOfClass:NSDictionary.class]) return nil;
    NSMutableString *out = [NSMutableString stringWithFormat:@"%@\n", all[@"date"]];
    NSDictionary *rates = all[@"usd"];
    if (!rates[@"eur"]) return nil;
    for (NSString *code in rates) if ([rates[code] isKindOfClass:NSNumber.class] && [rates[code] doubleValue] > 0) [out appendFormat:@"%@ %.17g\n", code.uppercaseString, [rates[code] doubleValue]];
    return out;
}

static void fetch_rates(NSUInteger at) {
    NSArray<NSString *> *from = sources();
    if (at >= from.count) {
        g_rates_asked = false;
        g_rates_failed = true;
        g_rates_after = [NSDate dateWithTimeIntervalSinceNow:RATES_AGAIN];
        choose_code(CODE_RATES);
        return;
    }
    NSURLSession *session = private_session(nil, NSOperationQueue.mainQueue);
    NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:from[at]]];
    ask.timeoutInterval = 10;
    [[session dataTaskWithRequest:ask completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        bool here = !error && (![response isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse *)response).statusCode == 200);
        NSString *rates = here ? read_rates(data) : nil;
        if (!rates) { fetch_rates(at + 1); return; }
        g_rates = rates;
        g_rates_asked = g_rates_failed = false;
        g_rates_until = [NSDate dateWithTimeIntervalSinceNow:RATES_EVERY];
        [data writeToFile:g_rates_file atomically:YES];
        choose_code(CODE_RATES);
    }] resume];
    [session finishTasksAndInvalidate];
}

/// Where the rates are kept. They are read when first needed.
void calc_keep(const uint8_t *path, size_t len) { @autoreleasepool { g_rates_file = text(path, len); } }

/// The rates known now: their day, then a line for each money. Asks for newer ones when these are old, and CODE_RATES tells when they came or didn't.
uint64_t calc_rates(void) {
    @autoreleasepool {
        if (!g_rates && g_rates_file) {
            g_rates = read_rates([NSData dataWithContentsOfFile:g_rates_file]);
            NSDate *at = [NSFileManager.defaultManager attributesOfItemAtPath:g_rates_file error:nil].fileModificationDate;
            if (g_rates && at) g_rates_until = [at dateByAddingTimeInterval:RATES_EVERY];
        }
        if (!g_rates_asked && g_rates_until.timeIntervalSinceNow <= 0 && g_rates_after.timeIntervalSinceNow <= 0) { g_rates_asked = true; fetch_rates(0); }
        return reply(g_rates ?: @"");
    }
}

/// Whether the last try to get them failed.
uint64_t calc_rates_failed(void) { return g_rates_failed; }

// MARK: Places

/// Seconds that the clocks of `zone` are ahead of UTC at the moment `at`.
int64_t calc_offset(const uint8_t *zone, size_t len, int64_t at) {
    @autoreleasepool { return [[NSTimeZone timeZoneWithName:text(zone, len)] secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:at]]; }
}

/// Cities without a time zone of their own, and short names: the zone, then the names in English, Ukrainian and Russian. More after "|".
static NSArray<NSArray<NSString *> *> *more_places(void) {
    return @[
        @[@"Europe/Kyiv", @"Kyiv", @"Київ", @"Киев", @"kiev|києві|києва|киеву"], @[@"Europe/Kyiv", @"Lviv", @"Львів", @"Львов", @"львові|львова"], @[@"Europe/Kyiv", @"Odesa", @"Одеса", @"Одесса", @"odessa"],
        @[@"Europe/Kyiv", @"Kharkiv", @"Харків", @"Харьков", @"харкові|kharkov"], @[@"Europe/Kyiv", @"Dnipro", @"Дніпро", @"Днепр", @""], @[@"Europe/Kyiv", @"Ivano-Frankivsk", @"Івано-Франківськ", @"Ивано-Франковск", @""],
        @[@"America/Los_Angeles", @"San Francisco", @"Сан-Франциско", @"Сан-Франциско", @"sf|california|каліфорнія|калифорния|silicon valley"], @[@"America/Los_Angeles", @"Los Angeles", @"Лос-Анджелес", @"Лос-Анджелес", @"la|лос анджелес"],
        @[@"America/Los_Angeles", @"Seattle", @"Сіетл", @"Сиэтл", @""], @[@"America/Los_Angeles", @"Las Vegas", @"Лас-Вегас", @"Лас-Вегас", @"vegas"], @[@"America/Los_Angeles", @"San Diego", @"Сан-Дієго", @"Сан-Диего", @""],
        @[@"America/New_York", @"New York", @"Нью-Йорк", @"Нью-Йорк", @"nyc|ny|usa|us|сша"], @[@"America/New_York", @"Washington", @"Вашингтон", @"Вашингтон", @"dc|washington dc"], @[@"America/New_York", @"Boston", @"Бостон", @"Бостон", @""],
        @[@"America/New_York", @"Miami", @"Маямі", @"Майами", @"florida|флорида|флорида"], @[@"America/New_York", @"Atlanta", @"Атланта", @"Атланта", @""], @[@"America/New_York", @"Philadelphia", @"Філадельфія", @"Филадельфия", @""],
        @[@"America/Chicago", @"Austin", @"Остін", @"Остин", @""], @[@"America/Chicago", @"Dallas", @"Даллас", @"Даллас", @"texas|техас"], @[@"America/Chicago", @"Houston", @"Х'юстон", @"Хьюстон", @""],
        @[@"America/Toronto", @"Montreal", @"Монреаль", @"Монреаль", @"ottawa|оттава"], @[@"America/Sao_Paulo", @"Rio de Janeiro", @"Ріо-де-Жанейро", @"Рио-де-Жанейро", @"rio"],
        @[@"Europe/Berlin", @"Munich", @"Мюнхен", @"Мюнхен", @"münchen"], @[@"Europe/Berlin", @"Hamburg", @"Гамбург", @"Гамбург", @""], @[@"Europe/Berlin", @"Frankfurt", @"Франкфурт", @"Франкфурт", @""], @[@"Europe/Berlin", @"Cologne", @"Кельн", @"Кёльн", @"köln"], @[@"Europe/Berlin", @"Düsseldorf", @"Дюссельдорф", @"Дюссельдорф", @""],
        @[@"Europe/Madrid", @"Barcelona", @"Барселона", @"Барселона", @"valencia|валенсия|валенсія"], @[@"Europe/Rome", @"Milan", @"Мілан", @"Милан", @"milano"], @[@"Europe/Zurich", @"Geneva", @"Женева", @"Женева", @""],
        @[@"Europe/Warsaw", @"Kraków", @"Краків", @"Краков", @"кракові|cracow"], @[@"Europe/Warsaw", @"Wrocław", @"Вроцлав", @"Вроцлав", @"wroclaw"], @[@"Europe/Warsaw", @"Gdańsk", @"Гданськ", @"Гданьск", @""],
        @[@"Europe/London", @"Edinburgh", @"Единбург", @"Эдинбург", @"england|англия|англія|uk|manchester|манчестер"], @[@"Europe/Moscow", @"Saint Petersburg", @"Санкт-Петербург", @"Санкт-Петербург", @"st petersburg|spb|питер|петербург"],
        @[@"Europe/Istanbul", @"Ankara", @"Анкара", @"Анкара", @"antalya|анталья|анталія"], @[@"Asia/Jerusalem", @"Tel Aviv", @"Тель-Авів", @"Тель-Авив", @"тель авіві"], @[@"Asia/Dubai", @"Abu Dhabi", @"Абу-Дабі", @"Абу-Даби", @"uae|оаэ|оае"],
        @[@"Asia/Shanghai", @"Beijing", @"Пекін", @"Пекин", @"shenzhen|шэньчжэнь|шеньчжень|guangzhou|гуанчжоу"], @[@"Asia/Kolkata", @"Mumbai", @"Мумбаї", @"Мумбаи", @""], @[@"Asia/Kolkata", @"Delhi", @"Делі", @"Дели", @"new delhi|нью дели|bangalore|бангалор"],
        @[@"Asia/Tokyo", @"Osaka", @"Осака", @"Осака", @"kyoto|киото|кіото"], @[@"Asia/Makassar", @"Bali", @"Балі", @"Бали", @"denpasar"], @[@"Asia/Bangkok", @"Phuket", @"Пхукет", @"Пхукет", @"pattaya|паттайя"], @[@"Asia/Ho_Chi_Minh", @"Hanoi", @"Ханой", @"Ханой", @"nha trang|нячанг"],
        @[@"Africa/Johannesburg", @"Cape Town", @"Кейптаун", @"Кейптаун", @""], @[@"Pacific/Honolulu", @"Hawaii", @"Гаваї", @"Гавайи", @"гавайях"], @[@"Asia/Almaty", @"Astana", @"Астана", @"Астана", @""],
        @[@"GMT", @"UTC", @"UTC", @"UTC", @"gmt|z|zulu"], @[@"America/Los_Angeles", @"PT", @"PT", @"PT", @"pst|pdt|pacific|pacific time"], @[@"America/New_York", @"ET", @"ET", @"ET", @"est|edt|eastern|eastern time"], @[@"America/Chicago", @"CT", @"CT", @"CT", @"cst|cdt|central time"], @[@"America/Denver", @"MT", @"MT", @"MT", @"mst|mdt|mountain time"],
        @[@"Europe/Paris", @"CET", @"CET", @"CET", @"cest"], @[@"Europe/Kyiv", @"EET", @"EET", @"EET", @"eest"], @[@"Europe/London", @"BST", @"BST", @"BST", @""], @[@"Europe/Moscow", @"MSK", @"MSK", @"MSK", @"мск"], @[@"Asia/Kolkata", @"IST", @"IST", @"IST", @""], @[@"Asia/Tokyo", @"JST", @"JST", @"JST", @""],
    ];
}

/// Large countries are told by their capital or largest city, not by the first place in the list.
static NSString *main_zone(NSString *country, NSString *first) {
    return @{@"US": @"America/New_York", @"RU": @"Europe/Moscow", @"CA": @"America/Toronto", @"AU": @"Australia/Sydney", @"BR": @"America/Sao_Paulo", @"PT": @"Europe/Lisbon", @"ES": @"Europe/Madrid", @"MX": @"America/Mexico_City", @"KZ": @"Asia/Almaty", @"ID": @"Asia/Jakarta", @"CN": @"Asia/Shanghai", @"NZ": @"Pacific/Auckland", @"CL": @"America/Santiago", @"DE": @"Europe/Berlin"}[country] ?: first;
}

/// Letters without accents, in lower case, with spaces for hyphens.
static NSString *folded(NSString *name) {
    NSString *low = [name.lowercaseString stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    return [[low stringByReplacingOccurrencesOfString:@"-" withString:@" "] stringByReplacingOccurrencesOfString:@"’" withString:@"'"];
}

@interface Spot : NSObject
@property NSString *zone;
@property NSArray<NSString *> *names;
@end
@implementation Spot
@end

/// All places by their folded names in the three languages.
static NSDictionary<NSString *, Spot *> *places(void) {
    static NSDictionary *all;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary<NSString *, Spot *> *out = [NSMutableDictionary new];
        void (^add)(NSString *, NSArray<NSString *> *, NSString *) = ^(NSString *zone, NSArray<NSString *> *names, NSString *more) {
            Spot *spot = [Spot new];
            spot.zone = zone;
            spot.names = names;
            NSArray *also = more.length ? [more componentsSeparatedByString:@"|"] : @[];
            for (NSString *name in [names arrayByAddingObjectsFromArray:also]) if (name.length && !out[folded(name)]) out[folded(name)] = spot;
        };
        for (NSArray<NSString *> *p in more_places()) add(p[0], @[p[1], p[2], p[3]], p[4]);
        NSArray<NSLocale *> *tongues = @[[NSLocale localeWithLocaleIdentifier:@"en"], [NSLocale localeWithLocaleIdentifier:@"uk"], [NSLocale localeWithLocaleIdentifier:@"ru"]];
        NSString *table = [NSString stringWithContentsOfFile:@"/usr/share/zoneinfo/zone.tab" encoding:NSUTF8StringEncoding error:nil] ?: @"";
        NSMutableDictionary<NSString *, NSString *> *firsts = [NSMutableDictionary new];
        for (NSString *line in [table componentsSeparatedByString:@"\n"]) {
            NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
            if (![line hasPrefix:@"#"] && parts.count > 2 && !firsts[parts[0]]) firsts[parts[0]] = parts[2];
        }
        for (NSString *country in firsts) {
            NSMutableArray *names = [NSMutableArray new];
            for (NSLocale *l in tongues) [names addObject:[l localizedStringForCountryCode:country] ?: @""];
            add(main_zone(country, firsts[country]), names, nil);
        }
        NSMutableArray<NSDateFormatter *> *writers = [NSMutableArray new];
        for (NSLocale *l in tongues) { NSDateFormatter *f = [NSDateFormatter new]; f.locale = l; f.dateFormat = @"VVV"; [writers addObject:f]; }
        for (NSString *zone in NSTimeZone.knownTimeZoneNames) {
            if (![zone containsString:@"/"]) continue;
            NSMutableArray *names = [NSMutableArray new];
            for (NSDateFormatter *f in writers) { f.timeZone = [NSTimeZone timeZoneWithName:zone]; [names addObject:[f stringFromDate:NSDate.date] ?: @""]; }
            add(zone, names, [zone.lastPathComponent stringByReplacingOccurrencesOfString:@"_" withString:@" "]);
        }
        all = out;
    });
    return all;
}

/// "utc+3", "gmt -5:30".
static NSString *plain_offset(NSString *name) {
    NSRegularExpression *form = [NSRegularExpression regularExpressionWithPattern:@"^(?:utc|gmt) ?([+-−]) ?([0-9]{1,2})(?::([0-9]{2}))?$" options:0 error:nil];
    NSTextCheckingResult *found = [form firstMatchInString:name options:0 range:NSMakeRange(0, name.length)];
    if (!found) return nil;
    NSInteger hours = [name substringWithRange:[found rangeAtIndex:2]].integerValue, minutes = [found rangeAtIndex:3].length ? [name substringWithRange:[found rangeAtIndex:3]].integerValue : 0;
    if (hours > 14 || minutes > 59) return nil;
    NSString *sign = [[name substringWithRange:[found rangeAtIndex:1]] isEqual:@"+"] ? @"+" : @"-";
    NSString *zone = [NSString stringWithFormat:@"GMT%@%02ld%02ld", sign, (long)hours, (long)minutes];
    NSString *shown = minutes ? [NSString stringWithFormat:@"UTC%@%ld:%02ld", sign, (long)hours, (long)minutes] : [NSString stringWithFormat:@"UTC%@%ld", sign, (long)hours];
    return [NSString stringWithFormat:@"%@\t%@", zone, shown];
}

/// The time zone of a place and the name of the place, with a tab between them, or nothing.
uint64_t calc_zone(const uint8_t *name, size_t len) {
    @autoreleasepool {
        NSString *typed = [text(name, len).lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (typed.length < 2) return reply(@"");
        NSString *shift = plain_offset(typed);
        if (shift) return reply(shift);
        NSString *want = folded(typed);
        NSDictionary<NSString *, Spot *> *all = places();
        Spot *best = all[want];
        // "в Лондоне", "у Варшаві": the end of a name changes with its case.
        bool cyrillic = [want characterAtIndex:0] >= 0x400 && [want characterAtIndex:0] < 0x530;
        if (!best && cyrillic && want.length > 3) {
            NSUInteger most = 0;
            for (NSString *key in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                NSUInteger same = [want commonPrefixWithString:key options:NSLiteralSearch].length;
                if (same > most && same >= 3 && same + 2 >= key.length && same + 3 >= want.length) { most = same; best = all[key]; }
            }
        }
        if (!best) return reply(@"");
        NSString *shown = best.names[MIN(g_language, 2)];
        return reply([NSString stringWithFormat:@"%@\t%@", best.zone, shown.length ? shown : best.names[0]]);
    }
}

/// The time zone, the region, "," or ".", the money, and 12 or 24 for the clock, each on a line.
uint64_t calc_here(void) {
    @autoreleasepool {
        // Gathering the places takes a while, and a question about one may come any moment.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ places(); });
        [NSTimeZone resetSystemTimeZone];
        NSLocale *here = NSLocale.currentLocale;
        NSString *clock = [NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:here];
        return reply([@[NSTimeZone.systemTimeZone.name, here.countryCode ?: @"", [here.decimalSeparator isEqual:@","] ? @"," : @".", here.currencyCode ?: @"USD", [clock containsString:@"a"] ? @"12" : @"24"] componentsJoinedByString:@"\n"]);
    }
}
