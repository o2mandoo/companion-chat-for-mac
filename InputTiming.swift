import AppKit
import WebKit

/// Runs only when requested, on the regular ChatGPT web editor.
/// Only two histograms' summary statistics leave the isolated script world.
/// No keyboard listener, text access, disk storage, or network requests.
extension WebPane {
    static let timingScript = #"""
    if (location.origin !== 'https://chatgpt.com' || document.hidden ||
        !['guest','standard','chat'].includes(window.mandooModeCheck?.())) return null;
    const editors = Array.from(document.querySelectorAll(
        '#prompt-textarea,#mobile-composer-prompt,[data-mobile-composer-prompt],form[data-chatgpt-composer] [contenteditable=true],form[data-chatgpt-composer] textarea,form[data-thread-find-composer="true"] .ProseMirror[contenteditable=true][role=textbox]'
    )).filter(el => (el.isContentEditable || el instanceof HTMLTextAreaElement) &&
        !el.closest('aside,nav,article,[hidden],[inert],[aria-hidden=true],form[data-auth-provider],[role=dialog]') &&
        el.getClientRects().length && getComputedStyle(el).visibility==='visible');
    if (editors.length !== 1) return null;
    const editor=editors[0], here=location.href;
    return await new Promise(resolve=>{
        // Millisecond bins, capped at 1 second. Do not retain a timeline of events.
        const bins = () => new Uint32Array(1001);
        const edit=bins(), frame=bins();
        const add=(h,t)=>{ h[Math.min(1000,Math.max(0,Math.round(t)))]++; };
        const stats=h=>{
            const n=h.reduce((a,b)=>a+b,0);
            let total=0;
            for(let i=0;i<h.length;i++) if((total+=h[i])>=n*0.95) return [n,i];
            return [0,0];
        };
        const ctl=new AbortController(), opts={signal:ctl.signal,capture:true,passive:true};
        const start=performance.now();
        let before, raf, timer;
        function finish() {
            ctl.abort();clearTimeout(timer);
            if(raf!==undefined)cancelAnimationFrame(raf);
            resolve([...stats(edit),...stats(frame)]);
        }
        function valid(){
            if(!document.hidden && editor.isConnected && location.href===here &&
               performance.now()-start<duration) return true;
            finish();
            return false;
        }
        editor.addEventListener('beforeinput',()=>{
            if(valid()) before=performance.now();
        },opts);
        editor.addEventListener('input',()=>{
            if(!valid())return;
            const now=performance.now();
            if(before!==undefined) add(edit,now-before);
            before=undefined;
            // Measure from the earliest edit in each batch to the next frame callback.
            if(raf===undefined)raf=requestAnimationFrame(()=>{
                raf=undefined;
                add(frame,performance.now()-now);
            });
        },opts);
        document.addEventListener('visibilitychange',finish,opts);
        window.addEventListener('pagehide',finish,opts);
        timer=setTimeout(finish,duration);
    });
    """#

    func measureInput(duration:Int=15000, completion:@escaping ([Int]?)->Void) {
        guard service == .chatGPT, let url=web.url, service.destination(url) == .service,
              !web.isLoading, authPanel == nil, web.window != nil else {completion(nil);return}
        web.callAsyncJavaScript(Self.timingScript,arguments:["duration":duration],in:nil,in:Self.client) {result in
            guard case .success(let value)=result, let counts=value as? [Int], counts.count==4 else {
                completion(nil);return
            }
            completion(counts)
        }
    }
}

extension Mandoo {
    func checkChatTiming() {
        guard !timingInProgress,let pane=focused,pane.service == .chatGPT,!compact else{return}
        timingInProgress=true
        timingResult=nil
        flash("15초 동안 ChatGPT 웹 입력창에 입력하세요. 내용은 수집하지 않습니다.")
        pane.measureInput { [weak self] counts in
            guard let self else{return}
            self.timingInProgress=false
            let message:String
            if let counts, counts[0]>0, counts[2]>0 {
                message="95% 기준   입력 처리 " + String(counts[1]) + "ms   다음 프레임 " + String(counts[3]) + "ms"
            } else if counts == nil {
                message="ChatGPT의 일반 채팅 입력창에서 다시 시도해 주세요."
            } else {
                message="측정할 입력이 없었습니다."
            }
            self.timingResult=message
            if self.present && self.focused===pane {self.flash(message)}
        }
    }
}
