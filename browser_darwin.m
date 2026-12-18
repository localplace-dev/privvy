// The macOS window: AppKit + WKWebView.
//
// Privacy: every window uses one in-memory website data store
// (WKWebsiteDataStore nonPersistentDataStore). Cookies, cache, local storage
// and history never touch disk and disappear when privvy quits.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <Network/Network.h>

// The space glass look shared with localplace: a dark, night-sky window.
static void pvSpaceWindow(NSWindow *w) {
    w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    w.titlebarAppearsTransparent = YES;
    w.backgroundColor = [NSColor colorWithSRGBRed:0.027 green:0.039 blue:0.11 alpha:1];
}
#include <stdlib.h>
#include "_cgo_export.h"

static WKWebsiteDataStore *gStore;   // shared, in memory only
NSButton *PVAccountButton(void); // account_darwin.m
static BOOL gViaHome;                // browsing through localplace Circuit (--proxy)
static WKContentRuleList *gRules;    // tracker blocking
static NSString *gVersion;
static NSMutableArray *gWindows;

static NSString *Normalize(NSString *typed) {
    char *out = privvyNormalize((char *)typed.UTF8String);
    NSString *s = out ? [NSString stringWithUTF8String:out] : @"";
    free(out);
    return s;
}

// ---------------------------------------------------------------- window

@interface PVWindow : NSObject <NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, NSTextFieldDelegate>
@property(strong) NSWindow *window;
@property(strong) WKWebView *web;
@property(strong) NSTextField *address;
@property(strong) NSButton *back, *forward, *reload;
@property BOOL edited; // the person has typed in the address bar since the last page
- (instancetype)initWithRequest:(NSURLRequest *)req configuration:(WKWebViewConfiguration *)cfg;
- (void)load:(NSString *)url;
@end

static NSButton *ToolButton(NSString *symbol, NSString *tip, id target, SEL action) {
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tip];
    NSButton *b = [NSButton buttonWithImage:img target:target action:action];
    b.bezelStyle = NSBezelStyleTexturedRounded;
    b.bordered = NO;
    b.toolTip = tip;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.widthAnchor constraintEqualToConstant:28].active = YES;
    return b;
}

@implementation PVWindow

+ (WKWebViewConfiguration *)freshConfiguration {
    WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
    cfg.websiteDataStore = gStore;
    if (gRules) [cfg.userContentController addContentRuleList:gRules];
    cfg.preferences.javaScriptCanOpenWindowsAutomatically = NO;
    if (@available(macOS 12.3, *)) cfg.preferences.elementFullscreenEnabled = YES;
    return cfg;
}

