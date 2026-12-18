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

// One tab: its own page in the window's private session.
@interface PVTab : NSObject
@property(strong) WKWebView *web;
@property(strong) NSView *chip;      // the tab in the strip
@property(strong) NSButton *label;   // click to select
@property(copy) NSString *panel;     // localplace's sidebar for this tab, if it's a lane
@property NSInteger panelPort;       // the port panel was looked up for
@end
@implementation PVTab
@end

@interface PVWindow : NSObject <NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, NSTextFieldDelegate>
@property(strong) NSWindow *window;
@property(strong) NSMutableArray<PVTab *> *tabs;
@property(strong) PVTab *current;
@property(strong) NSView *pages;     // every tab's page; only the current one shows
@property(strong) NSStackView *strip;
@property(strong) NSTextField *address;
@property(strong) NSButton *back, *forward, *reload, *sideButton;
@property(strong) WKWebView *side;   // the lane sidebar (localplace: Talk and Lane)
@property(strong) NSLayoutConstraint *sideWidth;
@property BOOL sideWanted;           // the person wants the sidebar on lane tabs
@property BOOL edited; // the person has typed in the address bar since the last page
- (instancetype)initWithRequest:(NSURLRequest *)req configuration:(WKWebViewConfiguration *)cfg;
- (WKWebView *)web;
- (PVTab *)addTab:(NSURLRequest *)req configuration:(WKWebViewConfiguration *)cfg select:(BOOL)sel;
- (void)selectTab:(PVTab *)t;
- (void)closeTab:(PVTab *)t;
- (void)load:(NSString *)url;
- (void)focusAddress:(id)s;
- (void)toggleSidebar:(id)s;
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

