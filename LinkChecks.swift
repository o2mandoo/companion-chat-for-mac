import AppKit
import WebKit

// Install only after loadHTMLString finishes. Exercise the real policy, then
// prevent the test document from leaving memory even if that policy regresses.
@MainActor private final class OfflineLinks: NSObject, WKNavigationDelegate, WKUIDelegate {
    let pane: WebPane
    var attemptedRedirect = false
    var unexpectedLoad = false
    init(_ pane: WebPane) { self.pane = pane }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler reply: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url?.path == "/automatic" { attemptedRedirect = true }
        pane.webView(view, decidePolicyFor: action) { policy in
            if policy == .allow && (action.request.url?.absoluteString=="about:blank" || action.targetFrame == nil) {
                reply(.allow) // Only an inert blank popup can receive a child view below.
            } else {
                if policy != .cancel { self.unexpectedLoad = true }
                reply(.cancel)
            }
        }
    }

    func webView(_ view: WKWebView, createWebViewWith config: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures features: WKWindowFeatures) -> WKWebView? {
        guard let child=pane.webView(view, createWebViewWith: config, for: action, windowFeatures: features) else{return nil}
        guard action.request.url?.absoluteString=="about:blank" else{unexpectedLoad=true;return nil}
        child.navigationDelegate=self
        child.uiDelegate=self
        return child
    }
}

@MainActor func runLinkChecks(_ app: Mandoo, check: @escaping (Bool, String) -> Void) async {
    guard app.testing, app.panel.ignoresMouseEvents, app.panel.alphaValue == 0 else {
        check(false, "links require a hidden test window"); return
    }
    let pane = app.pane(.chatGPT), web = pane.web
    guard !web.configuration.websiteDataStore.isPersistent, web.window === app.panel,
          pane.authPanel == nil, web.navigationDelegate === pane, web.uiDelegate === pane else {
        check(false, "links require a visible isolated test pane"); return
    }
    let routes=ExternalLinks()
    routes.activate()
    routes.followServiceLink()
    check(routes.consumeRedirect() && !routes.consumeRedirect(),"link redirect consumes a single activation")
    routes.activate()
    routes.followServiceLink()
    routes.endNavigation()
    check(!routes.consumeRedirect(),"link redirect expires on failed load")
    routes.activate()
    let first=routes.consume()
    check(first && !routes.consume(),"one click authorizes one external tab")
    let service=pane.service
    for raw in ["https://www.gov.kr/portal/main","http://example.invalid/report", "https://example.invalid/page?q=1#section"] {
        check(service.isBrowserLink(URL(string:raw)!),"public web URL routes externally")
    }
    for raw in ["https://chatgpt.com/c/abc","https://chatgpt.com/codex","https://accounts.google.com/","https://files.oaiusercontent.com/document.pdf","https://example.invalid/oauth/callback","https://example.invalid/#id_token=example","https://example.invalid/?access_token=x","https://name@example.invalid/","file:///tmp/test","javascript:void(0)","data:text/html,example","http://accounts.google.com/"] {
        check(!service.isBrowserLink(URL(string:raw)!),"protected route stays out of browser")
    }
    if let browser=WebPane.defaultBrowser(for:URL(string:"https://example.invalid/")!) {
        print("INFO default browser", browser.lastPathComponent)
        check(browser.pathExtension=="app" && browser != Bundle.main.bundleURL,"macOS default browser resolves")
    } else {check(false,"macOS default browser resolves")}
    let gate = OfflineLinks(pane), marker = UUID().uuidString, oldZoom = web.pageZoom
    var opened = [String]()
    pane.testOpenExternal = { url in opened.append(url.absoluteString); return true }
    defer {
        web.stopLoading()
        web.navigationDelegate = pane
        web.uiDelegate = pane
        pane.testOpenExternal = nil
        web.pageZoom = oldZoom
        pane.authPanel?.close()
    }
    let host = "https://example.invalid"
    let page = """
    <!doctype html><meta charset="utf-8">
    <meta http-equiv="x-dns-prefetch-control" content="off">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; form-action 'none'; base-uri 'none'; frame-src 'self' about:; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
    <style>*{margin:0;padding:0;border:0}a,button,iframe{display:block;width:200px;height:40px;line-height:40px}</style>
    <body data-probe="\(marker)">
    <a id="same" href="\(host)/same">Same window</a>
    <a id="blank" target="_blank" rel="noopener" href="\(host)/blank">New window</a>
    <button id="scripted" onclick="window.open('\(host)/scripted','_blank','noopener')">Open</button>
    <button id="delayed" onclick="const p=window.open('about:blank','_blank');if(p)setTimeout(()=>p.location.href='\(host)/delayed',40)">Blank first</button>
    <a id="query" href="\(host)/query?a=one&amp;b=two#here" target="_blank" rel="noreferrer">Parameters</a>
    <a id="callback" href="\(host)/callback?code=fixture">Callback</a>
    <a id="scheme" href="mandoo-invalid://example.invalid/blocked">Invalid scheme</a>
    <iframe srcdoc="<body style='margin:0'><a style='display:block;height:40px' target='_top' href='\(host)/frame'>Frame</a></body>"></iframe>
    <script>
    window.lastHit='';
    document.addEventListener('click',e=>{if(e.isTrusted)lastHit=e.target.id},true);
    window.addEventListener('load',()=>{
      document.querySelector('iframe').contentDocument.addEventListener('click',e=>{if(e.isTrusted)lastHit='frame'},true);
      window.frameReady=true;
    });
    </script>
    """
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    @MainActor func matches(_ expression: String) async -> Bool {
        let js = "document.body?.dataset.probe==='\(marker)' && window.frameReady===true && (\(expression))"
        return (try? await web.evaluateJavaScript(js)) as? Bool == true
    }
    web.pageZoom = 1
    web.loadHTMLString(page, baseURL: pane.service.home)
    for _ in 0..<60 {
        await pause(50)
        if !web.isLoading, await matches("true") { break }
    }
    guard !web.isLoading, await matches("true") else { check(false, "offline link fixture ready"); return }
    web.navigationDelegate = gate
    web.uiDelegate = gate
    _ = await matches("(location.assign('\(host)/automatic'), true)")
    for _ in 0..<30 where !gate.attemptedRedirect { await pause(20) }
    await pause(80)
    check(gate.attemptedRedirect && opened.isEmpty, "automatic redirect never opens a browser")

    let ids = ["same", "blank", "scripted", "delayed", "query", "callback", "scheme", "frame"]
    for (i, id) in ids.enumerated() {
        guard await matches("true"), web.window === app.panel else { check(false, "link fixture retained"); return }
        let y = CGFloat(20 + i*40)
        let local = NSPoint(x: 50, y: web.isFlipped ? y : web.bounds.height-y)
        guard web.visibleRect.contains(local) else { check(false, "link target visible"); return }
        opened.removeAll()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: web.convert(local, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: app.panel.windowNumber, context: nil, eventNumber: i+1, clickCount: 1, pressure: 1)
            else { check(false, "local link event"); return }
            app.panel.sendEvent(event)
            await pause(45)
        }
        let expected = id=="query" ? [host+"/query?a=one&b=two#here"] : (i < 4 ? [host + "/" + id] : [])
        if !expected.isEmpty { for _ in 0..<30 where opened.isEmpty { await pause(20) } }
        await pause(110)
        check(await matches("window.lastHit==='\(id)'"), "trusted web click " + id)
        check(opened == expected, "external link dispatch " + id)
    }
    check(!gate.unexpectedLoad && pane.authPanel == nil, "no popup or external page load")
}
