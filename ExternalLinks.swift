import AppKit
import WebKit

/// Only a foreground user gesture can authorize one browser handoff. Never
/// pass cookies, a POST body or referrer headers to the system browser.
@MainActor
final class ExternalLinks {
    private var until:TimeInterval = 0
    private var redirectUntil:TimeInterval = 0
    private weak var emptyPopup:WKWebView?
    private var popupUntil:TimeInterval = 0
    private var now:TimeInterval { ProcessInfo.processInfo.systemUptime }

    func activate() {
        until=now+1.25
        redirectUntil=0
    }
    func clear() {
        until=0
        redirectUntil=0
        emptyPopup=nil
        popupUntil=0
    }
    func followServiceLink() {
        guard until>=now else{return}
        until=0
        redirectUntil=now+5
    }
    func registerBlank(_ popup:WKWebView) {
        guard until>=now else{return}
        clear()
        emptyPopup=popup
        popupUntil=now+2
    }
    func claimBlank(_ view:WKWebView)->Bool {
        guard emptyPopup===view else{return false}
        defer {emptyPopup=nil;popupUntil=0}
        return now<=popupUntil && (view.url==nil || view.url?.absoluteString=="about:blank")
    }
    func consume(redirect:Bool=false)->Bool {
        let accepted=now<=until || (redirect && now<=redirectUntil)
        until=0;redirectUntil=0
        return accepted
    }
    func consumeRedirect()->Bool {
        guard now<=redirectUntil else{return false}
        redirectUntil=0
        return true
    }
    func endNavigation() { redirectUntil=0 }
}

extension Service {
    /// Classify plain web links independently of the WebKit login allowlist.
    /// HTTP can leave the app only as an explicit link to a different host.
    func isBrowserLink(_ url:URL)->Bool {
        guard let scheme=url.scheme?.lowercased(), ["http","https"].contains(scheme),
              let host=url.host,!host.isEmpty,!owns(host),url.user==nil,url.password==nil,
              url.port==nil || url.port==(scheme=="https" ? 443:80),
              !url.isLoginCallback else{return false}
        var parts=URLComponents(url:url,resolvingAgainstBaseURL:false)
        parts?.scheme="https"
        parts?.port=nil
        guard let webURL=parts?.url,destination(webURL) == .outside,!isFileURL(webURL) else{return false}
        return true
    }
}

extension URL {
    var isLoginCallback:Bool {
        let keys=Set(["code","id_token","token","access_token","refresh_token","state","client_id","redirect_uri","session_state","sso","samlresponse","samlrequest","ticket","code_verifier"])
        guard let parts=URLComponents(url:self,resolvingAgainstBaseURL:false) else{return true}
        if parts.queryItems?.contains(where:{keys.contains($0.name.lowercased())}) == true {return true}
        let frag=(parts.fragment ?? "").lowercased()
        if frag.split(whereSeparator:{"?&#/".contains($0)}).contains(where:{
            keys.contains(String($0.prefix(while:{$0 != "="}))) && $0.contains("=")
        }) {return true}
        let path=parts.path.lowercased()
        return path.contains("/callback") || path.contains("/oauth/") || path.contains("/oauth2/")
    }
}

extension WebPane {
    // Select the handler of the generic web scheme rather than any
    // domain-specific app registered for the actual destination.
    static func defaultBrowser(for url:URL)->URL? {
        guard let scheme=url.scheme,["http","https"].contains(scheme),
              let lookup=URL(string:scheme+"://browser.invalid/") else{return nil}
        return NSWorkspace.shared.urlForApplication(toOpen:lookup)
    }

    func handOff(_ url:URL) {
        let failure="기본 브라우저에서 링크를 열 수 없습니다."
        #if CHECK
        if testOpenExternal?(url) != true { notify?(failure) }
        #else
        guard let browser=Self.defaultBrowser(for:url),browser != Bundle.main.bundleURL else{
            notify?(failure);return
        }
        let options=NSWorkspace.OpenConfiguration()
        options.activates=true
        NSWorkspace.shared.open([url],withApplicationAt:browser,configuration:options) { [weak self] app,error in
            guard app==nil || error != nil else{return}
            DispatchQueue.main.async { self?.notify?(failure) }
        }
        #endif
    }

    func routeExternal(_ action:WKNavigationAction, in view:WKWebView, blank:Bool=false) {
        guard let url=action.request.url, service.isBrowserLink(url),
              action.sourceFrame.isMainFrame, action.targetFrame?.isMainFrame != false,
              !action.shouldPerformDownload, (action.request.httpMethod ?? "GET")=="GET",
              action.request.httpBody==nil, action.request.httpBodyStream==nil,
              action.navigationType == .linkActivated || action.navigationType == .other,
              web.window != nil else{return}
        if blank {
            guard view===authView, popupViews.count==1 else{return}
            closePopup(view)
        } else {
            guard view===web, !authenticating,
                  links.consume(redirect:action.targetFrame != nil && action.navigationType == .other) else{return}
        }
        handOff(url)
    }
}
