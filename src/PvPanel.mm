// PvPanel.mm — see PvPanel.h.
#import "PvPanel.h"
#import <WebKit/WebKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// ── Scheme handler ───────────────────────────────────────────────────────

@interface PvSchemeHandler : NSObject <WKURLSchemeHandler>
@property (atomic, copy) NSString *rootDir;   // updated per presented document
@end

@implementation PvSchemeHandler
- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)task {
    NSURL *url = task.request.URL;
    NSString *root = self.rootDir;
    NSString *rel = [url.path stringByRemovingPercentEncoding] ?: @"";
    NSData *data = nil;
    NSString *resolved = nil;
    if (root.length && rel.length) {
        NSString *candidate = [[root stringByAppendingPathComponent:rel]
                               stringByStandardizingPath];
        NSString *rootStd = [root stringByStandardizingPath];
        // Containment check — no escaping the mapped folder.
        if ([candidate isEqualToString:rootStd] ||
            [candidate hasPrefix:[rootStd stringByAppendingString:@"/"]]) {
            resolved = candidate;
            data = [NSData dataWithContentsOfFile:candidate];
        }
    }
    if (!data) {
        [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain
                                                   code:NSURLErrorFileDoesNotExist
                                               userInfo:nil]];
        return;
    }
    NSString *mime = @"application/octet-stream";
    NSString *ext = resolved.pathExtension.lowercaseString;
    if (@available(macOS 11.0, *)) {
        UTType *t = [UTType typeWithFilenameExtension:ext];
        if (t.preferredMIMEType) mime = t.preferredMIMEType;
    }
    if ([ext isEqualToString:@"css"]) mime = @"text/css";
    if ([ext isEqualToString:@"js"] || [ext isEqualToString:@"mjs"]) mime = @"text/javascript";
    NSURLResponse *resp = [[NSURLResponse alloc] initWithURL:url
                                                    MIMEType:mime
                                       expectedContentLength:(NSInteger)data.length
                                            textEncodingName:nil];
    [task didReceiveResponse:resp];
    [task didReceiveData:data];
    [task didFinish];
}
- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)task {}
@end

// ── Panel controller ─────────────────────────────────────────────────────

@interface PvPanelController : NSObject <WKNavigationDelegate>
@property (nonatomic, strong) NSView *root;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) NSButton *refreshBtn, *backBtn, *fwdBtn, *saveBtn;
@property (nonatomic, strong) NSButton *freezeCheck;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) PvSchemeHandler *docHandler, *assetHandler;
@property (nonatomic, copy) NSString *currentHTML;
@property (nonatomic) uintptr_t currentBufferID;
@property (nonatomic) BOOL sticky;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSArray<NSNumber *> *> *scrollPos;
@property (nonatomic, copy) void (^refreshAction)(void);
@end

static PvPanelController *sPv = nil;

@implementation PvPanelController

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _scrollPos = [NSMutableDictionary dictionary];
    _currentHTML = @"";
    [self build];
    return self;
}

- (NSButton *)toolButton:(NSString *)title action:(SEL)sel {
    NSButton *b = [NSButton buttonWithTitle:title target:self action:sel];
    b.bezelStyle = NSBezelStyleTexturedRounded;
    b.controlSize = NSControlSizeSmall;
    [b sizeToFit];
    return b;
}

- (void)build {
    // Frame-based root: the host places panels by frame.
    self.root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 560)];
    self.root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    const CGFloat barH = 30, statusH = 20;
    NSRect b = self.root.bounds;

    NSView *bar = [[NSView alloc] initWithFrame:
        NSMakeRect(0, b.size.height - barH, b.size.width, barH)];
    bar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;

    self.refreshBtn = [self toolButton:@"Refresh" action:@selector(refreshClicked:)];
    self.freezeCheck = [NSButton checkboxWithTitle:@"Freeze"
                                            target:self action:@selector(freezeClicked:)];
    self.freezeCheck.controlSize = NSControlSizeSmall;
    [self.freezeCheck sizeToFit];
    self.backBtn = [self toolButton:@"◀" action:@selector(goBack:)];
    self.fwdBtn = [self toolButton:@"▶" action:@selector(goForward:)];
    self.saveBtn = [self toolButton:@"Save As…" action:@selector(saveAs:)];

    CGFloat x = 8;
    for (NSControl *c in @[self.refreshBtn, self.freezeCheck, self.backBtn,
                           self.fwdBtn, self.saveBtn]) {
        NSRect f = c.frame;
        f.origin.x = x;
        f.origin.y = (barH - f.size.height) / 2;
        c.frame = f;
        c.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
        [bar addSubview:c];
        x += f.size.width + 6;
    }
    [self.root addSubview:bar];

    self.statusLabel = [NSTextField labelWithString:@""];
    self.statusLabel.frame = NSMakeRect(8, 2, b.size.width - 16, statusH - 4);
    self.statusLabel.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    self.statusLabel.font = [NSFont systemFontOfSize:11];
    self.statusLabel.textColor = NSColor.secondaryLabelColor;
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.statusLabel.hidden = YES;
    [self.root addSubview:self.statusLabel];

    self.docHandler = [PvSchemeHandler new];
    self.assetHandler = [PvSchemeHandler new];
    WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
    [cfg setURLSchemeHandler:self.docHandler forURLScheme:@"npp-doc"];
    [cfg setURLSchemeHandler:self.assetHandler forURLScheme:@"npp-assets"];
    self.webView = [[WKWebView alloc]
        initWithFrame:NSMakeRect(0, statusH, b.size.width, b.size.height - barH - statusH)
        configuration:cfg];
    self.webView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.webView.navigationDelegate = self;
    [self.root addSubview:self.webView];
}

