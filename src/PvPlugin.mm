// PvPlugin.mm — Preview HTML plugin shell for Nextpad++ (macOS).
// ObjC++ rewrite of the Windows "Preview HTML" plugin by Martijn Coppoolse,
// maintained by Robert Di Pardo (GPL-3).
#import <Cocoa/Cocoa.h>
#include "Scintilla.h"
#include "NppPluginInterfaceMac.h"
#import "PvIni.h"
#import "PvFilter.h"
#import "PvPanel.h"
#include <string>
#include <sys/stat.h>

static NppData g_npp;
static FuncItem g_items[7];
static intptr_t g_panelHandle = 0;
static BOOL g_shown = NO;
static uint64_t g_gen = 0;             // refresh generation (debounce + stale filters)
static int g_refreshIntervalMs = 2000; // [AutoRefresh] Interval

static NSString *g_configDir = nil;    // <plugins config>/PreviewHTML
static NSString *g_staticDir = nil;    // …/PreviewHTML/Static
static NSString *g_pluginDir = nil;    // install dir (samples + default css)
static PvIni *g_settings = nil;
static PvIni *g_filters = nil;
static time_t g_settingsMtime = 0, g_filtersMtime = 0;

static intptr_t nppSend(uint32_t m, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._nppHandle, m, w, l);
}
static uintptr_t curSci(void) {
    int which = 0;
    nppSend(NPPM_GETCURRENTSCINTILLA, 0, (intptr_t)&which);
    return which == 1 ? g_npp._scintillaSecondHandle : g_npp._scintillaMainHandle;
}

static const char *kDefaultLightCSS = "style-v202609.css";
static const char *kDefaultDarkCSS = "style-dark-v202609.css";

// ── Config plumbing ──────────────────────────────────────────────────────

static time_t mtimeOf(NSString *path) {
    struct stat st{};
    return (path && stat(path.fileSystemRepresentation, &st) == 0) ? st.st_mtime : 0;
}

static void ensureDirs(void) {
    if (g_configDir) return;
    char buf[1024] = {0};
    nppSend(NPPM_GETPLUGINSCONFIGDIR, sizeof(buf), (intptr_t)buf);
    if (!buf[0]) return;
    g_configDir = [NSString stringWithFormat:@"%s/PreviewHTML", buf];
    g_staticDir = [g_configDir stringByAppendingPathComponent:@"Static"];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:g_staticDir withIntermediateDirectories:YES
                   attributes:nil error:nil];
    // Seed the default stylesheets once; the user may edit the copies.
    for (NSString *css in @[@(kDefaultLightCSS), @(kDefaultDarkCSS)]) {
        NSString *dst = [g_staticDir stringByAppendingPathComponent:css];
        NSString *src = [g_pluginDir stringByAppendingPathComponent:css];
        if (![fm fileExistsAtPath:dst] && [fm fileExistsAtPath:src])
            [fm copyItemAtPath:src toPath:dst error:nil];
    }
    PvPanelSetAssetsDir(g_staticDir);
}

