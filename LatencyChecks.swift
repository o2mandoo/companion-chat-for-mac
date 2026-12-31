import AppKit
import WebKit

/// These events stay inside the invisible test windows. Observe only counts
/// and timing on a unique, CSP-locked synthetic document in an ephemeral store.
@MainActor private final class EditorProbe:NSObject, WKScriptMessageHandler {
    weak var web:WKWebView?
    var input=[Double](), frames=[Double]()
    var origin=Double.zero
    var marks=0
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage) {
        guard message.webView===web, message.frameInfo.isMainFrame,
              let event=message.body as? String else{return}
        let delay=(ProcessInfo.processInfo.systemUptime-origin)*1000
        if event=="input" {input.append(delay)}
        if event=="mark" {marks+=1}
        if event=="frame" {frames.append(delay)}
    }
    func start(){
        input.removeAll(keepingCapacity:true)
        frames.removeAll(keepingCapacity:true)
        marks=0
        origin=ProcessInfo.processInfo.systemUptime
    }
}

@MainActor func latencyChecks(_ app:Mandoo, _ check:(Bool,String)->Void) async {
    guard app.testing,app.panel.alphaValue==0 else{check(false,"require hidden test panel");return}
    let original=app.pane(.chatGPT)
    let rect=NSRect(origin:.zero,size:original.web.bounds.size)
    let window=NSWindow(contentRect:rect,styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    window.alphaValue=0
    window.ignoresMouseEvents=true
    window.isExcludedFromWindowsMenu=true
    let id=UUID().uuidString
    let row="""
    <article><div data-message-author-role="assistant"><p>Sample question and response.</p>
    <div role="group" aria-label="Actions"><button>Copy</button><button>Rate</button></div></div></article>
    """
    let page="""
    <!doctype html><html><head><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'; base-uri 'none'; style-src 'unsafe-inline'">
    <style>body {margin:0} main {height:68vh;overflow:auto} article{padding:4px 16px}
    form {position:fixed;bottom:12px;left:12px;right:12px;background:white}
    #prompt-textarea{font:16px system-ui;min-height:80px;max-height:180px;overflow:auto;overflow-wrap:anywhere}</style>
    </head><body data-probe="\(id)"><main>\(String(repeating:row,count:500))</main>
    <form data-chatgpt-composer data-composer-mode="chat"><div id="prompt-textarea" role="textbox"
    class="ProseMirror" contenteditable="true"><p><br></p></div><button type="button">Send</button></form></body></html>
    """
    let probe=EditorProbe()
    func wait(_ ms:Int) async { try? await Task.sleep(nanoseconds:UInt64(ms)*1_000_000) }
    func numbers(_ v:[Double])->String {
        guard !v.isEmpty else{return "-"}
        let order=v.sorted()
        return [0.5,0.95,1.0].map{String(format:"%.2f",order[min(order.count-1,Int(ceil(Double(order.count)*$0))-1)])}.joined(separator:"/")
    }
    func vanilla()->WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        return WKWebView(frame:rect,configuration:config)
    }
    func run(_ view:WKWebView,_ label:String) async {
        guard let host=view.window,!view.configuration.websiteDataStore.isPersistent,host.alphaValue==0 else{check(false,"ephemeral latency fixture required");return}
        view.pageZoom=1
        probe.web=view
        let controller=view.configuration.userContentController
        controller.add(probe,contentWorld:WebPane.client,name:"bench")
        defer { controller.removeScriptMessageHandler(forName:"bench",contentWorld:WebPane.client) }
        view.loadHTMLString(page,baseURL:Service.chatGPT.home)
        await wait(300)
        for _ in 0..<60 where view.isLoading {await wait(50)}
        host.makeFirstResponder(view)
        func evaluate(_ code:String) async -> String {
            await withCheckedContinuation {c in
                view.evaluateJavaScript(code,in:nil,in:WebPane.client) {result in
                    switch result {
                    case .success(let result): c.resume(returning:String(describing:result))
                    case .failure: c.resume(returning:"error")
                    }
                }
            }
        }
        let setup=await evaluate(#"""
        (() => {
            if(document.body?.dataset.probe!=="\#(id)")return "error";
            const el=document.querySelector('#prompt-textarea'), form=el.closest('form');
            el.focus();
            const post=m=>window.webkit.messageHandlers.bench.postMessage(m);
            window.scanCount=0;
            const query=Document.prototype.querySelectorAll;
            Document.prototype.querySelectorAll=function(...args){window.scanCount++;return query.apply(this,args)};
            el.addEventListener('compositionstart',()=>post('mark'));
            el.addEventListener('input',()=>{
                post('input');
                if (window.churn) form.setAttribute('data-composer-mode','chat');
                requestAnimationFrame(()=>post('frame'));
            });
            return document.activeElement===el && !document.hidden ? "ready":"inactive";
        })()
        """#)
        guard setup=="ready" else {print("LAT",label,setup);check(false,"focused visible synthetic editor");return}
        var summary:[Int]?
        if view===original.web {
            original.measureInput(duration:520){summary=$0}
        }
        let input=view as? NSTextInputClient
        print("LAT",label,"firstResponder",host.firstResponder===view,"client",input != nil,"key",host.isKeyWindow,"visible",host.occlusionState.contains(.visible),"size",view.bounds.size)
        await wait(240)
        let short=CommandLine.arguments.contains("--smoke")
        for method in ["key","hangul","churn"] {
            let count=short ? 6:36
            _=await evaluate("window.churn="+(method=="churn" ? "true":"false")+";window.scanCount=0")
            var times=[Double]()
            var work=[Double]()
            var paint=[Double]()
            var composed=0
            var missing=0
            for n in 0..<(count+4) {
                let down=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                  windowNumber:host.windowNumber,context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0)!
                probe.start()
                if method=="key" {
                    host.sendEvent(down)
                    if let up=NSEvent.keyEvent(with:.keyUp,location:.zero,modifierFlags:[],timestamp:down.timestamp+0.001,
                      windowNumber:host.windowNumber,context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0) {host.sendEvent(up)}
                } else if let input {
                    let text=["ㅎ","하","한"][n%3]
                    let replace=NSRange(location:NSNotFound,length:0)
                    if n%3==2 {input.insertText(text,replacementRange:replace)}
                    else {input.setMarkedText(text,selectedRange:NSRange(location:1,length:0),replacementRange:replace)}
                }
                let cost=(ProcessInfo.processInfo.systemUptime-probe.origin)*1000
                await wait(52)
                for _ in 0..<15 where probe.input.isEmpty {await wait(4)}
                if n>=4 {
                    work.append(cost)
                    if let t=probe.input.first {times.append(t)} else {missing+=1}
                    if let t=probe.frames.first {paint.append(t)}
                    composed+=probe.marks
                }
            }
            await wait(220)
            let scans=await evaluate("window.scanCount")
            print("LAT",label,method,"n",times.count,"missing",missing,"marks",composed,"call",numbers(work),"input",numbers(times),"nextFrame",paint.count,numbers(paint),"scans",scans)
            fflush(stdout)
            check(missing==0 && times.count==count,"all synthetic edits delivered")
            if view===original.web && method=="key" {
                check((summary?[0] ?? 0)>0 && (summary?[2] ?? 0)>0,"opt-in web editor measurement returns both aggregates")
            }
            if method=="churn" {
                check(scans=="0","re-rendering the same mode does not scan the document")
                _=await evaluate("document.querySelector('form').setAttribute('data-composer-mode','work');true")
                await wait(220)
                if view===original.web {check(original.mode=="blocked","a real mode change still blocks Work")}
                _=await evaluate("document.querySelector('form').setAttribute('data-composer-mode','chat');true")
                await wait(220)
                if view===original.web {check(original.mode=="standard","a real return to Chat is detected")}
            }
        }
    }
    let plain=vanilla()
    window.contentView=plain
    window.orderBack(nil)
    await run(plain,"vanilla")
    window.orderOut(nil)
    let embedded=vanilla()
    original.addSubview(embedded,positioned:.above,relativeTo:original.web)
    await run(embedded,"shell")
    embedded.removeFromSuperview()
    await run(original.web,"mandoo")
    original.backgroundDrag.isEnabled=false
    await run(original.web,"noDrag")
    original.backgroundDrag.isEnabled=true
}