- (instancetype)initWithRequest:(NSURLRequest *)req configuration:(WKWebViewConfiguration *)cfg {
    if (!(self = [super init])) return nil;
    if (!cfg) cfg = [PVWindow freshConfiguration];

    NSRect frame = NSMakeRect(0, 0, 1200, 820);
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
                              NSWindowStyleMaskFullSizeContentView;
    _window = [[NSWindow alloc] initWithContentRect:frame styleMask:style
                                            backing:NSBackingStoreBuffered defer:NO];
    _window.titlebarAppearsTransparent = YES;
    _window.titleVisibility = NSWindowTitleHidden;
    pvSpaceWindow(_window);
    _window.title = @"privvy";
    _window.delegate = self;
    _window.releasedWhenClosed = NO;
    _window.minSize = NSMakeSize(480, 320);
    [_window cascadeTopLeftFromPoint:NSMakePoint(80, 80)];
    [_window center];

    NSView *root = _window.contentView;

    // Top bar
    NSVisualEffectView *bar = [NSVisualEffectView new];
    bar.material = NSVisualEffectMaterialHUDWindow; // frosted, dark
    bar.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:bar];

    _back = ToolButton(@"chevron.left", @"Back (Cmd-[)", self, @selector(goBack:));
    _forward = ToolButton(@"chevron.right", @"Forward (Cmd-])", self, @selector(goForward:));
    _reload = ToolButton(@"arrow.clockwise", @"Reload (Cmd-R)", self, @selector(reloadPage:));

    _address = [NSTextField new];
    _address.placeholderString = @"Search DuckDuckGo or type a site";
    _address.bezelStyle = NSTextFieldRoundedBezel;
    _address.font = [NSFont systemFontOfSize:13];
    _address.delegate = self;
    _address.target = self;
    _address.action = @selector(addressEntered:);
    _address.translatesAutoresizingMaskIntoConstraints = NO;
    _address.cell.scrollable = YES;
    _address.cell.usesSingleLineMode = YES;

    NSTextField *badge = [NSTextField labelWithString:gViaHome ? @"private · via home" : @"private"];
    badge.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
    badge.textColor = [NSColor systemGreenColor];
    badge.toolTip = gViaHome
        ? @"Nothing is saved, trackers are blocked, and every page loads through your home machine over localplace Circuit."
        : @"Nothing is saved. Cookies, cache and history are wiped when privvy quits. Trackers are blocked.";
    badge.translatesAutoresizingMaskIntoConstraints = NO;

    // One account for localplace and privvy (account_darwin.m).
    NSButton *acct = PVAccountButton();

    for (NSView *v in @[ _back, _forward, _reload, _address, badge, acct ]) [bar addSubview:v];

    // Page
    _web = [[WKWebView alloc] initWithFrame:NSZeroRect configuration:cfg];
    _web.navigationDelegate = self;
    _web.UIDelegate = self;
    _web.allowsBackForwardNavigationGestures = YES;
    _web.allowsMagnification = YES;
    _web.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:_web];

    [NSLayoutConstraint activateConstraints:@[
        [bar.topAnchor constraintEqualToAnchor:root.topAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [bar.heightAnchor constraintEqualToConstant:44],

        // leave room for the traffic lights on the left
        [_back.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:78],
        [_forward.leadingAnchor constraintEqualToAnchor:_back.trailingAnchor constant:2],
        [_reload.leadingAnchor constraintEqualToAnchor:_forward.trailingAnchor constant:2],
        [_address.leadingAnchor constraintEqualToAnchor:_reload.trailingAnchor constant:8],
        [badge.leadingAnchor constraintEqualToAnchor:_address.trailingAnchor constant:10],
        [acct.leadingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:10],
        [acct.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-12],
        [acct.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [_back.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [_forward.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [_reload.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [_address.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [badge.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],

        [_web.topAnchor constraintEqualToAnchor:bar.bottomAnchor],
        [_web.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [_web.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [_web.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    ]];
    [badge setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    [gWindows addObject:self];
    [_window makeKeyAndOrderFront:nil];
    if (req) [_web loadRequest:req];
    [self updateButtons];
    return self;
}

- (void)load:(NSString *)typed {
    NSString *s = Normalize(typed);
    NSURL *u = s.length ? [NSURL URLWithString:s] : nil;
    if (!u) { NSBeep(); return; }
    [_web loadRequest:[NSURLRequest requestWithURL:u]];
    [_window makeFirstResponder:_web];
}

- (void)updateButtons {
    _back.enabled = _web.canGoBack;
    _forward.enabled = _web.canGoForward;
}

- (void)syncAddress {
    NSString *u = _web.URL.absoluteString ?: @"";
    // don't overwrite what the person is typing (a new window starts focused
    // there, so "focused" alone isn't typing)
    if (!self.edited || _window.firstResponder != _address.currentEditor) _address.stringValue = u;
    NSString *t = _web.title.length ? _web.title : (_web.URL.host ?: @"privvy");
    _window.title = t;
    [self updateButtons];
}

// actions
- (void)addressEntered:(id)sender { self.edited = NO; [self load:_address.stringValue]; }
- (void)controlTextDidChange:(NSNotification *)n { if (n.object == _address) self.edited = YES; }
- (void)goBack:(id)s { [_web goBack]; }
- (void)goForward:(id)s { [_web goForward]; }
- (void)reloadPage:(id)s { [_web reload]; }
- (void)focusAddress:(id)s {
    [_window makeFirstResponder:_address];
    [_address selectText:nil];
}

// navigation
- (void)webView:(WKWebView *)w didCommitNavigation:(WKNavigation *)n { self.edited = NO; [self syncAddress]; }
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n { [self syncAddress]; }
- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e {
    if (e.code == NSURLErrorCancelled) return;
    NSString *html = [NSString stringWithFormat:
        @"<html><head><meta name='color-scheme' content='dark'></head><body style='margin:0;min-height:100vh;display:grid;place-items:center;font:15px/1.5 -apple-system;color:rgba(214,222,240,.7);"
        @"background:radial-gradient(700px 420px at 6%% -8%%,rgba(124,92,230,.38),transparent 62%%),radial-gradient(800px 480px at 98%% -12%%,rgba(56,112,236,.40),transparent 60%%),radial-gradient(1100px 360px at 50%% 118%%,rgba(255,156,100,.2),transparent 64%%),linear-gradient(180deg,#070a1c,#05060d 50%%,#080b18)'>"
        @"<div style='max-width:460px;margin:24px;padding:28px 30px;border-radius:24px;border:1px solid rgba(255,255,255,.11);background:linear-gradient(180deg,rgba(255,255,255,.07),rgba(255,255,255,.025));box-shadow:inset 0 1px 0 rgba(255,255,255,.08),0 24px 60px -28px rgba(0,0,0,.8)'>"
        @"<h2 style='margin:0 0 8px;color:#eef1f8;font-weight:800;letter-spacing:-.02em'>Couldn't open this page</h2><p style='margin:0'>%@</p></div></body></html>",
        [e.localizedDescription stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"]];
    [w loadHTMLString:html baseURL:nil];
    [self syncAddress];
}

// target=_blank and window.open: open in a new privvy window (same private session)
- (WKWebView *)webView:(WKWebView *)w createWebViewWithConfiguration:(WKWebViewConfiguration *)cfg
   forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)f {
    PVWindow *pw = [[PVWindow alloc] initWithRequest:nil configuration:cfg];
    return pw.web;
}

- (void)webViewDidClose:(WKWebView *)w { [_window performClose:nil]; }

// close
- (void)windowWillClose:(NSNotification *)n {
    [_web stopLoading];
    [gWindows removeObject:self];
}
@end

// ---------------------------------------------------------------- app

@interface PVApp : NSObject <NSApplicationDelegate>
@property(copy) NSString *startURL;
@end

static PVWindow *KeyPV(void) {
    for (PVWindow *w in gWindows) if (w.window.isKeyWindow) return w;
    return gWindows.lastObject;
}

@implementation PVApp
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [NSApp activateIgnoringOtherApps:YES];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { return YES; }
- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)a { return NO; }

- (void)newWindow:(id)s {
    PVWindow *w = [[PVWindow alloc] initWithRequest:nil configuration:nil];
    [w focusAddress:nil];
}
- (void)openLocation:(id)s { PVWindow *w = KeyPV(); if (w) [w focusAddress:nil]; else [self newWindow:nil]; }
- (void)goBack:(id)s { [KeyPV().web goBack]; }
- (void)goForward:(id)s { [KeyPV().web goForward]; }
- (void)reloadPage:(id)s { [KeyPV().web reload]; }
- (void)zoomIn:(id)s { WKWebView *w = KeyPV().web; w.magnification = MIN(w.magnification * 1.1, 3.0); }
- (void)zoomOut:(id)s { WKWebView *w = KeyPV().web; w.magnification = MAX(w.magnification / 1.1, 0.5); }
- (void)zoomReset:(id)s { KeyPV().web.magnification = 1.0; }
- (void)goHome:(id)s {
    PVWindow *w = KeyPV();
    if (!w) { [self newWindow:nil]; return; }
    [w.web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://duckduckgo.com/"]]];
}
// Clears every cookie, login, cache and storage entry now, without closing windows.
- (void)wipeNow:(id)s {
    [gStore removeDataOfTypes:[WKWebsiteDataStore allWebsiteDataTypes]
                modifiedSince:[NSDate dateWithTimeIntervalSince1970:0]
            completionHandler:^{
        for (PVWindow *w in [gWindows copy]) [w.web reload];
        NSAlert *a = [NSAlert new];
        a.messageText = @"Wiped";
        a.informativeText = @"Cookies, logins, cache and site storage are gone. Open pages were reloaded signed out.";
        [a runModal];
    }];
}
- (void)privacyInfo:(id)s {
    NSAlert *a = [NSAlert new];
    a.messageText = @"How privvy keeps you private";
    a.informativeText =
        @"• Nothing is written to disk: cookies, cache, logins and history live in memory.\n"
        @"• Quit (Cmd-Q) or Wipe Now (Cmd-Shift-Delete) erases all of it.\n"
        @"• About 90 ad, analytics and fingerprinting networks are blocked.\n"
        @"• Search goes to DuckDuckGo.\n"
        @"• No account, no telemetry, no update pings.";
    [a runModal];
}
- (void)shortcuts:(id)s {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Keyboard shortcuts";
    a.informativeText =
        @"Cmd-L or Cmd-K\tAddress bar / search\n"
        @"Cmd-N\t\tNew window\n"
        @"Cmd-W\t\tClose window\n"
        @"Cmd-[  Cmd-]\tBack / Forward\n"
        @"Cmd-R\t\tReload\n"
        @"Cmd-Shift-H\tHome (DuckDuckGo)\n"
        @"Cmd-+  Cmd--  Cmd-0\tZoom in / out / reset\n"
        @"Cmd-Shift-Delete\tWipe Now\n"
        @"Cmd-Q\t\tQuit and wipe everything\n\n"
        @"Two-finger swipe also goes back and forward.";
    [a runModal];
}
- (void)about:(id)s {
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:@"privvy %@", gVersion];
    a.informativeText = @"A private browser you open from the terminal.\n\n"
                        @"Cookies, cache and history live in memory only and are wiped when you quit. "
                        @"Trackers and ad networks are blocked. No account, no telemetry.";
    [a runModal];
}
@end

static NSMenuItem *Item(NSString *title, SEL action, NSString *key, id target) {
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key ?: @""];
    it.target = target;
    return it;
}

static void BuildMenus(PVApp *app) {
    NSMenu *bar = [NSMenu new];

    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"privvy"];
    [appMenu addItem:Item(@"About privvy", @selector(about:), nil, app)];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItem:Item(@"Hide privvy", @selector(hide:), @"h", nil)];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItem:Item(@"Quit and Wipe Everything", @selector(terminate:), @"q", nil)];

    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    [file addItem:Item(@"New Window", @selector(newWindow:), @"n", app)];
    [file addItem:Item(@"Open Location…", @selector(openLocation:), @"l", app)];
    [file addItem:[NSMenuItem separatorItem]];
    [file addItem:Item(@"Close Window", @selector(performClose:), @"w", nil)];

    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItem:Item(@"Undo", @selector(undo:), @"z", nil)];
    NSMenuItem *redo = Item(@"Redo", @selector(redo:), @"z", nil);
    redo.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [edit addItem:redo];
    [edit addItem:[NSMenuItem separatorItem]];
    [edit addItem:Item(@"Cut", @selector(cut:), @"x", nil)];
    [edit addItem:Item(@"Copy", @selector(copy:), @"c", nil)];
    [edit addItem:Item(@"Paste", @selector(paste:), @"v", nil)];
    [edit addItem:Item(@"Select All", @selector(selectAll:), @"a", nil)];
    [edit addItem:[NSMenuItem separatorItem]];
    [edit addItem:Item(@"Search or Enter Address", @selector(openLocation:), @"k", app)];

    NSMenu *view = [[NSMenu alloc] initWithTitle:@"View"];
    [view addItem:Item(@"Reload Page", @selector(reloadPage:), @"r", app)];
    [view addItem:[NSMenuItem separatorItem]];
    [view addItem:Item(@"Zoom In", @selector(zoomIn:), @"+", app)];
    [view addItem:Item(@"Zoom Out", @selector(zoomOut:), @"-", app)];
    [view addItem:Item(@"Actual Size", @selector(zoomReset:), @"0", app)];
    [view addItem:[NSMenuItem separatorItem]];
    NSMenuItem *fs = Item(@"Enter Full Screen", @selector(toggleFullScreen:), @"f", nil);
    fs.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagControl;
    [view addItem:fs];

    NSMenu *go = [[NSMenu alloc] initWithTitle:@"Go"];
    [go addItem:Item(@"Back", @selector(goBack:), @"[", app)];
    [go addItem:Item(@"Forward", @selector(goForward:), @"]", app)];
    NSMenuItem *home = Item(@"Home (DuckDuckGo)", @selector(goHome:), @"h", app);
    home.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [go addItem:home];

    NSMenu *privacy = [[NSMenu alloc] initWithTitle:@"Privacy"];
    NSMenuItem *wipe = Item(@"Wipe Now", @selector(wipeNow:), [NSString stringWithFormat:@"%C", (unichar)NSBackspaceCharacter], app);
    wipe.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [privacy addItem:wipe];
    [privacy addItem:[NSMenuItem separatorItem]];
    [privacy addItem:Item(@"How privvy Keeps You Private", @selector(privacyInfo:), nil, app)];

    NSMenu *win = [[NSMenu alloc] initWithTitle:@"Window"];
    [win addItem:Item(@"Minimize", @selector(performMiniaturize:), @"m", nil)];
    [win addItem:Item(@"Zoom", @selector(performZoom:), nil, nil)];

    NSMenu *help = [[NSMenu alloc] initWithTitle:@"Help"];
    NSMenuItem *keys = Item(@"Keyboard Shortcuts", @selector(shortcuts:), @"/", app);
    [help addItem:keys];
    [help addItem:Item(@"How privvy Keeps You Private", @selector(privacyInfo:), nil, app)];

    for (NSMenu *m in @[ appMenu, file, edit, view, go, privacy, win, help ]) {
        NSMenuItem *top = [NSMenuItem new];
        top.submenu = m;
        [bar addItem:top];
    }
    NSApp.mainMenu = bar;
    NSApp.windowsMenu = win;
    NSApp.helpMenu = help;
}

int privvyRun(const char *startURL, const char *rulesJSON, const char *version, const void *icon, int iconLen,
              const char *proxyHost, const char *proxyPort) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        gVersion = [NSString stringWithUTF8String:version];
        if (icon && iconLen > 0) {
            NSImage *img = [[NSImage alloc] initWithData:[NSData dataWithBytes:icon length:iconLen]];
            if (img) NSApp.applicationIconImage = img;
        }
        gWindows = [NSMutableArray new];
        gStore = [WKWebsiteDataStore nonPersistentDataStore];
        if (proxyHost && proxyHost[0]) {
            if (@available(macOS 14.0, *)) {
                // Every load in every window goes through the SOCKS5 proxy
                // (localplace Circuit); host names are resolved there too.
                nw_endpoint_t ep = nw_endpoint_create_host(proxyHost, proxyPort);
                nw_proxy_config_t pc = nw_proxy_config_create_socksv5(ep);
                gStore.proxyConfigurations = @[ pc ];
                gViaHome = YES;
            } else {
                return 2;
            }
        }

        PVApp *app = [PVApp new];
        app.startURL = [NSString stringWithUTF8String:startURL];
        NSApp.delegate = app;
        BuildMenus(app);

        // Compile the tracker rules into a throwaway temp folder, then open the first window.
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"privvy-%d", getpid()]];
        [[NSFileManager defaultManager] createDirectoryAtPath:tmp withIntermediateDirectories:YES
                                                   attributes:nil error:nil];
        WKContentRuleListStore *store = [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:tmp]];
        NSString *rules = [NSString stringWithUTF8String:rulesJSON];
        [store compileContentRuleListForIdentifier:@"privvy-trackers" encodedContentRuleList:rules
                                 completionHandler:^(WKContentRuleList *list, NSError *err) {
            if (err) fprintf(stderr, "privvy: tracker list not loaded: %s\n", err.localizedDescription.UTF8String);
            gRules = list;
            NSURL *u = [NSURL URLWithString:app.startURL];
            (void)[[PVWindow alloc] initWithRequest:(u ? [NSURLRequest requestWithURL:u] : nil)
                                      configuration:nil];
            [NSApp activateIgnoringOtherApps:YES];
        }];

        [NSApp run];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    }
    return 0;
}