// Create <config>/<name> from <plugin dir>/<stem>.sample.<ext> when missing.
static NSString *ensureConfigFile(NSString *name) {
    ensureDirs();
    if (!g_configDir) return nil;
    NSString *path = [g_configDir stringByAppendingPathComponent:name];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:path]) {
        NSString *sample = [NSString stringWithFormat:@"%@.sample.%@",
                            name.stringByDeletingPathExtension, name.pathExtension];
        NSString *src = [g_pluginDir stringByAppendingPathComponent:sample];
        if ([fm fileExistsAtPath:src])
            [fm copyItemAtPath:src toPath:path error:nil];
        else
            [@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    return path;
}

static void reloadConfigsIfStale(void) {
    ensureDirs();
    if (!g_configDir) return;
    NSString *sPath = [g_configDir stringByAppendingPathComponent:@"Settings.ini"];
    NSString *fPath = [g_configDir stringByAppendingPathComponent:@"Filters.ini"];
    time_t sm = mtimeOf(sPath), fm = mtimeOf(fPath);
    if (!g_settings || sm != g_settingsMtime) {
        g_settings = [PvIni load:sPath];
        g_settingsMtime = sm;
        g_refreshIntervalMs = [[g_settings section:@"AutoRefresh"]
                               intFor:@"Interval" fallback:2000];
        if (g_refreshIntervalMs < 200) g_refreshIntervalMs = 200;
    }
    if (!g_filters || fm != g_filtersMtime) {
        g_filters = [PvIni load:fPath];
        g_filtersMtime = fm;
    }
}

// ── Document info ────────────────────────────────────────────────────────

static NSString *currentPath(void) {
    char buf[1024] = {0};
    nppSend(NPPM_GETFULLCURRENTPATH, sizeof(buf), (intptr_t)buf);
    return @(buf);
}
static NSString *currentLangName(void) {
    intptr_t lang = 0;
    nppSend(NPPM_GETCURRENTLANGTYPE, 0, (intptr_t)&lang);
    char buf[128] = {0};
    nppSend(NPPM_GETLANGUAGENAME, (uintptr_t)lang, (intptr_t)buf);
    return @(buf);
}
static NSData *bufferBytes(void) {
    uintptr_t sci = curSci();
    intptr_t len = g_npp._sendMessage(sci, SCI_GETTEXTLENGTH, 0, 0);
    std::string s((size_t)len + 1, '\0');
    g_npp._sendMessage(sci, SCI_GETTEXT, (uintptr_t)len + 1, (intptr_t)s.data());
    return [NSData dataWithBytes:s.data() length:(NSUInteger)len];
}

static BOOL extIn(NSString *ext, NSArray<NSString *> *list) {
    for (NSString *e in list)
        if ([e caseInsensitiveCompare:ext] == NSOrderedSame) return YES;
    return NO;
}

static BOOL isHtmlish(NSString *langName, NSString *ext) {
    for (NSString *l in @[@"HTML", @"XML", @"PHP", @"ASP", @"JSP"])
        if ([langName caseInsensitiveCompare:l] == NSOrderedSame) return YES;
    return extIn(ext, @[@".htm", @".html", @".xhtml", @".xht", @".shtml",
                        @".hta", @".asp", @".aspx", @".php", @".jsp", @".xml",
                        @".svg"]);
}

// [Style]/[JavaScript] Extension gate: missing key or '*' means "any".
static BOOL sectionAppliesTo(PvIniSection *sec, NSString *ext, BOOL fallbackAny) {
    NSString *gate = [sec stringFor:@"Extension" fallback:nil];
    if (!gate || gate.length == 0) return fallbackAny;
    for (NSString *rawE in [gate componentsSeparatedByString:@","]) {
        NSString *e = [rawE stringByTrimmingCharactersInSet:
                       NSCharacterSet.whitespaceCharacterSet];
        if ([e isEqualToString:@"*"] ||
            [e caseInsensitiveCompare:ext] == NSOrderedSame)
            return YES;
    }
    return NO;
}

// ── The refresh pipeline ─────────────────────────────────────────────────

static void presentNow(NSString *html, NSString *docPath, uintptr_t bufferID,
                       BOOL isFilterOutput) {
    NSString *ext = docPath.length ?
        [@"." stringByAppendingString:docPath.pathExtension] : @"";
    BOOL dark = nppSend(NPPM_ISDARKMODEENABLED) != 0;

    const char *styleHref = NULL;
    std::string styleStorage;
    PvIniSection *styleSec = [g_settings section:@"Style"];
    BOOL styleDisabled = styleSec && [styleSec boolFor:@"Disable" fallback:NO];
    if (!styleDisabled) {
        // Default: style filter output / fragments; raw HTML documents keep
        // their own styling unless the Extension gate names them.
        BOOL applies = styleSec
            ? sectionAppliesTo(styleSec, ext, isFilterOutput)
            : isFilterOutput;
        if (applies) {
            NSString *fname = styleSec ? [styleSec stringFor:@"Filename" fallback:@""] : @"";
            if (fname.length == 0)
                fname = dark ? @(kDefaultDarkCSS) : @(kDefaultLightCSS);
            styleStorage = [NSString stringWithFormat:@"npp-assets:///%@", fname].UTF8String;
            styleHref = styleStorage.c_str();
        }
    }

    const char *scriptHref = NULL;
    std::string scriptStorage;
    PvIniSection *jsSec = [g_settings section:@"JavaScript"];
    if (jsSec && ![jsSec boolFor:@"Disable" fallback:NO]) {
        NSString *fname = [jsSec stringFor:@"Filename" fallback:@""];
        if (fname.length && sectionAppliesTo(jsSec, ext, YES)) {
            scriptStorage = [NSString stringWithFormat:@"npp-assets:///%@", fname].UTF8String;
            scriptHref = scriptStorage.c_str();
        }
    }

    BOOL sticky = YES;
    PvIniSection *scrollSec = [g_settings section:@"Scroll"];
    if (scrollSec) sticky = [scrollSec boolFor:@"Sticky" fallback:YES];

    PvPresentOptions opts = {};
    opts.docPath = docPath.UTF8String;
    opts.bufferID = bufferID;
    opts.stickyScroll = sticky;
    opts.styleHref = styleHref;
    opts.scriptHref = scriptHref;
    PvPanelPresentHTML(html, &opts);
}

static void refreshNow(void) {
    if (!g_shown || PvPanelIsFrozen()) return;
    uint64_t gen = ++g_gen;
    reloadConfigsIfStale();

    NSString *path = currentPath();
    // Never preview our own Settings.ini (matches upstream's guard).
    if (g_configDir && [path hasPrefix:g_configDir]) return;

    uintptr_t bufferID = (uintptr_t)nppSend(NPPM_GETCURRENTBUFFERID);
    NSString *ext = path.length ?
        [@"." stringByAppendingString:path.pathExtension] : @"";
    NSString *langName = currentLangName();

    PvFilterMatch *filter = PvFindFilter(g_filters, ext, langName);
    if (filter) {
        PvPanelShowStatus([NSString stringWithFormat:@"Running filter %@…", filter.name]);
        BOOL modified = g_npp._sendMessage(curSci(), SCI_GETMODIFY, 0, 0) != 0;
        NSString *docPath = path;
        PvRunFilter(filter, path, modified, bufferBytes(), ^(NSString *html) {
            if (gen != g_gen || !g_shown) return;   // a newer refresh superseded us
            PvPanelShowStatus(@"");
            presentNow(html, docPath, bufferID, YES);
        });
        return;
    }

    if (isHtmlish(langName, ext)) {
        PvPanelShowStatus(@"");
        NSString *html = [[NSString alloc] initWithData:bufferBytes()
                                               encoding:NSUTF8StringEncoding] ?: @"";
        presentNow(html, path, bufferID, NO);
        return;
    }

    PvPanelShowStatus(@"");
    NSString *placeholder = [NSString stringWithFormat:
        @"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><style>"
        @"body{font-family:-apple-system,sans-serif;margin:2em;color:#666}"
        @"@media (prefers-color-scheme: dark){body{background:#1e1e1e;color:#999}}"
        @"code{font-family:ui-monospace,monospace}</style></head><body>"
        @"<p>No preview for <code>%@</code> (%@).</p>"
        @"<p>Preview HTML renders HTML and XML documents directly. For any "
        @"other format, define a converter in <code>Filters.ini</code> "
        @"(Plugins → Preview HTML → Edit filter definitions).</p>"
        @"</body></html>",
        path.length ? path.lastPathComponent : @"this document", langName];
    presentNow(placeholder, path, bufferID, NO);
}

static void scheduleRefresh(int delayMs) {
    if (!g_shown || PvPanelIsFrozen()) return;
    uint64_t gen = ++g_gen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delayMs * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        if (gen == g_gen) refreshNow();
    });
}

