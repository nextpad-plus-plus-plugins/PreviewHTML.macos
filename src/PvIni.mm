#import "PvIni.h"

@implementation PvIniSection
- (instancetype)init {
    if ((self = [super init])) _values = [NSMutableDictionary dictionary];
    return self;
}
- (NSString *)stringFor:(NSString *)key fallback:(NSString *)fb {
    for (NSString *k in self.values)
        if ([k caseInsensitiveCompare:key] == NSOrderedSame) return self.values[k];
    return fb;
}
- (int)intFor:(NSString *)key fallback:(int)fb {
    NSString *v = [self stringFor:key fallback:nil];
    return v ? v.intValue : fb;
}
- (BOOL)boolFor:(NSString *)key fallback:(BOOL)fb {
    NSString *v = [self stringFor:key fallback:nil];
    if (!v) return fb;
    return v.intValue != 0 || [v caseInsensitiveCompare:@"true"] == NSOrderedSame;
}
@end

@implementation PvIni
+ (instancetype)load:(NSString *)path {
    PvIni *ini = [PvIni new];
    ini.sections = [NSMutableArray array];
    NSString *s = path ? [NSString stringWithContentsOfFile:path
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil] : nil;
    if (!s) return ini;
    PvIniSection *cur = nil;
    for (NSString *rawLine in [s componentsSeparatedByString:@"\n"]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:
                          NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (line.length == 0 || [line hasPrefix:@";"] || [line hasPrefix:@"#"])
            continue;
        if ([line hasPrefix:@"["] && [line hasSuffix:@"]"]) {
            cur = [PvIniSection new];
            cur.name = [line substringWithRange:NSMakeRange(1, line.length - 2)];
            [ini.sections addObject:cur];
        } else if (cur) {
            NSRange eq = [line rangeOfString:@"="];
            if (eq.location == NSNotFound) continue;
            NSString *key = [[line substringToIndex:eq.location] stringByTrimmingCharactersInSet:
                             NSCharacterSet.whitespaceCharacterSet];
            NSString *val = [[line substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:
                             NSCharacterSet.whitespaceCharacterSet];
            // Strip a trailing "; comment" only if clearly separated.
            NSRange sc = [val rangeOfString:@" ;"];
            if (sc.location != NSNotFound)
                val = [[val substringToIndex:sc.location] stringByTrimmingCharactersInSet:
                       NSCharacterSet.whitespaceCharacterSet];
            if (key.length) cur.values[key] = val;
        }
    }
    return ini;
}
- (PvIniSection *)section:(NSString *)name {
    for (PvIniSection *s in self.sections)
        if ([s.name caseInsensitiveCompare:name] == NSOrderedSame) return s;
    return nil;
}
@end
