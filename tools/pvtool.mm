// pvtool — offline tests for the PreviewHTML filter engine (no app needed).
// Usage: pvtool <scratch-dir>
#import <Foundation/Foundation.h>
#import "PvIni.h"
#import "PvFilter.h"

static int g_fail = 0;
static void P(BOOL ok, const char *what) {
    if (!ok) g_fail++;
    printf("[%s] %s\n", ok ? "PASS" : "FAIL", what);
}

static NSString *runFilterSync(PvFilterMatch *m, NSString *docPath, BOOL modified,
                               NSData *bytes) {
    __block NSString *result = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    PvRunFilter(m, docPath, modified, bytes, ^(NSString *html) {
        result = html;
        dispatch_semaphore_signal(sem);
    });
    // PvRunFilter completes on the main queue — drain it while waiting.
    while (dispatch_semaphore_wait(sem, DISPATCH_TIME_NOW)) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    return result;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *dir = argc > 1 ? @(argv[1]) : NSTemporaryDirectory();
        [NSFileManager.defaultManager createDirectoryAtPath:dir
                                withIntermediateDirectories:YES attributes:nil error:nil];

        // ── INI parsing + matching ────────────────────────────────────
        NSString *ini =
            @"[--- Information ---]\n"
            @"This text must not parse as a filter.\n"
            @"[-Disabled]\nExtension=.md\nCommand=echo nope\n"
            @"[Markdown]\nExtension=.md, .markdown\nCommand=cat \"%1\"\n"
            @"[PHP]\nLanguage=PHP\nCommand=cat\n"
            @"[Second-md]\nExtension=.md\nCommand=echo second\n";
        NSString *iniPath = [dir stringByAppendingPathComponent:@"Filters.ini"];
        [ini writeToFile:iniPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        PvIni *filters = [PvIni load:iniPath];
        P(filters.sections.count == 5, "ini: all sections parsed");
        P(PvFindFilter(filters, @".txt", @"Normal text") == nil,
          "no filter for .txt");
        PvFilterMatch *md = PvFindFilter(filters, @".MD", @"Markdown");
        P(md && [md.name isEqualToString:@"Markdown"],
          "extension match is case-insensitive and skips disabled + banner");
        PvFilterMatch *php = PvFindFilter(filters, @".php", @"PHP");
        P(php && [php.name isEqualToString:@"PHP"], "language match works");

        // ── %1 file mode (unmodified: real path is used) ──────────────
        NSString *doc = [dir stringByAppendingPathComponent:@"sample.md"];
        [@"# Hello Filter" writeToFile:doc atomically:YES
                              encoding:NSUTF8StringEncoding error:nil];
        NSString *out = runFilterSync(md, doc, NO,
                                      [@"IGNORED" dataUsingEncoding:NSUTF8StringEncoding]);
        P([out containsString:@"# Hello Filter"], "%1 mode reads the document file");

        // ── %1 file mode (modified: temp copy carries the buffer) ─────
        out = runFilterSync(md, doc, YES,
                            [@"# From Buffer" dataUsingEncoding:NSUTF8StringEncoding]);
        P([out containsString:@"# From Buffer"],
          "%1 mode with a modified buffer uses a temp copy");

        // ── stdin mode ────────────────────────────────────────────────
        PvFilterMatch *cat = [PvFilterMatch new];
        cat.name = @"cat"; cat.command = @"cat";
        out = runFilterSync(cat, doc, NO,
                            [@"<b>stdin!</b>" dataUsingEncoding:NSUTF8StringEncoding]);
        P([out isEqualToString:@"<b>stdin!</b>"], "stdin mode pipes the buffer");

        // ── %2 output-file mode ───────────────────────────────────────
        PvFilterMatch *outf = [PvFilterMatch new];
        outf.name = @"outfile";
        outf.command = @"sed 's/Hello/Goodbye/' \"%1\" > \"%2\"";
        out = runFilterSync(outf, doc, NO, [NSData data]);
        P([out containsString:@"# Goodbye Filter"], "%2 mode reads the output file");

        // ── stderr fallback when stdout is empty ──────────────────────
        PvFilterMatch *bad = [PvFilterMatch new];
        bad.name = @"bad"; bad.command = @"echo 'boom <tag>' 1>&2; false";
        out = runFilterSync(bad, doc, NO, [NSData data]);
        P([out containsString:@"darkred"] && [out containsString:@"boom &lt;tag>"],
          "empty stdout falls back to escaped stderr in <pre>");

        // ── large output (pipe-drain, >64KB) ──────────────────────────
        PvFilterMatch *big = [PvFilterMatch new];
        big.name = @"big"; big.command = @"yes 0123456789abcdef | head -c 300000";
        out = runFilterSync(big, doc, NO, [NSData data]);
        P(out.length >= 300000, "300KB of stdout drains without deadlock");

        // ── quoting: paths with spaces and quotes ─────────────────────
        NSString *odd = [dir stringByAppendingPathComponent:@"with space's.md"];
        [@"odd name ok" writeToFile:odd atomically:YES
                           encoding:NSUTF8StringEncoding error:nil];
        out = runFilterSync(md, odd, NO, [NSData data]);
        P([out containsString:@"odd name ok"], "%1 path with spaces and quote survives");

        printf("RESULT: %s (%d failures)\n", g_fail == 0 ? "ALL PASS" : "FAILURES", g_fail);
        return g_fail == 0 ? 0 : 1;
    }
}
