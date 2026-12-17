// Snapshot mode (privvy --snapshot): load one page in a hidden, clean
// window at a given size, then save a screenshot and a report of what's
// wrong (console errors, failed requests, layout problems). localplace's
// "look" tool uses this so coding agents can see what they built.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <Network/Network.h>
#include <stdlib.h>
#include <objc/message.h>

// Runs before any page script: records errors and failed loads.
static NSString *const kRecorder = @"(function(){var L=window.__privvyLook={errors:[],failed:[]};"
"function push(a,s){if(a.length<50)a.push(String(s).slice(0,400))}"
"var oe=console.error;console.error=function(){try{push(L.errors,Array.prototype.map.call(arguments,String).join(' '))}catch(e){}return oe.apply(console,arguments)};"
"addEventListener('error',function(e){var t=e.target;if(t&&t!==window&&(t.src||t.href)){push(L.failed,(t.tagName||'').toLowerCase()+' '+(t.currentSrc||t.src||t.href))}else{push(L.errors,(e.message||'error')+(e.filename?' ('+e.filename+':'+e.lineno+')':''))}},true);"
"addEventListener('unhandledrejection',function(e){push(L.errors,'Unhandled promise rejection: '+(e.reason&&e.reason.message||e.reason))});"
"addEventListener('securitypolicyviolation',function(e){push(L.errors,'Blocked by Content-Security-Policy ('+e.effectiveDirective+'): '+(e.blockedURI==='inline'?'an inline script or style':e.blockedURI||'a resource')+(e.sourceFile?' in '+e.sourceFile+(e.lineNumber?':'+e.lineNumber:''):''))});"
"var of=window.fetch;if(of){window.fetch=function(){var a=arguments,u=a[0]&&a[0].url||a[0];return of.apply(this,a).then(function(r){if(!r.ok)push(L.failed,'fetch '+r.status+' '+r.url);return r},function(err){push(L.failed,'fetch failed '+u);throw err})}}"
"var oo=XMLHttpRequest.prototype.open,os=XMLHttpRequest.prototype.send;"
"XMLHttpRequest.prototype.open=function(m,u){this.__privvyURL=u;return oo.apply(this,arguments)};"
"XMLHttpRequest.prototype.send=function(){var x=this;x.addEventListener('loadend',function(){if(x.status===0||x.status>=400)push(L.failed,'xhr '+x.status+' '+x.__privvyURL)});return os.apply(this,arguments)};"
"})();";

// Runs after load: gathers the recorder's findings plus layout checks.
static NSString *const kCollect = @"(function(){var L=window.__privvyLook||{errors:[],failed:[]},W=innerWidth,issues=[];"
"function desc(el){var s=el.tagName.toLowerCase();if(el.id)s+='#'+el.id;else if(typeof el.className==='string'&&el.className.trim())s+='.'+el.className.trim().split(/\\s+/).slice(0,2).join('.');"
"var t=(el.innerText||el.value||el.getAttribute('aria-label')||el.getAttribute('alt')||'').trim().replace(/\\s+/g,' ').slice(0,40);return s+(t?' \"'+t+'\"':'')}"
"var sw=document.documentElement.scrollWidth;if(sw>W+1)issues.push('Page is wider than the window: '+sw+'px of content in '+W+'px (sideways scrolling)');"
"var wide=[];document.querySelectorAll('body *').forEach(function(el){var r=el.getBoundingClientRect();if(r.width>0&&r.height>0&&r.right>W+1){var cs=getComputedStyle(el);if(cs.position!=='fixed'&&cs.visibility!=='hidden')wide.push(el)}});"
"var n=0;wide.forEach(function(el){if(n<5&&!wide.some(function(o){return o!==el&&o.contains(el)})){issues.push('Sticks out past the right edge: '+desc(el)+' (to '+Math.round(el.getBoundingClientRect().right)+'px)');n++}});"
"if(W<700){var small=[];document.querySelectorAll('a[href],button,input:not([type=hidden]),select,textarea,[role=button]').forEach(function(el){var r=el.getBoundingClientRect();if(r.width>0&&r.height>0&&(r.width<24||r.height<24)){var p=el.parentElement;"
"if(getComputedStyle(el).display==='inline'&&p&&(p.innerText||'').trim().length>(el.innerText||'').trim().length+15)return;"  /* links inside a sentence are exempt (WCAG 2.5.8) */
"small.push(desc(el)+' '+Math.round(r.width)+'x'+Math.round(r.height))}});"
"if(small.length)issues.push(small.length+' tap target(s) under 24px: '+small.slice(0,6).join(', '))}"
"var broken=[];document.querySelectorAll('img').forEach(function(i){if(i.complete&&i.naturalWidth===0&&(i.currentSrc||i.src))broken.push(i.currentSrc||i.src)});if(broken.length)issues.push('Broken images: '+broken.slice(0,5).join(', '));"
"var tiny=[];document.querySelectorAll('p,li,a,span,button,label').forEach(function(el){if(el.childElementCount===0&&el.innerText&&el.innerText.trim()){var f=parseFloat(getComputedStyle(el).fontSize);if(f&&f<11)tiny.push(desc(el)+' '+f+'px')}});if(W<700&&tiny.length)issues.push(tiny.length+' text element(s) under 11px: '+tiny.slice(0,4).join(', '));"
"return JSON.stringify({title:document.title,url:location.href,width:W,height:innerHeight,pageHeight:document.documentElement.scrollHeight,errors:L.errors,failed:L.failed,issues:issues})})()";

