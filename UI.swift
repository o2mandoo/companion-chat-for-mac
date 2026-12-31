import AppKit
import ImageIO
import WebKit

func icon(_ name:String, _ size:CGFloat = 14, weight:NSFont.Weight = .medium) -> NSImage? {
    NSImage(systemSymbolName:name, accessibilityDescription:nil)?.withSymbolConfiguration(
        .init(pointSize:size, weight:weight))
}

func textLabel(_ text:String, _ size:CGFloat=12, _ weight:NSFont.Weight = .regular) -> NSTextField {
    let l=NSTextField(labelWithString:text)
    l.font = .systemFont(ofSize:size,weight:weight)
    l.lineBreakMode = .byTruncatingTail
    l.maximumNumberOfLines=1
    l.textColor = .secondaryLabelColor
    return l
}

class PaintView: NSView {
    var fill:NSColor = .windowBackgroundColor
    init(_ color:NSColor = .windowBackgroundColor) {
        super.init(frame:.zero)
        fill=color
        clipsToBounds=true
    }
    required init?(coder:NSCoder){fatalError()}
    override func draw(_ dirtyRect:NSRect){ fill.setFill();bounds.intersection(dirtyRect).fill() }
}
final class GrabBar:PaintView {
    override var mouseDownCanMoveWindow:Bool { true }
    override func mouseDown(with event:NSEvent) { if event.clickCount == 1 {window?.performDrag(with:event)} }
}

final class MandooWindow: NSPanel {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {true}
    var input: ((NSEvent) -> Void)?
    var keyRoute: ((NSEvent) -> Bool)?
    var showTabKeys: ((Bool)->Void)?
    func isMoveGesture(_ e:NSEvent)->Bool {
        e.type == .leftMouseDown && e.modifierFlags.intersection([.command,.option,.control,.shift]) == .option &&
        e.clickCount==1 && attachedSheet==nil && !inLiveResize && contentView?.bounds.contains(e.locationInWindow)==true
    }
    #if CHECK
    // Exclude real pointer movement from scripted tests in the invisible panel.
    private var scriptedMotion:NSEvent?
    func sendTestMotion(_ event:NSEvent) {
        scriptedMotion=event
        defer {scriptedMotion=nil}
        sendEvent(event)
    }
    #endif
    override func sendEvent(_ event:NSEvent) {
        #if CHECK
        if event.type == .mouseMoved && event !== scriptedMotion {return}
        #endif
        if event.type == .keyDown {
            input?(event)
            super.sendEvent(event)
            return
        }
        if event.type == .flagsChanged {
            showTabKeys?(event.modifierFlags.intersection([.command,.option,.control,.shift]) == .command)
        }
        // Option-drag is handled before dispatch to page content. Normal clicks and text selection are untouched.
        if isMoveGesture(event) {
            NSCursor.closedHand.push()
            defer {NSCursor.pop()}
            performDrag(with:event)
            return
        }
        // ChatWebView reports clicks after the drag recognizer has declined.
        // Moving the window from a different comparison pane must not select it.
        let webPress = event.type == .leftMouseDown && contentView?.hitTest(event.locationInWindow) is ChatWebView
        if !webPress && (event.type == .mouseMoved || event.type == .leftMouseDown || event.type == .rightMouseDown) {input?(event)}
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.type == .keyDown, keyRoute?(event)==true {return true}
        return super.performKeyEquivalent(with:event)
    }
}

