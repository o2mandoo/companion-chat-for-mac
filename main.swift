import Cocoa
import WebKit

final class Mandoo:NSObject,NSApplicationDelegate,NSWindowDelegate {
    let panel=MandooWindow(contentRect:NSRect(x:0,y:0,width:576,height:716),styleMask:[.titled,.fullSizeContentView,.resizable,.closable],backing:.buffered,defer:false)
    let root=WorkspaceView()
    var timingInProgress=false
    var timingResult:String?
    var barPinned=false
    var dragBackground=true
    var barRevealed=false
    var barMenuOpen=false
    var barDismiss:DispatchWorkItem?
    var bottomEdge:PaintView?
    let head=GrabBar()
    let backdrop=NSVisualEffectView()
    // Never composite a translucent separator straight onto a clear panel.
    // A single solid backing covers the content, split gutters and editor.
    let contentBase=PaintView(Theme.chrome)
    var translucentHeader=true
    func applyHeaderOpacity(){
        backdrop.isHidden = !translucentHeader
        head.fill=translucentHeader ? Theme.chrome.withAlphaComponent(0.34):Theme.chrome
        head.needsDisplay=true
    }
    func toggleHeaderOpacity(){
        translucentHeader.toggle()
        if !testing {defaults.set(!translucentHeader,forKey:"opaqueHeader")}
        applyHeaderOpacity()
    }
    let grip=WindowGrip(frame:.zero)
    var labeledTabs=false
    var headerHeight:CGFloat {labeledTabs ? 60:36}
    var quickHeight:CGFloat {headerHeight+204}
    func showNumbers(_ show:Bool) {
        for tab in tabs where tab.showNumber != show {tab.showNumber=show}
    }
    func windowDidResignKey(_ notice:Notification){showNumbers(false)}
    func toggleLabels(){
        guard !isSheetOpen,!pendingDraft else{return}
        let previous=panel.frame
        labeledTabs.toggle()
        if !testing {defaults.set(labeledTabs,forKey:"labeledTabs")}
        showNumbers(false);grip.hint="";grip.hover=false
        if compact {
            var f=previous
            f.origin.y=f.maxY-quickHeight;f.size.height=quickHeight
            fit(f,on:panel.screen?.visibleFrame.insetBy(dx:7,dy:7) ?? safeArea)
        } else {arrange()}
    }
    let webArea=PaintView(.separatorColor)
    let bottom=GrabBar()
    let divider=PaintView(.separatorColor)
    let notice=textLabel("",11,.medium)
    let shortcut=textLabel("",11,.medium)
    let sharedEditor=ComposeStrip()
    // A quick draft belongs to a single service and login profile. It never
    // inherits recipients or undo history from the multi-service editor.
    struct DraftKey:Hashable {
        let service:Service
        let profile:UUID
    }
    var quickEditors=[DraftKey:ComposeStrip]()
    private(set) var quickEditor:ComposeStrip?
    var strip:ComposeStrip {quickEditor ?? sharedEditor}
    let quickButton=MandooButton("pencil",help:"현재 탭에 빠른 입력  ⌘L")
    let pin=MandooButton("pin.fill",help:"다른 창 위에 고정  ⌘⇧P")
    let compare=MandooButton("rectangle.split.3x1",help:"선택한 서비스 비교 또는 한 화면으로  ⌘⇧D")
    let newButton=MandooButton("square.and.pencil",help:"현재 서비스에서 새 채팅  ⌘N")
    let dismiss=MandooButton("xmark",help:"숨기기  ⌘W")
    let draftButton=MandooButton("text.bubble",help:"공통 질문 편집기  ⌘⇧E")
    let shortcuts=MandooButton("keyboard",help:"단축키 보기  ⌘/")
    let shortcutList=NSPopover()
    var operation=UUID()
    var deadline:DispatchWorkItem?
    let toast=PaintView(.controlBackgroundColor)
    let toastText=textLabel("",11,.medium)
    let more=MandooButton("ellipsis",help:"창과 웹페이지 설정")
    var tabs:[MandooButton]=[]
    var status:NSStatusItem?
    var lastFront:NSRunningApplication?
    lazy var hotKey=HotKey {[weak self] in self?.toggle()}
    var selected:Service = .chatGPT
    var tabOrder=TabOrder()
    var enabled:[Service]{tabOrder.shown}
    let insertionLine=PaintView(Theme.accent)
    var hiddenHistory:[(shown:[Service],selected:Service,layout:Presentation)]=[]
    let choose=MandooButton("plus",help:"탭 관리  ⇧⌘S")
    let picker: AppKit.NSPopover = AppKit.NSPopover()
    var layout:Presentation = .single
    var pinned=true
    var panes:[Service:WebPane]=[:]
    lazy var profiles=LoginProfiles(mode:testing ? .shared :
        (LoginMode(rawValue:defaults.string(forKey:LoginMode.setting) ?? "") ?? .shared),ephemeral:testing)
    var list:[Service]{layout == .single ? [selected] : enabled}
    var focused:WebPane?{panes[selected]}
    let defaults=UserDefaults.standard
    var delay:DispatchWorkItem?
    var hotKeyRetry:Timer?
    var pressure:DispatchSourceMemoryPressure?
    var idle:Timer?
    var restoreEditorFocus=false
    var present=false
    var switching=false
    var reporting=false
    var testing=false
    var ready=false
    var modifying=false
    var compact=false
    var expandedFrame:NSRect?
    var pendingDraft=false
    var isSheetOpen:Bool{panel.attachedSheet != nil}
    var hasLogin:Bool{panes.values.contains{$0.authPanel != nil}}
    var safeArea:NSRect {
        (NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? panel.screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame.insetBy(dx:7,dy:7)
    }
    var frameKey:String {"layout.\(list.count)"}
    func applicationDidFinishLaunching(_ notification:Notification) {
        #if CHECK
        testing=true
        #endif
        defaults.register(defaults:["pinned":true,"saveEnergy":true])
        if !testing {
            defaults.set(profiles.mode.rawValue,forKey:LoginMode.setting)
            tabOrder=TabOrder(defaults:defaults)
            tabOrder.save(defaults)
            selected=tabOrder.all.first{$0.rawValue==defaults.integer(forKey:"lastService")} ?? .chatGPT
            if !enabled.contains(selected) {selected=enabled[0]}
            dragBackground = !defaults.bool(forKey:"disableBackgroundDrag")
            barPinned=defaults.bool(forKey:"alwaysShowActions")
            pinned=defaults.bool(forKey:"pinned")
            labeledTabs=defaults.bool(forKey:"labeledTabs")
            translucentHeader = !defaults.bool(forKey:"opaqueHeader")
        }
        setupMenu();setupWindow()
        if !testing {
            let button=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            status=button
            if let b=button.button {
                b.image=icon("bubble.left.and.text.bubble.right",16)
                b.target=self;b.action=#selector(tray(_:))
                b.sendAction(on:[.leftMouseUp,.rightMouseUp])
            }
            connectKey()
            let ws=NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification] {
                ws.addObserver(self,selector:#selector(appChange(_:)),name:name,object:nil)
            }
            ws.addObserver(self,selector:#selector(connectKey),name:NSWorkspace.didWakeNotification,object:nil)
            NotificationCenter.default.addObserver(self,selector:#selector(displays),name:NSApplication.didChangeScreenParametersNotification,object:nil)
            let source=DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.main)
            source.setEventHandler{ [weak self] in self?.prune(force:true) }
            source.resume();pressure=source
        }
        ready=true
        show()
        #if CHECK
        runChecks(self)
        #endif
    }
    func applicationShouldHandleReopen(_ app:NSApplication,hasVisibleWindows flag:Bool)->Bool{
        if ready{show()};return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app:NSApplication)->Bool{false}
    func applicationWillTerminate(_ n:Notification){
        saveFrame();hotKeyRetry?.invalidate();hotKey.unregister();idle?.invalidate();pressure?.cancel();delay?.cancel()
        for p in panes.values{p.releaseResources()}
    }
    func windowShouldClose(_ sender:NSWindow)->Bool{hide();return false}
    func windowDidMove(_ n:Notification){if !modifying && panel.isVisible && !panel.inLiveResize {rememberSoon()}}
    func windowDidEndLiveResize(_ n:Notification){saveFrame();checkEdgePointer()}
    func windowDidResize(_ n:Notification){arrange()}
    var rememberTask:DispatchWorkItem?
    func rememberSoon(){
        rememberTask?.cancel()
        let work=DispatchWorkItem{[weak self] in self?.saveFrame()}
        rememberTask=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.4,execute:work)
    }
    func saveFrame(){
        guard ready,!modifying,!testing else{return}
        var frame=panel.frame
        if compact,let normal=expandedFrame {frame.origin.y=frame.maxY-normal.height;frame.size.height=normal.height}
        defaults.set(NSStringFromRect(frame),forKey:frameKey)
    }
    @objc func displays(){
        if panel.isVisible {fit(panel.frame,on:panel.screen?.visibleFrame.insetBy(dx:7,dy:7) ?? safeArea)}
    }
    @objc func appChange(_ n:Notification){
        guard let a=n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              (a.bundleIdentifier?.hasPrefix("com.openai.chat")==true || a.bundleIdentifier=="local.personal.ChatFloat") else{return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6){ [weak self] in self?.connectKey() }
    }
    @objc func connectKey(){
        guard !testing else{return}
        hotKey.connect()
        let title=hotKey.shortcutLabel
        if title == "⌃⌥⌘Space" {
            hotKeyRetry?.invalidate();hotKeyRetry=nil
        } else if hotKeyRetry==nil {
            let timer=Timer.scheduledTimer(withTimeInterval:8,repeats:true){[weak self] _ in self?.connectKey()}
            timer.tolerance=1;hotKeyRetry=timer
        }
        if defaults.string(forKey:"registeredShortcut") != title {defaults.set(title,forKey:"registeredShortcut")}
        status?.button?.toolTip="Mandoo Chat   "+title+"   우클릭으로 메뉴 열기"
        shortcut.stringValue=title;shortcut.toolTip=title=="⌃⌥⌘Space" ? "창 표시 또는 숨기기":"기본 단축키 사용 중. 메뉴에서 다시 연결할 수 있습니다."

    }
    func setupWindow(){
        panel.title="Mandoo Chat";panel.titleVisibility = .hidden;panel.titlebarAppearsTransparent=true
        if testing {
            panel.alphaValue=0
            panel.ignoresMouseEvents=true
            panel.isExcludedFromWindowsMenu=true
        }
        panel.isFloatingPanel=true;panel.level=pinned ? .floating : .normal
        panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false;panel.hasShadow=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.canJoinAllApplications,.ignoresCycle]
        panel.isMovableByWindowBackground=false;panel.animationBehavior = .none
        panel.isOpaque=false
        panel.backgroundColor = .clear
        root.fill = .clear
        backdrop.material = .popover
        backdrop.state = .active
        backdrop.blendingMode = .behindWindow
        backdrop.autoresizingMask=[]
        backdrop.setAccessibilityElement(false)
        panel.showTabKeys = { [weak self] on in self?.showNumbers(on) }
        for b:NSWindow.ButtonType in [.closeButton,.miniaturizeButton,.zoomButton]{panel.standardWindowButton(b)?.isHidden=true}
        panel.contentView=root;panel.delegate=self
        root.wantsLayer=true;head.wantsLayer=true;webArea.wantsLayer=true;bottom.wantsLayer=true
        panel.input={[weak self] event in self?.track(event)}
        panel.keyRoute={[weak self] event in self?.route(event) ?? false}
        root.addSubview(contentBase)
        root.addSubview(backdrop)
        for v in [head,webArea,strip,bottom,divider] as [NSView] {root.addSubview(v)}
        head.addSubview(grip)
        applyHeaderOpacity();bottom.fill=Theme.chrome
        toast.isHidden=true;toast.wantsLayer=true;toast.layer?.cornerRadius=9
        toast.layer?.borderWidth=1;toast.layer?.borderColor=Theme.hairline.cgColor
        toastText.textColor = .labelColor;toastText.alignment = .center;toast.addSubview(toastText);root.addSubview(toast)
        strip.isHidden=true
        connectEditor(sharedEditor)
        quickButton.invoke={[weak self] in self?.toggleQuickEditor()}
        syncTabButtons()
        choose.invoke={[weak self] in self?.pickServices()}
        head.addSubview(choose)
        insertionLine.wantsLayer=true;insertionLine.layer?.cornerRadius=1.5
        insertionLine.isHidden=true;head.addSubview(insertionLine)
        draftButton.caption="공통 질문";draftButton.keyHint="⇧⌘E"
        newButton.caption="새 채팅";newButton.keyHint="⌘N"
        compare.caption="나란히";compare.keyHint="⇧⌘D"
        shortcuts.invoke={[weak self] in self?.showHelp()}
        pin.invoke={[weak self] in self?.togglePin()}
        compare.invoke={[weak self] in self?.switchView()}
        newButton.invoke={[weak self] in self?.newChat()}
        more.invoke={[weak self] in guard let self else{return};self.menu(self.more)}
        dismiss.invoke={[weak self] in self?.hide()}
        draftButton.invoke={[weak self] in self?.toggleDraft()}
        for v in [pin,dismiss] {head.addSubview(v)}
        for v in [notice,shortcut,draftButton,newButton,compare,quickButton,shortcuts,more] as [NSView] {bottom.addSubview(v)}
        shortcut.alignment = .right;shortcut.textColor = .secondaryLabelColor
        shortcut.font = .systemFont(ofSize:11,weight:.medium)
        notice.font = .systemFont(ofSize:11,weight:.medium)
        attachEdgeTracking()
        restoreFrame()
    }
    func tabButton(_ s:Service)->MandooButton {
        // Storage order is independent of the visible drag position and persistent site ID.
        if let existing=tabs.first(where:{$0.provider==s}) {return existing}
        let b=MandooButton(s.symbol,title:s.name,help:s.name){[weak self] in self?.select(s)}
        b.provider=s;b.tone=Theme.accent;connectTab(b,s)
        tabs.append(b);head.addSubview(b)
        return b
    }
    func syncTabButtons(){
        let existing=Set(tabOrder.all)
        tabs.removeAll{button in
            guard let s=button.provider,existing.contains(s) else{button.removeFromSuperview();return true}
            return false
        }
        for s in tabOrder.all {_=tabButton(s)}
    }
    func fit(_ source:NSRect,on s:NSRect){
        modifying=true;defer{modifying=false}
        var f=source
        let minW:CGFloat = [0,474,720,990,760,1030,1030,1030,1030,1030][min(list.count,Service.maxVisible)]
        panel.minSize=NSSize(width:min(minW,s.width),height:min(s.height,compact ? quickHeight:(list.count>3 ? 650:430)))
        panel.maxSize=NSSize(width:6000,height:compact ? quickHeight:4400)
        f.size.width=min(s.width,max(panel.minSize.width,f.width))
        f.size.height=min(s.height,max(panel.minSize.height,compact ? quickHeight:f.height))
        f.origin.x=max(s.minX,min(f.minX,s.maxX-f.width))
        f.origin.y=max(s.minY,min(f.minY,s.maxY-f.height))
        panel.setFrame(f.integral,display:true);arrange()
    }
    func restoreFrame(){
        let s=panel.screen?.visibleFrame.insetBy(dx:7,dy:7) ?? safeArea
        let w=min(s.width,[0,650,1080,1510,1230,1630,1700,1700,1700,1700][min(list.count,Service.maxVisible)])
        let h=min(s.height,layout == .single ? 708:(list.count>3 ? 960:840))
        var rect=NSRect(x:s.midX-w/2,y:s.midY-h/2,width:w,height:h)
        if !testing,let str=defaults.string(forKey:frameKey) {
            let old=NSRectFromString(str)
            if old.width>350 && old.height>175 {rect=old}
        }
        fit(rect,on:s)
    }
    func arrange(){
        guard head.superview != nil else{return}
        let w=root.bounds.width,h=root.bounds.height
        guard w>350,h>140 else{return}
        let top=headerHeight, foot=bottomInset, extra:CGFloat=strip.isHidden ? 0:160
        head.frame=NSRect(x:0,y:h-top,width:w,height:top)
        backdrop.frame=head.frame
        contentBase.frame=NSRect(x:0,y:0,width:w,height:head.frame.minY)
        divider.frame=NSRect(x:0,y:head.frame.minY-1,width:w,height:1)
        positionActions()
        newButton.frame=NSRect(x:8,y:6,width:100,height:31)
        compare.frame=NSRect(x:110,y:6,width:111,height:31)
        draftButton.frame=NSRect(x:222,y:6,width:126,height:31)
        shortcuts.frame=NSRect(x:w-77,y:6,width:32,height:31)
        more.frame=NSRect(x:w-42,y:6,width:31,height:31)
        quickButton.caption=w>=548 ? "빠른 입력":""
        quickButton.keyHint=w>=548 ? "⌘L":""
        quickButton.frame=NSRect(x:350,y:6,width:w>=548 ? 114:34,height:31)
        shortcut.isHidden=w<660
        shortcut.frame=NSRect(x:w-185,y:12,width:98,height:17)
        notice.isHidden=w<790
        notice.frame=NSRect(x:474,y:12,width:max(0,w-670),height:17)
        let nTabs=CGFloat(enabled.count)
        let slot=labeledTabs ? floor(min(138,(w-181)/nTabs)) :
            floor(min(34,max(w/2-60,min(w-178,nTabs*30))/nTabs))
        let buttonH:CGFloat=labeledTabs ? 48:28
        var x:CGFloat=labeledTabs ? 9:7
        for service in tabOrder.all {
            let b=tabButton(service)
            b.isHidden = !enabled.contains(service)
            guard let index=enabled.firstIndex(of:service) else {b.indexKey=nil;continue}
            b.minimalTab = !labeledTabs || slot<49
            b.indexKey=index+1
            b.toolTip="\(service.name)   ⌘\(index+1)\n드래그로 탭 순서 변경, 우클릭으로 관리"
            if service.isCustom { b.toolTip=service.name+"   ⌘"+String(index+1)+"\n"+service.domain+"   직접 입력" }
            b.setAccessibilityLabel("\(service.name)   ⌘\(index+1)")
            b.frame=NSRect(x:x,y:(top-buttonH)/2,width:slot-2,height:buttonH);x+=slot
        }
        choose.frame=NSRect(x:x+1,y:(top-28)/2,width:26,height:28)
        pin.frame=NSRect(x:w-66,y:(top-28)/2,width:28,height:28)
        dismiss.frame=NSRect(x:w-35,y:(top-28)/2,width:28,height:28)
        let begin=choose.frame.maxX+1
        grip.frame=NSRect(x:begin,y:0,width:max(0,pin.frame.minX-begin),height:top)
        grip.centerPosition=w/2 < begin+30 ? grip.bounds.midX:w/2-begin
        grip.needsDisplay=true
        webArea.isHidden=compact
        webArea.frame=NSRect(x:0,y:foot+extra,width:w,height:max(0,divider.frame.minY-foot-extra))
        if compact{return}
        let count=list.count
        let cols=count==4 && w<1690 ? 2 :
            (count>=7 && w>=1536 && count<=8 ? 4 : (count>=5 && w<CGFloat(count)*410 ? 3 : count))
        let rows=(count+cols-1)/cols
        let rowH=(webArea.bounds.height+1)/CGFloat(rows)
        for (i,s) in list.enumerated(){
            guard let p=panes[s],p.superview===webArea else{continue}
            let row=i/cols, col=i%cols
            let n=min(cols,count-row*cols)
            let width=(w+1)/CGFloat(n)
            let left=floor(width*CGFloat(col)),right=col==n-1 ? w+1:floor(width*CGFloat(col+1))
            let bottom=floor(rowH*CGFloat(rows-1-row)),top=row==0 ? webArea.bounds.height+1:floor(rowH*CGFloat(rows-row))
            p.frame=NSRect(x:left,y:bottom,width:max(1,right-left-1),height:max(1,top-bottom-1))
            p.comparison=layout != .single
            p.layoutSubtreeIfNeeded()
        }
    }
    @objc func showHelp(){
        if shortcutList.isShown {shortcutList.performClose(nil);return}
        if !barShown {showActions(true)}
        let card=ShortcutCard();card.services=enabled;card.hotKey=hotKey.shortcutLabel
        shortcutList.contentViewController=card;shortcutList.behavior = .transient
        shortcutList.show(relativeTo:shortcuts.bounds,of:shortcuts,preferredEdge:.maxY)
    }
    @objc func pickServices(){
        guard !pendingDraft,!isSheetOpen else{return}
        if picker.isShown {picker.performClose(nil);return}
        let controller=ServicePicker(enabled,order:tabOrder.all,current:selected)
        controller.apply={ [weak self] services,kind,order in
            guard let self else{return}
            picker.performClose(nil)
            let dropped=tabOrder.all.filter{$0.isCustom && !order.contains($0)}
            let save={ [weak self] in self?.configure(services,kind,order:order) }
            if dropped.isEmpty {save();return}
            if dropped.contains(where:{self.panes[$0]?.authPanel != nil || self.panes[$0]?.downloads.isEmpty==false}) {
                flash("로그인과 다운로드가 끝난 후 삭제하세요");return
            }
            let names=dropped.map{$0.name}.joined(separator:", ")
            confirm("등록한 사이트를 삭제할까요?",names+" 탭이 닫히며 미전송 입력은 사라집니다. 계정과 Mac에 저장된 웹 데이터는 지우지 않습니다.","삭제"){save()}
        }
        picker.contentViewController=controller;picker.behavior = .transient
        picker.show(relativeTo:choose.bounds,of:choose,preferredEdge:.minY)
    }
    func configure(_ values:[Service],_ type:Presentation,order:[Service]?=nil,recordHide:Bool=true) {
        guard !values.isEmpty,!isSheetOpen,!pendingDraft else{return}
        guard Set(values).count<=Service.maxVisible else {flash("한 번에 최대 9개를 표시합니다");return}
        let target=TabOrder(order:order ?? tabOrder.all,showing:values)
        guard Set(values)==target.visible else{return}
        let deleted=tabOrder.all.filter{!target.all.contains($0)}
        let newlyAdded=target.shown.first{!tabOrder.all.contains($0) && $0.isCustom}
        let kind:Presentation=target.shown.count>1 ? type:.single
        let removing=enabled.filter{!target.visible.contains($0) && !deleted.contains($0)}
        if !removing.isEmpty && recordHide {
            hiddenHistory.append((enabled,selected,layout))
            if hiddenHistory.count>12 {hiddenHistory.removeFirst()}
        }
        let sameSet=tabOrder.visible==target.visible
        let oldKey=frameKey
        if compact && kind != layout {smallToggle()}
        saveFrame()
        for s in deleted {
            panes.removeValue(forKey:s)?.releaseResources()
            profiles.detach(s)
            hiddenHistory.removeAll{$0.shown.contains(s)}
        }
        selected=newlyAdded ?? tabOrder.neighbor(for:selected,after:target.shown)
        if quickEditor?.destination != selected {closeQuickEditor()}
        tabOrder=target
        syncTabButtons()
        layout=kind
        hiddenHistory.removeAll{Set($0.shown).isSubset(of:target.visible)}
        persistTabs()
        if !compact && oldKey != frameKey {restoreFrame()}
        if sameSet && oldKey==frameKey && present {arrange();refresh();return}
        let typing=panel.firstResponder===strip.entry && !strip.isHidden
        if !present {show()} else {render(focus:!typing)}
        if !removing.isEmpty && !testing {flash("탭을 숨겼습니다.  ⇧⌘T로 복원")}
    }
    func pane(_ s:Service)->WebPane{
        if let p=panes[s] {return p}
        let p=WebPane(s,store:profiles.store(for:s))
        panes[s]=p
        p.backgroundDrag.isEnabled=dragBackground
        p.onChange={[weak self] in self?.updateNotice()}
        p.notify={[weak self] note in self?.flash(note)}
        if !testing {p.home()}
        return p
    }
    func profileMenu()->NSMenu {
        let m=NSMenu()
        for mode in LoginMode.allCases {
            let entry=m.addItem(withTitle:mode.label,action:#selector(selectProfile(_:)),keyEquivalent:"")
            entry.target=self;entry.representedObject=mode.rawValue
            entry.state=profiles.mode==mode ? .on:.off
        }
        return m
    }
    private var canSwitchProfile:Bool {
        !pendingDraft && !hasLogin && !panes.values.contains{!$0.downloads.isEmpty}
    }
    @objc func selectProfile(_ item:NSMenuItem){
        guard let key=item.representedObject as? String,let mode=LoginMode(rawValue:key),
              mode != profiles.mode,!isSheetOpen else{return}
        guard canSwitchProfile else {flash("로그인과 다운로드, 전송을 마친 뒤 변경하세요");return}
        let affected=tabOrder.all.filter{mode.owner($0) != profiles.mode.owner($0) && panes[$0] != nil}
        let intro:String
        switch mode {
        case .shared:intro="제공된 탭은 기존 ChatGPT 프로필을 공유합니다. 직접 등록한 사이트는 항상 개별 프로필을 씁니다."
        case .separateGenA:intro="GenA만 기존 개별 프로필을 사용합니다. 나머지 기본 탭은 ChatGPT 프로필을 공유합니다. 직접 추가한 사이트는 항상 분리됩니다."
        case .isolated:intro="각 서비스에서 원래 개별 프로필을 사용합니다."
        }
        let change=affected.isEmpty ? "" : "\n\n다시 열리는 탭은 "+affected.map{$0.name}.joined(separator:", ")+"입니다. 전송하지 않은 입력은 사라질 수 있습니다."
        confirm(mode.label+"로 변경할까요?",intro+" 저장된 웹 데이터는 삭제하거나 병합하지 않습니다."+change,"변경"){ [weak self] in
            self?.applyProfile(mode)
        }
    }
    func applyProfile(_ mode:LoginMode){
        guard mode != profiles.mode, canSwitchProfile else{return}
        closeQuickEditor()
        let previous=profiles.mode
        profiles.mode=mode
        if !testing {defaults.set(mode.rawValue,forKey:LoginMode.setting)}
        for s in tabOrder.all where mode.owner(s) != previous.owner(s) {
            if let p=panes.removeValue(forKey:s) {p.releaseResources()}
        }
        // A draft aimed at one profile must not silently apply to another account.
        strip.selection.removeAll()
        strip.resetResults()
        strip.updateTargets()
        if !compact {strip.isHidden=true}
        render()
        flash("로그인 프로필  "+mode.label)
    }
    func render(focus:Bool=true){
        guard !switching else{return}
        switching=true;defer{switching=false}
        let visible=present && !compact ? list : []
        for (s,p) in panes where !visible.contains(s) && p.superview != nil {
            p.idleSince=Date();p.authPanel?.orderOut(nil);p.removeFromSuperview()
        }
        for s in visible {
            let p=pane(s)
            if p.superview == nil {
                webArea.addSubview(p)
                if !testing && s==selected {p.authPanel?.orderFront(nil)}
            }
        }
        arrange();refresh();schedulePrune()
        if focus && present && !compact {focusWeb()}
    }
    func focusWeb(){
        guard let p=focused, p.superview != nil else{return}
        panel.makeFirstResponder(p.web)
        if p.authPanel==nil {p.focusInput()}
    }
    func refresh(){
        for s in tabOrder.all {
            let tab=tabButton(s)
            tab.isChosen=s==selected
            tab.setAccessibilityValue(s==selected ? "선택됨":"")
            if let p=panes[s]{p.active=s==selected;p.update()}
        }
        pin.isChosen=pinned;pin.tone = Theme.accent;pin.glyph=pinned ? "pin.fill":"pin"
        pin.toolTip=pinned ? "항상 위에 표시 해제  ⌘⇧P":"항상 위에 표시  ⌘⇧P"
        pin.setAccessibilityLabel(pin.toolTip!)
        compare.isChosen=layout != .single;compare.tone = Theme.accent
        compare.caption=layout == .single ? "나란히":"한 화면"
        compare.glyph=layout == .single ? "rectangle.split.2x1":"rectangle"
        compare.toolTip=layout == .single ? "선택한 서비스 나란히 보기  ⌘⇧D":"선택한 서비스만 보기  ⌘⇧D"
        draftButton.isChosen = !sharedEditor.isHidden;draftButton.tone = Theme.accent
        quickButton.isEnabled=selected.canDraft
        quickButton.isChosen=quickEditor != nil;quickButton.tone=Theme.accent
        quickButton.toolTip=selected.canDraft ? selected.name+" 빠른 입력  ⌘L":"직접 추가한 탭은 사이트에서 입력하세요"
        newButton.toolTip="\(selected.name) 새 채팅   ⌘N"
        sharedEditor.setRecipients(list)
        updateNotice()
    }
    func updateNotice(){
        guard !reporting else{return}
        let s=focused?.subtitle ?? selected.domain
        notice.textColor = focused?.mode=="blocked" ? .systemOrange:.secondaryLabelColor
        notice.stringValue=compact ? "빠른 초안  /  ⌘⇧M으로 펼치기":selected.name+"   /   "+s
        notice.toolTip=notice.stringValue
    }
    func flash(_ label:String){
        delay?.cancel();reporting=true
        toastText.stringValue=label;toast.toolTip=label;toast.isHidden=false;positionActions()
        let block=DispatchWorkItem{[weak self] in self?.reporting=false;self?.toast.isHidden=true;self?.updateNotice()}
        delay=block;DispatchQueue.main.asyncAfter(deadline:.now()+4.5,execute:block)
    }
    func track(_ e:NSEvent){
        if e.type == .mouseMoved {
            handlePointer(root.convert(e.locationInWindow,from:nil))
        } else if e.type == .leftMouseDown || e.type == .rightMouseDown {
            // The action bar floats above a WebPane. Only the view hit by the click may take focus.
            guard let hit=root.hitTest(e.locationInWindow), hit.isDescendant(of:webArea) else{return}
            for (s,p) in panes where p.superview != nil && p.bounds.contains(p.convert(e.locationInWindow,from:nil)) {
                p.used=true
                if selected != s && !pendingDraft {
                    let changed=quickEditor != nil
                    closeQuickEditor()
                    selected=s
                    if changed {arrange()}
                    refresh();saveChoice()
                }
                break
            }
        } else if e.type == .keyDown && !e.modifierFlags.contains(.command) {focused?.used=true}
    }
    func saveChoice(){if !testing{defaults.set(selected.rawValue,forKey:"lastService")}}
    func select(_ s:Service) {
        guard !isSheetOpen,!pendingDraft else{return}
        guard enabled.contains(s) else{return}
        if selected != s {closeQuickEditor()}
        selected=s;saveChoice()
        if !present {show()} else if quickEditor != nil {panel.makeFirstResponder(strip.entry)} else {render()}
        if compact {panel.makeFirstResponder(strip.entry)}
    }
    func setLayout(_ type:Presentation){
        guard !isSheetOpen,!pendingDraft else{return}
        if type == .comparison && enabled.count==1 {pickServices();return}
        if compact{smallToggle()}
        closeQuickEditor()
        saveFrame()
        layout=type;restoreFrame()
        strip.isHidden=true
        if !present {show()}else{render()}
    }
    @objc func switchView(){setLayout(layout == .single ? .comparison:.single)}
    @objc func togglePin(){
        pinned.toggle();panel.level=pinned ? .floating:.normal
        if !testing{defaults.set(pinned,forKey:"pinned")}
        refresh();flash(pinned ? "다른 앱 위에 고정했습니다":"고정을 해제했습니다")
    }
    private func connectEditor(_ editor:ComposeStrip){
        editor.send.invoke={[weak self] in self?.dispatchQuestion(send:true)}
        editor.review={[weak self] in self?.requestSend()}
        editor.close.invoke={[weak self] in self?.dismissEditor()}
        editor.apply.invoke={[weak self] in self?.distribute()}
    }
    private func closeQuickEditor(){
        guard let editor=quickEditor else{return}
        editor.isHidden=true
        editor.removeFromSuperview()
        quickEditor=nil
    }
    private func dismissEditor(){
        guard !pendingDraft,!isSheetOpen else{return}
        if quickEditor==nil {toggleDraft();return}
        closeQuickEditor()
        arrange();refresh();focusWeb()
    }
    func toggleQuickEditor(){
        guard !pendingDraft,!isSheetOpen else{return}
        if quickEditor != nil {dismissEditor();return}
        guard selected.canDraft else {flash("이 탭은 웹사이트에서 직접 입력하세요");return}
        if compact {smallToggle()}
        let key=DraftKey(service:selected,profile:profiles.mode.owner(selected).storeID)
        let editor:ComposeStrip
        if let saved=quickEditors[key] {editor=saved}
        else {
            editor=ComposeStrip()
            editor.configureDirect(selected)
            connectEditor(editor)
            quickEditors[key]=editor
        }
        sharedEditor.isHidden=true
        quickEditor=editor
        editor.isHidden=false
        root.addSubview(editor,positioned:.below,relativeTo:bottom)
        arrange();refresh()
        panel.makeFirstResponder(editor.entry)
    }
    @objc func toggleDraft(){
        guard !isSheetOpen,!pendingDraft else{return}
        if compact {smallToggle();return}
        closeQuickEditor()
        if strip.isHidden && layout == .single && enabled.count>1 {setLayout(.comparison)}
        strip.isHidden.toggle()
        arrange();refresh()
        if strip.isHidden{focusWeb()}else{panel.makeFirstResponder(strip.entry)}
    }
    @objc func smallToggle(){
        toast.isHidden=true
        guard !isSheetOpen,!hasLogin,!pendingDraft else{return}
        if !compact {
            closeQuickEditor()
            saveFrame();expandedFrame=panel.frame;compact=true;strip.isHidden=false
            var f=panel.frame;f.origin.y=f.maxY-quickHeight;f.size.height=quickHeight
            render(focus:false);fit(f,on:safeArea)
            panel.makeFirstResponder(strip.entry)
        } else {
            compact=false
            var f=expandedFrame ?? panel.frame
            f.origin.x=panel.frame.minX;f.origin.y=panel.frame.maxY-f.height;f.size.width=panel.frame.width
            strip.isHidden=strip.entry.string.isEmpty
            fit(f,on:safeArea);render()
        }
    }
    @objc func toggle(){if present {hide()} else {show()}}
    func show(){
        if let front=NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier{lastFront=front}
        let s=safeArea
        var f=panel.frame
        if !s.contains(NSPoint(x:f.midX,y:f.midY)) {f.origin=NSPoint(x:s.midX-f.width/2,y:s.midY-f.height/2)}
        fit(f,on:s);present=true;render(focus:false)
        if testing { panel.orderBack(nil) }
        else {
            NSApp.activate(ignoringOtherApps:true);panel.makeKeyAndOrderFront(nil)
            panel.orderFrontRegardless()
        }
        if let popup=list.compactMap({panes[$0]?.authPanel}).first {popup.makeKeyAndOrderFront(nil)}
        else if compact || quickEditor != nil || (restoreEditorFocus && !strip.isHidden) {panel.makeFirstResponder(strip.entry)}
        else {focusWeb()}
        checkEdgePointer()
    }
    @objc func hide(){
        guard !isSheetOpen else{return}
        saveFrame()
        restoreEditorFocus = !strip.isHidden && panel.firstResponder===strip.entry
        showNumbers(false);grip.hint=""
        showActions(false)
        if picker.isShown {picker.performClose(nil)}
        if shortcutList.isShown {shortcutList.performClose(nil)}
        let previous=NSApp.isActive
        for p in panes.values {p.authPanel?.orderOut(nil)}
        panel.orderOut(nil);present=false;render(focus:false)
        if !testing,previous,let front=lastFront,!front.isTerminated {front.activate(options:[])}
    }
    @objc func newChat(){
        guard !pendingDraft else{return}
        if compact {smallToggle()}
        guard let p=focused,!isSheetOpen else{return}
        let chosen=selected
        p.state{ [weak self,weak p] state in
            guard let self,let p,self.selected==chosen,self.focused===p,self.present else{return}
            let action={ [weak self,weak p] in p?.home();self?.focusWeb() }
            if ["busy","draft"].contains(state) || p.authPanel != nil || (p.used && state != "empty"){
                self.confirm("새 채팅을 열까요?", "현재 \(chosen.name) 창의 입력 내용이나 진행 중인 작업을 잃을 수 있습니다.", "새 채팅",action)
            }else{action()}
        }
    }
    func confirm(_ title:String,_ description:String,_ label:String,_ run:@escaping()->Void){
        guard !isSheetOpen else{return}
        let a=NSAlert();a.messageText=title;a.informativeText=description
        a.addButton(withTitle:label);a.addButton(withTitle:"취소")
        a.beginSheetModal(for:panel){response in if response == .alertFirstButtonReturn{run()}}
    }
    func distribute(){dispatchQuestion(send:false)}
    func requestSend(){
        guard !pendingDraft,!isSheetOpen,present,!strip.isHidden else{return}
        guard !strip.entry.hasMarkedText() else{return}
        let text=strip.entry.string
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{flash("질문을 먼저 입력해 주세요");return}
        if compact {smallToggle()}
        let targets=strip.targets.filter{$0.canSend}
        guard !targets.isEmpty else {flash("전송할 채팅 서비스를 선택하세요");return}
        let names=targets.map{$0.name}.joined(separator:", ")
        let preview=String(text.prefix(180))+(text.count>180 ? "…":"")
        let extra=strip.targets.contains{!$0.canSend} ? " 초안 전용 서비스는 전송하지 않습니다.":""
        let prompt=NSAlert()
        prompt.messageText="\(names)에 보낼까요?"
        prompt.informativeText="현재 열린 대화의 빈 입력란에만 보냅니다."+extra+"\n\n"+preview
        prompt.addButton(withTitle:"\(targets.count)곳에 전송")
        prompt.addButton(withTitle:"취소")
        prompt.beginSheetModal(for:panel){[weak self] answer in
            guard let self,answer == .alertFirstButtonReturn,present,!strip.isHidden,
                  strip.entry.string==text,strip.targets.filter({$0.canSend})==targets else{return}
            self.dispatchQuestion(send:true)
        }
    }
    private func dispatchQuestion(send:Bool){
        guard !pendingDraft,present,!strip.isHidden,!isSheetOpen else{return}
        guard !strip.entry.hasMarkedText() else{return}
        let text=strip.entry.string
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{flash("질문을 먼저 입력해 주세요");return}
        if compact{smallToggle()}
        let targets=strip.targets.filter{list.contains($0) && (send ? $0.canSend : $0.canDraft)}
        guard !targets.isEmpty else{flash("대상을 선택하세요");return}
        guard strip.destination == nil || (strip.destination==selected && targets==[selected]) else{return}
        let sentGeneration=strip.entry.generation
        let sendingStrip=strip
        pendingDraft=true;strip.busy=true
        if send && panel.firstResponder===strip.entry {
            // Replacing this selection starts a new draft even before the sites finish.
            strip.entry.selectAll(nil)
        }
        let op=UUID();operation=op
        strip.resetResults()
        var results:[Service:String]=[:]
        let captions=["filled":"초안 입력","clicked":"전송 버튼 클릭","draft":"기존 초안 유지","busy":"로그인 또는 응답 대기","missing":"입력창 확인","unsupported":"화면 확인","blocked":"모드 또는 첨부 확인","review":"직접 검토","manual":"수동 전송","unknown":"결과 확인 필요"]
        let finish:()->Void={ [weak self] in
            guard let self,self.operation==op,self.pendingDraft else{return}
            self.deadline?.cancel(); self.deadline=nil
            self.pendingDraft=false;sendingStrip.busy=false
            let success=targets.filter{ results[$0] == (send ? "clicked":"filled") }
            let label=send ? "전송 요청":"초안 입력"
            let doneCount="\(label) \(success.count)/\(targets.count)"
            guard self.strip === sendingStrip, sendingStrip.entry.generation == sentGeneration,
                  !sendingStrip.entry.hasMarkedText(), sendingStrip.entry.string == text else {
                let failed=targets.filter{!success.contains($0)}.map{$0.shortName}
                let note=failed.isEmpty ? "" : "   "+failed.joined(separator:", ")+" 확인 필요"
                self.flash("이전 질문 "+doneCount+note)
                return
            }
            let summary=targets.map{$0.name+" "+(captions[results[$0] ?? "unknown"] ?? "입력 확인")}.joined(separator:", ")
            for s in targets {
                guard let button=self.strip.toggles.first(where:{$0.provider==s}) else{continue}
                button.result=results[s] ?? "unknown"
                button.toolTip=s.name+"  "+(captions[results[s] ?? "unknown"] ?? "확인 필요")
            }
            self.strip.detail.toolTip=summary
            self.strip.detail.stringValue=doneCount
            if success.count==targets.count {
                self.strip.entry.string="";self.strip.entry.undoManager?.removeAllActions()
                self.strip.entry.needsDisplay=true
            } else {
                // Do not repeat any click already attempted or whose result is unknown.
                if send && sendingStrip.destination==nil {
                    self.strip.selection=Set(targets.filter{["busy","draft","missing","blocked","unsupported"].contains(results[$0] ?? "")})
                    self.strip.updateTargets()
                }
                let failed=targets.filter{!success.contains($0)}
                let summaryReason=failed.count==1 ? (captions[results[failed[0]] ?? "unknown"] ?? "확인 필요") : "확인 필요"
                self.strip.detail.stringValue=doneCount+"   "+failed.map{$0.shortName}.joined(separator:", ")+" "+summaryReason
                self.strip.detail.toolTip=summary
            }
        }
        let work=DispatchWorkItem(block:finish)
        deadline=work;DispatchQueue.main.asyncAfter(deadline:.now()+8,execute:work)
        for s in targets {
            let callback:(String)->Void={ [weak self] result in
                guard let self,self.operation==op,self.pendingDraft else{return}
                results[s]=result
                if results.count==targets.count{finish()}
            }
            guard let p=panes[s],p.window===panel else{callback("missing");continue}
            if send {p.send(text,done:callback)} else {p.put(text,done:callback)}
        }
    }
    // Unload only untouched, detached start pages. Never discard an edited or streaming conversation by timer.
    func schedulePrune(){
        idle?.invalidate()
        guard defaults.bool(forKey:"saveEnergy") && panes.values.contains(where:{$0.superview==nil && !$0.used}) else{return}
        idle=Timer.scheduledTimer(withTimeInterval:480,repeats:false){[weak self] _ in self?.prune(force:false)}
        idle?.tolerance=45
    }
    func prune(force:Bool){
        guard defaults.bool(forKey:"saveEnergy") else{return}
        let candidates=panes.filter { _,p in p.superview==nil && !p.used && p.downloads.isEmpty && !p.web.isLoading && p.authPanel==nil &&
            p.service.isHome(p.web.url) && (force || Date().timeIntervalSince(p.idleSince)>=475)}
        for (s,p) in candidates {
            p.state { [weak self,weak p] state in
                guard let self,let p,self.panes[s]===p,!p.used,p.superview==nil,p.authPanel==nil,
                      p.service.isHome(p.web.url),state=="empty" else{return}
                p.releaseResources();self.panes[s]=nil
            }
        }
    }
    enum Action:Int {
        case show,create,compare,solo,choose,compose,pin,collapse
        case reload,back,forward,zoomIn,zoomOut,zoomDefault,power,release,reset,reconnect,quit
        case first,second,third,fourth,fifth,sixth,seventh,eighth,ninth,help,unhide,labels,headerOpacity,barPin,backgroundDrag,quickInput,checkTiming
    }
    @objc func runItem(_ sender:NSMenuItem){
        guard let act=Action(rawValue:sender.tag) else{return}
        perform(act)
    }
    func perform(_ a:Action){
        if pendingDraft && a != .show {return}
        if a != .quit && a != .show && !present {show()}
        switch a {
        case .show:toggle()
        case .create:newChat()
        case .help:showHelp()
        case .unhide:unhide()
        case .labels:toggleLabels()
        case .headerOpacity:toggleHeaderOpacity()
        case .barPin:toggleBarPin()
        case .backgroundDrag:
            dragBackground.toggle()
            for pane in panes.values {pane.backgroundDrag.isEnabled=dragBackground}
            if !testing {defaults.set(!dragBackground,forKey:"disableBackgroundDrag")}
        case .first,.second,.third,.fourth,.fifth,.sixth,.seventh,.eighth,.ninth:
            let index=a.rawValue-Action.first.rawValue
            if enabled.indices.contains(index){select(enabled[index])}
        case .compare:setLayout(.comparison)
        case .solo:setLayout(.single)
        case .choose:pickServices()
        case .compose:toggleDraft()
        case .quickInput:toggleQuickEditor()
        case .checkTiming:checkChatTiming()
        case .collapse:smallToggle()
        case .pin:togglePin()
        case .reload:focused?.reload()
        case .back:if focused?.web.canGoBack==true{focused?.web.goBack()}
        case .forward:if focused?.web.canGoForward==true{focused?.web.goForward()}
        case .zoomIn:if let p=focused{p.setZoom(p.web.pageZoom+0.1)}
        case .zoomOut:if let p=focused{p.setZoom(p.web.pageZoom-0.1)}
        case .zoomDefault:focused?.setZoom(1)
        case .power:defaults.set(!defaults.bool(forKey:"saveEnergy"),forKey:"saveEnergy");schedulePrune()
        case .release:
            let targets=panes.filter{$0.value.superview==nil && $0.key != selected && $0.value.authPanel==nil && $0.value.downloads.isEmpty}
            guard !targets.isEmpty else{flash("정리할 백그라운드 탭이 없습니다");return}
            confirm("백그라운드 탭 닫기",targets.keys.map{$0.name}.sorted().joined(separator:", ")+"의 미전송 초안과 복원되지 않은 대화가 사라질 수 있습니다. 로그인 데이터는 유지됩니다.","탭 닫기"){[weak self] in
                for (s,p) in targets where p.superview==nil && self?.panes[s]===p {p.releaseResources();self?.panes[s]=nil}
            }
        case .reset:
            let s=safeArea
            var f=panel.frame;f.origin=NSPoint(x:s.midX-f.width/2,y:s.midY-f.height/2)
            fit(f,on:s)
        case .reconnect:connectKey()
        case .quit:NSApp.terminate(nil)
        }
    }
    private static let physical:[UInt16:String]=[1:"s",2:"d",12:"q",13:"w",14:"e",15:"r",17:"t",37:"l",31:"o",35:"p",45:"n",46:"m"]
    private static let command:[String:Action]=["1":.first,"2":.second,"3":.third,"4":.fourth,"5":.fifth,"6":.sixth,"7":.seventh,"8":.eighth,"9":.ninth,"l":.quickInput,"/":.help,"n":.create,"w":.show,"r":.reload,"q":.quit,"[":.back,"]":.forward,"=":.zoomIn,"-":.zoomOut,"0":.zoomDefault]
    private static let shifted:[String:Action]=["t":.unhide,"s":.choose,"p":.pin,"e":.compose,"m":.collapse,"+":.zoomIn]
    func route(_ e:NSEvent)->Bool{
        let flags=e.modifierFlags.intersection([.command,.shift,.option,.control])
        // Plain letters and composition events require no shortcut lookup.
        guard e.keyCode==53 || flags.contains(.command) || flags.contains(.control) ||
              (flags == .option && !strip.isHidden) else{return false}
        guard !isSheetOpen else{return false}
        if flags.isEmpty && e.keyCode==53 && !strip.isHidden && panel.firstResponder===strip.entry && !strip.entry.hasMarkedText(){dismissEditor();return true}
        if (flags == .command || flags == [.command,.shift]), [36,76].contains(e.keyCode),
           !strip.isHidden,panel.firstResponder===strip.entry,!strip.entry.hasMarkedText(){
            return strip.entry.handle(e)
        }
        if flags == .option && quickEditor==nil && !strip.isHidden && panel.firstResponder===strip.entry && !strip.entry.hasMarkedText(),
           let index=[18,19,20,21,23,22,26,28,25].firstIndex(of:Int(e.keyCode)),list.indices.contains(index) {
            if !e.isARepeat {strip.toggle(list[index])}
            return true
        }
        if flags == [.command,.control,.shift] && (e.keyCode==123 || e.keyCode==124) {
            if !e.isARepeat {stepTab(selected,e.keyCode==123 ? -1:1)}
            return true
        }
        if flags == [.control,.shift] && e.keyCode==48 {
            select(enabled[((enabled.firstIndex(of:selected) ?? 0)+enabled.count-1)%enabled.count]);return true
        }
        if flags == [.control] && e.keyCode==48 {
            select(enabled[((enabled.firstIndex(of:selected) ?? 0)+1)%enabled.count]);return true
        }
        guard flags == .command || flags == [.command,.shift] else{return false}
        let literal=e.charactersIgnoringModifiers?.lowercased() ?? ""
        // On a Korean keyboard the physical shortcut key may arrive as a Hangul jamo.
        let key=literal.unicodeScalars.contains(where:{$0.value>127}) ? Self.physical[e.keyCode] ?? literal : literal
        if flags == [.command,.shift],key=="d" {if !e.isARepeat {switchView()};return true}
        if let act=(flags == .command ? Self.command[key] : Self.shifted[key]) {
            if !e.isARepeat {perform(act)}
            return true
        }
        return false
    }
    func add(_ menu:NSMenu,_ title:String,_ a:Action,_ key:String="",shift:Bool=false,checked:Bool=false){
        let item=menu.addItem(withTitle:title,action:#selector(runItem(_:)),keyEquivalent:key)
        item.target=self;item.tag=a.rawValue;item.keyEquivalentModifierMask=shift ? [.shift,.command] : .command
        item.state=checked ? .on:.off
    }
    func setupMenu(){
        let m=NSMenu()
        let first=NSMenu(title:"Mandoo Chat")
        m.addItem(withTitle:"Mandoo Chat",action:nil,keyEquivalent:"").submenu=first
        add(first,"새 채팅",.create,"n");add(first,"창 숨기기",.show,"w");add(first,"새로고침",.reload,"r");add(first,"Mandoo Chat 종료",.quit,"q")
        let edit=NSMenu(title:"편집")
        m.addItem(withTitle:"편집",action:nil,keyEquivalent:"").submenu=edit
        for (title,sel,k) in [("실행 취소","undo:","z"),("오려두기","cut:","x"),("복사","copy:","c"),("붙여넣기","paste:","v"),("모두 선택","selectAll:","a")]{
            edit.addItem(withTitle:title,action:NSSelectorFromString(sel),keyEquivalent:k)
        }
        edit.addItem(withTitle:"다시 실행",action:NSSelectorFromString("redo:"),keyEquivalent:"z").keyEquivalentModifierMask=[.shift,.command]
        NSApp.mainMenu=m
    }
    @objc func tray(_ sender:NSStatusBarButton){
        if NSApp.currentEvent?.type == .rightMouseUp {menu(sender)} else {toggle()}
    }
    func menu(_ sender:NSButton){
        let m=NSMenu()
        m.addItem(withTitle:"Mandoo Chat   "+hotKey.shortcutLabel,action:nil,keyEquivalent:"")
        add(m,present ? "창 숨기기":"창 열기",.show)
        add(m,"\(selected.name) 새 채팅",.create,"n")
        m.addItem(.separator())
        for (i,s) in enabled.enumerated(){
            add(m,s.name,Action(rawValue:Action.first.rawValue+i)!,String(i+1),checked:s==selected)
        }
        add(m,"탭 관리…",.choose,"s",shift:true)
        add(m,"탭 이름과 단축키 항상 표시",.labels,checked:labeledTabs)
        add(m,"상단 바 반투명 효과",.headerOpacity,checked:translucentHeader)
        add(m,"하단 도구 막대 항상 표시",.barPin,checked:barPinned)
        add(m,"채팅 여백 드래그로 창 이동",.backgroundDrag,checked:dragBackground)
        if !hiddenHistory.isEmpty {add(m,"방금 숨긴 탭 복원",.unhide,"t",shift:true)}
        add(m,"선택한 서비스 나란히 보기",.compare,"d",shift:true,checked:layout == .comparison)
        add(m,"한 서비스만 보기",.solo,checked:layout == .single)
        add(m,compact ? "대화 펼치기":"빠른 초안으로 접기",.collapse,"m",shift:true)
        if selected.canDraft {add(m,selected.name+" 빠른 입력",.quickInput,"l",checked:quickEditor != nil)}
        add(m,"공통 질문 편집기",.compose,"e",shift:true,checked:!sharedEditor.isHidden)
        add(m,"다른 창 위에 고정",.pin,"p",shift:true,checked:pinned)
        m.addItem(.separator())
        add(m,"이전 페이지",.back,"[");add(m,"다음 페이지",.forward,"]");add(m,"새로고침",.reload,"r")
        let z=NSMenu()
        m.addItem(withTitle:"페이지 크기  \(Int(((focused?.web.pageZoom ?? 1)*100).rounded()))%",action:nil,keyEquivalent:"").submenu=z
        add(z,"확대",.zoomIn,"=");add(z,"축소",.zoomOut,"-");add(z,"실제 크기",.zoomDefault,"0")
        m.addItem(.separator())
        m.addItem(withTitle:"로그인 프로필",action:nil,keyEquivalent:"").submenu=profileMenu()
        add(m,"빈 탭 자동 정리",.power,checked:defaults.bool(forKey:"saveEnergy"))
        add(m,"백그라운드 탭 닫기…",.release)
        if selected == .chatGPT && !compact {
            let timing=NSMenu()
            m.addItem(withTitle:"ChatGPT 입력 지연 확인",action:nil,keyEquivalent:"").submenu=timing
            if let timingResult {timing.addItem(withTitle:timingResult,action:nil,keyEquivalent:"")}
            timing.addItem(withTitle:"내용 수집 없이 처리 시간만 확인합니다",action:nil,keyEquivalent:"")
            if timingInProgress {timing.addItem(withTitle:"측정 중…",action:nil,keyEquivalent:"")}
            else {add(timing,"15초 측정 시작",.checkTiming)}
        }
        add(m,"현재 화면 가운데로",.reset)
        add(m,"단축키 보기",.help,"/")
        if hotKey.shortcutLabel != "⌃⌥⌘Space" {add(m,"단축키 다시 연결",.reconnect)}
        m.addItem(.separator());add(m,"Mandoo Chat 종료",.quit,"q")
        barMenuOpen=true
        m.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.height),in:sender)
        barMenuOpen=false
        if present {checkEdgePointer()}
    }
}
let application=NSApplication.shared
application.setActivationPolicy(.accessory)
let mandoo=Mandoo()
application.delegate=mandoo
application.run()
