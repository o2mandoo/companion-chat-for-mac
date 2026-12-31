import AppKit
import WebKit

/// A discrete gesture. AppKit delivers the original mouse sequence to WebKit
/// when this fails, including the click that dismisses a menu or clears focus.
final class BackgroundDrag: NSGestureRecognizer {
    private weak var pane: WebPane?
    private var press: NSEvent?
    private var startURL: URL?
    private var approved = false
    private var deadline: DispatchWorkItem?
    static let threshold: CGFloat = 5

    #if CHECK
    // Observe the hand-off without ever moving a real window in a test.
    var observedMove: ((NSEvent) -> Void)?
    #endif

    init(_ pane: WebPane) {
        self.pane = pane
        super.init(target: nil, action: nil)
        delaysPrimaryMouseButtonEvents = true
    }
    required init?(coder: NSCoder) { nil }

    private func discard() {
        deadline?.cancel()
        deadline = nil
        press = nil
        startURL = nil
        approved = false
    }
    override func reset() {
        discard()
        super.reset()
    }
    private func decline() {
        discard()
        if state == .possible { state = .failed }
    }

    private static let modifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard state == .possible, event.clickCount == 1,
              event.modifierFlags.intersection(Self.modifiers).isEmpty,
              let pane, let window = pane.window, event.window === window,
              window.attachedSheet == nil, !window.inLiveResize,
              let url = pane.web.url, pane.allowsBackgroundDrag(at: url) else {
            decline()
            return
        }
        let web = pane.web
        let point = web.convert(event.locationInWindow, from: nil)
        let bounds = web.bounds
        guard bounds.insetBy(dx: 6, dy: 6).contains(point) else {decline();return}
        discard()
        press = event
        startURL = url
        // Never wait indefinitely for a stalled web process. No polling or mouse tracking.
        let timeout = DispatchWorkItem { [weak self, weak event] in
            guard let self, let event, self.press === event else {return}
            self.decline()
        }
        deadline = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.044, execute: timeout)
        pane.testBackground(at: point) { [weak self, weak event, weak pane] blank in
            guard let self, let event, self.press === event, self.state == .possible else {return}
            self.deadline?.cancel()
            self.deadline = nil
            guard blank, let pane, pane.window === event.window, pane.web.bounds == bounds,
                  pane.web.url == url, pane.allowsBackgroundDrag(at: url) else {
                self.decline()
                return
            }
            self.approved = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        guard state == .possible, let down = press, let pane, let window = pane.window,
              event.window === window, window === down.window, window.attachedSheet == nil,
              !window.inLiveResize, !pane.web.isHiddenOrHasHiddenAncestor,
              event.modifierFlags.intersection(Self.modifiers).isEmpty,
              let url = pane.web.url, startURL == url, pane.allowsBackgroundDrag(at: url) else {decline();return}
        let p = event.locationInWindow, origin = down.locationInWindow
        guard approved, hypot(p.x - origin.x, p.y - origin.y) >= Self.threshold else {return}
        state = .ended
        guard state == .ended else {return}
        #if CHECK
        observedMove?(down)
        #else
        // Use the original press so the macOS window server handles Spaces and screen edges.
        window.performDrag(with: down)
        #endif
    }
    override func keyDown(with event: NSEvent) {
        // Release a pending click as soon as typing starts.
        if press != nil {decline()}
        super.keyDown(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        decline()
    }
}

extension WebPane {
    func allowsBackgroundDrag(at url: URL) -> Bool {
        !web.isLoading && !loadFailure && authPanel == nil && authBar.isHidden &&
        web.magnification == 1 && service.destination(url) == .service
    }

