import AppKit
import WebKit

final class ModeSink:NSObject, WKScriptMessageHandler {
    weak var pane:WebPane?
    func userContentController(_ c: WKUserContentController,didReceive m:WKScriptMessage) {
        guard let p=pane, p.service == .chatGPT, m.webView===p.web, m.frameInfo.isMainFrame,
              m.frameInfo.securityOrigin.protocol=="https", m.frameInfo.securityOrigin.host==p.service.domain,
              let mode=m.body as? String else{return}
        if mode=="denied" { p.notify?("별도 Work와 Codex 화면은 열지 않습니다");return }
        guard ["standard","chat","guest","blocked","neutral","auth"].contains(mode) else{return}
        p.mode=mode; p.update()
    }
}

/// Let a floating pane start a drag even when another app is active.
/// Keep standard WebKit behavior in login windows and when drag is off.
final class ChatWebView: WKWebView {
    private func noteLinkGesture() {
        guard let pane=superview as? WebPane,!pane.authenticating,
              let url, pane.service.destination(url) == .service else{return}
        pane.links.activate()
    }
    override func keyDown(with event:NSEvent) {
        if event.keyCode==36 || event.keyCode==76 {noteLinkGesture()}
        super.keyDown(with:event)
    }
    override func otherMouseDown(with event:NSEvent) {
        if event.buttonNumber==2 {noteLinkGesture()}
        super.otherMouseDown(with:event)
    }
    override func mouseDown(with event:NSEvent) {
        noteLinkGesture()
        (window as? MandooWindow)?.input?(event)
        super.mouseDown(with:event)
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {
        if let event, event.type == .leftMouseDown, event.clickCount == 1,
           event.modifierFlags.intersection([.command,.shift,.option,.control]).isEmpty,
           let pane = superview as? WebPane, pane.backgroundDrag.isEnabled,
           let url, pane.allowsBackgroundDrag(at:url) {return true}
        return super.acceptsFirstMouse(for:event)
    }
}

final class WebPane:PaintView, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    let service:Service
    let links=ExternalLinks()
    #if CHECK
    var testOpenExternal:((URL)->Bool)?
    #endif
    let web:WKWebView
    lazy var backgroundDrag=BackgroundDrag(self)
    let sink=ModeSink()
    let activeLine=PaintView()
    let logo=BrandIcon()
    let caption=textLabel("",11,.medium)
    let stateLabel=textLabel("",11)
    let progress=NSProgressIndicator()
    let message=NSTextField(wrappingLabelWithString:"")
    let retry=MandooButton("arrow.clockwise",title:"다시 열기",help:"공식 시작 화면으로 돌아가기")
    let empty=PaintView()
    var downloads=[ObjectIdentifier:WKDownload]()
    var authPanel:NSPanel?
    private(set) var popupViews:[WKWebView]=[]
    var authView:WKWebView? {popupViews.last}
    private let isTest:Bool
    let authBar=PaintView(Theme.chrome)
    let authLabel=textLabel("",11,.medium)
    let resetLogin=MandooButton("arrow.clockwise",title:"다시 시작",help:"서비스의 처음 화면에서 로그인 다시 시작")
    let dismissLogin=MandooButton("xmark",help:"안내 닫기")
    var mode="neutral"
    var active=false
    var used=false
    var loadFailure=false
    var idleSince=Date()
    var onChange:(()->Void)?
    var notify:((String)->Void)?
    var observing:NSKeyValueObservation?
    var locationObservation:NSKeyValueObservation?
    var zoomKey:String {"zoom."+(service.isCustom ? service.storeID.uuidString : service.name)}
    static let client = WKContentWorld.defaultClient
    var subtitle:String {
        guard !loadFailure else{return "페이지를 열 수 없음"}
        if let host=web.url?.host, host != service.domain || service.isCustom {return host}
        if web.isLoading {return "불러오는 중"}
        if service == .chatGPT {
            switch mode {
            case "blocked":return "Work 경로 차단"
            case "chat":return "Chat"
            case "guest":return "게스트"
            case "standard":return "기본 채팅"
            case "auth":return "로그인"
            default:break
            }
        }
        return service.domain
    }
    init(_ service:Service, store:WKWebsiteDataStore){
        self.service=service
        isTest = !store.isPersistent
        let cfg=WKWebViewConfiguration()
        cfg.websiteDataStore=store
        cfg.preferences.inactiveSchedulingPolicy = .throttle
        cfg.preferences.javaScriptCanOpenWindowsAutomatically=false
        #if CHECK
        // Only an offline WKWebView fixture may initiate the popup regression without a user.
        if isTest && service == .grok && !CommandLine.arguments.contains("--live") {cfg.preferences.javaScriptCanOpenWindowsAutomatically=true}
        #endif
        let content=cfg.userContentController
        if service == .chatGPT {
            content.add(sink,contentWorld:Self.client,name:"mandooMode")
            content.addUserScript(WKUserScript(source:Resources.mode,injectionTime:.atDocumentStart,forMainFrameOnly:true,in:Self.client))
        }
        if service.canDraft {
            content.addUserScript(WKUserScript(source:Resources.composer,injectionTime:.atDocumentEnd,forMainFrameOnly:true,in:Self.client))
        }
        web=ChatWebView(frame:NSRect(x:0,y:0,width:530,height:610),configuration:cfg)
        super.init(.windowBackgroundColor)
        sink.pane=self
        web.addGestureRecognizer(backgroundDrag)
        web.navigationDelegate=self;web.uiDelegate=self
        web.allowsBackForwardNavigationGestures=true
        web.underPageBackgroundColor = .windowBackgroundColor
        web.allowsMagnification=true
        let zoom=UserDefaults.standard.double(forKey:zoomKey)
        if zoom>=0.7 && zoom<=1.6 {web.pageZoom=zoom}
        logo.service=service;activeLine.fill=Theme.accent
        caption.stringValue=service.name
        progress.isIndeterminate=false;progress.maxValue=1;progress.controlSize = .small
        message.alignment = .center;message.font = .systemFont(ofSize:13,weight:.medium)
        message.textColor = .secondaryLabelColor
        retry.invoke={[weak self] in self?.home()}
        empty.addSubview(message);empty.addSubview(retry);empty.isHidden=true
        authBar.isHidden=true;authLabel.textColor = .systemOrange
        resetLogin.invoke={[weak self] in self?.home()}
        dismissLogin.invoke={[weak self] in self?.clearLoginProblem()}
        for v in [authLabel,resetLogin,dismissLogin] as [NSView] {authBar.addSubview(v)}
        for v in [web,activeLine,logo,caption,stateLabel,empty,progress,authBar] as [NSView] {addSubview(v)}
        observing=web.observe(\.estimatedProgress,options:[.new]){[weak self] view,_ in
            self?.progress.doubleValue=view.estimatedProgress
        }
        locationObservation=web.observe(\.url,options:[.new]){[weak self] _,_ in self?.update()}
        update()
    }
    required init?(coder:NSCoder){fatalError()}
    var comparison=false {didSet{needsLayout=true}}
    override func layout(){
        super.layout()
        let showOrigin=comparison || service.isCustom
        let w=bounds.width,h=bounds.height,head:CGFloat=showOrigin ? 34:0
        let banner:CGFloat=authBar.isHidden ? 0:42
        web.frame=NSRect(x:0,y:0,width:w,height:max(1,h-head-banner))
        authBar.frame=NSRect(x:0,y:h-head-42,width:w,height:42)
        authLabel.frame=NSRect(x:12,y:11,width:max(1,w-149),height:18)
        resetLogin.frame=NSRect(x:w-131,y:6,width:92,height:29)
        dismissLogin.frame=NSRect(x:w-36,y:6,width:28,height:29)
        activeLine.isHidden = !comparison || !active
        activeLine.frame=NSRect(x:0,y:h-2,width:w,height:2)
        logo.isHidden = !showOrigin;logo.frame=NSRect(x:10,y:h-28,width:20,height:20)
        caption.frame=NSRect(x:35,y:h-26,width:70,height:16)
        stateLabel.frame=NSRect(x:110,y:h-26,width:max(1,w-122),height:16)
        stateLabel.alignment = .right
        caption.isHidden = !showOrigin;stateLabel.isHidden = !showOrigin
        stateLabel.lineBreakMode = .byTruncatingMiddle
        empty.frame=web.frame
        guard w>65,h>35 else{return}
        message.frame=NSRect(x:25,y:h/2-9,width:max(10,w-50),height:64)
        retry.frame=NSRect(x:w/2-58,y:h/2-55,width:116,height:33)
        progress.frame=NSRect(x:0,y:h-head-3,width:w,height:3)
    }
    func update(){
        progress.isHidden = !web.isLoading || loadFailure
        stateLabel.stringValue=subtitle;stateLabel.toolTip=subtitle
        stateLabel.textColor = mode=="blocked" ? .systemOrange : .secondaryLabelColor
        caption.textColor=active ? .labelColor : .secondaryLabelColor
        activeLine.isHidden = !comparison || !active
        onChange?()
    }
    func setZoom(_ z:Double) {
        web.pageZoom=min(1.6,max(0.70,z));UserDefaults.standard.set(web.pageZoom,forKey:zoomKey)
    }
    func home(){
        if authPanel != nil {authPanel?.close()}
        clearLoginProblem();loadFailure=false;empty.isHidden=true;mode="neutral";used=false
        web.load(URLRequest(url:service.startURL(from:web.url)))
        update()
    }
    func reload(){
        if loadFailure || web.url==nil {home()} else {web.reload()}
    }
    func focusInput(){
        guard window?.isKeyWindow==true, !web.isLoading, mode != "blocked", service.owns(web.url?.host) else{return}
        guard service.canDraft else{return}
        web.evaluateJavaScript("window.mandooDraft?.focus() ?? false",in:nil,in:Self.client,completionHandler:nil)
    }
    func state(_ done:@escaping(String)->Void) {
        guard service.owns(web.url?.host),!web.isLoading,authPanel==nil else{done("busy");return}
        guard service.canDraft else{done("unsupported");return}
        web.evaluateJavaScript("window.mandooDraft?.status() ?? 'missing'",in:nil,in:Self.client) { result in
            guard case .success(let v)=result,let value=v as? String else {done("missing");return}
            done(value)
        }
    }
    func put(_ text:String, done:@escaping(String)->Void){
        guard service.canDraft else{done("manual");return}
        guard service.owns(web.url?.host), authPanel==nil,!web.isLoading else{done("busy");return}
        used=true
        web.callAsyncJavaScript("""
        if (location.hostname === "chatgpt.com" && (location.pathname.split("/")[1] === "codex") !== codexTab) return 'blocked';
        if (location.hostname === 'chatgpt.com' && !codexTab && !['chat','guest','standard'].includes(window.mandooModeCheck?.())) return 'blocked';
        return window.mandooDraft?.fill(text) ?? 'missing';
        """,arguments:["text":text,"codexTab":service == .codex],in:nil,in:Self.client) {result in
            guard case .success(let v)=result,let value=v as? String else{done("failed");return}
            done(value)
        }
    }
    /// Only the native panel's explicit Send command calls this. Never retry a click.
    func send(_ text:String,done:@escaping(String)->Void){
        guard service.canSend else {done("manual");return}
        // The display badge follows a debounced observer. Re-check the actual
        // page in the isolated world before dispatch, even immediately after a mode switch.
        guard web.url?.scheme=="https",service.owns(web.url?.host),
              authPanel==nil,!web.isLoading,window != nil else {done("busy");return}
        used=true
        web.callAsyncJavaScript("""
        if (destination === 'chatgpt.com' && !['chat','standard'].includes(window.mandooModeCheck?.())) return 'blocked';
        if (typeof window.mandooDraft?.send !== 'function') return 'missing';
        return await window.mandooDraft.send(question, destination);
        """,arguments:["question":text,"destination":service.targetName],in:nil,in:Self.client) { result in
            guard case .success(let v)=result,let value=v as? String else{done("unknown");return}
            done(value)
        }
    }
    func failure(_ reason:String){
        loadFailure=true;message.stringValue=reason;empty.isHidden=false;update()
    }
    func webView(_ view:WKWebView,decidePolicyFor a:WKNavigationAction,decisionHandler reply:@escaping(WKNavigationActionPolicy)->Void){
        guard let url=a.request.url else{reply(.cancel);return}
        if let target=a.targetFrame,!target.isMainFrame {
            reply(["https","about","blob","data"].contains(url.scheme ?? "") ? .allow:.cancel);return
        }
        #if CHECK
        if url.absoluteString=="about:blank"{reply(.allow);return}
        #endif
        if url.absoluteString=="about:blank" && (a.targetFrame==nil || popupViews.contains(where:{$0===view})) {reply(.allow);return}
        let blank = view !== web && links.claimBlank(view)
        // A request for a child frame is never a browser gesture. Neither a
        // form submission nor a file request may seed an external redirect.
        if view===web && (a.shouldPerformDownload || !a.sourceFrame.isMainFrame ||
                           a.navigationType == .formSubmitted || a.navigationType == .formResubmitted) {
            links.clear()
        }
        if service.isBrowserLink(url) {
            reply(.cancel)
            if !blank && (authenticating || view !== web) {loginProblem("인증 경로를 확인해 주세요 (A1)",at:view)}
            else {routeExternal(a,in:view,blank:blank)}
            return
        }
        if a.shouldPerformDownload && view===web && service.isFileURL(url) && a.sourceFrame.securityOrigin.host==service.domain {
            reply(.download);return
        }
        if view===web && service.isFileURL(url) && url.host != service.domain && a.navigationType == .linkActivated && a.sourceFrame.securityOrigin.host==service.domain {
            reply(.download);return
        }
        let destination=service.destination(url)
        switch destination {
        case .service,.authentication:
            if a.shouldPerformDownload {reply(.cancel);notify?("파일 저장은 원래 대화를 브라우저에서 열어 진행해 주세요");return}
            if view===web {
                if destination == .authentication || url.isLoginCallback ||
                    (a.request.httpMethod ?? "GET") != "GET" {links.clear()}
                else if a.navigationType == .linkActivated && a.sourceFrame.isMainFrame && !authenticating {
                    links.followServiceLink()
                }
            }
            reply(.allow)
        case .outside:
            links.clear()
            reply(.cancel)
            if authenticating || view !== web {
                loginProblem("인증 경로를 확인해 주세요 (A1)",at:view)
            } else {notify?("지원하지 않는 외부 주소입니다")}
        case .blocked:
            links.clear()
            reply(.cancel)
            if authenticating {loginProblem("지원하지 않는 인증 방식입니다 (A2)",at:view)}
            else {notify?("이 창에서는 해당 경로를 열 수 없습니다")}
        }
    }
    func webView(_ view:WKWebView,decidePolicyFor response:WKNavigationResponse,decisionHandler reply:@escaping(WKNavigationResponsePolicy)->Void){
        if response.isForMainFrame, let u=response.response.url, u.scheme != "about" {
            let disposition=(response.response as? HTTPURLResponse)?.value(forHTTPHeaderField:"Content-Disposition")?.lowercased() ?? ""
            if view===web && service.isFileURL(u) && (!response.canShowMIMEType || disposition.contains("attachment")) {
                reply(.download);return
            }
            if view===web, service.isBrowserLink(u),links.consumeRedirect(),
               authPanel==nil,web.window != nil {
                reply(.cancel)
                handOff(u)
                return
            }
            let target=service.destination(u)
            if target == .outside || target == .blocked || !response.canShowMIMEType {
                reply(.cancel)
                if authenticating || target == .authentication {loginProblem("인증 응답을 열 수 없습니다 (A3)",at:view)}
                else {notify?("지원하지 않는 주소 또는 파일 형식입니다")}
                return
            }
        }
        reply(.allow)
    }
    func webView(_ view:WKWebView,didStartProvisionalNavigation n:WKNavigation!){
        if view===web || view===authView {clearLoginProblem()}
        if view===web {mode="neutral";empty.isHidden=true;loadFailure=false;update()}
        if view===authView {authPanel?.title=view.url?.host ?? service.name}
    }
    func webView(_ view:WKWebView,didCommit n:WKNavigation!){
        if view===authView {authPanel?.title=view.url?.host ?? service.name}
        if view===web {links.clear();update()}
    }
    func webView(_ view:WKWebView,didFinish n:WKNavigation!){
        if view !== web {
            if view===authView {authPanel?.title=view.url?.host ?? service.name}
            return
        }
        update()
        if active,window?.firstResponder===web {focusInput()}
    }
    func webView(_ view:WKWebView,didFail n:WKNavigation!,withError error:Error){failed(view,error)}
    func webView(_ view:WKWebView,didFailProvisionalNavigation n:WKNavigation!,withError error:Error){failed(view,error)}
    // Keep navigation decisions local to this tab. A status never contains a URL,
    // query string, email address, authentication response, or web-page content.
    var authenticating:Bool {
        authPanel != nil || web.url.map{service.destination($0) == .authentication}==true
    }
    func loginProblem(_ reason:String,at view:WKWebView){
        let status="로그인 중단  /  "+reason
        if view !== web {authPanel?.title=status}
        authLabel.stringValue=status
        authLabel.toolTip=status
        authBar.isHidden=false
        needsLayout=true
    }
    func clearLoginProblem(){
        authBar.isHidden=true;authLabel.stringValue="";authLabel.toolTip=nil;needsLayout=true
    }
    func failed(_ view:WKWebView,_ err:Error){
        if view===web {links.endNavigation()}
        let e=err as NSError
        if e.domain==NSURLErrorDomain && e.code==NSURLErrorCancelled {return}
        if e.domain=="WebKitErrorDomain" && e.code==102 {
            if authenticating && authBar.isHidden {loginProblem("페이지 전환이 취소됐습니다 (102)",at:view)}
            return
        }
        if view !== web || authenticating {loginProblem("페이지 연결 오류 (\(e.code))",at:view)}
        else {failure("\(service.name)에 연결하지 못했습니다.\n네트워크를 확인한 뒤 다시 시도하세요. (\(e.code))")}
    }
    func webViewWebContentProcessDidTerminate(_ view:WKWebView) {
        if view===web {failure("웹 화면이 중단됐습니다.\n다시 열면 저장하지 않은 내용이 사라질 수 있습니다.")}
        else {closePopup(view);loginProblem("인증 창이 종료됐습니다",at:web)}
    }
    // A service may open an empty window, then navigate it to a provider.
    // Return the actual WKWebView so window.opener, postMessage and window.close
    // stay linked to the right parent. Do not replay a sign-in request manually.
    func webView(_ view:WKWebView,createWebViewWith config:WKWebViewConfiguration,for a:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView? {
        guard view===web || view===authView else {return nil}
        guard let u=a.request.url else{return nil}
        if service.isBrowserLink(u) {
            routeExternal(a,in:view)
            return nil
        }
        let destination=service.destination(u)
        guard destination == .authentication || destination == .service || u.absoluteString=="about:blank" else {
            if authenticating {loginProblem("허용되지 않은 창 요청",at:view)}
            return nil
        }
        if view===web && destination == .service && a.navigationType == .linkActivated && !authenticating {
            if a.sourceFrame.isMainFrame && !u.isLoginCallback {links.followServiceLink()}
            view.load(a.request);return nil
        }
        let blank = u.absoluteString=="about:blank" && view===web && !authenticating && a.sourceFrame.isMainFrame
        if !blank {links.clear()}
        let child=createPopup(parent:view,configuration:config)
        if let child,blank {links.registerBlank(child)}
        return child
    }
    func createPopup(parent:WKWebView,configuration config:WKWebViewConfiguration)->WKWebView?{
        if parent===web,let panel=authPanel {
            if !isTest {panel.makeKeyAndOrderFront(nil)}
            return nil
        }
        guard (parent === web || parent === authView), popupViews.count<3,
              config.websiteDataStore === web.configuration.websiteDataStore else{
            loginProblem("인증 창을 연결할 수 없습니다",at:parent);return nil
        }
        used=true
        let child=WKWebView(frame:NSRect(x:0,y:0,width:525,height:650),configuration:config)
        child.navigationDelegate=self;child.uiDelegate=self
        let p:NSPanel
        if let previous=authPanel {p=previous}
        else {
            p=NSPanel(contentRect:child.frame,styleMask:[.titled,.resizable,.closable],backing:.buffered,defer:false)
            p.delegate=self;p.isReleasedWhenClosed=false;p.hidesOnDeactivate=false;p.level = .floating
            p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.canJoinAllApplications,.ignoresCycle]
            if isTest {p.alphaValue=0;p.ignoresMouseEvents=true}
            p.center();authPanel=p
            if !isTest {window?.addChildWindow(p,ordered:.above)}
        }
        // Keep all ancestors attached while their children run.
        guard let stack=p.contentView else{return nil}
        authView?.isHidden=true
        child.frame=stack.bounds;child.autoresizingMask=[.width,.height]
        stack.addSubview(child);popupViews.append(child)
        p.title=service.name+" 로그인"
        if !isTest {p.makeKeyAndOrderFront(nil);p.makeFirstResponder(child)}
        return child
    }
    func webViewDidClose(_ view:WKWebView) {closePopup(view)}
    func closePopup(_ view:WKWebView){
        guard let n=popupViews.firstIndex(where:{$0===view}) else{return}
        if n==0 {authPanel?.close();return}
        for removed in popupViews[n...] {removed.navigationDelegate=nil;removed.uiDelegate=nil;removed.removeFromSuperview()}
        popupViews.removeSubrange(n...)
        if let top=authView {
            top.isHidden=false
            authPanel?.title=top.url?.host ?? service.name
            authPanel?.makeFirstResponder(top)
        }
    }
    func windowWillClose(_ n:Notification){
        guard let panel=n.object as? NSPanel,panel===authPanel else{return}
        panel.parent?.removeChildWindow(panel)
        for view in popupViews {view.navigationDelegate=nil;view.uiDelegate=nil;view.removeFromSuperview()}
        popupViews.removeAll()
        panel.delegate=nil;authPanel=nil
    }
    func webView(_ view:WKWebView,runOpenPanelWith options:WKOpenPanelParameters,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping([URL]?)->Void){
        guard let w=window,view===web,frame.securityOrigin.host==service.domain,mode != "blocked" else{completionHandler(nil);return}
        used=true
        let pick=NSOpenPanel()
        pick.canChooseDirectories=false;pick.allowsMultipleSelection=options.allowsMultipleSelection
        pick.beginSheetModal(for:w){choice in completionHandler(choice == .OK ? pick.urls:nil)}
    }
    func webView(_ view:WKWebView,requestMediaCapturePermissionFor origin:WKSecurityOrigin,initiatedByFrame frame:WKFrameInfo,type:WKMediaCaptureType,decisionHandler:@escaping(WKPermissionDecision)->Void) {
        decisionHandler(view===web && origin.host==service.domain && type == .microphone && window?.isKeyWindow==true ? .prompt : .deny)
    }
    func releaseResources(){
        links.clear()
        observing=nil;locationObservation=nil;authPanel?.close()
        web.navigationDelegate=nil;web.uiDelegate=nil;web.stopLoading()
        if service == .chatGPT {web.configuration.userContentController.removeScriptMessageHandler(forName:"mandooMode",contentWorld:Self.client)}
        web.removeFromSuperview();removeFromSuperview()
    }
}