// ── Commands ─────────────────────────────────────────────────────────────

static void cmdTogglePreview(void) {
    ensureDirs();
    NSView *root = PvPanelRootView();
    if (g_panelHandle == 0) {
        g_panelHandle = nppSend(NPPM_DMM_REGISTERPANEL,
                                (uintptr_t)(__bridge void *)root,
                                (intptr_t)"Preview HTML");
        if (g_panelHandle) {
            NppPanelInfo info = {"PreviewHTML", 0};
            nppSend(NPPM_DMM_SETPANELINFO, (uintptr_t)g_panelHandle, (intptr_t)&info);
        }
    }
    if (!g_panelHandle) return;
    g_shown = !g_shown;
    nppSend(g_shown ? NPPM_DMM_SHOWPANEL : NPPM_DMM_HIDEPANEL,
            (uintptr_t)g_panelHandle, 0);
    nppSend(NPPM_SETMENUITEMCHECK, (uintptr_t)g_items[0]._cmdID, g_shown);
    if (g_shown) refreshNow();
}

static void openConfig(NSString *name) {
    NSString *path = ensureConfigFile(name);
    if (path) nppSend(NPPM_DOOPEN, 0, (intptr_t)path.UTF8String);
}
static void cmdEditSettings(void) { openConfig(@"Settings.ini"); }
static void cmdEditFilters(void) { openConfig(@"Filters.ini"); }

static void cmdEditCSS(void) {
    ensureDirs();
    reloadConfigsIfStale();
    PvIniSection *styleSec = [g_settings section:@"Style"];
    NSString *fname = styleSec ? [styleSec stringFor:@"Filename" fallback:@""] : @"";
    if (fname.length == 0)
        fname = nppSend(NPPM_ISDARKMODEENABLED) ? @(kDefaultDarkCSS) : @(kDefaultLightCSS);
    NSString *path = [g_staticDir stringByAppendingPathComponent:fname];
    nppSend(NPPM_DOOPEN, 0, (intptr_t)path.UTF8String);
}