static NSString *const kSettle = @"(function(){try{document.getAnimations().forEach(function(a){try{if(a.effect&&a.effect.getTiming().iterations!==Infinity)a.finish()}catch(e){}})}catch(e){}return 1})()";

@interface PVSnap : NSObject <WKNavigationDelegate>
@property(strong) NSWindow *win;
@property(strong) WKWebView *web;
@property(copy) NSString *pngPath, *jsonPath, *loadError;
@property int width, height, waitMs, status, gen;
@property BOOL fullPage, done;
@end

@implementation PVSnap
- (void)webView:(WKWebView *)w decidePolicyForNavigationResponse:(WKNavigationResponse *)r decisionHandler:(void (^)(WKNavigationResponsePolicy))h {
    if (r.forMainFrame && [r.response isKindOfClass:[NSHTTPURLResponse class]]) self.status = (int)((NSHTTPURLResponse *)r.response).statusCode;
    h(WKNavigationResponsePolicyAllow);
}
// Dev servers sometimes reload the page right after it loads (Vite does on
// a fresh checkout while it bundles dependencies). A new navigation cancels
// the pending capture; the next finished load starts the wait again.
- (void)webView:(WKWebView *)w didStartProvisionalNavigation:(WKNavigation *)n {
    if (!self.done) self.gen++;
}
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n {
    int g = self.gen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)self.waitMs * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (g == self.gen) [self collect];
    });
}
- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e { self.loadError = e.localizedDescription; [self collect]; }
- (void)webView:(WKWebView *)w didFailNavigation:(WKNavigation *)n withError:(NSError *)e { self.loadError = e.localizedDescription; [self collect]; }

- (void)collect {
    if (self.done) return;
    self.done = YES;
    // Jump entrance animations to their end, so the shot shows the page as a
    // visitor sees it a moment after it loads.
    [self.web evaluateJavaScript:kSettle completionHandler:^(id r, NSError *e) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self report]; });
    }];
}

- (void)report {
    [self.web evaluateJavaScript:kCollect completionHandler:^(id result, NSError *err) {
        NSMutableDictionary *rep = [NSMutableDictionary new];
        if ([result isKindOfClass:[NSString class]]) {
            NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[result dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if (d) [rep addEntriesFromDictionary:d];
        }
        rep[@"status"] = @(self.status);
        if (self.loadError) rep[@"loadError"] = self.loadError;
        int h = self.height;
        if (self.fullPage) {
            int ph = [rep[@"pageHeight"] intValue];
            if (ph > h) h = MIN(ph, 6000);
        }
        rep[@"shotHeight"] = @(h);
        NSData *json = [NSJSONSerialization dataWithJSONObject:rep options:NSJSONWritingPrettyPrinted error:nil];
        [json writeToFile:self.jsonPath atomically:YES];
        if (h != self.height) {
            [self.win setContentSize:NSMakeSize(self.width, h)];
            self.web.frame = NSMakeRect(0, 0, self.width, h);
        }
        // Give a resized page a moment to lay out (and reveal-on-scroll
        // content to appear), finish any new animations, then capture.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(h != self.height ? 500 : 50) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self.web evaluateJavaScript:kSettle completionHandler:^(id r, NSError *e) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(h != self.height ? 300 : 30) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                    [self shoot:h];
                });
            }];
        });
    }];
}

