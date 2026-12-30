import AppKit

@MainActor
enum TabDrag {
    // The original control never leaves its slot. Callers can use all the
    // original tab frames for insertion tests, even in a scrolled document.
    private final class Lift: NSView {
        let image: NSImage
        static let inset: CGFloat = 8

        init(_ button: NSButton) {
            image = NSImage(size: button.bounds.size)
            if let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) {
                button.cacheDisplay(in: button.bounds, to: rep)
                image.addRepresentation(rep)
            }
            super.init(frame: button.frame.insetBy(dx: -Self.inset, dy: -Self.inset))
            setAccessibilityElement(false)
            alphaValue = 0.97
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            let card = bounds.insetBy(dx: Self.inset, dy: Self.inset)
            let path = NSBezierPath(roundedRect: card, xRadius: 9, yRadius: 9)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.set()
            NSColor.controlBackgroundColor.setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            image.draw(in: card)
            NSGraphicsContext.restoreGraphicsState()
            NSColor.controlAccentColor.withAlphaComponent(0.65).setStroke()
            path.lineWidth = 1.25
            path.stroke()
        }
    }

    static func track(_ button: NSButton, event: NSEvent,
                      onClick: @escaping () -> Void,
                      onMove: @escaping (CGFloat, Bool) -> Void) {
        guard event.type == .leftMouseDown, button.isEnabled,
              let parent = button.superview, let window = button.window,
              window === event.window else { return }

        let start = event.locationInWindow
        let slot = button.frame
        let grab = parent.convert(start, from: nil).x - slot.minX
        let oldAlpha = button.alphaValue
        let oldHighlight = button.isHighlighted
        let size = window.frame.size
        let wasKey = window.isKeyWindow
        var lift: Lift?
        var click = false
        var drop = CGFloat.nan
        defer {
            lift?.removeFromSuperview()
            button.alphaValue = oldAlpha
            button.isHighlighted = oldHighlight
            button.needsDisplay = true
            if click { onClick() } else { onMove(drop, true) }
        }

        button.isHighlighted = true
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp, .leftMouseDown,
                                            .rightMouseDown, .otherMouseDown, .keyDown]
        var pointer = start
        var lastTick = ProcessInfo.processInfo.systemUptime
        func valid() -> Bool {
            window.isVisible && !window.isMiniaturized && !window.inLiveResize &&
            window.frame.size == size && (!wasKey || window.isKeyWindow) &&
            button.window === window && button.superview === parent && button.isEnabled &&
            !button.isHiddenOrHasHiddenAncestor && button.frame == slot
        }

        while valid() {
            // Peek first. A key other than Escape, a new click, or another
            // window's event cancels tracking and remains in the normal queue.
            let deadline = Date(timeIntervalSinceNow: 1.0 / 40.0)
            let next = window.nextEvent(matching: mask, until: deadline,
                                        inMode: .eventTracking, dequeue: false)
            guard valid() else { return }
            if let next {
                guard next.window === window else { return }
                let escape = next.type == .keyDown && next.keyCode == 53
                guard escape || next.type == .leftMouseDragged || next.type == .leftMouseUp else { return }
                guard let consumed = window.nextEvent(matching: mask, until: .distantPast,
                                                       inMode: .eventTracking, dequeue: true),
                      !escape else { return }
                pointer = consumed.locationInWindow
            } else if NSEvent.pressedMouseButtons & 1 == 0 {
                return  // The window lost mouse capture without receiving mouseUp.
            }

            let now = ProcessInfo.processInfo.systemUptime
            let dt = min(now - lastTick, 0.05)
            lastTick = now
            var p = parent.convert(pointer, from: nil)
            let up = next?.type == .leftMouseUp
            if lift == nil {
                guard hypot(pointer.x - start.x, pointer.y - start.y) >= 4 else {
                    let inside = slot.contains(p) && parent.visibleRect.contains(p)
                    button.isHighlighted = inside
                    if up { click = inside; return }
                    continue
                }
                button.isHighlighted = oldHighlight
                let preview = Lift(button)
                parent.addSubview(preview, positioned: .above, relativeTo: nil)
                lift = preview
                button.alphaValue = oldAlpha * 0.24
            }

            let visible = parent.visibleRect
            guard !visible.isEmpty else { return }
            let inRow = p.y >= slot.minY - 8 && p.y <= slot.maxY + 8
            if up {
                if inRow && visible.contains(p) { drop = p.x }
                return
            }

            // Scroll only the tab strip itself, never a surrounding page.
            // Reconvert the fixed window point after each clip-origin change.
            var scrolled = false
            if inRow, let scroll = parent.enclosingScrollView,
               scroll.documentView === parent, parent.bounds.width > visible.width {
                let edge = min(32, visible.width / 4)
                let velocity = min(1, max(0, (p.x - visible.maxX + edge) / edge))
                             - min(1, max(0, (visible.minX + edge - p.x) / edge))
                if velocity != 0 {
                    let clip = scroll.contentView
                    var target = clip.bounds
                    target.origin.x += velocity * 440 * CGFloat(dt)
                    let origin = clip.constrainBoundsRect(target).origin
                    if origin != clip.bounds.origin {
                        clip.scroll(to: origin)
                        scroll.reflectScrolledClipView(clip)
                        p = parent.convert(pointer, from: nil)
                        scrolled = true
                    }
                }
            }
            if next != nil || scrolled {
                let span = parent.visibleRect
                let x = max(span.minX, min(p.x - grab, span.maxX - slot.width))
                let y = slot.minY + (parent.isFlipped ? -2 : 2)
                lift?.setFrameOrigin(NSPoint(x: x.rounded() - Lift.inset, y: y - Lift.inset))
                onMove(p.x, false)
            }
        }
    }
}
