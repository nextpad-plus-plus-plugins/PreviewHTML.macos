// PvPanel — the Preview HTML docked panel: WKWebView + toolbar
// (Refresh / Freeze / Back / Forward / Save As) + status line.
// Local subresources are served through two custom URL schemes, the WKWebView
// equivalent of WebView2's SetVirtualHostNameToFolderMapping:
//   npp-doc:///<file>    → the previewed document's directory
//   npp-assets:///<file> → the plugin's Static assets directory
#pragma once
#import <Cocoa/Cocoa.h>

typedef struct PvPresentOptions {
    const char *docPath;        // UTF-8 full path, may be ""
    uintptr_t bufferID;         // scroll-restore key
    BOOL stickyScroll;          // restore per-buffer scroll position
    const char *styleHref;      // npp-assets:///… or NULL for none
    const char *scriptHref;     // npp-assets:///… or NULL for none
} PvPresentOptions;

NSView *PvPanelRootView(void);                       // builds lazily; frame-based
void PvPanelSetAssetsDir(NSString *dir);             // Static dir for npp-assets
void PvPanelPresentHTML(NSString *html, const PvPresentOptions *opts);
void PvPanelShowStatus(NSString *text);              // empty hides the bar
BOOL PvPanelIsFrozen(void);
NSString *PvPanelCurrentHTML(void);                  // last presented page
void PvPanelForgetBuffer(uintptr_t bufferID);
void PvPanelSetRefreshAction(void (^action)(void));  // Refresh button / unfreeze
