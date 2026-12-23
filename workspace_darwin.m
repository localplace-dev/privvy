// Workspace mode (privvy --workspace <url>): one window, one tab per
// localplace lane. Each tab shows the lane's app next to a live panel
// (branch, changes, last command, server output). localplace's MCP server
// says which tabs exist and which one the agent wants in front.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

// The space glass look shared with localplace: a dark, night-sky window.
NSButton *PVAccountButton(void); // account_darwin.m
static void pvSpaceWindow(NSWindow *w) {
    w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    w.titlebarAppearsTransparent = YES;
    w.backgroundColor = [NSColor colorWithSRGBRed:0.027 green:0.039 blue:0.11 alpha:1];
}
#include <stdlib.h>
#include "_cgo_export.h"

// It's still privvy: the + button (Cmd-T) opens a private browsing tab next
// to the lanes. Private tabs have their own in-memory session (separate from
// the lanes, so browsing never touches what you're testing), block trackers,
// and keep nothing.

static WKContentRuleList *gWSRules;

static NSButton *WSButton(NSString *symbol, NSString *tip, id target, SEL action) {
    NSButton *b = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tip] target:target action:action];
    b.bezelStyle = NSBezelStyleTexturedRounded;
    b.bordered = NO;
    b.toolTip = tip;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.widthAnchor constraintEqualToConstant:28].active = YES;
    return b;
}

@class PVWorkspace;

@interface PVBrowseTab : NSObject <WKNavigationDelegate, WKUIDelegate>
@property(strong) NSTabViewItem *item;
@property(strong) WKWebView *web;
@property(strong) NSTextField *address;
@property(strong) NSButton *back, *forward;
@property(weak) PVWorkspace *ws;
- (instancetype)initWithConfiguration:(WKWebViewConfiguration *)cfg workspace:(PVWorkspace *)ws;
- (void)focusAddress;
@end

@interface PVWorkspace : NSObject <NSWindowDelegate, NSTabViewDelegate, NSSplitViewDelegate>
- (PVBrowseTab *)addBrowseTabWithConfiguration:(WKWebViewConfiguration *)cfg;
- (void)rebuildBar;
- (void)removeBrowseTab:(PVBrowseTab *)t;
@end

