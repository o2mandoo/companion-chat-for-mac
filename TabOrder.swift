import AppKit

/// Keep one complete ordering. Hidden entries retain their slots across visible-only moves.
struct TabOrder: Equatable {
    var all:[Service]
    var visible:Set<Service>
    var shown:[Service] { all.filter(visible.contains) }

    init(order:[Service]=Service.allCases, showing:[Service]=Service.allCases) {
        var seen=Set<Service>()
        all=(order + Service.allCases).filter{seen.insert($0).inserted}
        visible=showing.isEmpty ? Set(all):Set(showing)
    }
    init(defaults:UserDefaults){
        let stored=(defaults.array(forKey:"enabledServices") as? [Int])?.compactMap(Service.init(rawValue:)) ?? []
        let all=(defaults.array(forKey:"serviceOrder") as? [Int])?.compactMap(Service.init(rawValue:)) ?? Service.allCases
        self.init(order:all,showing:stored)
        if !defaults.bool(forKey:"offeredGenA"){visible.insert(.gena)}
    }
    func save(_ defaults:UserDefaults){
        defaults.set(all.map{$0.rawValue},forKey:"serviceOrder")
        defaults.set(shown.map{$0.rawValue},forKey:"enabledServices")
        defaults.set(true,forKey:"offeredGenA")
    }
    @discardableResult
    mutating func move(_ s:Service,to target:Int)->Bool{
        var items=shown
        guard let old=items.firstIndex(of:s),items.indices.contains(target),old != target else{return false}
        items.insert(items.remove(at:old),at:target)
        var i=items.makeIterator()
        all=all.map{visible.contains($0) ? i.next()!:$0}
        return true
    }
    func neighbor(for s:Service,after next:[Service])->Service{
        if next.contains(s){return s}
        let at=all.firstIndex(of:s) ?? 0
        return all.dropFirst(at).first(where:next.contains) ?? all.prefix(at).last(where:next.contains) ?? next.first ?? .chatGPT
    }
}

extension Mandoo {
    func connectTab(_ tab:MandooButton,_ service:Service){
        tab.hoverHint={ [weak self,weak tab] on in
            guard let self, let n=tab?.indexKey,!self.labeledTabs else{return}
            let hint=service.name+"  ⌘"+String(n)
            if on {self.grip.hint=hint}
            else if self.grip.hint==hint {self.grip.hint=""}
        }
        tab.trackMovement={ [weak self] x,done in self?.drag(service,to:x,finished:done) }
        tab.contextItems={ [weak self] in self?.tabMenu(service) }
    }
    func persistTabs(){
        if !testing {tabOrder.save(defaults);saveChoice()}
    }
    func drag(_ s:Service,to x:CGFloat,finished:Bool){
        let clear={ [weak self] in self?.insertionLine.isHidden=true }
        guard !isSheetOpen,!pendingDraft,let old=enabled.firstIndex(of:s),x.isFinite,
              let first=enabled.first,let last=enabled.last else{clear();return}
        let firstFrame=tabs[first.rawValue].frame
        let lastFrame=tabs[last.rawValue].frame
        guard x>=firstFrame.minX-7,x<=lastFrame.maxX+19 else{clear();return}
        let slot=firstFrame.width+2
        let to=min(enabled.count-1,max(0,Int(floor((x-firstFrame.minX+1)/slot))))
        guard old != to else{clear();return}
        if finished {
            clear();moveTab(s,to:to)
        }else{
            let dest=tabs[enabled[to].rawValue].frame
            let mark=old<to ? dest.maxX+1:dest.minX-1
            insertionLine.frame=NSRect(x:mark-1.5,y:dest.minY+3,width:3,height:dest.height-6)
            insertionLine.isHidden=false
        }
    }
    func moveTab(_ s:Service,to target:Int){
        guard !isSheetOpen,!pendingDraft,tabOrder.move(s,to:target) else{return}
        persistTabs()
        // The same WebKit instances and native first responder keep their drafts and scrolling.
        arrange();refresh()
    }
    func stepTab(_ s:Service,_ direction:Int){
        guard let old=enabled.firstIndex(of:s) else{return}
        moveTab(s,to:old+direction)
    }
    func hideTab(_ s:Service,others:Bool=false){
        guard !isSheetOpen,!pendingDraft,enabled.count>1,enabled.contains(s) else{return}
        let next=others ? [s]:enabled.filter{$0 != s}
        configure(next,layout)
    }
    func unhide(){
        guard !isSheetOpen,!pendingDraft,let prior=hiddenHistory.popLast() else{return}
        let vis=Set(enabled).union(prior.shown)
        let toShow=tabOrder.all.filter(vis.contains)
        let bringBack=prior.shown.contains(selected) && !enabled.contains(prior.selected)
        if bringBack {selected=prior.selected}
        configure(toShow,prior.layout,recordHide:false)
    }
    func tabMenu(_ s:Service)->NSMenu {
        let menu=NSMenu()
        menu.autoenablesItems=false
        let index=enabled.firstIndex(of:s) ?? 0
        func action(_ title:String,_ tag:Int,_ allowed:Bool=true,_ key:String=""){
            let i=menu.addItem(withTitle:title,action:#selector(tabCommand(_:)),keyEquivalent:key)
            i.target=self;i.tag=tag;i.representedObject=NSNumber(value:s.rawValue)
            i.isEnabled=allowed && !pendingDraft && !isSheetOpen
            if !key.isEmpty {i.keyEquivalentModifierMask=[.command,.shift]}
        }
        menu.addItem(withTitle:s.name+"    ⌘"+String(index+1),action:nil,keyEquivalent:"").isEnabled=false
        action("왼쪽으로 이동",1,index>0)
        action("오른쪽으로 이동",2,index<enabled.count-1)
        menu.addItem(.separator())
        action("이 탭 숨기기",3,enabled.count>1)
        action("이 탭만 표시",4,enabled.count>1)
        action("모든 탭 표시",5,enabled.count<Service.allCases.count)
        if !hiddenHistory.isEmpty {action("방금 숨긴 탭 복원",6,true,"t")}
        menu.addItem(.separator())
        action("탭 관리…",7,true,"s")
        return menu
    }
    @objc func tabCommand(_ sender:NSMenuItem){
        guard let id=sender.representedObject as? NSNumber,let s=Service(rawValue:id.intValue),
              enabled.contains(s),!isSheetOpen,!pendingDraft else{return}
        switch sender.tag {
        case 1:stepTab(s,-1)
        case 2:stepTab(s,1)
        case 3:hideTab(s)
        case 4:hideTab(s,others:true)
        case 5:configure(tabOrder.all,layout)
        case 6:unhide()
        case 7:pickServices()
        default:break
        }
    }
}