    /// Only a Boolean leaves the isolated world. No page text, form values,
    /// identifiers or mouse history are collected. Nothing is installed in the page.
    func testBackground(at point: NSPoint, completion: @escaping (Bool) -> Void) {
        let bounds = web.bounds
        let x = point.x - bounds.minX
        let y = web.isFlipped ? point.y - bounds.minY : bounds.maxY - point.y
        guard let url=web.url, allowsBackgroundDrag(at:url), bounds.contains(point),
              bounds.width > 0, bounds.height > 0 else {completion(false);return}
        web.callAsyncJavaScript(Self.hitTestScript, arguments: [
            "xFraction": x/bounds.width, "yFraction": y/bounds.height
        ], in: nil, in: Self.client) { result in
            guard case .success(let value) = result else {completion(false);return}
            completion((value as? Bool) == true)
        }
    }

    private static let hitTestScript = #"""
    if (window !== window.top || location.protocol !== 'https:' || document.fullscreenElement) return false;
    const x = xFraction * innerWidth, y = yFraction * innerHeight;
    const el = document.elementFromPoint(x,y);
    if (!el || el.shadowRoot || el.isContentEditable ||
        !el.matches('html,body,main,section,article,header,footer,div,aside,ul,ol,li,p,span,dialog')) return false;
    // Some chat sites wrap a full-viewport backdrop around a centered card.
    // Only the backdrop itself can move the window, never the card inside it.
    if (el.closest('dialog')) {
        const rect = el.getBoundingClientRect();
        if (!el.matches('dialog[open]') || rect.width < innerWidth - 1 || rect.height < innerHeight - 1) return false;
    } else if (el.closest('[popover],[aria-modal="true"],[role="dialog"]')) return false;
    // Reject editor clicks before scanning the document for a login form.
    const interactive = [
        'a','button','input','textarea','select','label','form','summary','details',
        'pre','code','table','figure','picture','video','audio','iframe','canvas','svg',
        '[contenteditable]:not([contenteditable="false"])','[draggable="true"]','[onclick]',
        '[onmousedown]','[onpointerdown]','[data-drag-handle]','[aria-haspopup]','[aria-controls]',
        '[role]:not([role="main"],[role="article"],[role="group"],[role="region"],[role="log"],[role="list"],[role="listitem"],[role="none"],[role="presentation"],[role="generic"])'
    ].join(',');
    if (el.closest(interactive)) return false;
    // A dormant dialog elsewhere in the page must not disable the entire background.
    for (const input of document.querySelectorAll('input[type="password"],input[type="email"],input[autocomplete="username"],input[autocomplete="one-time-code"]')) {
        if (input.getClientRects().length && getComputedStyle(input).visibility === 'visible') return false;
    }
    const style = getComputedStyle(el);
    if (!['default','auto'].includes(style.cursor) || style.resize !== 'none' ||
        style.backgroundImage.includes('url(')) return false;
    // Protect focusable controls and scrollbar tracks, including nested chat scroll areas.
    for (let node=el; node; node=node.parentElement) {
        if (node.tabIndex >= 0 && node.matches('[tabindex]') &&
            !node.matches('main,article,[role="main"],[role="log"]')) {
            const s = getComputedStyle(node);
            if (!['auto','scroll'].includes(s.overflowY) || node.scrollHeight <= node.clientHeight) return false;
        }
        if (node.scrollHeight > node.clientHeight || node.scrollWidth > node.clientWidth) {
            const r = node.getBoundingClientRect();
            if (node.scrollHeight > node.clientHeight && (x > r.right-15 || x < r.left+4)) return false;
            if (node.scrollWidth > node.clientWidth && y > r.bottom-15) return false;
        }
    }
    // The element under a glyph can also cover hundreds of points of empty margin.
    // Check painted text fragments locally, without reading the strings.
    const range = document.createRange();
    if (el.childNodes.length > 512) return false;
    for (const child of el.childNodes) {
        if (child.nodeType !== Node.TEXT_NODE) continue;
        range.selectNodeContents(child);
        for (const r of range.getClientRects()) {
            if (x >= r.left-4 && x <= r.right+4 && y >= r.top-3 && y <= r.bottom+3) return false;
        }
    }
    return true;
    """#
}
