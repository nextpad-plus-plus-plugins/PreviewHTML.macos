#import "PvFilter.h"

@implementation PvFilterMatch
@end

static NSString *htmlEscape(NSString *s) {
    s = [s stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    s = [s stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    return s;
}

PvFilterMatch *PvFindFilter(PvIni *filters, NSString *ext, NSString *langName) {
    for (PvIniSection *sec in filters.sections) {
        if ([sec.name hasPrefix:@"-"]) continue;
        if ([sec.name hasPrefix:@"---"]) continue;          // the info banner
        if ([sec.name caseInsensitiveCompare:@"--- Information ---"] == NSOrderedSame) continue;
        NSString *cmd = [sec stringFor:@"Command" fallback:@""];
        if (cmd.length == 0) continue;
        BOOL matched = NO;
        NSString *exts = [sec stringFor:@"Extension" fallback:nil];
        if (exts && ext.length) {
            for (NSString *rawE in [exts componentsSeparatedByString:@","]) {
                NSString *e = [rawE stringByTrimmingCharactersInSet:
                               NSCharacterSet.whitespaceCharacterSet];
                if (e.length && [e caseInsensitiveCompare:ext] == NSOrderedSame) {
                    matched = YES;
                    break;
                }
            }
        }
        if (!matched) {
            NSString *lang = [sec stringFor:@"Language" fallback:nil];
            if (lang && langName.length &&
                [lang caseInsensitiveCompare:langName] == NSOrderedSame)
                matched = YES;
        }
        if (matched) {
            PvFilterMatch *m = [PvFilterMatch new];
            m.name = sec.name;
            m.command = cmd;
            return m;
        }
    }
    return nil;
}

// %1/%2 are substituted RAW, exactly like the Windows plugin — commands are
// expected to quote them themselves ("%1"), as every shipped sample does.
// Escape only what would break inside double quotes.
static NSString *shPath(NSString *p) {
    p = [p stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    p = [p stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    p = [p stringByReplacingOccurrencesOfString:@"$" withString:@"\\$"];
    p = [p stringByReplacingOccurrencesOfString:@"`" withString:@"\\`"];
    return p;
}

void PvRunFilter(PvFilterMatch *match, NSString *docPath, BOOL modified,
                 NSData *docBytes, void (^completion)(NSString *html)) {
    NSString *command = match.command;
    BOOL wantsInFile = [command containsString:@"%1"];
    BOOL wantsOutFile = [command containsString:@"%2"];

    NSString *tmpDir = NSTemporaryDirectory();
    NSString *stamp = [NSString stringWithFormat:@"pvhtml-%d-%u", getpid(),
                       arc4random()];
    NSString *inFile = nil, *outFile = nil;
    BOOL inFileIsTemp = NO;

    if (wantsInFile) {
        if (modified || docPath.length == 0) {
            NSString *ext = docPath.length ? docPath.pathExtension : @"txt";
            inFile = [tmpDir stringByAppendingFormat:@"/%@-in.%@", stamp,
                      ext.length ? ext : @"txt"];
            [docBytes writeToFile:inFile atomically:YES];
            inFileIsTemp = YES;
        } else {
            inFile = docPath;
        }
    }
    if (wantsOutFile)
        outFile = [tmpDir stringByAppendingFormat:@"/%@-out.html", stamp];

    if (inFile) command = [command stringByReplacingOccurrencesOfString:@"%1"
                                                             withString:shPath(inFile)];
    if (outFile) command = [command stringByReplacingOccurrencesOfString:@"%2"
                                                              withString:shPath(outFile)];

    NSString *workDir = inFile ? inFile.stringByDeletingLastPathComponent
                               : (docPath.length ? docPath.stringByDeletingLastPathComponent
                                                 : tmpDir);

    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[@"-c", command];
    task.currentDirectoryURL = [NSURL fileURLWithPath:workDir];
    NSPipe *outPipe = [NSPipe pipe], *errPipe = [NSPipe pipe];
    task.standardOutput = outPipe;
    task.standardError = errPipe;
    if (!wantsInFile) task.standardInput = [NSPipe pipe];

    // Drain stdout/stderr on background handlers — a pipe that fills past
    // 64KB with no reader deadlocks the child.
    NSMutableData *outData = [NSMutableData data];
    NSMutableData *errData = [NSMutableData data];
    outPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
        NSData *d = h.availableData;
        if (d.length) @synchronized (outData) { [outData appendData:d]; }
    };
    errPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
        NSData *d = h.availableData;
        if (d.length) @synchronized (errData) { [errData appendData:d]; }
    };

    void (^cleanupTemps)(void) = ^{
        if (inFileIsTemp) [NSFileManager.defaultManager removeItemAtPath:inFile error:nil];
        if (outFile) [NSFileManager.defaultManager removeItemAtPath:outFile error:nil];
    };

    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        cleanupTemps();
        NSString *msg = [NSString stringWithFormat:
            @"<pre style=\"color: darkred\">Could not run filter %@: %@</pre>",
            htmlEscape(match.name), htmlEscape(err.localizedDescription ?: @"")];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(msg); });
        return;
    }

    if (!wantsInFile) {
        NSFileHandle *stdinH = ((NSPipe *)task.standardInput).fileHandleForWriting;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            @try { [stdinH writeData:docBytes]; } @catch (...) {}
            [stdinH closeFile];
        });
    }

    // Watchdog: kill a runaway filter after 30 s.
    __block BOOL timedOut = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (task.running) { timedOut = YES; [task terminate]; }
    });

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [task waitUntilExit];
        // Let the readability handlers deliver the tail, then detach them.
        usleep(50 * 1000);
        outPipe.fileHandleForReading.readabilityHandler = nil;
        errPipe.fileHandleForReading.readabilityHandler = nil;
        NSData *tailOut = outPipe.fileHandleForReading.availableData;
        if (tailOut.length) @synchronized (outData) { [outData appendData:tailOut]; }
        NSData *tailErr = errPipe.fileHandleForReading.availableData;
        if (tailErr.length) @synchronized (errData) { [errData appendData:tailErr]; }

        NSString *html = nil;
        if (outFile) {
            NSData *d = [NSData dataWithContentsOfFile:outFile];
            html = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
        } else {
            @synchronized (outData) {
                html = [[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding];
            }
        }
        if (html.length == 0) {
            NSString *errStr;
            @synchronized (errData) {
                errStr = [[NSString alloc] initWithData:errData
                                               encoding:NSUTF8StringEncoding] ?: @"";
            }
            if (timedOut)
                errStr = [@"Filter timed out after 30 seconds.\n" stringByAppendingString:errStr];
            html = [NSString stringWithFormat:@"<pre style=\"color: darkred\">%@</pre>",
                    htmlEscape(errStr)];
        }
        // Strip a UTF-8 BOM if the converter emitted one.
        if ([html hasPrefix:@"﻿"]) html = [html substringFromIndex:1];
        cleanupTemps();
        NSString *result = html;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
    });
}