- (void)shoot:(int)h {
    WKSnapshotConfiguration *cfg = [WKSnapshotConfiguration new];
    cfg.rect = NSMakeRect(0, 0, self.width, h);
    cfg.snapshotWidth = @(self.width);
    [self.web takeSnapshotWithConfiguration:cfg completionHandler:^(NSImage *img, NSError *err) {
        if (img) {
            // Draw at 1x (CSS pixels), whatever the screen's scale.
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:self.width pixelsHigh:h
                bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
            [img drawInRect:NSMakeRect(0, 0, self.width, h)];
            [NSGraphicsContext restoreGraphicsState];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:self.pngPath atomically:YES];
        } else {
            fprintf(stderr, "privvy: screenshot failed: %s\n", err.localizedDescription.UTF8String);
        }
        exit(img ? 0 : 3);
    }];
}
@end

int privvySnapshot(const char *url, const char *rulesJSON, int width, int height, int fullPage, int waitMs, int timeoutMs,
                   const char *pngPath, const char *jsonPath, const char *proxyHost, const char *proxyPort, int mobileUA) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited]; // no Dock icon, no focus

        WKWebsiteDataStore *store = [WKWebsiteDataStore nonPersistentDataStore];
        if (proxyHost && proxyHost[0]) {
            if (@available(macOS 14.0, *)) {
                nw_endpoint_t ep = nw_endpoint_create_host(proxyHost, proxyPort);
                store.proxyConfigurations = @[ nw_proxy_config_create_socksv5(ep) ];
            } else {
                return 2;
            }
        }
        PVSnap *s = [PVSnap new];
        s.width = width; s.height = height; s.fullPage = fullPage != 0; s.waitMs = waitMs;
        s.pngPath = [NSString stringWithUTF8String:pngPath];
        s.jsonPath = [NSString stringWithUTF8String:jsonPath];

        WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
        cfg.websiteDataStore = store;
        [cfg.userContentController addUserScript:[[WKUserScript alloc] initWithSource:kRecorder
            injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];

        // Off screen: the page renders normally but the user never sees it.
        s.win = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, width, height)
                                            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        s.web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, width, height) configuration:cfg];
        s.web.navigationDelegate = s;
        if (mobileUA) {
            s.web.customUserAgent = @"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
        }
        s.win.contentView = s.web;
        // The window is off screen, which macOS reports as hidden, and WebKit
        // then pauses animations and scroll observers (pages that fade in
        // would stay invisible). Keep it rendering as if visible.
        SEL occ = NSSelectorFromString(@"_setWindowOcclusionDetectionEnabled:");
        if ([s.web respondsToSelector:occ]) ((void (*)(id, SEL, BOOL))objc_msgSend)(s.web, occ, NO);
        [s.win orderFrontRegardless];

        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"privvy-snap-%d", getpid()]];
        [[NSFileManager defaultManager] createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];
        WKContentRuleListStore *rs = [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:tmp]];
        NSURL *u = [NSURL URLWithString:[NSString stringWithUTF8String:url]];
        [rs compileContentRuleListForIdentifier:@"privvy-trackers" encodedContentRuleList:[NSString stringWithUTF8String:rulesJSON]
                              completionHandler:^(WKContentRuleList *list, NSError *err) {
            if (list) [cfg.userContentController addContentRuleList:list];
            [s.web loadRequest:[NSURLRequest requestWithURL:u]];
        }];
        // Never hang: capture whatever is there when time runs out.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)timeoutMs * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (!s.loadError) s.loadError = @"timed out waiting for the page to finish loading";
            [s collect];
        });
        [NSApp run];
    }
    return 0;
}