// The lane sidebar for a port, from localplace (Go: privvyPanelURL), or nil.
static NSString *PanelURL(NSInteger port) {
    char *out = privvyPanelURL((int)port);
    NSString *s = out ? [NSString stringWithUTF8String:out] : @"";
    free(out);
    return s.length ? s : nil;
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

- (WKWebView *)web { return _current.web; }

- (instancetype)initWithRequest:(NSURLRequest *)req configuration:(WKWebViewConfiguration *)cfg {
    if (!(self = [super init])) return nil;
    _tabs = [NSMutableArray new];
    _sideWanted = YES;

    NSRect frame = NSMakeRect(0, 0, 1280, 840);
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
                              NSWindowStyleMaskFullSizeContentView;
    _window = [[NSWindow alloc] initWithContentRect:frame styleMask:style
                                            backing:NSBackingStoreBuffered defer:NO];
    _window.titlebarAppearsTransparent = YES;
    _window.titleVisibility = NSWindowTitleHidden;
    _window.tabbingMode = NSWindowTabbingModeDisallowed; // privvy draws its own tabs
    pvSpaceWindow(_window);
    _window.title = @"privvy";
    _window.delegate = self;
    _window.releasedWhenClosed = NO;
    _window.minSize = NSMakeSize(560, 360);
    [_window cascadeTopLeftFromPoint:NSMakePoint(80, 80)];
    [_window center];

    NSView *root = _window.contentView;

    // Top: tabs in the title row, then the toolbar, on one frosted bar.
    NSVisualEffectView *bar = [NSVisualEffectView new];
    bar.material = NSVisualEffectMaterialHUDWindow;
    bar.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:bar];

    _strip = [NSStackView new];
    _strip.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    _strip.spacing = 4;
    _strip.alignment = NSLayoutAttributeCenterY;
    _strip.translatesAutoresizingMaskIntoConstraints = NO;
    [_strip setHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *plus = ToolButton(@"plus", @"New tab (Cmd-T)", self, @selector(newTab:));

    _back = ToolButton(@"chevron.left", @"Back (Cmd-[)", self, @selector(goBack:));
    _forward = ToolButton(@"chevron.right", @"Forward (Cmd-])", self, @selector(goForward:));
    _reload = ToolButton(@"arrow.clockwise", @"Reload (Cmd-R)", self, @selector(reloadPage:));
    _sideButton = ToolButton(@"sidebar.right", @"Lane sidebar: talk and data for this branch (Cmd-Shift-L)", self, @selector(toggleSidebar:));
    _sideButton.hidden = YES;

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

    NSButton *acct = PVAccountButton(); // one account for localplace and privvy (account_darwin.m)

    for (NSView *v in @[ _strip, plus, _back, _forward, _reload, _address, badge, _sideButton, acct ]) [bar addSubview:v];

    _pages = [NSView new];
    _pages.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:_pages];

    WKWebViewConfiguration *sc = [WKWebViewConfiguration new];
    sc.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];
    _side = [[WKWebView alloc] initWithFrame:NSZeroRect configuration:sc];
    _side.translatesAutoresizingMaskIntoConstraints = NO;
    _side.navigationDelegate = self;
    [_side setValue:@NO forKey:@"drawsBackground"];
    [root addSubview:_side];
    _sideWidth = [_side.widthAnchor constraintEqualToConstant:0];

    NSLayoutConstraint *tabMax = [_strip.trailingAnchor constraintLessThanOrEqualToAnchor:plus.leadingAnchor constant:-4];
    [NSLayoutConstraint activateConstraints:@[
        [bar.topAnchor constraintEqualToAnchor:root.topAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [bar.heightAnchor constraintEqualToConstant:80],

        // row 1: traffic lights, then tabs
        [_strip.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:80],
        [_strip.centerYAnchor constraintEqualToAnchor:bar.topAnchor constant:19],
        [_strip.heightAnchor constraintEqualToConstant:28],
        tabMax,
        [plus.centerYAnchor constraintEqualToAnchor:_strip.centerYAnchor],
        [plus.trailingAnchor constraintLessThanOrEqualToAnchor:bar.trailingAnchor constant:-12],

        // row 2: toolbar
        [_back.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:12],
        [_forward.leadingAnchor constraintEqualToAnchor:_back.trailingAnchor constant:2],
        [_reload.leadingAnchor constraintEqualToAnchor:_forward.trailingAnchor constant:2],
        [_address.leadingAnchor constraintEqualToAnchor:_reload.trailingAnchor constant:8],
        [badge.leadingAnchor constraintEqualToAnchor:_address.trailingAnchor constant:10],
        [_sideButton.leadingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:6],
        [acct.leadingAnchor constraintEqualToAnchor:_sideButton.trailingAnchor constant:6],
        [acct.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-12],
        [_back.centerYAnchor constraintEqualToAnchor:bar.bottomAnchor constant:-21],
        [_forward.centerYAnchor constraintEqualToAnchor:_back.centerYAnchor],
        [_reload.centerYAnchor constraintEqualToAnchor:_back.centerYAnchor],
        [_address.centerYAnchor constraintEqualToAnchor:_back.centerYAnchor],
        [badge.centerYAnchor constraintEqualToAnchor:_back.centerYAnchor],
        [_sideButton.centerYAnchor constraintEqualToAnchor:_back.centerYAnchor],
        [acct.centerYAnchor constraintEqualToAnchor:_back.centerYAnchor],

        [_pages.topAnchor constraintEqualToAnchor:bar.bottomAnchor],
        [_pages.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [_pages.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [_pages.trailingAnchor constraintEqualToAnchor:_side.leadingAnchor],
        [_side.topAnchor constraintEqualToAnchor:bar.bottomAnchor],
        [_side.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [_side.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        _sideWidth,
    ]];
    [badge setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    [gWindows addObject:self];
    [self addTab:req configuration:cfg select:YES];
    [_window makeKeyAndOrderFront:nil];
    return self;
}

// ---- tabs

- (PVTab *)addTab:(NSURLRequest *)req configuration:(WKWebViewConfiguration *)cfg select:(BOOL)sel {
    PVTab *t = [PVTab new];
    t.web = [[WKWebView alloc] initWithFrame:NSZeroRect configuration:cfg ?: [PVWindow freshConfiguration]];
    t.web.navigationDelegate = self;
    t.web.UIDelegate = self;
    t.web.allowsBackForwardNavigationGestures = YES;
    t.web.allowsMagnification = YES;
    t.web.translatesAutoresizingMaskIntoConstraints = NO;
    t.web.hidden = YES;
    [_pages addSubview:t.web];
    [NSLayoutConstraint activateConstraints:@[
        [t.web.topAnchor constraintEqualToAnchor:_pages.topAnchor],
        [t.web.bottomAnchor constraintEqualToAnchor:_pages.bottomAnchor],
        [t.web.leadingAnchor constraintEqualToAnchor:_pages.leadingAnchor],
        [t.web.trailingAnchor constraintEqualToAnchor:_pages.trailingAnchor],
    ]];
    [t.web addObserver:self forKeyPath:@"title" options:0 context:NULL];
    [t.web addObserver:self forKeyPath:@"URL" options:0 context:NULL];

    // The tab in the strip: its title, and a close button.
    NSView *chip = [NSView new];
    chip.wantsLayer = YES;
    chip.layer.cornerRadius = 8;
    chip.translatesAutoresizingMaskIntoConstraints = NO;
    NSButton *label = [NSButton buttonWithTitle:@"New tab" target:self action:@selector(tabClicked:)];
    label.bordered = NO;
    label.alignment = NSTextAlignmentLeft;
    label.font = [NSFont systemFontOfSize:12];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *x = ToolButton(@"xmark", @"Close tab (Cmd-W)", self, @selector(tabClose:));
    x.imageScaling = NSImageScaleProportionallyDown;
    [chip addSubview:label];
    [chip addSubview:x];
    NSLayoutConstraint *w = [chip.widthAnchor constraintEqualToConstant:190];
    w.priority = NSLayoutPriorityDefaultLow;
    [NSLayoutConstraint activateConstraints:@[
        w,
        [chip.widthAnchor constraintGreaterThanOrEqualToConstant:64],
        [chip.heightAnchor constraintEqualToConstant:28],
        [label.leadingAnchor constraintEqualToAnchor:chip.leadingAnchor constant:10],
        [label.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor],
        [x.leadingAnchor constraintGreaterThanOrEqualToAnchor:label.trailingAnchor constant:2],
        [x.trailingAnchor constraintEqualToAnchor:chip.trailingAnchor constant:-4],
        [x.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor],
    ]];
    t.chip = chip;
    t.label = label;
    [_strip addArrangedSubview:chip];

    // A link's tab opens beside the page it came from; background tabs go last.
    NSUInteger at = (sel && _current) ? [_tabs indexOfObject:_current] + 1 : _tabs.count;
    [_tabs insertObject:t atIndex:MIN(at, _tabs.count)];
    [self reorderStrip];
    if (sel || !_current) [self selectTab:t];
    if (req) [t.web loadRequest:req];
    return t;
}

- (void)reorderStrip {
    for (PVTab *t in _tabs) { [_strip removeArrangedSubview:t.chip]; }
    for (PVTab *t in _tabs) { [_strip addArrangedSubview:t.chip]; }
}

- (PVTab *)tabForView:(NSView *)v {
    for (PVTab *t in _tabs) if (t.web == v || t.chip == v || t.label == v || [v isDescendantOf:t.chip]) return t;
    return nil;
}

- (void)tabClicked:(NSButton *)b { PVTab *t = [self tabForView:b]; if (t) [self selectTab:t]; }
- (void)tabClose:(NSButton *)b { PVTab *t = [self tabForView:b]; if (t) [self closeTab:t]; }

- (void)selectTab:(PVTab *)t {
    _current = t;
    for (PVTab *o in _tabs) {
        o.web.hidden = (o != t);
        BOOL on = (o == t);
        o.chip.layer.backgroundColor = on ? [NSColor colorWithWhite:1 alpha:0.13].CGColor : [NSColor colorWithWhite:1 alpha:0.04].CGColor;
        o.label.contentTintColor = on ? NSColor.labelColor : NSColor.secondaryLabelColor;
    }
    self.edited = NO;
    [self syncAddress];
    [self syncSidebar];
    if (t.web.URL) [_window makeFirstResponder:t.web];
}

- (void)closeTab:(PVTab *)t {
    if (_tabs.count <= 1) { [_window performClose:nil]; return; }
    NSUInteger i = [_tabs indexOfObject:t];
    [t.web stopLoading];
    [t.web removeObserver:self forKeyPath:@"title"];
    [t.web removeObserver:self forKeyPath:@"URL"];
    [t.web removeFromSuperview];
    [_strip removeArrangedSubview:t.chip];
    [t.chip removeFromSuperview];
    [_tabs removeObject:t];
    if (t == _current) [self selectTab:_tabs[MIN(i, _tabs.count - 1)]];
}

- (void)newTab:(id)s {
    [self addTab:nil configuration:nil select:YES];
    [self focusAddress:nil];
}
- (void)closeCurrentTab:(id)s { if (_current) [self closeTab:_current]; }
- (void)nextTab:(id)s { [self stepTab:1]; }
- (void)previousTab:(id)s { [self stepTab:-1]; }
- (void)stepTab:(NSInteger)d {
    if (_tabs.count < 2) return;
    NSInteger i = ((NSInteger)[_tabs indexOfObject:_current] + d + _tabs.count) % _tabs.count;
    [self selectTab:_tabs[i]];
}
- (void)selectTabNumber:(NSInteger)n { // 1-8, 9 = last (like other browsers)
    if (!_tabs.count) return;
    NSInteger i = n == 9 ? (NSInteger)_tabs.count - 1 : n - 1;
    if (i >= 0 && i < (NSInteger)_tabs.count) [self selectTab:_tabs[i]];
}

- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)obj change:(NSDictionary *)c context:(void *)ctx {
    PVTab *t = [self tabForView:obj];
    if (!t) return;
    NSString *title = t.web.title.length ? t.web.title : (t.web.URL.host ?: @"New tab");
    t.label.title = title;
    t.chip.toolTip = t.web.URL.absoluteString ?: title;
    if (t == _current) [self syncAddress];
    if ([key isEqualToString:@"URL"]) [self findPanel:t];
}

// ---- lane sidebar

// A tab on this computer's localhost might be a localplace lane: ask
// localplace (off the main thread) for its sidebar.
- (void)findPanel:(PVTab *)t {
    NSURL *u = t.web.URL;
    NSString *h = u.host.lowercaseString;
    BOOL local = [h isEqualToString:@"localhost"] || [h isEqualToString:@"127.0.0.1"];
    NSInteger port = local ? u.port.integerValue : 0;
    if (port == t.panelPort) return;
    t.panelPort = port;
    if (!port) { t.panel = nil; if (t == _current) [self syncSidebar]; return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *p = PanelURL(port);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (t.panelPort != port) return;
            t.panel = p;
            if (t == self.current) [self syncSidebar];
        });
    });
}

- (void)syncSidebar {
    NSString *p = _current.panel;
    _sideButton.hidden = (p == nil);
    BOOL show = p && _sideWanted;
    _sideWidth.constant = show ? 380 : 0;
    _side.hidden = !show;
    if (show && ![_side.URL.absoluteString isEqualToString:p]) {
        [_side loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:p]]];
    }
    _sideButton.contentTintColor = show ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
}

