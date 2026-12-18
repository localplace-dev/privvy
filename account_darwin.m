// The localplace account in privvy: one button, top right of every privvy
// window and the workspace. Signed out: "Sign in" (opens localplace's
// sign-in). Signed in: the plan, with a menu to open localplace or sign out.
// privvy never handles the account itself: localplace does, privvy reads it.

#import <Cocoa/Cocoa.h>
#include <stdlib.h>
#include "_cgo_export.h"

@interface PVAccount : NSObject
@property BOOL signedIn;
@property(copy) NSString *plan, *email, *launch;
@property(strong) NSHashTable<NSButton *> *buttons;
@end

@implementation PVAccount
+ (instancetype)shared {
    static PVAccount *a;
    if (!a) {
        a = [PVAccount new];
        a.buttons = [NSHashTable weakObjectsHashTable];
        [[NSNotificationCenter defaultCenter] addObserver:a selector:@selector(refresh) name:NSApplicationDidBecomeActiveNotification object:nil];
        [a refresh];
    }
    return a;
}

- (void)refresh {
    char *c = privvyAccountInfo();
    NSArray *f = [[NSString stringWithUTF8String:c] componentsSeparatedByString:@"\t"];
    free(c);
    self.signedIn = [f[0] isEqualToString:@"1"];
    self.plan = f[1]; self.email = f[2]; self.launch = f[3];
    for (NSButton *b in self.buttons) [self style:b];
}

- (void)style:(NSButton *)b {
    b.title = self.signedIn ? self.plan : (self.launch.length ? @"Sign in" : @"Get localplace");
    b.toolTip = self.signedIn ? [NSString stringWithFormat:@"Signed in to localplace as %@", self.email]
                              : @"One account for localplace and privvy. Free until you sign in.";
    b.contentTintColor = self.signedIn ? [NSColor systemGreenColor] : nil;
}

- (NSButton *)button {
    NSButton *b = [NSButton buttonWithTitle:@"Sign in" image:[NSImage imageWithSystemSymbolName:@"person.crop.circle" accessibilityDescription:nil]
                                     target:self action:@selector(clicked:)];
    b.imagePosition = NSImageLeading;
    b.bezelStyle = NSBezelStyleRecessed;
    b.showsBorderOnlyWhileMouseInside = NO;
    b.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [b setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.buttons addObject:b];
    [self style:b];
    return b;
}

- (void)run:(NSArray *)args {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:self.launch];
    t.arguments = args;
    __weak PVAccount *me = self;
    t.terminationHandler = ^(NSTask *x) { dispatch_async(dispatch_get_main_queue(), ^{ [me refresh]; }); };
    [t launchAndReturnError:nil];
}

- (void)clicked:(NSButton *)b {
    [self refresh];
    if (!self.launch.length) {
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://localplace.dev/#install"]];
        return;
    }
    if (!self.signedIn) { [self run:@[ @"app", @"--signin" ]]; return; }
    NSMenu *m = [NSMenu new];
    NSMenuItem *who = [m addItemWithTitle:[NSString stringWithFormat:@"Signed in as %@", self.email] action:nil keyEquivalent:@""];
    who.enabled = NO;
    [m addItem:[NSMenuItem separatorItem]];
    [m addItemWithTitle:@"Open localplace" action:@selector(openLocalplace:) keyEquivalent:@""].target = self;
    [m addItemWithTitle:@"Sign out" action:@selector(signOut:) keyEquivalent:@""].target = self;
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, b.bounds.size.height + 4) inView:b];
}

- (void)openLocalplace:(id)s { [self run:@[ @"app" ]]; }
- (void)signOut:(id)s { [self run:@[ @"logout" ]]; }
@end

NSButton *PVAccountButton(void) { return [[PVAccount shared] button]; }