@implementation PVBrowseTab
- (instancetype)initWithConfiguration:(WKWebViewConfiguration *)cfg workspace:(PVWorkspace *)ws {
    if (!(self = [super init])) return nil;
    self.ws = ws;
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1000, 700)];
    self.back = WSButton(@"chevron.left", @"Back (Cmd-[)", self, @selector(goBack:));
    self.forward = WSButton(@"chevron.right", @"Forward (Cmd-])", self, @selector(goForward:));
    NSButton *reload = WSButton(@"arrow.clockwise", @"Reload (Cmd-R)", self, @selector(reloadPage:));
    self.address = [NSTextField new];
    self.address.placeholderString = @"Search DuckDuckGo or type a site";
    self.address.bezelStyle = NSTextFieldRoundedBezel;
    self.address.font = [NSFont systemFontOfSize:13];
    self.address.target = self;
    self.address.action = @selector(addressEntered:);
    self.address.cell.scrollable = YES;
    self.address.cell.usesSingleLineMode = YES;
    self.address.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *badge = [NSTextField labelWithString:@"private"];
    badge.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
    badge.textColor = [NSColor systemGreenColor];
    badge.toolTip = @"A private tab: its own in-memory session, apart from your lanes. Nothing is kept and trackers are blocked.";
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    [badge setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.web = [[WKWebView alloc] initWithFrame:NSZeroRect configuration:cfg];
    self.web.navigationDelegate = self;
    self.web.UIDelegate = self;
    self.web.allowsBackForwardNavigationGestures = YES;
    self.web.allowsMagnification = YES;
    self.web.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSView *v in @[ self.back, self.forward, reload, self.address, badge, self.web ]) [root addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [self.back.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:8],
        [self.forward.leadingAnchor constraintEqualToAnchor:self.back.trailingAnchor constant:2],
        [reload.leadingAnchor constraintEqualToAnchor:self.forward.trailingAnchor constant:2],
        [self.address.leadingAnchor constraintEqualToAnchor:reload.trailingAnchor constant:8],
        [badge.leadingAnchor constraintEqualToAnchor:self.address.trailingAnchor constant:10],
        [badge.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-12],
        [self.address.topAnchor constraintEqualToAnchor:root.topAnchor constant:8],
        [self.back.centerYAnchor constraintEqualToAnchor:self.address.centerYAnchor],
        [self.forward.centerYAnchor constraintEqualToAnchor:self.address.centerYAnchor],
        [reload.centerYAnchor constraintEqualToAnchor:self.address.centerYAnchor],
        [badge.centerYAnchor constraintEqualToAnchor:self.address.centerYAnchor],
        [self.web.topAnchor constraintEqualToAnchor:self.address.bottomAnchor constant:8],
        [self.web.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [self.web.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.web.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    ]];
    self.item = [[NSTabViewItem alloc] initWithIdentifier:[NSString stringWithFormat:@"private-%p", self]];
    self.item.label = @"New private tab";
    self.item.toolTip = badge.toolTip;
    self.item.view = root;
    [self sync];
    return self;
}
- (void)focusAddress {
    [self.address.window makeFirstResponder:self.address];
    [self.address selectText:nil];
}
- (void)load:(NSString *)typed {
    char *out = privvyNormalize((char *)typed.UTF8String);
    NSString *s = out ? [NSString stringWithUTF8String:out] : @"";
    free(out);
    NSURL *u = s.length ? [NSURL URLWithString:s] : nil;
    if (!u) { NSBeep(); return; }
    [self.web loadRequest:[NSURLRequest requestWithURL:u]];
    [self.web.window makeFirstResponder:self.web];
}
- (void)sync {
    if (self.address.window.firstResponder != self.address.currentEditor)
        self.address.stringValue = self.web.URL.absoluteString ?: @"";
    NSString *t = self.web.title.length ? self.web.title : (self.web.URL.host ?: @"New private tab");
    if (t.length > 28) t = [[t substringToIndex:27] stringByAppendingString:@"…"];
    if (![self.item.label isEqualToString:t]) { self.item.label = t; [self.ws rebuildBar]; }
    self.back.enabled = self.web.canGoBack;
    self.forward.enabled = self.web.canGoForward;
}
- (void)addressEntered:(id)s { [self load:self.address.stringValue]; }
- (void)goBack:(id)s { [self.web goBack]; }
- (void)goForward:(id)s { [self.web goForward]; }
- (void)reloadPage:(id)s { [self.web reload]; }
- (void)webView:(WKWebView *)w didCommitNavigation:(WKNavigation *)n { [self sync]; }
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n { [self sync]; }
- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e {
    if (e.code == NSURLErrorCancelled) return;
    NSString *html = [NSString stringWithFormat:
        @"<html><head><meta name='color-scheme' content='dark'></head><body style='margin:0;min-height:100vh;display:grid;place-items:center;font:15px/1.5 -apple-system;color:rgba(214,222,240,.7);"
        @"background:radial-gradient(700px 420px at 6%% -8%%,rgba(124,92,230,.38),transparent 62%%),radial-gradient(800px 480px at 98%% -12%%,rgba(56,112,236,.40),transparent 60%%),radial-gradient(1100px 360px at 50%% 118%%,rgba(255,156,100,.2),transparent 64%%),linear-gradient(180deg,#070a1c,#05060d 50%%,#080b18)'>"
        @"<div style='max-width:460px;margin:24px;padding:28px 30px;border-radius:24px;border:1px solid rgba(255,255,255,.11);background:linear-gradient(180deg,rgba(255,255,255,.07),rgba(255,255,255,.025));box-shadow:inset 0 1px 0 rgba(255,255,255,.08),0 24px 60px -28px rgba(0,0,0,.8)'>"
        @"<h2 style='margin:0 0 8px;color:#eef1f8;font-weight:800;letter-spacing:-.02em'>Couldn't open this page</h2><p style='margin:0'>%@</p></div></body></html>",
        [e.localizedDescription stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"]];
    [w loadHTMLString:html baseURL:nil];
    [self sync];
}
// target=_blank and window.open: a new private tab in the same session
- (WKWebView *)webView:(WKWebView *)w createWebViewWithConfiguration:(WKWebViewConfiguration *)cfg
   forNavigationAction:(WKNavigationAction *)a windowFeatures:(WKWindowFeatures *)f {
    return [self.ws addBrowseTabWithConfiguration:cfg].web;
}
- (void)webViewDidClose:(WKWebView *)w { [self.ws removeBrowseTab:self]; }
@end

// What goes wrong in an app's page, as it happens: console errors, crashes,
// failed requests. Sent only to the localplace that opened this window, and
// only for tabs it gave a report address.
static NSString *const kPageErrors = @"(function(){if(window.__lpErr)return;window.__lpErr=1;"
"var h=window.webkit&&webkit.messageHandlers&&webkit.messageHandlers.lpErrors;if(!h)return;var n=0;"
"function send(k,t,w){if(n++>300)return;try{h.postMessage({kind:k,text:String(t).slice(0,600),where:String(w||'').slice(0,300)})}catch(e){}}"
"function str(a){return a instanceof Error?(a.name+': '+a.message):(typeof a==='object'&&a?(function(){try{return JSON.stringify(a)}catch(e){return String(a)}})():String(a))}"
"send('load',location.pathname,'');"
"var oe=console.error;console.error=function(){try{send('console',Array.prototype.map.call(arguments,str).join(' '))}catch(e){}return oe.apply(console,arguments)};"
"addEventListener('error',function(e){if(e.target&&e.target!==window){var u=e.target.src||e.target.href;if(u)send('request','Could not load '+u);return}"
"send('error',e.message||'Script error',(e.filename||'')+(e.lineno?':'+e.lineno:''))},true);"
"addEventListener('unhandledrejection',function(e){send('error','Unhandled promise rejection: '+str(e.reason))});"
"function path(u){try{var x=new URL(u,location.href);return x.origin===location.origin?x.pathname:x.origin+x.pathname}catch(e){return String(u)}}"
"var f=window.fetch;if(f)window.fetch=function(i,o){var m=((o&&o.method)||(i&&i.method)||'GET').toUpperCase(),u=path(i&&i.url||i);"
"return f.apply(this,arguments).then(function(r){if(r.status>=400)send('request',m+' '+u+' \u2192 '+r.status);return r},function(e){if(!e||e.name!=='AbortError')send('request',m+' '+u+' failed: '+(e&&e.message));throw e})};"
"var X=XMLHttpRequest.prototype,xo=X.open;X.open=function(m,u){var x=this,q=String(m).toUpperCase()+' '+path(u);"
"x.addEventListener('loadend',function(){if(x.status>=400)send('request',q+' \u2192 '+x.status)});x.addEventListener('error',function(){send('request',q+' failed')});return xo.apply(this,arguments)};"
"})();";

@interface PVErrorRelay : NSObject <WKScriptMessageHandler>
@property(strong) NSURL *report;
@property(strong) NSMutableArray *queue;
@end

@implementation PVErrorRelay
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m {
    if (![m.body isKindOfClass:[NSDictionary class]]) return;
    NSMutableDictionary *d = [NSMutableDictionary new];
    for (NSString *k in @[ @"kind", @"text", @"where" ]) { // the page wrote these: strings only, kept short
        id v = m.body[k];
        if (![v isKindOfClass:[NSString class]]) continue;
        d[k] = [v length] > 700 ? [v substringToIndex:700] : v;
    }
    if (!self.queue) self.queue = [NSMutableArray new];
    if (self.queue.count >= 100) return;
    [self.queue addObject:d];
    if (self.queue.count == 1) [self performSelector:@selector(flush) withObject:nil afterDelay:0.4];
}
- (void)flush {
    NSData *body = [NSJSONSerialization dataWithJSONObject:@{ @"events": self.queue } options:0 error:nil];
    [self.queue removeAllObjects];
    if (!body) return;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:self.report];
    r.HTTPMethod = @"POST";
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [r setValue:@"1" forHTTPHeaderField:@"X-Localplace"];
    r.HTTPBody = body;
    [[[NSURLSession sharedSession] dataTaskWithRequest:r] resume];
}
@end

@interface PVWorkspace ()
@property(strong) NSWindow *win;
@property(strong) WKWebsiteDataStore *browseStore; // private tabs: apart from the lanes
@property(strong) NSMutableArray<PVBrowseTab *> *browse;
@property(strong) NSTabView *tabs;
@property(strong) NSStackView *bar;  // our own tab bar: lanes, then private tabs, then +
@property(strong) NSButton *plus;
@property(strong) NSTextField *empty;
@property(strong) NSURL *stateURL;
@property(strong) WKWebsiteDataStore *store;
@property(strong) NSMutableDictionary<NSString *, NSTabViewItem *> *items;
@property(strong) NSMutableDictionary<NSString *, WKWebView *> *apps;
@property(strong) NSMutableDictionary<NSString *, NSString *> *loads; // per tab: which start of the app is shown
@property(strong) NSString *title;
@property BOOL isApps; // your apps, not an agent's lanes
@property NSInteger focusSeq;
@property NSMutableDictionary<NSValue *, NSNumber *> *panelWidth; // per split: what the user wants (380 until they drag)
@property BOOL lost;
@end

@implementation PVWorkspace

- (instancetype)initWithStateURL:(NSURL *)u {
    if (!(self = [super init])) return nil;
    self.stateURL = u;
    self.store = [WKWebsiteDataStore nonPersistentDataStore];
    self.browseStore = [WKWebsiteDataStore nonPersistentDataStore];
    self.browse = [NSMutableArray new];
    self.items = [NSMutableDictionary new];
    self.apps = [NSMutableDictionary new];
    self.loads = [NSMutableDictionary new];
    self.title = @"privvy workspace · localplace";
    self.focusSeq = -1;
    self.panelWidth = [NSMutableDictionary new];

    NSRect frame = NSMakeRect(0, 0, 1440, 900);
    self.win = [[NSWindow alloc] initWithContentRect:frame
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered defer:NO];
    self.win.title = @"privvy workspace · localplace";
    pvSpaceWindow(self.win);
    self.win.delegate = self;
    self.win.releasedWhenClosed = NO;
    [self.win center];
    [self.win setFrameAutosaveName:@"privvy-workspace"];

    NSView *root = self.win.contentView;
    // Our own tab bar, like a browser's: left-aligned tabs, private ones
    // with a lock and a close button, and + right after the last tab.
    NSVisualEffectView *strip = [NSVisualEffectView new];
    strip.material = NSVisualEffectMaterialHUDWindow; // frosted, dark
    strip.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    strip.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:strip];
    self.bar = [NSStackView new];
    self.bar.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.bar.spacing = 4;
    self.bar.alignment = NSLayoutAttributeCenterY;
    self.bar.translatesAutoresizingMaskIntoConstraints = NO;
    [strip addSubview:self.bar];
    NSButton *acct = PVAccountButton(); // one account for localplace and privvy
    [strip addSubview:acct];
    self.plus = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"New private tab"] target:self action:@selector(newTab:)];
    self.plus.bezelStyle = NSBezelStyleRecessed;
    self.plus.showsBorderOnlyWhileMouseInside = YES;
    self.plus.toolTip = @"New private tab (Cmd-T)";
    self.tabs = [[NSTabView alloc] initWithFrame:root.bounds];
    self.tabs.tabViewType = NSNoTabsNoBorder;
    self.tabs.delegate = self;
    self.tabs.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:self.tabs];
    NSBox *line = [NSBox new];
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:line];
    [NSLayoutConstraint activateConstraints:@[
        [strip.topAnchor constraintEqualToAnchor:root.topAnchor],
        [strip.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [strip.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [strip.heightAnchor constraintEqualToConstant:42],
        [self.bar.leadingAnchor constraintEqualToAnchor:strip.leadingAnchor constant:10],
        [self.bar.trailingAnchor constraintLessThanOrEqualToAnchor:acct.leadingAnchor constant:-10],
        [acct.trailingAnchor constraintEqualToAnchor:strip.trailingAnchor constant:-12],
        [acct.centerYAnchor constraintEqualToAnchor:strip.centerYAnchor],
        [self.bar.centerYAnchor constraintEqualToAnchor:strip.centerYAnchor],
        [line.topAnchor constraintEqualToAnchor:strip.bottomAnchor],
        [line.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.tabs.topAnchor constraintEqualToAnchor:line.bottomAnchor],
        [self.tabs.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [self.tabs.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.tabs.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    ]];
    [self rebuildBar];

    self.empty = [NSTextField labelWithString:@"No lanes yet.\nAsk your agent to start one (lane_start), and it appears here as a tab.\n\nOr press + to browse privately."];
    self.empty.alignment = NSTextAlignmentCenter;
    self.empty.textColor = [NSColor secondaryLabelColor];
    self.empty.font = [NSFont systemFontOfSize:15];
    self.empty.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:self.empty];
    [NSLayoutConstraint activateConstraints:@[
        [self.empty.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
        [self.empty.centerYAnchor constraintEqualToAnchor:root.centerYAnchor],
    ]];

    [self.win makeKeyAndOrderFront:nil];
    [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(poll) userInfo:nil repeats:YES];
    [self poll];
    return self;
}

- (void)windowWillClose:(NSNotification *)n { [NSApp terminate:nil]; }

- (void)poll {
    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithURL:self.stateURL
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            NSDictionary *st = nil;
            if (data && [(NSHTTPURLResponse *)resp statusCode] == 200)
                st = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{ [self apply:st]; });
        }];
    [t resume];
}