/// A large drag target with a small visible handle. It owns no web or keyboard state.
final class WindowGrip:NSView {
    private var tracking:NSTrackingArea?
    var hint="" {didSet{needsDisplay=true}}
    var centerPosition:CGFloat=0 {didSet{needsDisplay=true}}
    var hover=false {didSet{needsDisplay=true}}
    override init(frame:NSRect){
        super.init(frame:frame)
        toolTip="드래그해서 창 이동   ⌥ 키를 누르면 창 안 어디서나 이동"
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("창 이동 손잡이")
    }
    required init?(coder:NSCoder){fatalError()}
    override var mouseDownCanMoveWindow:Bool {false}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func mouseDown(with event:NSEvent) {
        guard event.clickCount==1,let w=window else{return}
        NSCursor.closedHand.push()
        defer{NSCursor.pop()}
        w.performDrag(with:event)
    }
    override func resetCursorRects(){
        super.resetCursorRects()
        addCursorRect(bounds,cursor:.openHand)
    }
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let tracking {removeTrackingArea(tracking)}
        tracking=NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event:NSEvent){hover=true}
    override func mouseExited(with event:NSEvent){hover=false}
    override func draw(_ dirtyRect:NSRect) {
        guard bounds.width>=25 else{return}
        let length=min(bounds.width-14,hover ? 52:42)
        let x=max(length/2+4,min(centerPosition,bounds.width-length/2-4))
        let r=NSRect(x:round(x-length/2),y:round(bounds.midY-2),width:length,height:4)
        (hover ? Theme.accent:NSColor.labelColor.withAlphaComponent(0.33)).setFill()
        NSBezierPath(roundedRect:r,xRadius:2,yRadius:2).fill()
        let content=hover ? "창 이동":hint
        if !content.isEmpty {
            let str=NSAttributedString(string:content,attributes:[.font:NSFont.systemFont(ofSize:11.5,weight:.medium),.foregroundColor:hover ? Theme.accent:NSColor.secondaryLabelColor])
            if bounds.width-r.maxX>str.size().width+12 {
                str.draw(at:NSPoint(x:round(r.maxX+10),y:floor(bounds.midY-str.size().height/2)))
            }
        }
    }
}