- (void)refreshClicked:(id)sender {
    if (self.refreshAction) self.refreshAction();
}

- (void)freezeClicked:(id)sender {
    BOOL frozen = self.freezeCheck.state == NSControlStateValueOn;
    self.refreshBtn.enabled = !frozen;
    if (!frozen && self.refreshAction) self.refreshAction();
}

- (void)goBack:(id)sender { [self.webView goBack]; }
- (void)goForward:(id)sender { [self.webView goForward]; }

- (void)saveAs:(id)sender {
    if (self.currentHTML.length == 0) return;
    NSSavePanel *sp = [NSSavePanel savePanel];
    if (@available(macOS 11.0, *))
        sp.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"html"]];
    sp.nameFieldStringValue = @"preview.html";
    NSString *html = self.currentHTML;
    [sp beginWithCompletionHandler:^(NSModalResponse resp) {
        if (resp != NSModalResponseOK || !sp.URL) return;
        [html writeToURL:sp.URL atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }];
}

// Save the scroll position of the page being replaced, then load.
- (void)presentHTML:(NSString *)html options:(const PvPresentOptions *)opts {
    NSString *docPath = opts->docPath ? @(opts->docPath) : @"";
    uintptr_t bufferID = opts->bufferID;
    self.sticky = opts->stickyScroll;

    NSMutableString *page = [html mutableCopy];
    // Inject default style/script links when the page has a <head> we can
    // extend; otherwise prepend (matches the upstream injected-asset idea).
    NSMutableString *inject = [NSMutableString string];
    if (opts->styleHref)
        [inject appendFormat:@"<link rel=\"stylesheet\" href=\"%s\">", opts->styleHref];
    if (opts->scriptHref)
        [inject appendFormat:@"<script defer src=\"%s\"></script>", opts->scriptHref];
    if (inject.length) {
        NSRange head = [page rangeOfString:@"<head>" options:NSCaseInsensitiveSearch];
        if (head.location != NSNotFound)
            [page insertString:inject atIndex:NSMaxRange(head)];
        else
            [page insertString:inject atIndex:0];
    }

    self.docHandler.rootDir = docPath.length ?
        docPath.stringByDeletingLastPathComponent : nil;

    uintptr_t prev = self.currentBufferID;
    void (^load)(void) = ^{
        self.currentHTML = page;
        self.currentBufferID = bufferID;
        NSString *name = docPath.length ? docPath.lastPathComponent : @"untitled";
        NSString *escaped = [name stringByAddingPercentEncodingWithAllowedCharacters:
                             NSCharacterSet.URLPathAllowedCharacterSet];
        NSURL *base = [NSURL URLWithString:
                       [NSString stringWithFormat:@"npp-doc:///%@", escaped]];
        [self.webView loadHTMLString:page baseURL:base];
        self.saveBtn.enabled = YES;
    };
    if (self.sticky && prev && self.webView.URL) {
        [self.webView evaluateJavaScript:@"[window.scrollX, window.scrollY]"
                       completionHandler:^(id result, NSError *err) {
            if ([result isKindOfClass:[NSArray class]] && [result count] == 2)
                self.scrollPos[@(prev)] = result;
            load();
        }];
    } else {
        load();
    }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)nav {
    NSArray<NSNumber *> *pos = self.scrollPos[@(self.currentBufferID)];
    if (self.sticky && pos) {
        [webView evaluateJavaScript:
         [NSString stringWithFormat:@"window.scrollTo(%@, %@);", pos[0], pos[1]]
                  completionHandler:nil];
    }
}

- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = action.request.URL;
    NSString *scheme = url.scheme.lowercaseString;
    if ([scheme isEqualToString:@"file"]) {
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    if ([scheme isEqualToString:@"mailto"]) {
        [NSWorkspace.sharedWorkspace openURL:url];
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    decisionHandler(WKNavigationActionPolicyAllow);
}

@end

// ── C interface ──────────────────────────────────────────────────────────

static PvPanelController *pv(void) {
    if (!sPv) sPv = [PvPanelController new];
    return sPv;
}

NSView *PvPanelRootView(void) { return pv().root; }
void PvPanelSetAssetsDir(NSString *dir) { pv().assetHandler.rootDir = dir; }
void PvPanelPresentHTML(NSString *html, const PvPresentOptions *opts) {
    [pv() presentHTML:html options:opts];
}
void PvPanelShowStatus(NSString *text) {
    PvPanelController *c = pv();
    c.statusLabel.stringValue = text ?: @"";
    c.statusLabel.hidden = (text.length == 0);
}
BOOL PvPanelIsFrozen(void) {
    return sPv && sPv.freezeCheck.state == NSControlStateValueOn;
}
NSString *PvPanelCurrentHTML(void) { return sPv ? sPv.currentHTML : @""; }
void PvPanelForgetBuffer(uintptr_t bufferID) {
    if (sPv) [sPv.scrollPos removeObjectForKey:@(bufferID)];
}
void PvPanelSetRefreshAction(void (^action)(void)) { pv().refreshAction = action; }
