import AppKit
import WebKit
import Darwin

@MainActor func runChecks(_ app:Mandoo) {
    Task { @MainActor in
        var failures=0, count=0
        @MainActor func snapshot(_ name:String) {
            guard let folder=ProcessInfo.processInfo.environment["MANDOO_TEST_IMAGES"] else{return}
            let v=app.root
            v.layoutSubtreeIfNeeded()
            if let image=v.bitmapImageRepForCachingDisplay(in:v.bounds) {
                v.cacheDisplay(in:v.bounds,to:image)
                try? image.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent(name+".png"))
            }
        }
        @MainActor func check(_ value:Bool,_ label:String){
            count+=1
            print(value ? "PASS":"FAIL",label)
            if !value {failures+=1}
            fflush(stdout)
        }
        @MainActor func wait(_ ms:Int) async { try? await Task.sleep(nanoseconds:UInt64(ms)*1000000) }
        @MainActor func until(_ ms:Int=4000,_ f:()->Bool) async -> Bool {
            for _ in 0..<(ms/100) {if f(){return true};await wait(100)}
            return f()
        }
        @MainActor func inspect(_ p:WebPane,_ s:String) async -> String{
            do{return String(describing:try await p.web.evaluateJavaScript(s) ?? "nil")}catch{return "error"}
        }
        @MainActor func fixture(_ service:Service,_ content:String) async {
            let p=app.pane(service)
            let page="""
            <!doctype html><meta charset="utf-8"><style>body{font:14px system-ui;padding:24px;background:#f3f6fa}
            [contenteditable],textarea{font:inherit;width:90%;min-height:58px;border:1px solid gray;background:white}</style>
            <h1>\(service.name)</h1><p>Local test</p>\(content)
            <script>let sends=0;document.addEventListener('submit',e=>{e.preventDefault();sends++})</script>
            """
            p.web.loadHTMLString(page,baseURL:service.home)
            await wait(120)
            _=await until(6000){!p.web.isLoading && p.web.url?.host==service.domain}
            await wait(270)
        }
        @MainActor func checkChatHomeDraft() async {
            let pane=app.pane(.chatGPT)
            guard app.testing, !pane.web.configuration.websiteDataStore.isPersistent else {
                check(false,"Chat home requires an offline test pane");return
            }
            let card="<div><button data-composer-mode='work' data-state='closed'>Suggestion</button><div data-composer-mode='work'></div></div>"
            for work in [false,true] {
                let marker=UUID().uuidString
                await fixture(.chatGPT,"""
                <main id='\(marker)'><form data-thread-find-composer='true' \(work ? "data-composer-mode='work'" : "")>
                <div class='ProseMirror' contenteditable='true' role='textbox'><p><br></p></div>
                </form><section>\(String(repeating:card,count:3))</section></main>
                """)
                guard await inspect(pane,"document.querySelector('main')?.id")==marker else {
                    check(false,"Chat home fixture loaded");return
                }
                check(pane.mode == (work ? "blocked":"standard"),work ? "Work form blocked":"Work suggestions outside ordinary Chat")
                let result:String=await withCheckedContinuation { c in pane.put("채팅 초안"){c.resume(returning:$0)} }
                let text=await inspect(pane,"document.querySelector('form .ProseMirror').textContent")
                check(work ? (["busy","blocked"].contains(result) && text.isEmpty) : (result=="filled" && text=="채팅 초안"),
                      work ? "no draft in Work form":"draft in ID-less Chat editor")
                check(await inspect(pane,"sends")=="0","Chat home draft never submits")
            }
        }
        @MainActor func footprintMB() -> Int {
            var info=task_vm_info_data_t()
            var size=mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/4)
            let length=Int(size)
            let err=withUnsafeMutablePointer(to:&info) {
                $0.withMemoryRebound(to:integer_t.self,capacity:length){p in task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),p,&size)}
            }
            return err==KERN_SUCCESS ? Int(info.phys_footprint/1048576) : -1
        }
        // Render the same views against two different root backings and sample
        // device pixels inside each seam. Only the toolbar may blend through.
        @MainActor func verifySeam(_ title:String, at points:[NSPoint]) {
            let v=app.root, saved=v.fill
            defer {v.fill=saved;v.needsDisplay=true;v.displayIfNeeded()}
            @MainActor func measure(_ color:NSColor)->[[UInt8]]{
                v.fill=color;v.needsDisplay=true;v.layoutSubtreeIfNeeded();v.displayIfNeeded()
                guard let b=v.bitmapImageRepForCachingDisplay(in:v.bounds) else{return []}
                v.cacheDisplay(in:v.bounds,to:b)
                let sx=CGFloat(b.pixelsWide)/v.bounds.width,sy=CGFloat(b.pixelsHigh)/v.bounds.height
                return points.map{ p in
                    let x=Int(floor(p.x*sx)),y=Int(floor((v.bounds.height-p.y)*sy))
                    guard let color=b.colorAt(x:x,y:y)?.usingColorSpace(.sRGB) else{return []}
                    return [color.redComponent,color.greenComponent,color.blueComponent,color.alphaComponent].map{UInt8(clamping:Int(($0*255).rounded()))}
                }
            }
            let red=measure(NSColor(srgbRed:1,green:0,blue:0,alpha:1))
            let blue=measure(NSColor(srgbRed:0,green:0,blue:1,alpha:1))
            print("SEAM",title,red.first ?? [],blue.first ?? [])
            check(red.count==points.count && red==blue && red.allSatisfy{$0.count==4 && $0[3]==255},title+" seams block background")
        }
        @MainActor func headerChecks(_ title:String) {
            let y=app.divider.frame.midY
            verifySeam(title,at:stride(from:CGFloat(8),to:app.root.bounds.width-8,by:CGFloat(11)).map{NSPoint(x:$0,y:y)})
        }
        if CommandLine.arguments.contains("--links-only") {
            await runLinkChecks(app,check:check)
            print("Checks:",count,"failures:",failures)
            fflush(stdout);exit(failures==0 ? 0:1)
        }
        if CommandLine.arguments.contains("--latency") {
            await latencyChecks(app,check)
            print("Checks:",count,"failures:",failures)
            fflush(stdout);exit(failures==0 ? 0:1)
        }
        if CommandLine.arguments.contains("--typing-only") {
            await typingChecks(app,check)
            print("Checks:",count,"failures:",failures)
            fflush(stdout);exit(failures==0 ? 0:1)
        }
        if CommandLine.arguments.contains("--mode-only") {
            await checkChatHomeDraft()
            await runChatModeChecks(app,check:check)
            print("Chat mode checks",count,"failures",failures)
            fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
        if CommandLine.arguments.contains("--seam-only") {
            headerChecks("single")
            snapshot("seam")
            fflush(stdout)
            exit(0)
        }
        if CommandLine.arguments.contains("--input-only") {
            await runSendChecks(app,check:check)
            print("Checks:",count,"failures:",failures)
            fflush(stdout);exit(failures==0 ? 0:1)
        }
        let canClaim=app.hotKey.connect()
        print("macOS shortcut",app.hotKey.shortcutLabel,app.hotKey.lastStatus)
        check(canClaim,"hotkey registration")
        app.hotKey.unregister()
        check(app.hotKey.selfCheck(),"Carbon handler press, repeat, release")
        check(app.panel.alphaValue==0 && app.panel.ignoresMouseEvents && app.panel.level == .floating && !app.panel.hidesOnDeactivate,"front panel configured")
        check(app.panel.collectionBehavior.contains([.canJoinAllSpaces,.canJoinAllApplications,.fullScreenAuxiliary]),"Spaces and full-screen flags")
        check(app.panes.count==1 && app.selected == .chatGPT,"one lazy web view on startup")
        check(Set(Service.allCases.map{$0.storeID}).count==6,"six retained original profile IDs")
        for site in Service.allCases {
            check(site.destination(site.home) == .service,"\(site.name) home")
            check(site.destination(URL(string:"https://\(site.domain).example.org/")!) == .outside,"\(site.name) exact domain")
            check(site.destination(URL(string:"http://\(site.domain)/")!) == .blocked,"\(site.name) HTTPS only")
        }
        let openAI=Service.chatGPT
        check(openAI.destination(URL(string:"https://chatgpt.com/codex/tasks")!) == .blocked && openAI.destination(URL(string:"https://chatgpt.com/?mode=work")!) == .blocked,"block Work and Codex")
        check(Service.gemini.startURL(from:URL(string:"https://gemini.google.com/u/2/app/test")!).path == "/u/2/app","preserve Gemini account selector")
        check(openAI.destination(URL(string:"https://auth.openai.com/")!) == .authentication,"OpenAI auth")
        let chat=app.pane(.chatGPT)
        await runLinkChecks(app,check:check)
        await checkBackgroundDrag(app,check)
        if CommandLine.arguments.contains("--drag-only") {
            print("Checks:",count,"failures:",failures)
            fflush(stdout);exit(failures == 0 ? 0:1)
        }
        let editor="<form data-chatgpt-composer data-thread-find-composer='true'><textarea id='prompt-textarea'></textarea><button type='submit'>Send</button></form>"
        await fixture(.chatGPT,editor)
        print("layout",app.panel.frame,app.root.frame,app.head.frame,app.head.bounds,app.webArea.frame,chat.frame,chat.web.frame)
        check(app.root.frame.height>365 && chat.web.frame.height>270 && app.head.frame.maxY<=app.root.frame.height,"opening layout")
        check(app.root.hitTest(NSPoint(x:app.tabs[0].frame.midX,y:app.head.frame.midY)) === app.tabs[0],"first tab hit test")
        check(Service.allCases.allSatisfy{Marks.art[$0] != nil || icon($0.symbol) != nil},"all six service icons resolve")
        check(app.enabled.allSatisfy{app.tabs[$0.rawValue].indexKey == $0.rawValue + 1},"⌘1–6 labels")
        app.fit(NSRect(x:100,y:100,width:478,height:630),on:app.safeArea)
        snapshot("narrow")
        headerChecks("narrow")
        check(app.head.frame.minY==app.contentBase.frame.maxY && app.contentBase.frame.contains(app.webArea.frame),"opaque base ends below header")
        check(app.divider.frame.minY==app.webArea.frame.maxY && app.divider.frame.maxY==app.head.frame.minY,"divider fits without gap")
        app.toggleHeaderOpacity()
        check(app.backdrop.isHidden && app.head.fill.alphaComponent==1,"opaque toolbar option")
        headerChecks("opaque header")
        app.toggleHeaderOpacity()
        check(!app.backdrop.isHidden && app.head.fill.alphaComponent<1,"restore translucent toolbar")
        check(app.grip.frame.width>=160 && app.head.frame.height==36,"six icons leave a wide drag surface")
        check(app.grip.frame.contains(NSPoint(x:app.root.bounds.midX,y:18)),"center of toolbar is a drag handle")
        check(app.root.hitTest(NSPoint(x:app.root.bounds.midX,y:app.head.frame.midY))===app.grip,"drag grip hit target")
        check(!app.panel.isOpaque && app.backdrop.blendingMode == .behindWindow,"translucency on toolbar")
        check(app.backdrop.frame == app.head.frame && !app.webArea.frame.intersects(app.backdrop.frame),"web content independent of backdrop")
        app.showNumbers(true)
        check(app.tabs.allSatisfy{$0.showNumber && $0.minimalTab},"Command reveals shortcuts")
        snapshot("hints")
        app.showNumbers(false)
        app.toggleLabels()
        check(app.head.frame.height==60 && app.grip.frame.width>=64 && app.tabs.allSatisfy{!$0.minimalTab},"optional detailed toolbar")
        snapshot("expanded")
        headerChecks("expanded")
        app.toggleLabels()
        check(app.head.frame.height==36 && app.webArea.frame.height==app.root.frame.height-37,"content gains 43 points with bottom actions hidden")
        @MainActor func moveEvent(_ f:NSEvent.ModifierFlags)->NSEvent{
            NSEvent.mouseEvent(with:.leftMouseDown,location:NSPoint(x:160,y:120),modifierFlags:f,timestamp:0,windowNumber:app.panel.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1)!
        }
        check(app.panel.isMoveGesture(moveEvent(.option)) && !app.panel.isMoveGesture(moveEvent([])) && !app.panel.isMoveGesture(moveEvent([.command,.option])),"Option drag moves without background testing")
        app.configure([.chatGPT,.grok,.gemini,.claude,.gena],.single)
        app.fit(NSRect(x:100,y:100,width:498,height:675),on:app.safeArea)
        app.tabs[1].hoverHint?(true)
        check(app.grip.hint=="Grok  ⌘2","hover reveals active tab shortcut")
        snapshot("current")
        app.tabs[1].hoverHint?(false)
        app.grip.hover=true;snapshot("draghandle");app.grip.hover=false
        check(app.tabs.filter{!$0.isHidden}.allSatisfy{$0.frame.width>=26 && $0.frame.maxX<=app.choose.frame.minX},"narrow tabs clear of toolbar")
        app.configure([.chatGPT,.grok,.gemini,.claude],.single)
        app.fit(NSRect(x:100,y:100,width:478,height:630),on:app.safeArea)
        snapshot("home")
        app.panel.appearance=NSAppearance(named:.aqua);snapshot("light");headerChecks("light")
        app.panel.appearance=nil
        check(app.strip.isHidden && app.webArea.subviews.count==1,"solo starts without common editor")
        check(chat.mode=="standard","ordinary ChatGPT with combined picker")
        let controller=ServicePicker([.claude,.gemini])
        controller.loadView()
        check(controller.chosen == [.gemini,.claude],"service selection form")
        app.configure([.chatGPT,.grok,.gemini],.comparison)
        check(app.strip.isHidden,"comparison starts with independent inputs")
        app.toggleDraft();check(!app.strip.isHidden,"separate compare input")
        await fixture(.grok,"<main><form class='query-bar'><textarea placeholder='Ask Grok'></textarea></form></main>")
        await fixture(.gemini,"<main><rich-textarea><div contenteditable='true'><p><br></p></div></rich-textarea></main>")
        let gem=app.pane(.gemini),grok=app.pane(.grok)
        snapshot("compare")
        check(app.panes.count==3 && app.webArea.subviews.count==3 && app.list.count==3,"three comparison panes")
        check(chat.web.configuration.websiteDataStore === grok.web.configuration.websiteDataStore && grok.web.configuration.websiteDataStore === gem.web.configuration.websiteDataStore,"profile shared even after lazy loads")
        check(chat.frame.maxX < grok.frame.minX && grok.frame.maxX < gem.frame.minX,"non-overlapping pane geometry")
        let draft="한글 문장과 'quotes' <script>safe</script>"
        app.strip.entry.string=draft;app.distribute()
        _=await until{!app.pendingDraft}
        let value="document.querySelector('textarea').value"
        check(await inspect(chat,value)==draft,"ChatGPT safe draft placement")
        check(await inspect(grok,value)==draft,"Grok safe draft placement")
        check(await inspect(gem,"document.querySelector('[contenteditable]').textContent")==draft,"Gemini rich-text draft placement")
        check(await inspect(chat,"sends")=="0","no auto submit")
        app.strip.entry.string="다른 질문";app.distribute();_=await until{!app.pendingDraft}
        check(await inspect(chat,value)==draft,"no draft overwrite")
        app.strip.entry.string=""
        app.setLayout(.single);app.select(.grok)
        check(app.webArea.subviews.count==1 && chat.window==nil && gem.window==nil,"detach inactive sites")
        let t0=Date()
        for n in 0..<24 {app.select(Service(rawValue:n%3)!)}
        let duration=Date().timeIntervalSince(t0)
        print("24 sync native tab changes, ms:",Int(duration*1000))
        check(app.panes.count==3 && app.focused===gem,"warm tabs reused")
        app.hide();await wait(90)
        check(!app.panel.isVisible && app.webArea.subviews.isEmpty,"hide detaches views")
        app.show();app.select(.chatGPT);await wait(260)
        check(await inspect(chat,value)==draft,"same draft after show")
        let normal=app.panel.frame.height
        app.smallToggle();await wait(110)
        snapshot("small")
        headerChecks("compact")
        check(app.strip.frame.maxY==app.divider.frame.minY,"compact editor flush with seam")
        check(app.compact && app.webArea.isHidden && app.panel.frame.height<=241,"quick entry")
        app.smallToggle();await wait(110)
        check(!app.compact && app.panel.frame.height==normal,"restore normal window")
        app.configure([.chatGPT,.gemini],.comparison);check(app.list == [.chatGPT,.gemini] && app.webArea.subviews.count==2,"two-pane mode")
        app.select(.grok);check(!app.list.contains(.grok) && app.list.count==2,"hidden service cannot be selected")
        app.configure([.claude,.codex],.comparison)
        await fixture(.claude,"<main><div class='ProseMirror' data-testid='chat-input' contenteditable='true' role='textbox'><p><br></p></div></main>")
        await fixture(.codex,"<main><form data-codex-composer><textarea placeholder='Describe a task'></textarea></form></main>")
        app.toggleDraft()
        check(!app.strip.targets.contains(.codex),"Codex unchecked by default")
        app.strip.toggle(.codex)
        app.strip.entry.string=draft;app.distribute();_=await until{!app.pendingDraft}
        check(await inspect(app.pane(.claude),"document.querySelector('[contenteditable]').textContent")==draft,"Claude draft placement")
        check(await inspect(app.pane(.codex),value)==draft,"Codex draft placement")
        check(app.pane(.codex).web.configuration.websiteDataStore === chat.web.configuration.websiteDataStore,"Codex uses ChatGPT profile")
        app.configure(Service.allCases,.comparison)
        check(app.webArea.subviews.count==6 && app.list.count==6,"six-way layout")
        await fixture(.gena,"<main><form><textarea aria-label='메시지 입력'></textarea><button type='submit' data-ux-target='send'>전송</button></form></main>")
        await wait(450)
        for provider in app.list {
            let p=app.pane(provider)
            let image=try? await p.web.takeSnapshot(configuration:nil)
            let obj=await inspect(p,"document.querySelector('h1')?.innerText")
            check(image != nil && obj==provider.name && (image?.size.width ?? 0) > 180,"\(provider.name) WebKit content after layout changes")
        }
        snapshot("six")
        headerChecks("six panes")
        let one=app.pane(app.list[0]).frame
        let gapX=one.maxX+0.5, gapY=one.minY-0.5+app.webArea.frame.minY
        verifySeam("column",at:[NSPoint(x:gapX,y:gapY+20),NSPoint(x:gapX,y:gapY-23)])
        verifySeam("row",at:[NSPoint(x:39,y:gapY),NSPoint(x:one.midX,y:gapY)])
        check(app.list.allSatisfy { s in let p=app.pane(s);return abs(p.web.frame.width-p.bounds.width)<1 && p.web.frame.height>=220 },"every webview fills its panel")
        let frames=app.list.map{app.pane($0).frame}
        check(frames.indices.allSatisfy{i in frames.indices.allSatisfy{j in i==j || !frames[i].intersects(frames[j])}},"grid non-overlap")
        app.configure([.gemini],.comparison)
        check(app.layout == .single && app.list == [.gemini],"single selected service")
        app.configure(Service.allCases,.single)
        app.togglePin();check(app.panel.level == .normal,"unpin");app.togglePin()
        app.setLayout(.single);app.select(.chatGPT)
        await checkChatHomeDraft()
        await runChatModeChecks(app,check:check)
        let toggles="""
        <div role='group' aria-label='Composer mode'>
        <button type='button' aria-pressed='false' onclick="this.setAttribute('aria-pressed','true');this.nextElementSibling.setAttribute('aria-pressed','false');">Chat</button>
        <button type='button' aria-pressed='true'>Work</button></div>
        """
        await fixture(.chatGPT,toggles+editor)
        _=await until{chat.mode=="chat"}
        check(chat.mode=="chat","select Chat on split picker")
        _=await inspect(chat,"history.pushState({},'', '/codex');document.querySelector('[type=submit]').click();true")
        check(await inspect(chat,"sends")=="0","block Codex SPA submit")
        await fixture(.chatGPT,"<form data-logged-out><textarea id='mobile-composer-prompt'></textarea></form>")
        check(chat.mode=="guest","guest editor")
        app.select(.gemini)
        chat.used=false;grok.used=true
        app.prune(force:true)
        _=await until(2100){app.panes[.chatGPT]==nil}
        check(app.panes[.grok]===grok && app.panes[.gemini]===gem,"pressure protects used and active panes")
        check(app.panes[.chatGPT]==nil,"pressure releases untouched home")
        await runSendChecks(app,check:check)
        app.configure([.chatGPT,.claude,.gena],.single)
        check(app.tabs[Service.gena.rawValue].indexKey==3 && app.tabs[Service.claude.rawValue].indexKey==2,"dynamic shortcut numbering")
        @MainActor func shortcut(_ k:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags)->Bool {
            guard let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:app.panel.windowNumber,context:nil,characters:k,charactersIgnoringModifiers:k,isARepeat:false,keyCode:code) else{return false}
            return app.route(event)
        }
        check(shortcut("3",20,[.command]) && app.selected == .gena,"Cmd-3 activates GenA")
        check(shortcut("D",2,[.command,.shift]) && app.layout == .comparison,"shift Cmd D compares")
        check(shortcut("ㅇ",2,[.command,.shift]) && app.layout == .single,"Korean keyboard fallback")
        check(shortcut("ㄷ",14,[.command,.shift]) && app.layout == .comparison && !app.strip.isHidden,"Korean keyboard shared input")
        app.toggleDraft()
        check(shortcut("E",14,[.command,.shift]) && !app.strip.isHidden,"shift Cmd E opens shared question")
        check(app.strip.targets == [.chatGPT,.claude,.gena],"only visible targets")
        app.strip.toggle(.claude)
        check(app.strip.targets == [.chatGPT,.gena],"manual target deselection")
        await testTabFlow(app,check)
        check(app.profiles.mode == .shared,"new profile policy defaults to shared")
        check(Service.allCases.allSatisfy{LoginMode.shared.owner($0).storeID == Service.chatGPT.storeID},"all six reuse preexisting ChatGPT UUID")
        check(Service.allCases.allSatisfy{LoginMode.isolated.owner($0).storeID == $0.storeID},"original profile IDs preserved")
        app.configure(Service.allCases,.comparison)
        let keeper=app.pane(.chatGPT)
        let sharedProfile=keeper.web.configuration.websiteDataStore
        check(!sharedProfile.isPersistent && app.panes.values.allSatisfy{$0.web.configuration.websiteDataStore===sharedProfile},"six panes use one synthetic profile")
        check(app.profileMenu().items.map{$0.state} == [.on,.off,.off],"profile selection reflects shared mode")
        // Synthetic .invalid origins only. No external request and no access to real site data.
        let doc=#"<title>Local profile test</title><meta http-equiv="Content-Security-Policy" content="default-src 'none'">"#
        let origin=URL(string:"https://identity.mandoo.invalid/")!
        for p in app.panes.values {p.web.loadHTMLString(doc,baseURL:origin)}
        await wait(250)
        let allReady=await until{app.panes.values.allSatisfy{!$0.web.isLoading && $0.web.url?.host==origin.host}}
        check(allReady,"synthetic profile test origin loaded across six panes")
        let probe="'local-suite-key'"
        let write=await inspect(keeper,"document.title==='Local profile test' && (localStorage.setItem(\(probe),'shared-fixture'),true)")
        check(write=="1" || write=="true","synthetic login page seeded")
        let reader="document.title==='Local profile test' && localStorage.getItem(\(probe))"
        for site in Service.allCases {check(await inspect(app.pane(site),reader)=="shared-fixture","\(site.name) same-origin profile access")}
        if !CommandLine.arguments.contains("--live") {await loginFlowChecks(app,check:check)}
        let g=app.pane(.grok)
        g.web.loadHTMLString(doc,baseURL:URL(string:"https://other.mandoo.invalid/")!)
        await wait(300)
        check(await inspect(g,"document.title==='Local profile test' && localStorage.getItem(\(probe))===null ? 'separate':'error'")=="separate","one service origin cannot see another origin")
        app.applyProfile(.separateGenA)
        check(app.pane(.gena).web.configuration.websiteDataStore !== sharedProfile && app.pane(.grok)===g && app.pane(.chatGPT)===keeper,"GenA optional separate profile")
        app.applyProfile(.isolated)
        let ids=Service.allCases.map{ObjectIdentifier(app.pane($0).web.configuration.websiteDataStore)}
        check(Set(ids).count==6 && app.pane(.chatGPT)===keeper,"six independent profiles on request")
        let isolated=app.pane(.gemini)
        isolated.web.loadHTMLString(doc,baseURL:origin)
        await wait(370)
        check(await inspect(isolated,"document.title==='Local profile test' && localStorage.getItem(\(probe))===null ? 'isolated':'error'")=="isolated","synthetic separate tab cannot see shared identity site state")
        app.applyProfile(.shared)
        let restored=app.pane(.gemini)
        restored.web.loadHTMLString(doc,baseURL:origin)
        await wait(370)
        check(await inspect(restored,reader)=="shared-fixture","synthetic shared identity state survives profile switching")
        check(app.panes.values.allSatisfy{$0.web.configuration.websiteDataStore===sharedProfile} && app.pane(.chatGPT)===keeper,"return to shared without discarding source")
        check(app.strip.selection.isEmpty,"stale draft destinations reset")
        app.configure(Service.allCases,.single)
        Website.runTests(check)
        let catalog=Service.catalog()
        let pplx=Service.site(Website.suggestions[0]), kimi=Service.site(Website.suggestions[1])
        let manager=ServicePicker(Service.allCases,order:catalog,current:.chatGPT)
        manager.loadView()
        check(manager.draft.all==catalog && manager.chosen==Service.allCases,"website presets leave existing tabs unchanged")
        check(!manager.addSite(address:"kimi.com",name:"") && manager.chosen.contains(kimi),"website duplicate activates preset")
        manager.setVisible(pplx,true)
        check(manager.addSite(address:"assistant.example.org/chat",name:"내 비서"),"website add")
        if let custom=manager.chosen.first(where:{$0.isCustom}){
            let order=catalog+[custom]
            check(!manager.addSite(address:"https://assistant.example.org/chat/",name:"duplicate") && manager.chosen==order,"website duplicate rejected")
            check(manager.addSite(address:"two.example.org",name:"") && manager.chosen==order && manager.draft.all.count==10,"website visible cap")
            manager.removeSite(manager.draft.all.last!)
            manager.shift(custom,-1)
            let suite="local.personal.MandooChat.Tests."+UUID().uuidString
            if let storage=UserDefaults(suiteName:suite) {
                defer {storage.removePersistentDomain(forName:suite)}
                manager.draft.save(storage)
                check(TabOrder(defaults:storage)==manager.draft,"website order, visibility and profile persist")
                manager.removeSite(custom)
                manager.draft.save(storage)
                check(TabOrder(defaults:storage).all==catalog && Website.load(storage).isEmpty,"website deletion persists")
            }
            app.strip.entry.string=""
            app.configure(order,.comparison,order:order)
            let frames=app.list.compactMap{app.panes[$0]?.frame}
            check(frames.count==9 && frames.allSatisfy {f in f.width>0 && f.height>0 && frames.filter{f.intersects($0)}.count==1},"website nine comparison panes")
            check(shortcut("9",25,[.command]) && app.selected==custom && app.tabButton(custom).indexKey==9,"website ninth shortcut")
            check(!app.strip.recipients.contains(custom),"custom site excluded from editor")
            let local=app.pane(custom)
            check(local.web.configuration.userContentController.userScripts.isEmpty && local.web.configuration.websiteDataStore !== sharedProfile,"custom site separate store, no injected scripts")
            check(custom.owns("www.assistant.example.org") && !custom.owns("assistant.example.org.other.org"),"custom host boundaries")
            await fixture(custom,"<textarea>untouched</textarea>")
            let blockedPut:String=await withCheckedContinuation {c in local.put("local"){c.resume(returning:$0)}}
            let blockedSend:String=await withCheckedContinuation {c in local.send("local"){c.resume(returning:$0)}}
            check(blockedPut=="manual" && blockedSend=="manual","custom manual input only")
            app.configure([custom,.chatGPT],.single,order:order)
            app.select(custom)
            check(!local.stateLabel.isHidden && local.stateLabel.stringValue==custom.domain,"custom visible domain")
            _=await inspect(local,"window.pageMarker='unchanged'")
            app.select(.chatGPT);app.select(custom);app.hide();app.show()
            let marker=await inspect(local,"window.pageMarker")
            check(app.focused===local && marker=="unchanged","custom switch and hide reuse page")
            app.configure([custom,pplx,kimi],.comparison,order:[custom]+catalog)
            app.toggleDraft()
            check(app.strip.targets==[pplx,kimi] && !app.strip.send.isEnabled && app.strip.apply.isEnabled,"website draft group")
            check(shortcut("1",18,.option) && app.strip.targets==[pplx,kimi] && shortcut("2",19,.option) && app.strip.targets==[kimi],"custom skipped without changing shortcut numbers")
            app.strip.selectAllTargets()
            check(app.strip.targets==[pplx,kimi],"website select drafts")
            for (s,selector) in [(kimi,"class='chat-input-editor'"),(pplx,"id='ask-input'"),(pplx,"data-lexical-editor='true'")] {
                await fixture(s,"<main><div \(selector) role='textbox' contenteditable='true'><p><br></p></div></main>")
                let site=app.pane(s)
                let fill:String=await withCheckedContinuation {c in site.put("샘플"){c.resume(returning:$0)}}
                let manual:String=await withCheckedContinuation {c in site.send("local"){c.resume(returning:$0)}}
                let contents=await inspect(site,"document.querySelector('[role=textbox]').innerText.trim()")
                check(fill=="filled" && contents=="샘플" && manual=="manual","\(s.name) local draft only")
            }
            let field="<div data-lexical-editor='true' role='textbox' contenteditable='true'><p><br></p></div>"
            for page in ["<main>"+field+field+"</main>", "<main>"+field+"<button aria-label='로그인'>Login</button></main>"] {
                await fixture(pplx,page)
                let result:String=await withCheckedContinuation {c in app.pane(pplx).put("local"){c.resume(returning:$0)}}
                let unmodified=await inspect(app.pane(pplx),"document.querySelector('[role=textbox]').innerText.trim()")
                check(["missing","busy"].contains(result) && unmodified.isEmpty,"Perplexity skips ambiguous and signed-out editors")
            }
            app.configure([.chatGPT,.grok],.comparison,order:catalog)
            check(app.panes[custom]==nil && !app.tabs.contains{$0.provider==custom} && !app.hiddenHistory.contains{$0.shown.contains(custom)},"website removal releases views")
        }
        if !app.strip.isHidden {app.toggleDraft()}
        app.configure([.chatGPT,.grok],.comparison,order:catalog)
        app.select(.grok)
        let originalArea=app.webArea.frame
        @MainActor func event(_ type:NSEvent.EventType,_ y:CGFloat)->NSEvent {
            NSEvent.mouseEvent(with:type,location:NSPoint(x:46,y:y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:app.panel.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1)!
        }
        app.panel.sendTestMotion(event(.mouseMoved,15))
        check(app.bottom.isHidden && originalArea.minY==0,"toolbar hidden until edge")
        app.panel.sendTestMotion(event(.mouseMoved,6))
        check(!app.bottom.isHidden && app.webArea.frame==originalArea && app.bottom.frame.minY==0,"toolbar edge overlay without layout shift")
        app.flash("검사")
        app.track(event(.leftMouseDown,20))
        check(app.selected == .grok && app.root.hitTest(NSPoint(x:46,y:20))===app.newButton && !app.toast.frame.intersects(app.bottom.frame),"toolbar click cannot switch underlying pane")
        app.track(event(.leftMouseDown,120))
        check(app.selected == .chatGPT,"toolbar regular click still selects pane")
        app.panel.sendTestMotion(event(.mouseMoved,90))
        app.panel.sendTestMotion(event(.mouseMoved,32))
        await wait(270)
        check(app.barShown,"toolbar re-entry cancels dismissal")
        app.toggleDraft()
        app.panel.sendTestMotion(event(.mouseMoved,66))
        await wait(270)
        check(app.barShown && !app.strip.frame.intersects(app.bottom.frame),"toolbar holds while aiming at editor controls")
        app.toggleDraft()
        app.root.onPointer?(nil)
        await wait(270)
        check(app.bottom.isHidden && app.webArea.frame==originalArea,"toolbar exit restores full view")
        app.toggleBarPin()
        check(!app.bottom.isHidden && app.webArea.frame.minY==43,"toolbar always-visible preference")
        app.toggleBarPin()
        check(app.bottom.isHidden && app.webArea.frame==originalArea,"toolbar unpin restores auto-hide")
        app.configure(Service.allCases,.single,order:catalog)
        app.fit(NSRect(x:100,y:100,width:532,height:675),on:app.safeArea)
        app.toast.isHidden=true
        app.root.onPointer?(NSPoint(x:100,y:4))
        snapshot("hover")
        app.hide();app.show()
        check(app.bottom.isHidden && shortcut("E",14,[.shift,.command]) && !app.strip.isHidden,"toolbar hidden on reopen, keyboard remains active")
        app.toggleDraft()
        app.setLayout(.single)
        print("Synthetic exercise process MB excluding web content",footprintMB())
        if CommandLine.arguments.contains("--live") {
            app.configure(catalog,.comparison,order:catalog)
            for s in catalog {app.pane(s).home()}
            await wait(2300)
            _=await until(16000){app.panes.values.allSatisfy{!$0.web.isLoading}}
            await wait(1300)
            app.setLayout(.single);app.select(.chatGPT);await wait(350)
            snapshot("public")
            app.setLayout(.comparison);await wait(350)
            for s in catalog {
                let p=app.pane(s)
                let screen=await inspect(p,"JSON.stringify([document.readyState, document.body?.innerText.length>50,document.querySelectorAll('textarea,[contenteditable=true]').length,!!document.querySelector('input[type=password]'),document.title.slice(0,42)])")
                print("Public, no account",s.name,p.web.url?.host ?? "-",p.mode,screen.replacingOccurrences(of:"\u{b7}",with:","))
                let markers = await inspect(p,"JSON.stringify(Array.from(document.querySelectorAll('textarea,[contenteditable=true]')).map(e=>[e.tagName,e.getAttribute('role'),e.getAttribute('aria-label'),e.getAttribute('placeholder'),e.id,e.className?.slice(0,75),e.getBoundingClientRect().width,e.getAttribute('data-lexical-editor'),e.closest('main')!==null,e.closest('form')!==null,e.closest('[data-testid]')?.getAttribute('data-testid')]))")
                let status:String=await withCheckedContinuation {c in p.state{c.resume(returning:$0)}}
                // Sample only hit-test booleans in public, signed-out test panes.
                if !p.web.isLoading {
                    var blank=0
                    for x:CGFloat in [0.07,0.25,0.73,0.93] {
                        for y:CGFloat in [0.22,0.33,0.56,0.69] {
                            let point=NSPoint(x:x*p.web.bounds.width,y:y*p.web.bounds.height)
                            let ok:Bool=await withCheckedContinuation {c in p.testBackground(at:point){c.resume(returning:$0)}}
                            if ok {blank+=1}
                        }
                    }
                    print("Public margins",s.name,blank,"of 16")
                }
                print("Public composer",s.name,markers.replacingOccurrences(of:"\u{b7}",with:","),status)
                check(!p.loadFailure && p.web.url?.scheme=="https" && p.web.url.map{s.destination($0) == .service || s.destination($0) == .authentication}==true,"\(s.name) public navigation")
            }
            print("Live shell process MB excluding web content",footprintMB())
        }
        print("Checks:",count,"failures:",failures)
        fflush(stdout);exit(failures == 0 ? 0:1)
    }
}
// Event probes only run inside a marked, offline document. Reaching the target
// uncancelled counts as allowed. The probe itself always cancels default actions.
@MainActor private func runChatModeChecks(_ app:Mandoo, check:@escaping (Bool,String)->Void) async {
    let pane = app.pane(.chatGPT)
    guard app.testing, !pane.web.configuration.websiteDataStore.isPersistent else {
        check(false,"Chat event checks require an isolated test view")
        return
    }
    let marker = UUID().uuidString
    let page = """
    <!doctype html><html><head><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'; base-uri 'none'; connect-src 'none'">
    </head><body data-chat-probe="\(marker)"><main></main></body></html>
    """
    pane.web.loadHTMLString(page,baseURL:Service.chatGPT.home)
    let ready = "document.readyState==='complete' && document.body?.dataset.chatProbe==='\(marker)'"
    var loaded = false
    for _ in 0..<60 {
        try? await Task.sleep(nanoseconds:50_000_000)
        if !pane.web.isLoading, (try? await pane.web.evaluateJavaScript(ready)) as? Bool == true {
            loaded = true
            break
        }
    }
    guard loaded else { check(false,"offline Chat mode fixture loaded"); return }
    let script = """
    (() => {
      if (!(\(ready))) return {};
      const root = document.querySelector('main');
      const results = {};
      const controls = (attrs='',id='prompt-textarea') =>
        '<form '+attrs+'><textarea id="'+id+'">한글</textarea><button type="submit" data-testid="send-button">Send</button></form>';
      const probe=(el, event)=>{
        let reached=false;
        const receive=e=>{reached=!e.defaultPrevented; e.preventDefault()};
        el.addEventListener(event.type, receive);
        try {el.dispatchEvent(event)} finally {el.removeEventListener(event.type, receive)}
        return reached;
      };
      const flags={bubbles:true,cancelable:true};
      const enter=(form,options={})=>probe(form.querySelector('textarea'),
        new KeyboardEvent('keydown',{...flags,key:'Enter',code:'Enter',...options}));
      function test(label,form,allow) {
        results[label+' Enter']=enter(form)===allow;
        results[label+' send click']=probe(form.querySelector('button'),new MouseEvent('click',flags))===allow;
        results[label+' submit']=probe(form,new Event('submit',flags))===allow;
      }
      const thread='data-thread-find-composer="true"';
      root.innerHTML=controls(thread);
      test('ordinary Chat with thread finder',root.firstElementChild,true);
      root.innerHTML=controls(thread+' data-work-composer="false" data-codex-composer="false"');
      test('ordinary Chat with inactive flags',root.firstElementChild,true);
      root.innerHTML='<form '+thread+'><div id="prompt-textarea" contenteditable="true"><p>입력 테스트</p></div><button type="submit" data-testid="send-button"><span>Send</span></button></form>';
      const rich=root.firstElementChild;
      results['rich editor Enter']=probe(rich.querySelector('p'),new KeyboardEvent('keydown',{...flags,key:'Enter'}));
      results['rich editor send icon']=probe(rich.querySelector('span'),new MouseEvent('click',flags));
      results['rich editor submit']=probe(rich,new Event('submit',flags));
      results['rich editor draft unchanged']=rich.querySelector('p').textContent==='입력 테스트';
      rich.setAttribute('data-composer-mode','work');
      results['rich Work editor Enter blocked']=!probe(rich.querySelector('p'),new KeyboardEvent('keydown',{...flags,key:'Enter'}));
      results['rich Work editor send icon blocked']=!probe(rich.querySelector('span'),new MouseEvent('click',flags));
      root.innerHTML='<form '+thread+'><textarea></textarea></form>'+controls();
      test('ordinary Chat beside thread finder',root.lastElementChild,true);
      root.innerHTML=controls('data-work-composer','other-editor')+controls(thread);
      test('ordinary Chat beside Work',root.lastElementChild,true);
      test('adjacent Work form',root.firstElementChild,false);
      for (const attr of ['data-mode="work"','data-mode="codex"','data-work-composer','data-codex-composer']) {
        root.innerHTML=controls(attr+' '+thread);
        test(attr,root.firstElementChild,false);
      }
      const blocked=root.firstElementChild;
      results['Korean IME confirm is not a send']=enter(blocked,{isComposing:true});
      results['Shift Enter inserts a newline']=enter(blocked,{shiftKey:true});
      root.innerHTML=controls('data-chatgpt-composer');
      for (const path of ['/codex','/work','/?mode=work']) {
        history.replaceState({},'',path);
        test('blocked route '+path,root.firstElementChild,false);
      }
      history.replaceState({},'','/');
      root.innerHTML='<div role="group" aria-label="Composer mode"><button aria-pressed="false">Chat</button><button aria-pressed="true">Work</button></div>'+controls(thread);
      const [chat,work]=root.querySelectorAll('[aria-pressed]');
      test('explicit Work picker',root.lastElementChild,false);
      chat.addEventListener('click',()=>{
        chat.setAttribute('aria-pressed','true');
        work.setAttribute('aria-pressed','false');
      });
      chat.click();
      test('return to Chat picker',root.lastElementChild,true);
      results['Work switch rejected']=!probe(work,new MouseEvent('click',flags));
      return results;
    })()
    """
    do {
        guard let results = try await pane.web.evaluateJavaScript(script) as? [String:Bool],
              results.count == 51 else {
            check(false,"complete set of local Chat event probes")
            return
        }
        for label in results.keys.sorted() { check(results[label] == true, "Chat events "+label) }
    } catch {
        check(false,"evaluate local Chat event probes")
    }
}

