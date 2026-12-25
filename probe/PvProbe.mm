// PvProbe — in-app probe for PreviewHTML.macos. Run only in a supervised
// test slot. Log: /tmp/claude-502/cs-probe/pv-probe.log.
//
// Steps: open an HTML fixture → toggle the panel from the plugin menu →
// read the WKWebView's DOM back (marker check) → add a probe filter to
// Filters.ini → open a .pvprobe fixture → DOM shows the filter's output.
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include "Scintilla.h"
#include "NppPluginInterfaceMac.h"
#include <cstdio>
#include <cstring>
#include <string>

static NppData g_npp;
static FILE *g_log = nullptr;
static int g_fail = 0;

#define DIR_ "/tmp/claude-502/cs-probe"
#define F_HTML DIR_ "/pv-fixture.html"
#define F_PVP DIR_ "/pv-fixture.pvprobe"

static void P(bool ok, const char *what) {
    if (!ok) g_fail++;
    fprintf(g_log, "[%s] %s\n", ok ? "PASS" : "FAIL", what);
    fflush(g_log);
}
static intptr_t npp(uint32_t m, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._nppHandle, m, w, l);
}
static void runStep(int step);
static void next(int s, double d) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ runStep(s); });
}

static WKWebView *findWebView(void) {
    for (NSWindow *w in [NSApp windows]) {
        if (!w.visible || !w.contentView) continue;
        NSMutableArray *stack = [NSMutableArray arrayWithObject:w.contentView];
        while (stack.count) {
            NSView *v = stack.lastObject;
            [stack removeLastObject];
            if ([v isKindOfClass:[WKWebView class]] && !v.hiddenOrHasHiddenAncestor)
                return (WKWebView *)v;
            for (NSView *sub in v.subviews) [stack addObject:sub];
        }
    }
    return nil;
}

static void dumpMenus(FILE *log) {
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
        fprintf(log, "  top:'%s' sub:'%s' items:%ld\n", top.title.UTF8String,
                top.submenu ? top.submenu.title.UTF8String : "(none)",
                top.submenu ? (long)top.submenu.itemArray.count : -1L);
        if (top.submenu && ([top.title isEqualToString:@"Plugins"] ||
                            [top.submenu.title isEqualToString:@"Plugins"])) {
            for (NSMenuItem *p in top.submenu.itemArray)
                fprintf(log, "    plug:'%s' sub:'%s' items:%ld\n", p.title.UTF8String,
                        p.submenu ? p.submenu.title.UTF8String : "(none)",
                        p.submenu ? (long)p.submenu.itemArray.count : -1L);
        }
    }
    fflush(log);
}

static BOOL clickPluginMenu(NSString *pluginName, NSString *itemTitle) {
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
        // Host quirk: top-level items are titled "NSMenuItem"; the real
        // name is on the submenu.
        if (!top.submenu || ![top.submenu.title isEqualToString:@"Plugins"]) continue;
        for (NSMenuItem *p in top.submenu.itemArray) {
            if (![p.title isEqualToString:pluginName]) continue;
            for (NSMenuItem *cmd in p.submenu.itemArray)
                if ([cmd.title isEqualToString:itemTitle])
                    return [NSApp sendAction:cmd.action to:cmd.target from:cmd];
        }
    }
    return NO;
}

static void checkDOM(const char *what, NSString *needle, int nextStep, double delay) {
    WKWebView *wv = findWebView();
    if (!wv) {
        P(false, what);
        next(nextStep, delay);
        return;
    }
    std::string whatCopy(what);
    [wv evaluateJavaScript:@"document.body ? document.body.innerHTML : ''"
         completionHandler:^(id result, NSError *err) {
        NSString *dom = [result isKindOfClass:[NSString class]] ? result : @"";
        P([dom containsString:needle], whatCopy.c_str());
        if (![dom containsString:needle])
            fprintf(g_log, "  DOM head: '%.200s'\n", dom.UTF8String);
        next(nextStep, delay);
    }];
}

static void runStep(int step) {
    switch (step) {
    case 0: {
        g_log = fopen(DIR_ "/pv-probe.log", "w");
        if (!g_log) return;
        FILE *f = fopen(F_HTML, "w");
        if (f) {
            fputs("<!DOCTYPE html><html><head><title>pv</title></head>"
                  "<body><p id=\"pvmark\">PVHTML-MARKER-77</p></body></html>", f);
            fclose(f);
        }
        P(npp(NPPM_DOOPEN, 0, (intptr_t)F_HTML) == 1, "DOOPEN pv-fixture.html");
        next(1, 1.2);
        break;
    }
    case 1: {
        dumpMenus(g_log);
        P(clickPluginMenu(@"Preview HTML", @"Preview HTML"),
          "menu item 'Preview HTML' found and invoked");
        next(2, 2.0);
        break;
    }
    case 2: {
        P(findWebView() != nil, "a visible WKWebView exists after toggling the panel");
        checkDOM("HTML document body is rendered in the preview",
                 @"PVHTML-MARKER-77", 3, 0.5);
        break;
    }
    case 3: {
        // Install a probe filter, then open a .pvprobe fixture.
        char cfg[1024] = {0};
        npp(NPPM_GETPLUGINSCONFIGDIR, sizeof(cfg), (intptr_t)cfg);
        std::string filters = std::string(cfg) + "/PreviewHTML/Filters.ini";
        FILE *f = fopen(filters.c_str(), "a");
        if (f) {
            fputs("\n[PvProbe]\nExtension=.pvprobe\n"
                  "Command=echo '<h1>PVFILTERED-99</h1>'\n", f);
            fclose(f);
        }
        P(f != nullptr, "probe filter appended to Filters.ini");
        f = fopen(F_PVP, "w");
        if (f) { fputs("raw body that the filter ignores", f); fclose(f); }
        P(npp(NPPM_DOOPEN, 0, (intptr_t)F_PVP) == 1, "DOOPEN pv-fixture.pvprobe");
        next(4, 2.5);
        break;
    }
    case 4: {
        checkDOM("filter output is rendered for the .pvprobe document",
                 @"PVFILTERED-99", 5, 0.5);
        break;
    }
    case 5: {
        // Close both fixtures (saved files, no prompts).
        npp(NPPM_MENUCOMMAND, 0, 41003 /*IDM_FILE_CLOSE*/);
        next(6, 0.8);
        break;
    }
    case 6: {
        npp(NPPM_MENUCOMMAND, 0, 41003);
        next(7, 0.8);
        break;
    }
    case 7: {
        fprintf(g_log, "RESULT: %s\n", g_fail == 0 ? "ALL PASS" : "FAILURES");
        fclose(g_log);
        g_log = nullptr;
        FILE *done = fopen(DIR_ "/pv-probe-done", "w");
        if (done) fclose(done);
        break;
    }
    }
}

static void noop(void) {}
static FuncItem g_items[1];

NPP_EXPORT void setInfo(struct NppData d) { g_npp = d; }
NPP_EXPORT const char *getName(void) { return "PvProbe"; }
NPP_EXPORT FuncItem *getFuncsArray(int *count) {
    strncpy(g_items[0]._itemName, "PvProbe noop", sizeof(g_items[0]._itemName) - 1);
    g_items[0]._pFunc = noop;
    *count = 1;
    return g_items;
}
NPP_EXPORT void beNotified(SCNotification *n) {
    if (n && n->nmhdr.code == NPPN_READY) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ runStep(0); });
    }
}
NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) { return 1; }