// User-directed documents only. Never open downloads automatically or overwrite existing files.
extension WebPane: WKDownloadDelegate {
    func begin(_ d:WKDownload){
        used=true
        downloads[ObjectIdentifier(d)]=d
        d.delegate=self
    }
    func webView(_ w:WKWebView,navigationAction:WKNavigationAction,didBecome download:WKDownload){begin(download)}
    func webView(_ w:WKWebView,navigationResponse:WKNavigationResponse,didBecome download:WKDownload){begin(download)}
    func download(_ d:WKDownload,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,decisionHandler:@escaping(WKDownload.RedirectPolicy)->Void){
        decisionHandler(request.url.map(service.isFileURL)==true ? .allow:.cancel)
    }
    func download(_ d:WKDownload,decideDestinationUsing response:URLResponse,suggestedFilename name:String,completionHandler:@escaping(URL?)->Void) {
        let ext=(name as NSString).pathExtension.lowercased()
        let allowed=["pdf","txt","md","rtf","json","csv","xlsx","docx","pptx","png","jpg","jpeg","webp","gif","mp3","wav","m4a","mp4","webm"]
        guard let w=window,w.attachedSheet==nil, let url=response.url, service.isFileURL(url),allowed.contains(ext) else {
            downloads[ObjectIdentifier(d)]=nil;completionHandler(nil)
            notify?("지원하지 않는 파일 형식이거나 저장 경로를 확인할 수 없습니다");return
        }
        let save=NSSavePanel()
        save.nameFieldStringValue=(name as NSString).lastPathComponent
        save.message="\(service.name)에서 요청한 파일을 저장합니다.  \(url.host ?? service.domain)"
        save.beginSheetModal(for:w){[weak self] result in
            if result == .OK, let dest=save.url, dest.pathExtension.lowercased()==ext, !FileManager.default.fileExists(atPath:dest.path){
                completionHandler(dest)
            }else{
                self?.downloads[ObjectIdentifier(d)]=nil
                completionHandler(nil)
                if result == .OK {self?.notify?("기존 파일과 다른 이름을 선택하고 확장자를 유지해 주세요")}
            }
        }
    }
    func downloadDidFinish(_ d:WKDownload){downloads[ObjectIdentifier(d)]=nil;notify?("파일을 저장했습니다")}
    func download(_ d:WKDownload,didFailWithError error:Error,resumeData:Data?){
        downloads[ObjectIdentifier(d)]=nil
        if (error as NSError).code != NSURLErrorCancelled{notify?("파일을 저장하지 못했습니다")}
    }
}
