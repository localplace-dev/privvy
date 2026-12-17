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
"var bv=el.tagName==='INPUT'&&/^(submit|button|reset)$/i.test(el.type)?el.value:'';var t=(el.innerText||bv||el.getAttribute('aria-label')||el.getAttribute('placeholder')||el.getAttribute('alt')||el.name||'').trim().replace(/\\s+/g,' ').slice(0,40);return s+(t?' \"'+t+'\"':'')}"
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

// One step of --steps, run in the page. Elements are found the way a person
// would describe them: a CSS selector, or visible text / label / placeholder.
static NSString *const kStep = @"(function(s){function vis(e){var r=e.getBoundingClientRect();return r.width>0&&r.height>0&&getComputedStyle(e).visibility!=='hidden'}"
"function txt(e){var bv=e.tagName==='INPUT'&&/^(submit|button|reset)$/i.test(e.type)?e.value:'';return ((e.innerText||bv||e.getAttribute('aria-label')||e.getAttribute('placeholder')||e.title||e.name||'')+'').trim().toLowerCase()}"
"function find(q,field){var el=null;try{el=document.querySelector(q)}catch(x){}if(el)return el;q=String(q).trim().toLowerCase();if(!q)return null;"
"if(field){var ls=document.querySelectorAll('label');for(var i=0;i<ls.length;i++){var lt=ls[i].innerText.trim().toLowerCase();if(lt===q||lt.indexOf(q)>=0){var f=ls[i].control||ls[i].querySelector('input,textarea,select');if(f)return f}}"
"var fs=[].slice.call(document.querySelectorAll('input,textarea,select,[contenteditable=true]')).filter(vis);"
"return fs.filter(function(f){return (f.placeholder||'').toLowerCase().indexOf(q)>=0||(f.name||'').toLowerCase()===q||(f.id||'').toLowerCase()===q||(f.getAttribute('aria-label')||'').toLowerCase().indexOf(q)>=0})[0]||null}"
"var cs=[].slice.call(document.querySelectorAll('button,a,[role=button],[role=tab],[role=menuitem],input[type=submit],input[type=button],summary,label,[onclick]')).filter(vis);"
"return cs.filter(function(c){return txt(c)===q})[0]||cs.filter(function(c){return txt(c).indexOf(q)>=0})[0]||null}"
"function R(o){return JSON.stringify(o)}"
"try{if(s.click!=null){var e=find(s.click,false);if(!e)return R({ok:false,error:'nothing to click matching \"'+s.click+'\"'});e.scrollIntoView({block:'center'});e.click();return R({ok:true,did:'clicked '+(txt(e).slice(0,50)||e.tagName.toLowerCase())})}"
"if(s.type!=null){var f=s.into?find(s.into,true):document.activeElement;if(!f||f===document.body)return R({ok:false,error:'no field matching \"'+(s.into||'')+'\"'});f.focus();"
"if(f.isContentEditable){f.textContent=s.type}else{var pr=f.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:f.tagName==='SELECT'?HTMLSelectElement.prototype:HTMLInputElement.prototype;var d=Object.getOwnPropertyDescriptor(pr,'value');if(d&&d.set)d.set.call(f,s.type);else f.value=s.type}"
"f.dispatchEvent(new Event('input',{bubbles:true}));f.dispatchEvent(new Event('change',{bubbles:true}));return R({ok:true,did:'typed into '+(f.name||f.placeholder||f.id||f.tagName.toLowerCase())})}"
"if(s.press!=null){var t=document.activeElement||document.body,k=String(s.press),o={key:k,code:k,bubbles:true,cancelable:true};var go=t.dispatchEvent(new KeyboardEvent('keydown',o));t.dispatchEvent(new KeyboardEvent('keyup',o));"
"if(k==='Enter'&&go&&t.form){if(t.form.requestSubmit)t.form.requestSubmit();else t.form.submit()}return R({ok:true,did:'pressed '+k})}"
"if(s.scroll!=null){if(s.scroll==='bottom')scrollTo(0,document.documentElement.scrollHeight);else if(s.scroll==='top')scrollTo(0,0);else{var e2=find(s.scroll,false);if(!e2)return R({ok:false,error:'nothing matching \"'+s.scroll+'\"'});e2.scrollIntoView({block:'center'})}return R({ok:true,did:'scrolled'})}"
"if(s.wait!=null)return R({ok:true,did:'waited'});return R({ok:false,error:'unknown step: use click, type (with into), press, scroll or wait'})}catch(x){return R({ok:false,error:String(x)})}})";

