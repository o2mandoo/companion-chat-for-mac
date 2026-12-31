import AppKit
import WebKit

/// Repeatable local workload. Measures Mandoo's own isolated-world operations,
/// not a live provider's event loop or the physical keyboard-to-display latency.
@MainActor func typingChecks(_ app:Mandoo, _ check:(Bool,String)->Void) async {
    guard app.testing, !app.pane(.chatGPT).web.configuration.websiteDataStore.isPersistent else {
        check(false,"Typing checks must use an ephemeral test pane")
        return
    }
    let pane=app.pane(.chatGPT), web=pane.web
    let oldZoom=web.pageZoom
    defer {web.pageZoom=oldZoom}
    web.pageZoom=1
    func wait(_ ms:Int) async {try? await Task.sleep(nanoseconds:UInt64(ms)*1_000_000)}
    let id=UUID().uuidString
    let editor="""
    <form data-chatgpt-composer style="position:fixed;top:24px;left:24px;width:230px;background:white">
    <div id="prompt-textarea" role="textbox" contenteditable="true" style="height:70px"><p></p></div>
    <button type="button"><span aria-hidden="true"></span></button></form>
    """
    let row="""
    <article><div data-message-author-role="assistant"><p>Sample conversation</p>
    <div role="group" aria-label="Actions"><button>Copy</button><button>Rate</button></div></div></article>
    """
    func read(_ script:String) async throws -> Any? {
        try await withCheckedThrowingContinuation {c in
            web.evaluateJavaScript(script,in:nil,in:WebPane.client) {result in c.resume(with:result)}
        }
    }
    func time() -> Double {ProcessInfo.processInfo.systemUptime*1000}
    func percentile(_ values:[Double],_ pct:Double)->String {
        String(format:"%.3f",values.sorted()[Int(Double(values.count-1)*pct)])
    }
    let key=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
        windowNumber:app.panel.windowNumber,context:nil,characters:"ㅇ",charactersIgnoringModifiers:"ㅇ",isARepeat:false,keyCode:2)!
    let t=time()
    for _ in 0..<10000 {if app.route(key){check(false,"plain typing intercepted");return}}
    print("PERF shortcut checks for 10000 ordinary events ms",String(format:"%.2f",time()-t))
    for (history, panes) in [(10,1),(500,1),(500,3)] {
        let sites:[Service]=panes==1 ? [.chatGPT]:[.chatGPT,.grok,.gemini]
        app.configure(sites,panes==1 ? .single:.comparison)
        app.select(.chatGPT)
        let page="""
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'; base-uri 'none'; style-src 'unsafe-inline'">
        </head><body data-typing-check="\(id)"><main>\(String(repeating:row,count:history))</main>\(editor)</body></html>
        """
        for s in sites {app.pane(s).web.loadHTMLString(page,baseURL:s.home)}
        await wait(250)
        for _ in 0..<60 where sites.contains(where:{app.pane($0).web.isLoading}) {await wait(50)}
        await wait(350)
        do {
            let setup = #"""
            (() => {
              if(document.body?.dataset.typingCheck!=="\#(id)" || document.readyState!=='complete')return false;
              const box = document.getElementById('prompt-textarea'), text = box.querySelector('p');
              const icon = document.querySelector('button[type=button] span');
              const metrics = {queries:0,rects:0,ms:0,edits:0};
              for(const [proto,prop,key] of [[Document.prototype,'querySelectorAll','queries'],
                    [Document.prototype,'querySelector','queries'],[Element.prototype,'getClientRects','rects']]){
                const original=proto[prop];
                proto[prop]=function(...args) {
                  const start=performance.now();
                  const value=original.apply(this,args);
                  metrics[key]++; metrics.ms+=performance.now()-start;
                  return value;
                };
              }
              window.typingMetrics=metrics;
              window.typeSample=()=>{
                const n=++metrics.edits;
                box.dispatchEvent(new KeyboardEvent('keydown',{key:'Process',isComposing:true,bubbles:true}));
                text.textContent='한글 '.repeat(n)+(n%2?'ㅎ':'하');
                box.dispatchEvent(new InputEvent('input',{isComposing:true,bubbles:true,inputType:'insertCompositionText'}));
                icon.setAttribute('aria-hidden',String(n%2===0));
                return true;
              };
              return true;
            })()
            """#
            guard try await read(setup) as? Bool == true else {check(false,"load local typing fixture");return}
            for _ in 0..<40 {
                _=try await read("window.typeSample()")
                await wait(50)
            }
            await wait(420)
            let stats=try await read("({...window.typingMetrics,hidden:document.hidden})") as? [String:Any] ?? [:]
            check(stats["edits"] as? Int == 40 && stats["hidden"] as? Bool == false,"foreground typing samples delivered")
            check(stats["queries"] as? Int == 0 && stats["rects"] as? Int == 0,"typing avoids document scans and bounds reads")
            print("PERF rows",history,"panes",panes,"edits",stats["edits"] ?? "-","hidden",stats["hidden"] ?? "-", "document searches",stats["queries"] ?? "-", "rects",stats["rects"] ?? "-","query + rect ms",stats["ms"] ?? "-")
            var durations=[Double]()
            let hit=NSPoint(x:45,y:web.isFlipped ? 50:web.bounds.height-50)
            var safe=true
            for _ in 0..<24 {
                let now=time()
                let blank:Bool=await withCheckedContinuation {c in pane.testBackground(at:hit){c.resume(returning:$0)}}
                durations.append(time()-now)
                if blank {safe=false}
            }
            check(safe,"typing fixture is never a drag region")
            print("PERF editor drag probe ms p50",percentile(durations,0.50),"p95",percentile(durations,0.95))
        } catch {check(false,"typing fixture measurement");print("PERF error",error)}
    }
}