enum Theme {
    static let accent = NSColor(name:"MandooAccent") { a in
        a.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ?
        NSColor(srgbRed:0.48,green:0.87,blue:0.78,alpha:1) : NSColor(srgbRed:0,green:0.39,blue:0.34,alpha:1)
    }
    static let primary=NSColor(srgbRed:0.03,green:0.42,blue:0.37,alpha:1)
    static let chrome=NSColor(name:"MandooChrome"){ a in
        a.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ?
        NSColor(srgbRed:0.106,green:0.114,blue:0.13,alpha:1) : NSColor(srgbRed:0.97,green:0.975,blue:0.986,alpha:1)
    }
    static let hairline=NSColor.labelColor.withAlphaComponent(0.105)
}
enum Marks {
    // Optional local artwork is rendered at backing resolution. Clean builds use system symbols.
    static let art:[Service:CGImage]={
        var cache=[Service:CGImage]()
        for service in Service.allCases {
            let name=["chatgpt","grok","gemini","claude","codex","gena"][service.rawValue]
            guard let url=Bundle.main.url(forResource:name,withExtension:"png",subdirectory:"Logos"),
                  let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let original=CGImageSourceCreateImageAtIndex(source,0,nil) else{continue}
            let ink:CGRect
            switch service {
            case .chatGPT:ink=CGRect(x:10,y:9,width:107,height:107)
            case .claude:ink=CGRect(x:11,y:11,width:50,height:50)
            case .codex:ink=CGRect(x:6,y:6,width:92,height:92)
            default:ink=CGRect(x:0,y:0,width:original.width,height:original.height)
            }
            cache[service]=original.cropping(to:ink) ?? original
        }
        return cache
    }()
    static func tinted(_ img:NSImage,_ color:NSColor)->NSImage {
        NSImage(size:img.size,flipped:false){rect in
            img.draw(in:rect)
            color.setFill();rect.fill(using:.sourceAtop)
            return true
        }
    }
    static func draw(_ s:Service, in area:NSRect, flipped:Bool=true, alpha:CGFloat=1){
        if s.website != nil {
            let size=min(area.width,area.height)
            let r=NSRect(x:area.midX-size/2,y:area.midY-size/2,width:size,height:size)
            s.color.withAlphaComponent(alpha*0.20).setFill()
            NSBezierPath(roundedRect:r,xRadius:size*0.28,yRadius:size*0.28).fill()
            let initial=String(s.name.prefix(1)).uppercased() as NSString
            let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:size*0.69,weight:.bold),.foregroundColor:s.color.withAlphaComponent(alpha)]
            let measure=initial.size(withAttributes:attrs)
            initial.draw(at:NSPoint(x:round(r.midX-measure.width/2),y:floor(r.midY-measure.height/2)),withAttributes:attrs)
            return
        }
        guard let img=art[s] else {
            if let symbol=icon(s.symbol,min(16,area.height),weight:.semibold) {
                let factor=min(area.width/symbol.size.width,area.height/symbol.size.height)
                let w=symbol.size.width*factor, h=symbol.size.height*factor
                let target=NSRect(x:(area.midX-w/2).rounded(),y:(area.midY-h/2).rounded(),width:w,height:h)
                tinted(symbol,s.badgeColor).draw(in:target,from:.zero,operation:.sourceOver,
                    fraction:alpha,respectFlipped:flipped,hints:nil)
            }
            return
        }
        guard let graphics=NSGraphicsContext.current else{return}
        let context=graphics.cgContext
        let scale=min(area.width/CGFloat(img.width),area.height/CGFloat(img.height))
        let w=scale*CGFloat(img.width),h=scale*CGFloat(img.height)
        let fit=NSRect(x:area.midX-w/2,y:area.midY-h/2,width:w,height:h)
        let pixels=context.convertToDeviceSpace(fit).standardized
        let snapped=CGRect(x:pixels.minX.rounded(),y:pixels.minY.rounded(),
                           width:pixels.width.rounded(),height:pixels.height.rounded())
        let rect=context.convertToUserSpace(snapped).standardized
        context.saveGState()
        defer {context.restoreGState()}
        context.interpolationQuality = .high
        context.setAlpha(alpha)
        if flipped && graphics.isFlipped {
            context.translateBy(x:0,y:rect.minY+rect.maxY)
            context.scaleBy(x:1,y:-1)
        }
        switch s {
        case .chatGPT,.grok,.claude:
            let dark=NSAppearance.currentDrawing().bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            let ink:NSColor
            if s == .claude {ink=NSColor(srgbRed:0.85,green:0.45,blue:0.32,alpha:1)}
            else {ink=dark ? NSColor(white:0.98,alpha:1):NSColor(white:0.08,alpha:1)}
            context.clip(to:rect,mask:img);context.setFillColor(ink.cgColor);context.fill(rect)
        default:context.draw(img,in:rect)
        }
    }
}
final class BrandIcon:NSView {
    var service:Service = .chatGPT {didSet{needsDisplay=true}}
    override func draw(_ dirtyRect:NSRect){Marks.draw(service,in:bounds.insetBy(dx:2,dy:2),flipped:true)}
}
final class MandooButton:NSButton {
    var caption="" {didSet{needsDisplay=true}}
    var glyph="" {didSet{needsDisplay=true}}
    var tone:NSColor=Theme.accent {didSet{needsDisplay=true}}
    var isChosen=false {didSet{needsDisplay=true}}
    var filled=false {didSet{needsDisplay=true}}
    var keyHint="" {didSet{needsDisplay=true}}
    var provider:Service? {didSet{needsDisplay=true}}
    var indexKey:Int? {didSet{needsDisplay=true}}
    var outlined=false {didSet{needsDisplay=true}}
    var result:String? {didSet{needsDisplay=true}}
    var invoke:(()->Void)?
    var trackMovement:((CGFloat,Bool)->Void)?
    var contextItems:(()->NSMenu?)?
    var minimalTab=false {didSet{needsDisplay=true}}
    var showNumber=false {didSet{needsDisplay=true}}
    var hoverHint:((Bool)->Void)?
    override var mouseDownCanMoveWindow:Bool {false}
    override func menu(for event:NSEvent)->NSMenu? {contextItems?() ?? super.menu(for:event)}
    override func rightMouseDown(with event:NSEvent) {
        guard let context=contextItems?() else {super.rightMouseDown(with:event);return}
        NSMenu.popUpContextMenu(context,with:event,for:self)
    }
    override func mouseDown(with event:NSEvent) {
        guard let trackMovement else {super.mouseDown(with:event);return}
        if event.modifierFlags.contains(.control),let context=contextItems?() {
            NSMenu.popUpContextMenu(context,with:event,for:self);return
        }
        TabDrag.track(self,event:event,onClick:{[weak self] in self?.invoke?()},onMove:trackMovement)
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if trackMovement != nil && !isHidden {addCursorRect(bounds,cursor:.pointingHand)}
    }
    var hover=false
    private var tracking:NSTrackingArea?
    init(_ symbol:String,title:String="",help:String,invoke:(()->Void)?=nil) {
        super.init(frame:.zero)
        self.invoke=invoke;caption=title;glyph=symbol;self.title=""
        isBordered=false;target=self;action=#selector(pressed)
        setButtonType(.momentaryChange);focusRingType = .none
        toolTip=help;setAccessibilityLabel(help)
    }
    required init?(coder:NSCoder){fatalError()}
    @objc private func pressed(){invoke?()}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let tracking {removeTrackingArea(tracking)}
        tracking=NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event:NSEvent){hover=true;hoverHint?(true);needsDisplay=true}
    override func mouseExited(with event:NSEvent){hover=false;hoverHint?(false);needsDisplay=true}
    private func label(_ value:String, size:CGFloat, weight:NSFont.Weight = .medium, color:NSColor)->NSAttributedString {
        NSAttributedString(string:value,attributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color])
    }
    private func paint(_ t:NSAttributedString, x:CGFloat, y:CGFloat){
        t.draw(at:NSPoint(x:round(x),y:floor(y-t.size().height/2)))
    }
    private func key(_ value:String,_ center:CGFloat,_ mid:CGFloat,back:Bool=true) {
        let cap=label(value,size:10.5,weight:.medium,color:filled ? .white.withAlphaComponent(0.9):isChosen ? Theme.accent : .secondaryLabelColor)
        let w=ceil(cap.size().width)+8
        if back {
            (filled ? NSColor.white.withAlphaComponent(0.13) : NSColor.labelColor.withAlphaComponent(isChosen ? 0.065:0.052)).setFill()
            NSBezierPath(roundedRect:NSRect(x:round(center-w/2),y:floor(mid-8),width:w,height:16),xRadius:4,yRadius:4).fill()
        }
        paint(cap,x:center-cap.size().width/2,y:mid)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard bounds.width>4,bounds.height>4 else{return}
        let w=bounds.width,h=bounds.height,mid=h/2
        let shape=NSBezierPath(roundedRect:bounds.insetBy(dx:0.6,dy:0.6),xRadius:9,yRadius:9)
        if filled || isChosen || hover || isHighlighted || outlined {
            let fill:NSColor
            if filled {fill=isEnabled ? Theme.primary : NSColor.secondaryLabelColor}
            else if isChosen {fill=Theme.accent.withAlphaComponent(0.12)}
            else {fill=NSColor.labelColor.withAlphaComponent(hover ? 0.075:0.025)}
            fill.setFill();shape.fill()
            if (isChosen || outlined) && !filled {
                (isChosen ? Theme.accent.withAlphaComponent(0.28):Theme.hairline).setStroke()
                shape.lineWidth=1;shape.stroke()
            }
            if isHighlighted || (hover && filled) {NSColor.labelColor.withAlphaComponent(0.1).setFill();shape.fill()}
        }
        let fg:NSColor = !isEnabled ? .tertiaryLabelColor : filled ? .white : isChosen ? Theme.accent : hover || !caption.isEmpty ? .labelColor : .secondaryLabelColor
        if let s=provider,let index=indexKey {
            let hint="⌘\(index)"
            if minimalTab {
                if showNumber {
                    key(hint,w/2,mid,back:false)
                } else {
                    let side:CGFloat=20
                    Marks.draw(s,in:NSRect(x:round((w-side)/2),y:round(mid-side/2),width:side,height:side),alpha:1)
                }
                return
            }
            let proposed=w<92 ? s.shortName:s.name
            let room=w>=125 ? w-56:w>=85 ? w-32:w-4
            var display=proposed
            while display.count>1 && label(display+(display==proposed ? "":"…"),size:w<76 ? 11:12,weight:.semibold,color:fg).size().width>room {
                display.removeLast()
            }
            let name=label(display+(display==proposed ? "":"…"),size:w<76 ? 11:12,weight:.semibold,color:isChosen ? .labelColor:.labelColor.withAlphaComponent(0.84))
            if w>=125 {
                let total=22+name.size().width+31
                let start=(w-total)/2
                Marks.draw(s,in:NSRect(x:start,y:mid-9,width:18,height:18))
                paint(name,x:start+23,y:mid)
                key(hint,start+total-12,mid)
            } else if w>=85 {
                let start=max(5,round((w-26-name.size().width)/2))
                Marks.draw(s,in:NSRect(x:start,y:mid-10,width:20,height:20))
                paint(name,x:start+26,y:mid-8)
                key(hint,start+37,mid+8,back:false)
            } else {
                Marks.draw(s,in:NSRect(x:w/2-21,y:mid-17,width:16,height:16))
                key(hint,w/2+10,mid-9,back:false)
                paint(name,x:(w-name.size().width)/2,y:mid+9)
            }
            return
        }
        if let s=provider {
            let markSize:CGFloat=14
            let title=label(s.shortName,size:w<64 ? 10:11,weight:.semibold,color:fg)
            let wide=w>=56 && title.size().width+23<=w
            let start=(w-(wide ? title.size().width+19:markSize))/2
            Marks.draw(s,in:NSRect(x:start,y:mid-7,width:markSize,height:markSize),alpha:isChosen ? 1:0.48)
            if wide {paint(title,x:start+19,y:mid)}
            if let result {
                let ok=["clicked","filled"].contains(result)
                (ok ? NSColor.systemGreen:NSColor.systemOrange).setFill()
                NSBezierPath(ovalIn:NSRect(x:w-7,y:3,width:5,height:5)).fill()
            }
            return
        }
        let title=label(caption,size:12,weight:.medium,color:fg)
        let iconW:CGFloat=glyph.isEmpty ? 0:(caption.isEmpty ? 16:20)
        let textW=ceil(title.size().width)
        let keyW=keyHint.isEmpty ? 0:ceil(label(keyHint,size:10.5,color:fg).size().width)+14
        let hasKey = keyW>0 && iconW+textW+keyW+4<=w
        var x=(w-iconW-textW-(hasKey ? keyW:0))/2
        if !glyph.isEmpty,let sym=icon(glyph,13.5) {
            let pic=Marks.tinted(sym,fg)
            let ratio=min(15/sym.size.width,15/sym.size.height)
            let size=NSSize(width:sym.size.width*ratio,height:sym.size.height*ratio)
            pic.draw(in:NSRect(x:x+8-size.width/2,y:mid-size.height/2,width:size.width,height:size.height),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            x+=iconW
        }
        paint(title,x:x,y:mid)
        if hasKey {key(keyHint,x+textW+keyW/2+3,mid)}
    }
}