static void cmdEditJS(void) {
    ensureDirs();
    reloadConfigsIfStale();
    PvIniSection *jsSec = [g_settings section:@"JavaScript"];
    NSString *fname = jsSec ? [jsSec stringFor:@"Filename" fallback:@""] : @"";
    if (fname.length == 0) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Preview HTML";
        a.informativeText = @"Set Filename under [JavaScript] in Settings.ini "
                            @"first (Plugins → Preview HTML → Edit settings).";
        [a runModal];
        return;
    }
    NSString *path = [g_staticDir stringByAppendingPathComponent:fname];
    if (![NSFileManager.defaultManager fileExistsAtPath:path])
        [@"// Preview HTML user script\n" writeToFile:path atomically:YES
                                             encoding:NSUTF8StringEncoding error:nil];
    nppSend(NPPM_DOOPEN, 0, (intptr_t)path.UTF8String);
}

static void cmdAbout(void) {
    NSAlert *a = [NSAlert new];
    a.messageText = @"About Preview HTML";
    a.informativeText =
        @"Version 1.0.0 (macOS)\n\n"
        @"Previews HTML/XML documents — and anything a Filters.ini converter "
        @"can turn into HTML — in a docked WebKit panel.\n\n"
        @"macOS rewrite by Andrew Letov of the Windows Preview HTML plugin:\n"
        @"© 2013 Martijn Coppoolse\n"
        @"© 2022-2026 Robert Di Pardo\n"
        @"Licensed under the GNU GPL v3.\n\n"
        @"Click OK to view the project on GitHub";
    [a addButtonWithTitle:@"OK"];
    [a addButtonWithTitle:@"Cancel"];
    if ([a runModal] == NSAlertFirstButtonReturn) {
        [NSWorkspace.sharedWorkspace openURL:
         [NSURL URLWithString:@"https://github.com/nextpad-plus-plus-plugins/PreviewHTML.macos"]];
    }
}

// ── Plugin exports ───────────────────────────────────────────────────────

static ShortcutKey g_previewKey = {false, false, true, true, 'H'};  // ⌘⇧H

NPP_EXPORT void setInfo(struct NppData d) {
    g_npp = d;
    char buf[1024] = {0};
    g_npp._sendMessage(d._nppHandle, NPPM_GETPLUGINHOMEPATH, sizeof(buf), (intptr_t)buf);
    g_pluginDir = buf[0] ? [NSString stringWithFormat:@"%s/PreviewHTML", buf] : @"";
}

NPP_EXPORT const char *getName(void) {
    return "Preview HTML";
}

NPP_EXPORT FuncItem *getFuncsArray(int *count) {
    struct { const char *name; PFUNCPLUGINCMD fn; ShortcutKey *key; } defs[] = {
        {"Preview HTML", cmdTogglePreview, &g_previewKey},
        {"Edit settings", cmdEditSettings, NULL},
        {"Edit filter definitions", cmdEditFilters, NULL},
        {"Edit default CSS", cmdEditCSS, NULL},
        {"Edit default JavaScript", cmdEditJS, NULL},
        {"-", NULL, NULL},
        {"About", cmdAbout, NULL},
    };
    for (int i = 0; i < 7; i++) {
        strncpy(g_items[i]._itemName, defs[i].name, NPP_MENU_ITEM_SIZE - 1);
        g_items[i]._pFunc = defs[i].fn;
        g_items[i]._pShKey = defs[i].key;
    }
    *count = 7;
    return g_items;
}

NPP_EXPORT void beNotified(SCNotification *n) {
    if (!n) return;
    switch (n->nmhdr.code) {
        case NPPN_READY:
            ensureDirs();
            ensureConfigFile(@"Settings.ini");
            PvPanelSetRefreshAction(^{ refreshNow(); });
            break;
        case NPPN_BUFFERACTIVATED:
            if (g_shown) refreshNow();
            break;
        case NPPN_FILECLOSED:
            PvPanelForgetBuffer((uintptr_t)n->nmhdr.idFrom);
            break;
        case NPPN_DARKMODECHANGED:
            if (g_shown) refreshNow();
            break;
        case NPPN_FILESAVED:
            if (g_shown) refreshNow();
            break;
        case SCN_MODIFIED:
            if (g_shown &&
                (n->modificationType & (SC_MOD_INSERTTEXT | SC_MOD_DELETETEXT)))
                scheduleRefresh(g_refreshIntervalMs);
            break;
        case NPPN_SHUTDOWN:
            g_shown = NO;
            break;
    }
}

NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) {
    return 1;
}