- (void)toggleSidebar:(id)s {
    if (!_current.panel) { NSBeep(); return; }
    _sideWanted = !_sideWanted;
    [self syncSidebar];
}

// ---- page

- (void)load:(NSString *)typed {
    NSString *s = Normalize(typed);
    NSURL *u = s.length ? [NSURL URLWithString:s] : nil;
    if (!u) { NSBeep(); return; }
    [self.web loadRequest:[NSURLRequest requestWithURL:u]];
    [_window makeFirstResponder:self.web];
}

- (void)updateButtons {
    _back.enabled = self.web.canGoBack;
    _forward.enabled = self.web.canGoForward;
}

- (void)syncAddress {
    WKWebView *web = self.web;
    NSString *u = web.URL.absoluteString ?: @"";
    // don't overwrite what the person is typing (a new tab starts focused
    // there, so "focused" alone isn't typing)
    if (!self.edited || _window.firstResponder != _address.currentEditor) _address.stringValue = u;
    NSString *t = web.title.length ? web.title : (web.URL.host ?: @"privvy");
    _window.title = t;
    [self updateButtons];
}

// actions
- (void)addressEntered:(id)sender { self.edited = NO; [self load:_address.stringValue]; }
- (void)controlTextDidChange:(NSNotification *)n { if (n.object == _address) self.edited = YES; }
- (void)goBack:(id)s { [self.web goBack]; }
- (void)goForward:(id)s { [self.web goForward]; }
- (void)reloadPage:(id)s { [self.web reload]; }
- (void)focusAddress:(id)s {
    [_window makeFirstResponder:_address];
    [_address selectText:nil];
}