final class QuestionBox:NSTextView {
    enum ReturnAction {case send,newline,draft,review,none}
    var run:((ReturnAction)->Void)?
    var changed:(()->Void)?
    private let draftUndo=UndoManager()
    override var undoManager:UndoManager? {draftUndo}
    private(set) var generation:UInt64 = 0
    private var notifiedGeneration:UInt64 = 0
    private var placeholderVisible=true
    private static let placeholder=NSAttributedString(
        string:"선택한 서비스에 보낼 질문을 입력하세요",
        attributes:[.foregroundColor:NSColor.placeholderTextColor,.font:NSFont.systemFont(ofSize:14)])
    private var placeholderRect:NSRect {
        NSRect(x:14,y:11,width:max(0,bounds.width-14),height:ceil(Self.placeholder.size().height)+2)
    }
    // Count character edits, including paste, undo, IME replacements and direct string assignments.
    // Selection and spelling/attribute changes leave the draft generation untouched.
    var promptLabel:String? {didSet{needsDisplay=true}}
    fileprivate func observeEdits() {
        guard let storage=textStorage else{return}
        NotificationCenter.default.addObserver(self,selector:#selector(processEdit(_:)),
            name:NSTextStorage.didProcessEditingNotification,object:storage)
    }
    @objc private func processEdit(_ note:Notification) {
        guard let storage=note.object as? NSTextStorage,storage.editedMask.contains(.editedCharacters) else{return}
        generation &+= 1
        let show=storage.length==0
        if show != placeholderVisible {
            placeholderVisible=show
            setNeedsDisplay(placeholderRect)
        }
    }
    static func action(for e:NSEvent,composing:Bool)->ReturnAction {
        guard [36,76].contains(e.keyCode),!composing else{return .none}
        let flags=e.modifierFlags.intersection([.command,.shift,.option,.control])
        if flags.isEmpty {return .send}
        if flags == .shift || flags == .option {return .newline}
        if flags == .command {return .draft}
        if flags == [.command,.shift] {return .review}
        return .none
    }
    @discardableResult func handle(_ e:NSEvent)->Bool {
        guard e.keyCode==36 || e.keyCode==76 else{return false}
        let action=Self.action(for:e,composing:hasMarkedText())
        guard action != .none else{return false}
        if !e.isARepeat {
            if action == .newline {insertNewline(nil)}
            else if isEditable {run?(action)}
        }
        return true
    }
    override func keyDown(with e:NSEvent){
        if !handle(e){super.keyDown(with:e)}
    }
    override func performKeyEquivalent(with e:NSEvent)->Bool {
        if e.modifierFlags.contains(.command),handle(e){return true}
        return super.performKeyEquivalent(with:e)
    }
    override func draw(_ dirtyRect:NSRect){
        super.draw(dirtyRect)
        guard placeholderVisible,!hasMarkedText(),dirtyRect.intersects(placeholderRect) else{return}
        if let promptLabel {
            (promptLabel as NSString).draw(at:placeholderRect.origin,withAttributes:Self.placeholder.attributes(at:0,effectiveRange:nil))
        } else {Self.placeholder.draw(at:placeholderRect.origin)}
    }
    override func didChangeText(){
        super.didChangeText()
        guard generation != notifiedGeneration else{return}
        notifiedGeneration=generation
        changed?()
    }
}
final class ComposeStrip:PaintView {
    let entry=QuestionBox()
    let scroller=NSScrollView()
    let info=MandooButton("",title:"전체",help:"보낼 수 있는 서비스 모두 선택 또는 해제")
    var review:(()->Void)?
    let detail=textLabel("",11)
    let apply=MandooButton("square.and.pencil",title:"초안",help:"선택한 빈 입력란에만 배치  ⌘↩")
    let send=MandooButton("arrow.up",title:"한 번에 전송",help:"선택한 채팅에 바로 보내기  ↩")
    let close=MandooButton("xmark",help:"공통 질문 닫기  Esc")
    let copyText=MandooButton("doc.on.doc",help:"질문 복사")
    let line=PaintView(Theme.hairline)
    private(set) var destination:Service?
    private let directTitle=textLabel("",12,.semibold)
    private let directMark=BrandIcon()
    func configureDirect(_ service:Service) {
        destination=service
        directMark.service=service
        directTitle.stringValue=service.name+"에만 입력"
        directTitle.textColor = .labelColor
        addSubview(directTitle);addSubview(directMark)
        entry.promptLabel=service.name+"에 보낼 질문을 입력하세요"
        entry.setAccessibilityLabel(service.name+" 빠른 입력")
        close.toolTip="빠른 입력 닫기  Esc"
        close.setAccessibilityLabel(close.toolTip!)
        setRecipients([service])
    }
    private var displayedTabs:[Service]=[]
    var recipients:[Service]=[]
    var toggles:[MandooButton]=[]
    var selection:Set<Service>=[]
    var busy=false {didSet{if busy != oldValue {updateTargets()}}}
    var targets:[Service] {recipients.filter{selection.contains($0)}}
    override init(_ color:NSColor = Theme.chrome){
        super.init(color)
        apply.outlined=true;apply.keyHint="⌘↩";send.filled=true;send.keyHint="↩"
        entry.isRichText=false;entry.importsGraphics=false;entry.isAutomaticQuoteSubstitutionEnabled=false
        entry.isAutomaticDashSubstitutionEnabled=false;entry.isAutomaticTextReplacementEnabled=false;entry.allowsUndo=true
        entry.font = .systemFont(ofSize:14);entry.textContainerInset=NSSize(width:9,height:11)
        entry.isVerticallyResizable=true;entry.isHorizontallyResizable=false;entry.textContainer?.widthTracksTextView=true
        entry.autoresizingMask=[.width];entry.backgroundColor = .textBackgroundColor
        entry.textColor = .labelColor;entry.insertionPointColor = .labelColor
        entry.isEditable=true
        entry.observeEdits()
        scroller.hasVerticalScroller=true;scroller.autohidesScrollers=true;scroller.documentView=entry
        scroller.wantsLayer=true;scroller.layer?.cornerRadius=10;scroller.layer?.masksToBounds=true
        scroller.drawsBackground=true;scroller.layer?.borderWidth=1;scroller.layer?.borderColor=Theme.hairline.cgColor
        entry.setAccessibilityLabel("공통 질문")
        for v in [line,scroller,info,detail,apply,send,copyText,close] as [NSView] {addSubview(v)}
        for s in Service.catalog() {
            let b=MandooButton("",help:s.name)
            b.provider=s;b.invoke={[weak self] in self?.toggle(s)}
            addSubview(b);toggles.append(b)
        }
        info.outlined=true
        updateTargets()
        info.invoke={[weak self] in self?.selectAllTargets()}
        entry.run={[weak self] action in
            guard let self,!self.busy else{return}
            switch action {
            case .send:if self.send.isEnabled {self.send.invoke?()}
            case .draft:if self.apply.isEnabled {self.apply.invoke?()}
            case .review:if self.send.isEnabled {self.review?()}
            default:break
            }
        }
        entry.changed={[weak self] in
            guard let self,!self.busy else{return}
            if self.toggles.contains(where:{$0.result != nil}){self.resetResults();self.updateTargets()}
        }
        copyText.invoke={[weak self] in
            guard let self,!entry.string.isEmpty else{return}
            NSPasteboard.general.clearContents();NSPasteboard.general.setString(entry.string,forType:.string)
            detail.stringValue="복사했습니다"
        }
    }
    required init?(coder:NSCoder){fatalError()}
    func resetResults(){
        for b in toggles where b.result != nil {b.result=nil}
    }
    func selectAllTargets(){
        guard destination==nil,!busy else{return}
        let available=Set(recipients)
        selection=selection.isSuperset(of:available) ? []:available
        resetResults();updateTargets();window?.makeFirstResponder(entry)
    }
    func toggle(_ service:Service) {
        guard destination==nil,!busy,service.canDraft,recipients.contains(service) else{return}
        if selection.contains(service) {selection.remove(service)} else {selection.insert(service)}
        resetResults();updateTargets();window?.makeFirstResponder(entry)
    }
    func setRecipients(_ displayed:[Service]){
        let value=displayed.filter{$0.canDraft}
        guard displayedTabs != displayed else{return}
        displayedTabs=displayed
        let old=Set(recipients)
        recipients=value
        if old==Set(value) {
            updateTargets();needsLayout=true
            return
        }
        if !entry.string.isEmpty {
            selection.formIntersection(value)
        } else {
            selection=Set(value.filter{$0.canSend})
            if selection.isEmpty {selection=Set(value.filter{$0 != .codex || value.count==1})}
        }
        resetResults()
        updateTargets();needsLayout=true
    }
    func updateTargets(){
        for (s,b) in zip(Service.catalog(),toggles) {
            b.isHidden = destination != nil || !recipients.contains(s)
            b.isChosen=selection.contains(s);b.isEnabled = !busy
            let value=b.isChosen ? "선택됨":"제외됨"
            b.setAccessibilityLabel(s.name+" "+value)
            if b.result==nil {
                b.toolTip=s.name+"  "+value+"  ⌥"+String((displayedTabs.firstIndex(of:s) ?? 0)+1)+(!s.canSend ? "  초안만 지원":"")
            }
        }
        let chosen=targets
        let n=chosen.filter{$0.canSend}.count
        apply.isEnabled = !busy && !chosen.isEmpty
        send.isEnabled = !busy && n>0
        close.isEnabled = !busy
        // Delivery uses a snapshot. Keep typing and marked text active while destinations are locked.
        info.isHidden = destination != nil
        info.isEnabled = !busy && !recipients.isEmpty
        info.caption=(!recipients.isEmpty && chosen.count==recipients.count) ? "전체 해제":"전체 선택"
        info.setAccessibilityLabel(info.caption)
        send.caption=busy ? "처리 중":n==0 ? "보내기":"\(n)곳에 보내기"
        if let s=destination,!busy {
            send.caption=s.canSend ? "보내기":"직접 전송"
            detail.stringValue=s.canSend ? "↩ 전송     ⇧↩ 줄바꿈" : "⌘↩ 초안 입력 후 사이트에서 전송"
        }
        else if recipients.isEmpty {detail.stringValue="복사 후 사이트에 직접 붙여 넣으세요"}
        else if busy {detail.stringValue="처리 중에도 입력할 수 있습니다"}
        else if chosen.isEmpty {detail.stringValue="대상을 선택하세요"}
        else if n<chosen.count {detail.stringValue="초안 전용 서비스는 직접 전송하세요"}
        else {detail.stringValue="↩ 바로 전송     ⇧↩ 줄바꿈"}
        detail.toolTip=chosen.map{$0.name}.joined(separator:", ")
        send.setAccessibilityLabel(send.caption+"   ↩")
    }
    override func layout(){
        super.layout()
        let w=bounds.width,h=bounds.height
        guard w>290,h>=110 else{return}
        line.frame=NSRect(x:0,y:h-1,width:w,height:1)
        info.frame=NSRect(x:11,y:h-36,width:67,height:28)
        if destination != nil {
            directMark.frame=NSRect(x:13,y:h-33,width:22,height:22)
            directTitle.frame=NSRect(x:41,y:h-32,width:w-122,height:20)
        }
        let cell=min(82,floor((w-164)/CGFloat(max(1,recipients.count))))
        for (i,s) in recipients.enumerated() {
            toggles[s.rawValue].frame=NSRect(x:82+cell*CGFloat(i),y:h-36,width:cell-3,height:28)
        }
        close.frame=NSRect(x:w-39,y:h-35,width:28,height:27)
        copyText.frame=NSRect(x:w-70,y:h-35,width:28,height:27)
        scroller.frame=NSRect(x:12,y:46,width:w-24,height:h-89)
        detail.frame=NSRect(x:15,y:14,width:w-263,height:18)
        apply.frame=NSRect(x:w-241,y:7,width:94,height:32)
        send.frame=NSRect(x:w-141,y:7,width:129,height:32)
    }
}
final class ShortcutCard:NSViewController {
    var services:[Service]=[]
    var hotKey=""
    override func loadView(){
        let rows=[("창 표시 및 숨기기",hotKey),("창 어디서나 이동","⌥ 드래그"),("탭 번호 보기","⌘ 누르기"),("서비스 전환",services.count==1 ? "⌘1":"⌘1 – ⌘"+String(services.count)),
            ("탭 관리","⇧⌘S"),("선택한 탭 이동","⌃⇧⌘← / →"),("숨긴 탭 복원","⇧⌘T"),("한 화면 / 나란히 보기","⇧⌘D"),("현재 탭 빠른 입력","⌘L"),("공통 질문 열기","⇧⌘E"),("선택한 입력란에 초안 넣기","⌘↩"),
            ("선택한 채팅에 바로 전송","↩"),("줄바꿈","⇧↩"),("공통 질문 대상 전환","⌥1 – 9"),("미리 보고 전송","⇧⌘↩"),("새 채팅","⌘N"),("빠른 초안으로 접기","⇧⌘M"),("항상 위에 고정","⇧⌘P"),
            ("공통 질문 닫기","Esc"),("단축키 보기","⌘/")]
        let pane=PaintView(Theme.chrome)
        pane.frame=NSRect(x:0,y:0,width:310,height:CGFloat(rows.count*27+68))
        let head=textLabel("키보드 단축키",15,.semibold)
        head.textColor = .labelColor;head.frame=NSRect(x:18,y:pane.bounds.height-41,width:274,height:24);pane.addSubview(head)
        for (idx,item) in rows.enumerated(){
            let y=pane.bounds.height-73-CGFloat(idx*27),title=textLabel(item.0,12),keys=textLabel(item.1,12,.semibold)
            title.textColor = .labelColor;keys.textColor=Theme.accent;keys.alignment = .right
            title.frame=NSRect(x:18,y:y,width:186,height:20)
            keys.frame=NSRect(x:198,y:y,width:94,height:20)
            pane.addSubview(title);pane.addSubview(keys)
        }
        view=pane
    }
}