static NSString *const kText = @"(function(){var t=(document.body&&document.body.innerText)||'';return t.replace(/\\n{3,}/g,'\\n\\n').slice(0,4000)})()";

@interface PVSnap : NSObject <WKNavigationDelegate>
@property(strong) NSWindow *win;
@property(strong) WKWebView *web;
@property(copy) NSString *pngPath, *jsonPath, *loadError;
@property int width, height, waitMs, status, gen;
@property BOOL fullPage, done;
@property(strong) NSArray *steps;        // --steps, in order
@property(strong) NSMutableArray *stepLog;
@property int stepAt;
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

// runStep runs the next step, then waits: for a page load if the step started
// one (didFinishNavigation brings us back through collect), else a moment for
// the page to react.
- (void)runStep {
    if (self.stepAt >= (int)self.steps.count) { [self collect]; return; }
    NSDictionary *st = self.steps[self.stepAt];
    self.stepAt++;
    NSString *js = [NSString stringWithFormat:@"%@(%@)", kStep,
        [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:st options:0 error:nil] encoding:NSUTF8StringEncoding]];
    int g = self.gen;
    [self.web evaluateJavaScript:js completionHandler:^(id r, NSError *e) {
        NSMutableDictionary *res = [@{@"step": st} mutableCopy];
        NSDictionary *d = [r isKindOfClass:[NSString class]] ? [NSJSONSerialization JSONObjectWithData:[r dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        if (d) [res addEntriesFromDictionary:d];
        else res[@"ok"] = @NO, res[@"error"] = e ? e.localizedDescription : @"the page didn't answer";
        [self.stepLog addObject:res];
        int wait = 700;
        if (st[@"wait"]) wait = MAX(0, MIN([st[@"wait"] intValue], 10000));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)wait * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (g == self.gen) [self runStep]; // no page load started: next step
        });
    }];
}

- (void)collect {
    if (self.done) return;
    if (self.stepAt < (int)self.steps.count) { [self runStep]; return; }
    self.done = YES;
    // Jump entrance animations to their end, so the shot shows the page as a
    // visitor sees it a moment after it loads.
    [self.web evaluateJavaScript:kSettle completionHandler:^(id r, NSError *e) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self report]; });
    }];
}

- (void)report {
    if (!self.steps.count) { [self reportWithText:nil]; return; }
    [self.web evaluateJavaScript:kText completionHandler:^(id t, NSError *e) {
        [self reportWithText:[t isKindOfClass:[NSString class]] ? t : @""];
    }];
}

- (void)reportWithText:(NSString *)text {
    [self.web evaluateJavaScript:kCollect completionHandler:^(id result, NSError *err) {
        NSMutableDictionary *rep = [NSMutableDictionary new];
        if ([result isKindOfClass:[NSString class]]) {
            NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[result dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if (d) [rep addEntriesFromDictionary:d];
        }
        rep[@"status"] = @(self.status);
        if (self.steps.count) rep[@"steps"] = self.stepLog;
        if (self.loadError) rep[@"loadError"] = self.loadError;
        int h = self.height;
        if (self.fullPage) {
            int ph = [rep[@"pageHeight"] intValue];
            if (ph > h) h = MIN(ph, 6000);
        }
        rep[@"shotHeight"] = @(h);
        if (text) rep[@"text"] = text;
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
                   const char *pngPath, const char *jsonPath, const char *proxyHost, const char *proxyPort, int mobileUA, const char *stepsJSON) {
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
        s.stepLog = [NSMutableArray new];
        if (stepsJSON && stepsJSON[0]) {
            id st = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:stepsJSON length:strlen(stepsJSON)] options:0 error:nil];
            if ([st isKindOfClass:[NSArray class]]) {
                NSMutableArray *ok = [NSMutableArray new];
                for (id x in st) if ([x isKindOfClass:[NSDictionary class]] && ok.count < 30) [ok addObject:x];
                s.steps = ok;
            }
        }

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