// navigation (every tab's page and the sidebar report here)
- (void)webView:(WKWebView *)w didCommitNavigation:(WKNavigation *)n {
    if (w == _side) return;
    if (w == self.web) { self.edited = NO; [self syncAddress]; }
}
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n { if (w == self.web) [self syncAddress]; }
- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e {
    if (e.code == NSURLErrorCancelled || w == _side) return;
    NSString *html = [NSString stringWithFormat:
        @"<html><head><meta name='color-scheme' content='dark'></head><body style='margin:0;min-height:100vh;display:grid;place-items:center;font:15px/1.5 -apple-system;color:rgba(214,222,240,.7);"
        @"background:radial-gradient(700px 420px at 6%% -8%%,rgba(124,92,230,.38),transparent 62%%),radial-gradient(800px 480px at 98%% -12%%,rgba(56,112,236,.40),transparent 60%%),radial-gradient(1100px 360px at 50%% 118%%,rgba(255,156,100,.2),transparent 64%%),linear-gradient(180deg,#070a1c,#05060d 50%%,#080b18)'>"
        @"<div style='max-width:460px;margin:24px;padding:28px 30px;border-radius:24px;border:1px solid rgba(255,255,255,.11);background:linear-gradient(180deg,rgba(255,255,255,.07),rgba(255,255,255,.025));box-shadow:inset 0 1px 0 rgba(255,255,255,.08),0 24px 60px -28px rgba(0,0,0,.8)'>"
        @"<h2 style='margin:0 0 8px;color:#eef1f8;font-weight:800;letter-spacing:-.02em'>Couldn't open this page</h2><p style='margin:0'>%@</p></div></body></html>",
        [e.localizedDescription stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"]];
    [w loadHTMLString:html baseURL:nil];
    if (w == self.web) [self syncAddress];
}

// The sidebar stays on localplace's own pages; links out of it open as tabs.
- (void)webView:(WKWebView *)w decidePolicyForNavigationAction:(WKNavigationAction *)a decisionHandler:(void (^)(WKNavigationActionPolicy))done {
    if (w == _side && a.navigationType == WKNavigationTypeLinkActivated) {
        [self addTab:[NSURLRequest requestWithURL:a.request.URL] configuration:nil select:YES];
        done(WKNavigationActionPolicyCancel);
        return;
    }
    done(WKNavigationActionPolicyAllow);
}

// target=_blank and window.open: a new tab in this window (same private session)
- (WKWebView *)webView:(WKWebView *)w createWebViewWithConfiguration:(WKWebViewConfiguration *)cfg
   forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)f {
    if (w == _side) {
        if (action.request.URL) [self addTab:[NSURLRequest requestWithURL:action.request.URL] configuration:nil select:YES];
        return nil;
    }
    return [self addTab:nil configuration:cfg select:YES].web;
}

- (void)webViewDidClose:(WKWebView *)w { PVTab *t = [self tabForView:w]; if (t) [self closeTab:t]; }

// close
- (void)windowWillClose:(NSNotification *)n {
    for (PVTab *t in _tabs) {
        [t.web stopLoading];
        [t.web removeObserver:self forKeyPath:@"title"];
        [t.web removeObserver:self forKeyPath:@"URL"];
    }
    [_tabs removeAllObjects];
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
- (void)newTab:(id)s { PVWindow *w = KeyPV(); if (w) [w newTab:nil]; else [self newWindow:nil]; }
- (void)closeTab:(id)s { [KeyPV() closeCurrentTab:nil]; }
- (void)closeWindow:(id)s { [KeyPV().window performClose:nil]; }
- (void)nextTab:(id)s { [KeyPV() nextTab:nil]; }
- (void)previousTab:(id)s { [KeyPV() previousTab:nil]; }
- (void)selectNumberedTab:(NSMenuItem *)it { [KeyPV() selectTabNumber:it.tag]; }
- (void)toggleSidebar:(id)s { [KeyPV() toggleSidebar:nil]; }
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
        for (PVWindow *w in [gWindows copy]) for (PVTab *t in w.tabs) [t.web reload];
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
        @"Cmd-T\t\tNew tab\n"
        @"Cmd-W\t\tClose tab\n"
        @"Cmd-Shift-] / [\tNext / previous tab\n"
        @"Cmd-1 … Cmd-9\tGo to tab (9 = last)\n"
        @"Cmd-N\t\tNew window\n"
        @"Cmd-Shift-W\tClose window\n"
        @"Cmd-Shift-L\tLane sidebar (on localplace lanes)\n"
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
    [file addItem:Item(@"New Tab", @selector(newTab:), @"t", app)];
    [file addItem:Item(@"New Window", @selector(newWindow:), @"n", app)];
    [file addItem:Item(@"Open Location…", @selector(openLocation:), @"l", app)];
    [file addItem:[NSMenuItem separatorItem]];
    [file addItem:Item(@"Close Tab", @selector(closeTab:), @"w", app)];
    NSMenuItem *cw = Item(@"Close Window", @selector(closeWindow:), @"w", app);
    cw.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [file addItem:cw];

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
    NSMenuItem *sb = Item(@"Lane Sidebar", @selector(toggleSidebar:), @"l", app);
    sb.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [view addItem:sb];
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
    NSMenuItem *nt = Item(@"Show Next Tab", @selector(nextTab:), @"]", app);
    nt.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [win addItem:nt];
    NSMenuItem *pt = Item(@"Show Previous Tab", @selector(previousTab:), @"[", app);
    pt.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [win addItem:pt];
    for (int i = 1; i <= 9; i++) {
        NSMenuItem *it = Item(i == 9 ? @"Last Tab" : [NSString stringWithFormat:@"Tab %d", i], @selector(selectNumberedTab:), [NSString stringWithFormat:@"%d", i], app);
        it.tag = i;
        [win addItem:it];
    }
    [win addItem:[NSMenuItem separatorItem]];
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
            // One URL per line: the first in the window, the rest as tabs.
            NSArray *urls = [app.startURL componentsSeparatedByString:@"\n"];
            NSURL *u = [NSURL URLWithString:urls.firstObject ?: @""];
            PVWindow *w = [[PVWindow alloc] initWithRequest:(u ? [NSURLRequest requestWithURL:u] : nil)
                                                configuration:nil];
            for (NSUInteger i = 1; i < urls.count; i++) {
                NSURL *more = [NSURL URLWithString:urls[i]];
                if (more) [w addTab:[NSURLRequest requestWithURL:more] configuration:nil select:NO];
            }
            if (urls.count > 1) [w selectTab:w.tabs.firstObject];
            [NSApp activateIgnoringOtherApps:YES];
        }];

        [NSApp run];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    }
    return 0;
}
