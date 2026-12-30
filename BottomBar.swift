import AppKit

/// Track the app's own bottom edge, without installing a global mouse monitor
/// or a transparent hit target in front of the website's editor.
final class WorkspaceView: PaintView {
    var onPointer: ((NSPoint?) -> Void)?
    private var region:NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // The transparent test panel receives scripted window events. Physical
        // pointer traffic must not interleave with its hover and exit sequence.
        guard let window, !window.ignoresMouseEvents, region == nil else{return} // inVisibleRect follows all subsequent resizes.
        let area = NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        region=area
    }
    override func mouseMoved(with event:NSEvent) { onPointer?(convert(event.locationInWindow,from:nil)) }
    override func mouseEntered(with event:NSEvent) {
        guard event.trackingArea === region else{return}
        onPointer?(convert(event.locationInWindow,from:nil))
    }
    override func mouseExited(with event:NSEvent) {
        guard event.trackingArea === region else{return}
        onPointer?(nil)
    }
}

extension Mandoo: NSPopoverDelegate {
    var barShown:Bool {barPinned || barRevealed}
    var bottomInset:CGFloat {barPinned ? 43:0}

    func attachEdgeTracking() {
        panel.acceptsMouseMovedEvents = !testing
        shortcutList.delegate=self
        bottom.isHidden = !barShown
        bottom.wantsLayer=true
        bottom.layer?.masksToBounds=true
        let edge=PaintView(Theme.hairline)
        edge.autoresizingMask=[.width,.minYMargin]
        edge.frame=NSRect(x:0,y:max(0,bottom.bounds.height-1),width:bottom.bounds.width,height:1)
        bottom.addSubview(edge)
        bottomEdge=edge
        root.onPointer = {[weak self] point in self?.handlePointer(point)}
    }

    func handlePointer(_ point:NSPoint?) {
        guard present,!barPinned,!barMenuOpen,!shortcutList.isShown,!panel.inLiveResize else{return}
        var below=false
        if let p=point, root.bounds.contains(p) {
            // Keep the editor and its buttons still while the pointer crosses into it.
            let hold:CGFloat = strip.isHidden ? 52 : strip.frame.maxY
            below = p.y < (barRevealed ? hold : 10)
        }
        if below {
            barDismiss?.cancel();barDismiss=nil
            if !barRevealed {showActions(true)}
        } else if barRevealed && barDismiss==nil {
            let task=DispatchWorkItem { [weak self] in
                guard let self else{return}
                self.barDismiss=nil
                guard !self.barMenuOpen,!self.shortcutList.isShown,!self.barPinned else{return}
                self.showActions(false)
            }
            barDismiss=task
            DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:task)
        }
    }
    func showActions(_ show:Bool){
        barDismiss?.cancel();barDismiss=nil
        barRevealed=show
        let animate=show && bottom.isHidden && !testing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        bottom.isHidden = !barShown
        bottom.alphaValue=animate ? 0:1
        positionActions()
        if animate {
            NSAnimationContext.runAnimationGroup{context in
                context.duration=0.12
                self.bottom.animator().alphaValue=1
            }
        }
    }
    func positionActions(){
        let w=root.bounds.width
        guard w>350 else{return}
        bottom.frame=NSRect(x:0,y:0,width:w,height:43)
        bottomEdge?.frame=NSRect(x:0,y:42,width:w,height:1)
        let offset:CGFloat=barShown ? 43:0
        strip.frame=NSRect(x:0,y:offset,width:w,height:compact ? max(0,divider.frame.minY-offset):160)
        let toastW=min(w-32,max(120,toastText.intrinsicContentSize.width+32))
        let y:CGFloat = compact ? offset+46 : (strip.isHidden ? offset:strip.frame.maxY)+10
        toast.frame=NSRect(x:floor((w-toastW)/2),y:y,width:toastW,height:32)
        toastText.frame=NSRect(x:9,y:7,width:toastW-18,height:18)
    }
    func checkEdgePointer(){
        handlePointer(testing ? nil:root.convert(panel.mouseLocationOutsideOfEventStream,from:nil))
    }
    func popoverDidClose(_ notification:Notification){
        if notification.object as? NSPopover === shortcutList {checkEdgePointer()}
    }
    func toggleBarPin(){
        barPinned.toggle()
        if !testing {defaults.set(barPinned,forKey:"alwaysShowActions")}
        showActions(false)
        arrange()
    }
}