// Offline fixtures only. The WKWebView scripts come from the application bundle.
@MainActor func runSendChecks(_ app:Mandoo, check:@escaping (Bool,String)->Void) async {
    guard app.testing else { check(false,"refuse send checks outside test mode"); return }
    app.configure(Service.allCases,.comparison)
    app.root.layoutSubtreeIfNeeded()
    let services = Service.allCases
    let prompt = "Local <text> 샘플 & 'quotes'"
    let deadline = Date().addingTimeInterval(11.5)
    let marker = UUID().uuidString
    @MainActor func pause() async { try? await Task.sleep(nanoseconds:50_000_000) }
    @MainActor func read(_ s:Service, _ expression:String) async -> String {
        let script = "document.body?.dataset.fixture === '\(marker)' ? String((\(expression))) : 'not-ready'"
        do { return try await app.pane(s).web.evaluateJavaScript(script) as? String ?? "error" }
        catch { return "error" }
    }
    func content(_ s:Service) -> String {
        switch s {
        case .site: return "<main></main>"
        case .chatGPT:
            return "<form data-chatgpt-composer data-thread-find-composer='true'><textarea id='prompt-textarea'></textarea><button data-testid='send-button' aria-label='Send prompt'>Send</button></form>"
        case .gemini:
            return "<form><input-area><rich-textarea><div contenteditable='true'><p><br></p></div></rich-textarea><button class='send-button' aria-label='Send message'>Send</button></input-area></form>"
        case .grok:
            return "<form class='query-bar'><textarea placeholder='Ask Grok'></textarea><button aria-label='Submit'>Send</button></form>"
        case .claude:
            return "<form><fieldset><div class='ProseMirror' data-testid='chat-input' contenteditable='true' role='textbox'><p><br></p></div><button aria-label='Send message'>Send</button></fieldset></form>"
        case .codex:
            return "<form data-codex-composer><textarea placeholder='Describe a task'></textarea><button aria-label='Send'>Send</button></form>"
        case .gena:
            return "<form><textarea aria-label='메시지 입력'></textarea><button data-ux-target='send' aria-label='전송 버튼'>전송</button></form>"
        }
    }
    for s in services {
        let p = app.pane(s)
        guard !p.web.configuration.websiteDataStore.isPersistent else {
            check(false,"send checks require an isolated test view"); return
        }
        let page = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'; base-uri 'none'; connect-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
        <style>
        body{margin:6px;font:12px system-ui}h1{margin:0;font-size:13px}
        fieldset{margin:0;border:0;padding:0;min-width:0}
        rich-textarea,input-area,button,textarea,[contenteditable]{display:block}
        textarea,[contenteditable]{box-sizing:border-box;width:96%;height:45px;font:12px system-ui;overflow:auto}
        button{height:26px;min-width:50px}p{margin:0}
        </style></head><body data-fixture="\(marker)"><h1>\(s.name)</h1><main>\(content(s))</main>
        <script>
        window.clicks=0;window.submits=0;
        document.addEventListener('submit',e=>{e.preventDefault();window.submits++},true);
        document.addEventListener('click',e=>{if(e.target.closest('button'))window.clicks++},true);
        window.editor=document.querySelector('textarea,[contenteditable]');
        window.valueOfDraft=()=>editor.value ?? editor.innerText;
        window.clearDraft=()=>{if(editor.tagName==='TEXTAREA')editor.value='';else editor.innerHTML='<p><br></p>'};
        </script></body></html>
        """
        p.web.loadHTMLString(page,baseURL:s.home)
    }
    // Do not invoke send on a stale page, even if its base URL happens to match.
    var ready = Set<Service>()
    let loadDeadline = Date().addingTimeInterval(3)
    while ready.count < services.count && Date() < loadDeadline {
        await pause()
        for s in services where !ready.contains(s) {
            let p = app.pane(s)
            if !p.web.isLoading, p.web.url?.host == s.domain,
               await read(s,"document.readyState==='complete' && typeof valueOfDraft==='function'") == "true" {
                ready.insert(s)
            }
        }
    }
    guard ready.count == services.count else { check(false,"offline fixtures loaded"); return }
    @MainActor func invoke(_ targets:[Service], _ text:String) async -> [Service:String] {
        var result = [Service:String]()
        for s in targets {
            guard await read(s,"window.clicks===0 && window.submits===0") == "true", !app.pane(s).web.isLoading else {
                result[s] = "stale"; continue
            }
            app.pane(s).send(text) { result[s] = $0 }
        }
        while result.count < targets.count && Date() < deadline { await pause() }
        return result
    }
    let sent = await invoke(services,prompt)
    for s in services {
        let manual = s == .codex
        let clicks = await read(s,"window.clicks")
        let draft = await read(s,"valueOfDraft()")

        check(sent[s] == (manual ? "manual" : "clicked") && clicks == (manual ? "0" : "1")
              && draft == (manual ? "" : prompt), "\(s.name) explicit send policy and exact click count")
    }
    guard sent.count == services.count else { return }
    // Refusal cases run in parallel to avoid serial WebKit background timer delays.
    let changes:[Service:String] = [
        .chatGPT:"clearDraft();document.querySelector('form').setAttribute('data-work-composer','')",
        .grok:"clearDraft();document.querySelector('form').insertAdjacentHTML('beforeend','<span data-attachment-id=mock>file</span>')",
        .gemini:"clearDraft();const b=document.querySelector('button');b.after(b.cloneNode(true))",
        .claude:"", // Existing rich-text draft.
        .gena:"clearDraft();document.querySelector('button').setAttribute('aria-label','중지 버튼')"
    ]
    for (s,change) in changes {
        let ok = await read(s,"(()=>{\(change);window.clicks=0;window.submits=0;return true})()")
        guard ok == "true" else { check(false,"refusal fixture setup"); return }
    }
    let second = "Local second attempt"
    let denied = await invoke(services.filter { $0 != .codex },second)
    let expected:[Service:[String]] = [.chatGPT:["blocked","busy"],.grok:["blocked"],.gemini:["review"],.claude:["draft"],.gena:["busy"]]
    for (s,statuses) in expected {
        let untouched = await read(s,"window.clicks===0 && window.submits===0")
        let draft = await read(s,"valueOfDraft()")
        let expectedDraft = s == .gemini ? second : (s == .claude ? prompt : "")
        check(statuses.contains(denied[s] ?? "") && untouched == "true"
              && draft == expectedDraft, "\(s.name) guarded send (\(denied[s] ?? "timeout"))")
    }
    // Exercise the common input only while every pane is a CSP-restricted local fixture.
    let enterPrompt="한 번만 보내기"
    guard services.allSatisfy({ app.pane($0).authPanel == nil }) else {check(false,"unexpected auth");return}
    for s in services {
        let done=await read(s,"(()=>{clearDraft();window.clicks=0;window.submits=0;document.querySelector('form').removeAttribute('data-work-composer');document.querySelector('[data-attachment-id]')?.remove();return true})()")
        guard done=="true" else {check(false,"offline keyboard fixture");return}
    }
    func key(_ flags:NSEvent.ModifierFlags=[],again:Bool=false)->NSEvent {
        NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,
        windowNumber:app.panel.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:again,keyCode:36)!
    }
    if app.strip.isHidden {app.toggleDraft()}
    app.strip.selection=[.chatGPT,.grok,.codex];app.strip.updateTargets()
    let editor=app.strip.entry
    editor.string=enterPrompt
    check(QuestionBox.action(for:key(),composing:true) == .none,"IME Return guard")
    check(QuestionBox.action(for:key(.shift),composing:false) == .newline,"Shift Return inserts a newline")
    check(QuestionBox.action(for:key(.command),composing:false) == .draft,"Cmd Return draft")
    check(QuestionBox.action(for:key([.command,.shift]),composing:false) == .review,"review option")
    editor.keyDown(with:key(again:true))
    check(!app.pendingDraft && editor.string==enterPrompt,"holding Enter does not send")
    editor.keyDown(with:key())
    check(app.pendingDraft,"Enter starts a single batch")
    editor.keyDown(with:key(again:true))
    let limit=Date().addingTimeInterval(6)
    while app.pendingDraft && Date()<limit {await pause()}
    for s in services {
        let expected=s == .chatGPT || s == .grok ? "1":"0"
        check(await read(s,"window.clicks")==expected,"Return target \(s.name)")
    }
    check(!app.pendingDraft && editor.string.isEmpty && !app.strip.isHidden,"ready for next shared question")
    editor.string=""
    app.toggleDraft()
    // Keep the native entry live while a previous question is being handed off.
    // Use the same protected pages and check only the intended service sees it.
    let first="단독 입력 시험"
    let followup="다음 질문을 작성 중입니다"
    // Keep the destination attached when leaving comparison. Exercise actual
    // detach/reattach transitions only after the two delivery checks below.
    app.select(.chatGPT)
    let destination=app.pane(.chatGPT).web
    app.configure(Service.allCases,.single)
    let normalFrame=app.panel.frame
    app.sharedEditor.entry.string="공통 초안"
    let singleKey=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,
        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:app.panel.windowNumber,context:nil,
        characters:"ㅣ",charactersIgnoringModifiers:"ㅣ",isARepeat:false,keyCode:37)!
    check(app.route(singleKey) && app.quickEditor != nil && app.strip.targets == [.chatGPT] && app.layout == .single,"native Cmd L selects only current service")
    let single=app.strip
    check(app.panel.frame==normalFrame && single.entry.string.isEmpty && single.entry.undoManager !== app.sharedEditor.entry.undoManager,"native editor uses separate draft and undo history")
    single.entry.string=first
    let generation=single.entry.generation
    single.selectAllTargets()
    single.toggle(.grok)
    single.toggle(.chatGPT)
    check(single.targets == [.chatGPT],"native single recipient cannot expand")
    app.fit(NSRect(x:100,y:100,width:480,height:676),on:app.safeArea)
    app.toast.isHidden=true
    app.showActions(true)
    app.root.layoutSubtreeIfNeeded()
    check(app.quickButton.frame.minX>app.draftButton.frame.maxX && app.quickButton.frame.maxX<app.shortcuts.frame.minX,"native toolbar fits compact width")
    if let folder=ProcessInfo.processInfo.environment["MANDOO_TEST_IMAGES"] {
        let v=app.root
        if let image=v.bitmapImageRepForCachingDisplay(in:v.bounds){
            v.cacheDisplay(in:v.bounds,to:image)
            try? image.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent("native.png"))
        }
    }
    app.showActions(false)
    app.root.layoutSubtreeIfNeeded()
    for s in [Service.chatGPT,.grok] {
        guard await read(s,"(()=>{clearDraft();window.clicks=0;window.submits=0;return true})()")=="true" else {check(false,"native offline fixture");return}
    }
    // Check the actual offline document, not just the native window. A transparent
    // test panel can stay occluded. A visibility transition, even a round trip
    // between samples, restarts the quiet period. Never retry an Enter or click.
    guard await read(.chatGPT,"""
    (() => {
        const mark = () => { window.lastVisibility = performance.now(); };
        document.addEventListener('visibilitychange', mark);
        mark();
        return true;
    })()
    """) == "true" else {check(false,"native visibility observer installed");return}
    let settled = """
    (() => {
        if (document.readyState !== 'complete' || performance.now()-window.lastVisibility < 500 ||
            !editor.isConnected || valueOfDraft() !== '' || window.clicks || window.submits) return false;
        const button = editor.form?.querySelector('[data-testid="send-button"]');
        if (!button || button.disabled) return false;
        const rect = button.getBoundingClientRect();
        return button.contains(document.elementFromPoint(rect.left + rect.width/2,rect.top + rect.height/2));
    })()
    """
    let stableEnd=ProcessInfo.processInfo.systemUptime + 5
    var stable=false
    while ProcessInfo.processInfo.systemUptime < stableEnd {
        if await read(.chatGPT,settled)=="true" {
            stable=true
            break
        }
        await pause()
    }
    guard stable, app.focused?.web === destination, destination.window === app.panel,
          !destination.isLoading, !destination.isHiddenOrHasHiddenAncestor,
          app.panel.firstResponder === single.entry, app.strip === single, !app.pendingDraft else {
        check(false,"native offline destination stable before Enter")
        return
    }
    single.entry.keyDown(with:key())
    check(app.pendingDraft && single.entry.isEditable && !single.send.isEnabled && !single.apply.isEnabled,"native user can type while sending")
    single.entry.insertText(followup,replacementRange:NSRange(location:0,length:single.entry.string.utf16.count))
    check(single.entry.generation>generation,"native tracks real text changes")
    single.entry.keyDown(with:key())
    let end=Date().addingTimeInterval(6)
    while app.pendingDraft && Date()<end {await pause()}
    let firstSent=await read(.chatGPT,"valueOfDraft()")
    let firstCount=await read(.chatGPT,"window.clicks")
    let secondCount=await read(.grok,"window.clicks")
    check(!app.pendingDraft && firstSent==first && firstCount=="1" && secondCount=="0","native exactly one handoff, no cross-tab send")
    check(single.entry.string==followup && single.send.isEnabled,"native completion preserves new draft")
    let before=single.entry.generation
    single.entry.string="수정"
    single.entry.string=followup
    check(single.entry.generation>before,"native same-text rewrite detected")
    // Navigation/visibility changes during delivery must not result in a click or retry.
    guard await read(.chatGPT,"(()=>{clearDraft();window.clicks=0;editor.addEventListener('input',()=>setTimeout(()=>window.dispatchEvent(new Event('visibilitychange')),5),{once:true});return true})()")=="true"
        else {check(false,"native interruption fixture");return}
    single.entry.keyDown(with:key())
    let cancelEnd=Date().addingTimeInterval(4)
    while app.pendingDraft && Date()<cancelEnd {await pause()}
    let clicksAfterCancel=await read(.chatGPT,"window.clicks")
    check(!app.pendingDraft && single.entry.string==followup && clicksAfterCancel=="0","native visibility change protects draft without a duplicate send")
    app.hide();app.show()
    check(app.panel.firstResponder===single.entry && single.entry.string==followup,"native focus and draft survive hide and show")
    app.select(.grok)
    app.toggleQuickEditor()
    check(app.strip !== single && app.strip.targets == [.grok] && app.strip.entry.string.isEmpty,"native separate Grok draft")
    app.strip.entry.string=first
    app.select(.chatGPT);app.toggleQuickEditor()
    check(app.strip===single && single.entry.string==followup && app.sharedEditor.entry.string=="공통 초안","native switch restores only matching draft")
    single.entry.string=""
    app.toggleQuickEditor()
    app.sharedEditor.entry.string=""
    app.select(.grok);app.toggleQuickEditor()
    app.strip.entry.string=""
    app.toggleQuickEditor()
    app.select(.codex);app.toggleQuickEditor()
    check(!app.strip.send.isEnabled && app.strip.apply.isEnabled && app.strip.targets == [.codex],"native draft-only site stays manual")
    app.toggleQuickEditor()
    app.select(.chatGPT)
}

@MainActor func testTabFlow(_ app:Mandoo, _ check:@escaping(Bool,String)->Void) async {
    guard app.testing else {return}
    let original=app.tabOrder
    let selected=app.selected
    let before=app.enabled
    let controls=app.tabs
    check(before==[.chatGPT,.claude,.gena],"tab input order")
    let view=app.focused?.web
    app.strip.entry.string="순서를 바꿔도 보존할 질문"
    let stripSelection=app.strip.selection
    let first=controls[before[0].rawValue].frame.midX
    let last=controls[before[2].rawValue].frame.midX
    app.drag(.chatGPT,to:last,finished:false)
    check(!app.insertionLine.isHidden && app.enabled==before,"drag before commit")
    app.drag(.chatGPT,to:.nan,finished:true)
    check(app.insertionLine.isHidden && app.enabled==before,"cancel drag")
    app.drag(.chatGPT,to:last,finished:true)
    check(app.enabled==[.claude,.gena,.chatGPT] && app.selected==selected && view===app.focused?.web,"tab moves without page reload")
    check(app.panes[.claude]!.frame.minX<app.panes[.gena]!.frame.minX && app.panes[.chatGPT]!.frame.minX>app.panes[.gena]!.frame.minX,"comparison moved")
    check(app.strip.targets==[.gena,.chatGPT] && app.strip.selection==stripSelection && app.strip.entry.string.hasPrefix("순서"),"draft, targets and sort order retained")
    check(controls[Service.gena.rawValue].indexKey==2 && controls[0].indexKey==3,"shortcut follows moved tabs")
    let id="local.personal.MandooChat.Tests."+UUID().uuidString
    if let storage=UserDefaults(suiteName:id) {
        defer {storage.removePersistentDomain(forName:id)}
        app.tabOrder.save(storage)
        check(TabOrder(defaults:storage).shown==app.tabOrder.shown,"persist and reload visible order")
        storage.set([4,4,-1,6,1,90],forKey:"serviceOrder")
        let recovered=TabOrder(defaults:storage)
        check(recovered.all.count==8 && Set(recovered.all).count==8,"sanitize duplicate and invalid order")
    }
    app.hideTab(.gena)
    check(app.enabled==[.claude,.chatGPT] && app.selected == .chatGPT && app.strip.entry.string.hasPrefix("순서"),"hide chooses adjacent tab and keeps unsent text")
    app.unhide()
    check(app.enabled==[.claude,.gena,.chatGPT] && app.selected == .gena && app.focused?.web===view,"restore returns the same web view")
    check(!app.strip.targets.contains(.gena),"restoring tab does not expand draft recipients")
    app.hideTab(.claude,others:true)
    check(app.enabled==[.claude] && app.layout == .single,"isolate one tab")
    app.hideTab(.claude)
    check(app.enabled==[.claude],"cannot hide the last tab")
    app.unhide()
    check(app.enabled.count==3 && app.layout == .comparison,"reopen previous group")
    app.drag(.chatGPT,to:first,finished:true)
    check(app.enabled==before,"move back to first")
    let picker=ServicePicker(before,order:app.tabOrder.all,current:.gena)
    picker.loadView()
    picker.shift(.claude,-1);picker.setVisible(.grok,true);picker.setVisible(.chatGPT,false)
    check(picker.chosen==[.grok,.claude,.gena],"picker custom order")
    check(app.enabled==before,"changes not applied before commit")
    var applied:[Service]=[]
    picker.apply={items,_,_ in applied=items}
    picker.commit(.single)
    check(applied==picker.chosen,"picker Apply")
    if let folder=ProcessInfo.processInfo.environment["MANDOO_TEST_IMAGES"] {
        let v=picker.view;v.layoutSubtreeIfNeeded()
        if let image=v.bitmapImageRepForCachingDisplay(in:v.bounds){
            v.cacheDisplay(in:v.bounds,to:image)
            try? image.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent("picker.png"))
        }
    }
    // Synthetic pointer events stay inside this hidden NSApplication. No system input.
    func point(_ x:CGFloat)->NSPoint{ app.head.convert(NSPoint(x:x,y:app.head.bounds.midY),to:nil) }
    func mouse(_ type:NSEvent.EventType,_ x:CGFloat)->NSEvent{
        NSEvent.mouseEvent(with:type,location:point(x),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
            windowNumber:app.panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
    }
    NSApp.postEvent(mouse(.leftMouseUp,last),atStart:true)
    NSApp.postEvent(mouse(.leftMouseDragged,last),atStart:true)
    controls[0].mouseDown(with:mouse(.leftMouseDown,first))
    check(app.enabled==[.claude,.gena,.chatGPT],"AppKit pointer drag")
    app.configure(before,.comparison,order:original.all)
    NSApp.postEvent(mouse(.leftMouseUp,first),atStart:true)
    controls[0].mouseDown(with:mouse(.leftMouseDown,first))
    check(app.selected == .chatGPT && app.enabled==before,"click without drag")
    app.strip.entry.string=""
    app.configure(Service.allCases,.single,order:Service.allCases)
}

@MainActor func loginFlowChecks(_ app:Mandoo,check:@escaping (Bool,String)->Void) async {
    guard app.testing else{return}
    let pane=app.pane(.grok)
    guard !pane.web.configuration.websiteDataStore.isPersistent else{check(false,"isolated popup test");return}
    for host in ["accounts.google.com","accounts.x.ai","accounts.spacexsi.com","auth.grok.com","auth.grokipedia.com","auth.grokusercontent.com"] {
        let normal=URL(string:"https://"+host+"/")!
        check(Service.grok.destination(normal) == .authentication,"Grok sign-in host "+host)
        check(Service.grok.destination(URL(string:"https://"+host+".invalid/")!) == .outside,"reject lookalike "+host)
    }
    check(Service.grok.destination(URL(string:"http://accounts.spacexsi.com/")!) == .blocked,"reject unencrypted login")
    check(Service.grok.destination(URL(string:"https://accounts.spacexsi.com:9000/")!) == .blocked,"reject non-standard port")
    check(Service.grok.destination(URL(string:"https://accounts.spacexsi.com@unrelated.invalid/")!) == .blocked,"reject userinfo")
    check(Service.chatGPT.destination(URL(string:"https://auth.grokusercontent.com/")!) == .outside,"Grok hosts scoped to Grok")
    @MainActor func tick(_ t:Int=90) async{try? await Task.sleep(nanoseconds:UInt64(t)*1000000)}
    @MainActor func until(_ test:()->Bool) async{
        for _ in 0..<23 {if test(){return};await tick()}
    }
    @MainActor func read(_ v:WKWebView,_ js:String) async->String{
        do{return try await v.evaluateJavaScript(js) as? String ?? "nil"}catch{return "failed"}
    }
    // This page is constructed in memory with a reserved origin and no network permissions.
    let doc=#"<meta http-equiv="Content-Security-Policy" content="default-src 'none';form-action 'none';base-uri 'none'"><title>Local OAuth simulation</title>"#
    pane.web.loadHTMLString(doc,baseURL:URL(string:"https://identity.mandoo.invalid/")!)
    await tick(250)
    await until{!pane.web.isLoading && pane.web.url?.host=="identity.mandoo.invalid"}
    guard pane.web.url?.host=="identity.mandoo.invalid", await read(pane.web,"document.title")=="Local OAuth simulation" else{check(false,"local navigation test");return}
    let result=await read(pane.web,"window.stubChild=window.open('about:blank','_blank');window.stubChild?'opened':'not opened'")
    await until{pane.authView != nil}
    check(result=="opened" && pane.authView != nil,"first auth popup created")
    if let popup=pane.authView {
        await tick(110)
        check(popup.configuration.websiteDataStore===pane.web.configuration.websiteDataStore,"same browser profile for popup")
        let second=await read(popup,"window.stubNested=window.open('about:blank','_blank');window.stubNested?'opened':'not opened'")
        await until{pane.popupViews.count>1}
        check(second=="opened" && pane.popupViews.count==2,"nested auth popup created")
        if let nested=pane.authView,nested !== popup {
            await tick(110)
            let reply=await read(nested,"window.opener && window.opener.opener ? 'linked':'broken'")
            check(reply=="linked","opener chain preserved")
            _=await read(nested,"window.close();'close'")
            await until{pane.popupViews.count==1}
            check(pane.authView===popup && !popup.isHidden,"nested popup restores parent")
        }
        _=await read(popup,"window.close();'close'")
        await until{pane.authPanel==nil}
        check(pane.authPanel==nil && pane.authView==nil && pane.popupViews.isEmpty,"popup cleanup")
    }
    pane.authPanel?.close()
    pane.failed(pane.web,NSError(domain:"WebKitErrorDomain",code:102))
    check(!pane.authBar.isHidden && pane.authLabel.stringValue.contains("102"),"login block visible to user")
    pane.clearLoginProblem()
    check(pane.authBar.isHidden,"dismiss login issue")
}

/// Local fixture and in-process NSEvents only. No real mouse input or chats.
@MainActor func checkBackgroundDrag(_ app:Mandoo, _ check:(Bool,String)->Void) async {
    let pane=app.pane(.chatGPT)
    let web=pane.web
    let gesture=pane.backgroundDrag
    guard app.testing && !web.configuration.websiteDataStore.isPersistent else{return}
    let page="""
    <!doctype html><meta charset="utf-8">
    <style>
    html,body,main{margin:0;height:100%}article{padding:30px}
    p{margin:0;font:20px/32px system-ui}
    button, a, [contenteditable], [role=button], textarea, pre, [draggable] {
      display:block; box-sizing:border-box; margin:0; width:200px; height:40px
    }
    </style>
    <main><article>
      <p>Test text, 드래그 선택</p>
      <button id="press">Click</button>
      <a href="/link">Link</a>
      <div contenteditable="true">Edit</div>
      <div role="button"><span>Action</span></div>
      <textarea>Draft</textarea>
      <pre>source code</pre>
      <div draggable="true">File</div>
    </article></main>
    <script>window.hits=0; document.querySelector('button').onclick=()=>window.hits++;</script>
    """
    let oldZoom=web.pageZoom
    web.pageZoom=1
    web.loadHTMLString(page,baseURL:pane.service.home)
    @MainActor func wait(_ ms:Int) async {try? await Task.sleep(nanoseconds:UInt64(ms)*1_000_000)}
    await wait(160)
    for _ in 0..<40 where web.isLoading {await wait(50)}
    @MainActor func point(_ x:CGFloat,_ y:CGFloat)->NSPoint {
        NSPoint(x:x,y:web.isFlipped ? y:web.bounds.height-y)
    }
    @MainActor func test(_ x:CGFloat, _ y:CGFloat) async -> Bool {
        await withCheckedContinuation {c in pane.testBackground(at:point(x,y)){c.resume(returning:$0)}}
    }
    check(web.gestureRecognizers.contains(gesture) && gesture.isEnabled && gesture.delaysPrimaryMouseButtonEvents,"drag recognizer attached and enabled")
    check(await test(310,46),"drag empty margin on the text line")
    check(await test(300,395),"drag blank chat background")
    for (i,name) in ["text","button","link","rich editor","nested control","textarea","code","draggable item"].enumerated() {
        let y:CGFloat=i==0 ? 46 : CGFloat(i*40+42)
        check(!(await test(55,y)),"drag excludes "+name)
    }
    check(!pane.allowsBackgroundDrag(at:URL(string:"https://accounts.google.com/")!) && !pane.allowsBackgroundDrag(at:URL(string:"https://chatgpt.com/auth/login")!),"drag excludes authentication")
    web.pageZoom=1.25
    await wait(150)
    check(!(await test(68,102)),"drag protects zoomed button")
    check(await test(375,410),"drag zoomed background")
    web.pageZoom=1
    await wait(150)
    var moves=[NSEvent]()
    gesture.observedMove={moves.append($0)}
    defer {gesture.observedMove=nil;web.pageZoom=oldZoom}
    @MainActor func mouse(_ type:NSEvent.EventType,_ x:CGFloat,_ y:CGFloat,flags:NSEvent.ModifierFlags=[])->NSEvent {
        NSEvent.mouseEvent(with:type,location:web.convert(point(x,y),to:nil),modifierFlags:flags,
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:app.panel.windowNumber,
            context:nil,eventNumber:1,clickCount:1,pressure:1)!
    }
    @MainActor func attempt(_ x:CGFloat,_ y:CGFloat,_ distance:CGFloat, flags:NSEvent.ModifierFlags=[]) async -> Bool {
        let down=mouse(.leftMouseDown,x,y,flags:flags)
        app.panel.sendEvent(down)
        await wait(40)
        if distance>0 {app.panel.sendEvent(mouse(.leftMouseDragged,x+distance,y,flags:flags))}
        app.panel.sendEvent(mouse(.leftMouseUp,x+distance,y,flags:flags))
        await wait(60)
        return moves.last === down
    }
    check(await attempt(300,395,20),"drag AppKit passes original press to window server")
    check(!(await attempt(300,395,3)),"drag small motion stays a click")
    check(!(await attempt(300,395,20,flags:.shift)),"drag modifier preserves native selection")
    check(!(await attempt(55,46,80)),"drag text selection stays in web view")
    let selected=(try? await web.evaluateJavaScript("!getSelection().isCollapsed")) as? Bool
    check(selected==true,"drag web view actually selects the fixture text")
    _=await attempt(55,82,0)
    let hits=(try? await web.evaluateJavaScript("window.hits")) as? Int
    check(hits==1,"drag ordinary button click still reaches web page once")
    check(moves.count==1,"drag no spurious window moves")
    app.perform(.backgroundDrag)
    check(!gesture.isEnabled && !app.dragBackground,"drag can be disabled")
    _=await attempt(300,395,20)
    check(moves.count==1,"drag disabled leaves the page alone")
    app.perform(.backgroundDrag)
    check(await attempt(300,395,30),"drag can be re-enabled")
    _=try? await web.evaluateJavaScript("""
    document.body.insertAdjacentHTML('beforeend','<div aria-modal="true" hidden></div>')
    """)
    check(await test(300,395),"drag ignores hidden overlays")
    _=try? await web.evaluateJavaScript("""
    const dialog = document.createElement('dialog')
    dialog.style.cssText='padding:0;margin:0;max-width:none;max-height:none;position:fixed;inset:0;width:100vw;height:100vh;border:0'
    dialog.setAttribute('aria-modal','true')
    dialog.innerHTML='<div style="width:120px;height:120px">Popup</div>'
    document.body.appendChild(dialog)
    dialog.showModal()
    """)
    check(await test(300,395),"drag allows full-window backdrop")
    check(!(await test(65,65)),"drag skips dialog contents")
    _=try? await web.evaluateJavaScript("""
    document.querySelector('dialog').remove()
    document.body.insertAdjacentHTML('afterbegin','<input type="password">')
    """)
    check(!(await test(300,395)),"drag skips visible login fields")
    _=try? await web.evaluateJavaScript("document.querySelector('input').remove()")
    app.configure([.chatGPT,.grok],.comparison)
    app.select(.grok)
    check(await attempt(300,395,25),"drag works in side-by-side view")
    check(app.selected == .grok,"drag preserves active pane")
    _=await attempt(300,395,0)
    check(app.selected == .chatGPT,"drag ordinary click focuses clicked pane")
    app.configure(Service.allCases,.single,order:Service.allCases)
}
