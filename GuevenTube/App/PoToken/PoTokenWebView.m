#import "PoTokenWebView.h"
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>

@interface PoTokenWebView () <WKNavigationDelegate>
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, copy, nullable) void (^loadCompletion)(NSString *_Nullable);
@property (nonatomic, readwrite) BOOL terminated;
@property (nonatomic, strong, nullable) NSURL *pageURL;
@end

@implementation PoTokenWebView

- (instancetype)initWithUserAgent:(NSString *)userAgent {
    if ((self = [super init])) {
        WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
        config.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];
        _webView = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 1, 1) configuration:config];
        _webView.customUserAgent = userAgent;
        _webView.navigationDelegate = self;
        _webView.userInteractionEnabled = NO;
        _webView.alpha = 0.01;
    }
    return self;
}

- (void)attachToWindow {
    if (self.webView.superview != nil) { return; }
    // Zeitgeber laufen in WebViews ohne Fenster nur gedrosselt: unsichtbar ins Fenster hängen (sobald eines existiert).
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindow *window = ((UIWindowScene *)scene).windows.firstObject;
            if (window != nil) { [window addSubview:self.webView]; return; }
        }
    }
}

- (void)loadHTML:(NSString *)html baseURL:(NSString *)baseURL completion:(void (^)(NSString *_Nullable))completion {
    self.loadCompletion = completion;
    self.pageURL = [NSURL URLWithString:baseURL];
    [self.webView loadHTMLString:html baseURL:[NSURL URLWithString:baseURL]];
}

- (void)callAsync:(NSString *)body arguments:(NSDictionary<NSString *, id> *)arguments
       completion:(void (^)(id _Nullable, NSString *_Nullable))completion {
    if (self.terminated) { completion(nil, @"WebView beendet"); return; }
    [self.webView callAsyncJavaScript:body arguments:arguments inFrame:nil inContentWorld:WKContentWorld.pageWorld
                    completionHandler:^(id _Nullable result, NSError *_Nullable error) {
        if (error != nil) {
            NSString *detail = error.userInfo[@"WKJavaScriptExceptionMessage"] ?: error.localizedDescription;
            completion(nil, detail ?: @"JavaScript-Fehler");
        } else {
            completion(result, nil);
        }
    }];
}

- (void)close {
    if (self.terminated) { return; }
    self.terminated = YES;
    [self finishLoad:@"Generator freigegeben"];
    [self.webView stopLoading];
    [self.webView removeFromSuperview];
}

- (void)finishLoad:(NSString *_Nullable)error {
    void (^completion)(NSString *_Nullable) = self.loadCompletion;
    self.loadCompletion = nil;
    if (completion != nil) { completion(error); }
}

#pragma mark WKNavigationDelegate

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation { [self finishLoad:nil]; }

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self finishLoad:error.localizedDescription];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self finishLoad:error.localizedDescription];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView { [self close]; }

// Gleiche Seite: Schema, Host, Port und Pfad („“ = „/“) stimmen überein, ohne Abfrage.
static BOOL PTIsSamePage(NSURL *_Nullable a, NSURL *_Nullable b) {
    if (a.scheme == nil || a.host == nil || b.scheme == nil || b.host == nil || a.query != nil) { return NO; }
    NSString *pa = a.path.length > 0 ? a.path : @"/";
    NSString *pb = b.path.length > 0 ? b.path : @"/";
    BOOL samePort = (a.port == nil && b.port == nil) || [a.port isEqual:b.port];
    return [a.scheme caseInsensitiveCompare:b.scheme] == NSOrderedSame && [a.host caseInsensitiveCompare:b.host] == NSOrderedSame
        && samePort && [pa isEqualToString:pb];
}

// Nichts nachladen: Im Hauptrahmen nur die eigene Seite (oder about:blank), alles andere (Weiterleitungen, Verweise,
// neue Fenster) wird verworfen. Unterrahmen wie bisher.
- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
                                                     decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    if (navigationAction.navigationType != WKNavigationTypeOther || navigationAction.targetFrame == nil) {
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    if (!navigationAction.targetFrame.isMainFrame) { decisionHandler(WKNavigationActionPolicyAllow); return; }
    NSURL *url = navigationAction.request.URL;
    BOOL allowed = [url.absoluteString isEqualToString:@"about:blank"] || PTIsSamePage(url, self.pageURL);
    decisionHandler(allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

@end
