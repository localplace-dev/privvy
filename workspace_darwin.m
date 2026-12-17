// Workspace mode (privvy --workspace <url>): one window, one tab per
// localplace lane. Each tab shows the lane's app next to a live panel
// (branch, changes, last command, server output). localplace's MCP server
// says which tabs exist and which one the agent wants in front.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

@interface PVWorkspace : NSObject <NSWindowDelegate, NSTabViewDelegate>
@property(strong) NSWindow *win;
@property(strong) NSTabView *tabs;
@property(strong) NSTextField *empty;
@property(strong) NSURL *stateURL;
@property(strong) WKWebsiteDataStore *store;
@property(strong) NSMutableDictionary<NSString *, NSTabViewItem *> *items;
@property(strong) NSMutableDictionary<NSString *, WKWebView *> *apps;
@property NSInteger focusSeq;
@property NSMutableSet *placed; // splits whose divider we've set once
@property BOOL lost;
@end

@implementation PVWorkspace

- (instancetype)initWithStateURL:(NSURL *)u {
    if (!(self = [super init])) return nil;
    self.stateURL = u;
    self.store = [WKWebsiteDataStore nonPersistentDataStore];
    self.items = [NSMutableDictionary new];
    self.apps = [NSMutableDictionary new];
    self.focusSeq = -1;
    self.placed = [NSMutableSet new];

    NSRect frame = NSMakeRect(0, 0, 1440, 900);
    self.win = [[NSWindow alloc] initWithContentRect:frame
                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                             backing:NSBackingStoreBuffered defer:NO];
    self.win.title = @"privvy workspace · localplace";
    self.win.delegate = self;
    self.win.releasedWhenClosed = NO;
    [self.win center];
    [self.win setFrameAutosaveName:@"privvy-workspace"];

    NSView *root = self.win.contentView;
    self.tabs = [[NSTabView alloc] initWithFrame:root.bounds];
    self.tabs.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.tabs.delegate = self;
    [root addSubview:self.tabs];

    self.empty = [NSTextField labelWithString:@"No lanes yet.\nAsk your agent to start one (lane_start), and it appears here as a tab."];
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

- (WKWebView *)webWithURL:(NSString *)url {
    WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
    cfg.websiteDataStore = self.store;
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
            self.win.title = @"privvy workspace · localplace session ended";
        }
        return;
    }
    if (self.lost) { self.lost = NO; self.win.title = @"privvy workspace · localplace"; }
    NSMutableSet *seen = [NSMutableSet new];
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
            WKWebView *app = [self webWithURL:tab[@"url"]];
            WKWebView *panel = [self webWithURL:tab[@"panel"]];
            [split addArrangedSubview:app];
            [split addArrangedSubview:panel];
            // Never let the panel collapse to nothing (tabs not on screen when
            // they're made get no width until shown).
            [panel.widthAnchor constraintGreaterThanOrEqualToConstant:260].active = YES;
            // Prefer 380px: weaker than a drag of the divider, stronger than
            // the app side's wish to keep its width.
            NSLayoutConstraint *pref = [panel.widthAnchor constraintEqualToConstant:380];
            pref.priority = NSLayoutPriorityDefaultLow + 5;
            pref.active = YES;
            [app.widthAnchor constraintGreaterThanOrEqualToConstant:320].active = YES;
            [split setHoldingPriority:NSLayoutPriorityDefaultLow forSubviewAtIndex:0];
            [split setHoldingPriority:NSLayoutPriorityDefaultLow + 10 forSubviewAtIndex:1];
            item.view = split;
            [self.tabs addTabViewItem:item];
            dispatch_async(dispatch_get_main_queue(), ^{ [self placeDivider:split]; });
            self.items[name] = item;
            self.apps[name] = app;
        }
        if (![item.label isEqualToString:label]) item.label = label;
        NSString *branch = tab[@"branch"];
        item.toolTip = [NSString stringWithFormat:@"%@%@", ([branch isKindOfClass:[NSString class]] && branch.length) ? [branch stringByAppendingString:@" · "] : @"", tab[@"path"]];
    }
    for (NSString *name in [self.items.allKeys copy]) {
        if (![seen containsObject:name]) {
            [self.tabs removeTabViewItem:self.items[name]];
            [self.items removeObjectForKey:name];
            [self.apps removeObjectForKey:name];
        }
    }
    self.empty.hidden = self.items.count > 0;
    // Follow the agent's tab_focus only when it asks again (focusSeq moves),
    // so clicking another tab yourself isn't undone a second later.
    NSInteger seq = [st[@"focusSeq"] integerValue];
    if (seq != self.focusSeq) {
        self.focusSeq = seq;
        NSTabViewItem *f = self.items[st[@"focus"]];
        if (f) [self.tabs selectTabViewItem:f];
    }
}

// placeDivider gives the panel its ~380px once the split has a real width.
- (void)placeDivider:(NSSplitView *)split {
    CGFloat w = split.bounds.size.width;
    if (w < 700 || split.arrangedSubviews.count < 2) return;
    NSValue *key = [NSValue valueWithNonretainedObject:split];
    if ([self.placed containsObject:key]) return; // set once; after that it's the user's to drag
    [split setPosition:w - 380 ofDividerAtIndex:0];
    [self.placed addObject:key];
}

- (void)tabView:(NSTabView *)tv didSelectTabViewItem:(NSTabViewItem *)item {
    NSSplitView *split = (NSSplitView *)item.view;
    if (![split isKindOfClass:[NSSplitView class]]) return;
    [split layoutSubtreeIfNeeded];
    [self placeDivider:split];
}

- (void)reloadApp:(id)sender {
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
    NSMenuItem *reload = [view addItemWithTitle:@"Reload App" action:@selector(reloadApp:) keyEquivalent:@"r"];
    reload.target = gWorkspace;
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

int privvyWorkspace(const char *stateURL, const void *icon, int iconLen) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        if (icon && iconLen > 0) {
            NSImage *img = [[NSImage alloc] initWithData:[NSData dataWithBytes:icon length:iconLen]];
            if (img) NSApp.applicationIconImage = img;
        }
        NSURL *u = [NSURL URLWithString:[NSString stringWithUTF8String:stateURL]];
        if (!u) return 1;
        gWorkspace = [[PVWorkspace alloc] initWithStateURL:u];
        BuildWorkspaceMenus();
        [NSApp activateIgnoringOtherApps:YES];
        [NSApp run];
    }
    return 0;
}