// report, if any, is where this page's errors go: only back to the localplace
// this window belongs to.
- (WKWebView *)webWithURL:(NSString *)url report:(NSString *)report {
    WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
    cfg.websiteDataStore = self.store;
    NSURL *to = [report isKindOfClass:[NSString class]] ? [NSURL URLWithString:report] : nil;
    if (to && [to.scheme isEqual:self.stateURL.scheme] && [to.host isEqual:self.stateURL.host] && [to.port isEqual:self.stateURL.port]) {
        PVErrorRelay *relay = [PVErrorRelay new];
        relay.report = to;
        [cfg.userContentController addScriptMessageHandler:relay name:@"lpErrors"];
        [cfg.userContentController addUserScript:[[WKUserScript alloc] initWithSource:kPageErrors
            injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
    }
    WKWebView *w = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 800, 800) configuration:cfg];
    NSURL *u = [NSURL URLWithString:url];
    if (u) [w loadRequest:[NSURLRequest requestWithURL:u]];
    return w;
}

- (void)apply:(NSDictionary *)st {
    if (!st) {
        // localplace's session ended (the agent disconnected): say so once.
        if (!self.lost && self.items.count + 1 > 0) {
            self.lost = YES;
            self.win.title = self.isApps ? @"privvy · localplace isn't running" : @"privvy workspace · localplace session ended";
        }
        return;
    }
    if ([st[@"title"] isKindOfClass:[NSString class]] && ![self.title isEqualToString:st[@"title"]]) {
        self.title = st[@"title"];
        self.isApps = YES;
        self.win.title = self.title;
        self.empty.stringValue = @"No apps open.\nPress Open on one in localplace, or + to browse privately.";
    }
    if (self.lost) { self.lost = NO; self.win.title = self.title; }
    NSMutableSet *seen = [NSMutableSet new];
    BOOL changed = NO;
    for (NSDictionary *tab in st[@"tabs"]) {
        NSString *name = tab[@"name"];
        if (![name isKindOfClass:[NSString class]]) continue;
        [seen addObject:name];
        NSString *label = [tab[@"running"] boolValue] ? name : [name stringByAppendingString:@" (stopped)"];
        NSTabViewItem *item = self.items[name];
        if (!item) {
            item = [[NSTabViewItem alloc] initWithIdentifier:name];
            NSSplitView *split = [[NSSplitView alloc] initWithFrame:self.tabs.contentRect];
            split.vertical = YES;
            split.dividerStyle = NSSplitViewDividerStyleThin;
            split.delegate = self;
            WKWebView *app = [self webWithURL:tab[@"url"] report:tab[@"report"]];
            WKWebView *panel = [self webWithURL:tab[@"panel"] report:nil];
            [split addArrangedSubview:app];
            [split addArrangedSubview:panel];
            // Never let the panel collapse to nothing (tabs not on screen when
            // they're made get no width until shown).
            [panel.widthAnchor constraintGreaterThanOrEqualToConstant:260].active = YES;
            [app.widthAnchor constraintGreaterThanOrEqualToConstant:320].active = YES;
            [split setHoldingPriority:NSLayoutPriorityDefaultLow forSubviewAtIndex:0];
            [split setHoldingPriority:NSLayoutPriorityDefaultLow + 10 forSubviewAtIndex:1];
            item.view = split;
            // lanes stay together, before the private tabs
            [self.tabs insertTabViewItem:item atIndex:(NSInteger)(self.tabs.numberOfTabViewItems - self.browse.count)];
            changed = YES;
            dispatch_async(dispatch_get_main_queue(), ^{ [self placeDivider:split]; });
            self.items[name] = item;
            self.apps[name] = app;
        }
        if (![item.label isEqualToString:label]) { item.label = label; changed = YES; }
        // An app that came back (or was asked to reload): show it again.
        NSString *run = [NSString stringWithFormat:@"%@", tab[@"load"] ?: @""];
        NSString *was = self.loads[name];
        if (was && ![was isEqualToString:run]) {
            NSURL *u = self.apps[name].URL ?: [NSURL URLWithString:tab[@"url"]];
            if ([u.scheme hasPrefix:@"http"]) [self.apps[name] loadRequest:[NSURLRequest requestWithURL:u]];
        }
        self.loads[name] = run;
        NSString *branch = tab[@"branch"];
        item.toolTip = [NSString stringWithFormat:@"%@%@", ([branch isKindOfClass:[NSString class]] && branch.length) ? [branch stringByAppendingString:@" · "] : @"", tab[@"path"]];
    }
    for (NSString *name in [self.items.allKeys copy]) {
        if (![seen containsObject:name]) {
            [self.tabs removeTabViewItem:self.items[name]];
            changed = YES;
            [self.items removeObjectForKey:name];
            [self.apps removeObjectForKey:name];
            [self.loads removeObjectForKey:name];
        }
    }
    self.empty.hidden = self.tabs.numberOfTabViewItems > 0;
    if (changed) [self rebuildBar];
    // Follow the agent's tab_focus only when it asks again (focusSeq moves),
    // so clicking another tab yourself isn't undone a second later.
    NSInteger seq = [st[@"focusSeq"] integerValue];
    if (seq != self.focusSeq) {
        self.focusSeq = seq;
        NSTabViewItem *f = self.items[st[@"focus"]];
        if (f) [self.tabs selectTabViewItem:f];
        if (f && self.isApps) { [self.win makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
    }
    NSSplitView *vis = (NSSplitView *)self.tabs.selectedTabViewItem.view;
    if ([vis isKindOfClass:[NSSplitView class]]) [self placeDivider:vis];
}

// placeDivider keeps the panel at the width the user wants: 380px until they
// drag the divider, then whatever they dragged it to. Layout passes (tabs
// made off screen, window resizes) don't get a say.
- (void)placeDivider:(NSSplitView *)split {
    CGFloat w = split.bounds.size.width;
    if (w < 700 || split.arrangedSubviews.count < 2) return;
    NSNumber *want = self.panelWidth[[NSValue valueWithNonretainedObject:split]];
    CGFloat target = want ? want.doubleValue : 380;
    target = MIN(MAX(target, 260), w - 320);
    CGFloat pw = split.arrangedSubviews[1].frame.size.width;
    if (fabs(pw - target) > 2) {
        [split setPosition:w - target - split.dividerThickness ofDividerAtIndex:0];
        if (getenv("PRIVVY_DEBUG")) NSLog(@"placeDivider w=%.0f pw=%.0f target=%.0f -> pw=%.0f", w, pw, target, split.arrangedSubviews[1].frame.size.width);
    }
}

// A drag of the divider (and only a drag) changes the width we keep.
- (void)splitViewDidResizeSubviews:(NSNotification *)note {
    if (note.userInfo[@"NSSplitViewDividerIndex"] == nil) return;
    // Layout passes report a divider too: only a real mouse drag counts.
    NSEventType t = NSApp.currentEvent.type;
    if (t != NSEventTypeLeftMouseDragged && t != NSEventTypeLeftMouseUp) return;
    NSSplitView *split = note.object;
    if (split.arrangedSubviews.count < 2) return;
    self.panelWidth[[NSValue valueWithNonretainedObject:split]] = @(split.arrangedSubviews[1].frame.size.width);
}

- (void)tabView:(NSTabView *)tv didSelectTabViewItem:(NSTabViewItem *)item {
    [self rebuildBar];
    NSSplitView *split = (NSSplitView *)item.view;
    if (![split isKindOfClass:[NSSplitView class]]) return;
    [split layoutSubtreeIfNeeded];
    [self placeDivider:split];
}

- (PVBrowseTab *)browseFor:(NSTabViewItem *)it {
    for (PVBrowseTab *t in self.browse) if (t.item == it) return t;
    return nil;
}

// rebuildBar draws the tab bar from the tab view: lanes first (All lanes,
// then each lane), a divider, private tabs with a close button, then +.
- (void)rebuildBar {
    for (NSView *v in [self.bar.arrangedSubviews copy]) { [self.bar removeArrangedSubview:v]; [v removeFromSuperview]; }
    BOOL divided = NO;
    NSArray *items = self.tabs.tabViewItems;
    for (NSUInteger i = 0; i < items.count; i++) {
        NSTabViewItem *it = items[i];
        PVBrowseTab *bt = [self browseFor:it];
        if (bt && !divided && i > 0) {
            NSBox *sep = [NSBox new];
            sep.boxType = NSBoxSeparator;
            sep.translatesAutoresizingMaskIntoConstraints = NO;
            [sep.heightAnchor constraintEqualToConstant:18].active = YES;
            [sep.widthAnchor constraintEqualToConstant:1].active = YES;
            [self.bar addArrangedSubview:sep];
            [self.bar setCustomSpacing:8 afterView:self.bar.arrangedSubviews[self.bar.arrangedSubviews.count - 2]];
            [self.bar setCustomSpacing:8 afterView:sep];
        }
        if (bt) divided = YES;
        NSString *sym = bt ? @"lock.fill" : ([it.identifier isEqual:@"All lanes"] ? @"square.grid.2x2" : self.isApps ? @"app.dashed" : @"arrow.triangle.branch");
        NSButton *b = [NSButton buttonWithTitle:it.label image:[NSImage imageWithSystemSymbolName:sym accessibilityDescription:nil]
                                         target:self action:@selector(pickTab:)];
        b.imagePosition = NSImageLeading;
        b.imageHugsTitle = YES;
        b.bezelStyle = NSBezelStyleRecessed;
        [b setButtonType:NSButtonTypePushOnPushOff];
        b.state = it == self.tabs.selectedTabViewItem ? NSControlStateValueOn : NSControlStateValueOff;
        b.showsBorderOnlyWhileMouseInside = b.state != NSControlStateValueOn;
        b.tag = (NSInteger)i;
        b.toolTip = it.toolTip;
        b.font = [NSFont systemFontOfSize:12.5 weight:(b.state ? NSFontWeightSemibold : NSFontWeightRegular)];
        ((NSButtonCell *)b.cell).lineBreakMode = NSLineBreakByTruncatingTail;
        [b.widthAnchor constraintLessThanOrEqualToConstant:200].active = YES;
        if (bt) b.contentTintColor = [NSColor systemGreenColor];
        [self.bar addArrangedSubview:b];
        if (bt) {
            NSButton *x = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close private tab"]
                                             target:self action:@selector(closeTabAt:)];
            x.bezelStyle = NSBezelStyleRecessed;
            x.showsBorderOnlyWhileMouseInside = YES;
            x.imageScaling = NSImageScaleProportionallyDown;
            x.toolTip = @"Close private tab (Cmd-W)";
            x.tag = (NSInteger)i;
            [self.bar setCustomSpacing:0 afterView:b];
            [self.bar addArrangedSubview:x];
            [self.bar setCustomSpacing:8 afterView:x];
        }
    }
    [self.bar addArrangedSubview:self.plus];
}

- (void)pickTab:(NSButton *)b {
    if (b.tag < self.tabs.numberOfTabViewItems) [self.tabs selectTabViewItemAtIndex:b.tag];
    [self rebuildBar];
}

- (void)closeTabAt:(NSButton *)b {
    if (b.tag >= self.tabs.numberOfTabViewItems) return;
    PVBrowseTab *t = [self browseFor:[self.tabs tabViewItemAtIndex:b.tag]];
    if (t) [self removeBrowseTab:t];
}

- (PVBrowseTab *)selectedBrowse {
    for (PVBrowseTab *t in self.browse) if (t.item == self.tabs.selectedTabViewItem) return t;
    return nil;
}

- (WKWebViewConfiguration *)browseConfiguration {
    WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
    cfg.websiteDataStore = self.browseStore;
    if (gWSRules) [cfg.userContentController addContentRuleList:gWSRules];
    cfg.preferences.javaScriptCanOpenWindowsAutomatically = NO;
    if (@available(macOS 12.3, *)) cfg.preferences.elementFullscreenEnabled = YES;
    return cfg;
}

- (PVBrowseTab *)addBrowseTabWithConfiguration:(WKWebViewConfiguration *)cfg {
    PVBrowseTab *t = [[PVBrowseTab alloc] initWithConfiguration:(cfg ?: [self browseConfiguration]) workspace:self];
    [self.browse addObject:t];
    [self.tabs addTabViewItem:t.item];
    [self.tabs selectTabViewItem:t.item];
    self.empty.hidden = YES;
    [self rebuildBar];
    return t;
}

- (void)removeBrowseTab:(PVBrowseTab *)t {
    [t.web stopLoading];
    [self.tabs removeTabViewItem:t.item];
    [self.browse removeObject:t];
    self.empty.hidden = self.tabs.numberOfTabViewItems > 0;
    [self rebuildBar];
}

- (void)newTab:(id)sender { [[self addBrowseTabWithConfiguration:nil] focusAddress]; }

- (void)openLocation:(id)sender {
    PVBrowseTab *t = [self selectedBrowse];
    if (t) [t focusAddress]; else [self newTab:nil];
}

// Cmd-W closes a private tab. Lane tabs belong to the agent's lanes: they
// close when the lane stops.
- (void)closeTab:(id)sender {
    PVBrowseTab *t = [self selectedBrowse];
    if (t) [self removeBrowseTab:t]; else NSBeep();
}

- (void)goBack:(id)sender { WKWebView *w = [self selectedBrowse].web ?: self.apps[self.tabs.selectedTabViewItem.identifier]; [w goBack]; }
- (void)goForward:(id)sender { WKWebView *w = [self selectedBrowse].web ?: self.apps[self.tabs.selectedTabViewItem.identifier]; [w goForward]; }

- (void)reloadApp:(id)sender {
    PVBrowseTab *t = [self selectedBrowse];
    if (t) { [t.web reload]; return; }
    NSString *name = self.tabs.selectedTabViewItem.identifier;
    [self.apps[name] reload];
}
@end

static PVWorkspace *gWorkspace;

static void BuildWorkspaceMenus(void) {
    NSMenu *bar = [NSMenu new];
    NSMenuItem *appItem = [NSMenuItem new];
    NSMenu *app = [NSMenu new];
    [app addItemWithTitle:@"Quit privvy workspace" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = app;
    [bar addItem:appItem];

    NSMenuItem *fileItem = [NSMenuItem new];
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    [file addItemWithTitle:@"New Private Tab" action:@selector(newTab:) keyEquivalent:@"t"].target = gWorkspace;
    [file addItemWithTitle:@"Open Location…" action:@selector(openLocation:) keyEquivalent:@"l"].target = gWorkspace;
    [file addItemWithTitle:@"Close Private Tab" action:@selector(closeTab:) keyEquivalent:@"w"].target = gWorkspace;
    fileItem.submenu = file;
    [bar addItem:fileItem];

    NSMenuItem *editItem = [NSMenuItem new];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = edit;
    [bar addItem:editItem];

    NSMenuItem *viewItem = [NSMenuItem new];
    NSMenu *view = [[NSMenu alloc] initWithTitle:@"View"];
    NSMenuItem *reload = [view addItemWithTitle:@"Reload Page" action:@selector(reloadApp:) keyEquivalent:@"r"];
    reload.target = gWorkspace;
    [view addItemWithTitle:@"Back" action:@selector(goBack:) keyEquivalent:@"["].target = gWorkspace;
    [view addItemWithTitle:@"Forward" action:@selector(goForward:) keyEquivalent:@"]"].target = gWorkspace;
    viewItem.submenu = view;
    [bar addItem:viewItem];

    NSMenuItem *winItem = [NSMenuItem new];
    NSMenu *win = [[NSMenu alloc] initWithTitle:@"Window"];
    [win addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    winItem.submenu = win;
    [bar addItem:winItem];
    NSApp.mainMenu = bar;
    NSApp.windowsMenu = win;
}

int privvyWorkspace(const char *stateURL, const char *rulesJSON, const void *icon, int iconLen) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        if (icon && iconLen > 0) {
            NSImage *img = [[NSImage alloc] initWithData:[NSData dataWithBytes:icon length:iconLen]];
            if (img) NSApp.applicationIconImage = img;
        }
        NSURL *u = [NSURL URLWithString:[NSString stringWithUTF8String:stateURL]];
        if (!u) return 1;
        // Tracker rules for private tabs, compiled into a throwaway folder.
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"privvy-ws-%d", getpid()]];
        [[NSFileManager defaultManager] createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];
        [[WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:tmp]]
            compileContentRuleListForIdentifier:@"privvy-trackers" encodedContentRuleList:[NSString stringWithUTF8String:rulesJSON]
                              completionHandler:^(WKContentRuleList *list, NSError *err) {
            if (err) fprintf(stderr, "privvy: tracker list not loaded: %s\n", err.localizedDescription.UTF8String);
            gWSRules = list;
        }];
        gWorkspace = [[PVWorkspace alloc] initWithStateURL:u];
        BuildWorkspaceMenus();
        [NSApp activateIgnoringOtherApps:YES];
        [NSApp run];
    }
    return 0;
}
