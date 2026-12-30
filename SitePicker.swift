import AppKit

/// Changes stay in the picker until the user chooses a presentation.
final class ServicePicker: NSViewController {
    private final class ListView: NSView {
        override var isFlipped: Bool { true }
    }
    private struct Row {
        let box: NSButton
        let icon: BrandIcon
        let detail: NSTextField?
        let badge: NSTextField
        let up: MandooButton
        let down: MandooButton
        let remove: MandooButton?
    }

    var draft: TabOrder
    var chosen: [Service] { draft.shown }
    var apply: (([Service], Presentation, [Service]) -> Void)?

    private let current: Service
    private let list = ListView()
    private let scroll = NSScrollView()
    private var rows: [Service: Row] = [:]
    private let summary = textLabel("", 12, .medium)
    private let note = NSTextField(wrappingLabelWithString: "")
    private let address = NSTextField()
    private let nickname = NSTextField()
    private let single = MandooButton("rectangle", title: "탭으로 보기", help: "변경 사항 저장 후 탭으로 보기")
    private let compare = MandooButton("rectangle.split.2x1", title: "나란히 보기", help: "변경 사항 저장 후 나란히 보기")
    private let only = MandooButton("", title: "현재만", help: "현재 탭 하나만 선택")
    private let all = MandooButton("", title: "전체 선택", help: "모든 탭 선택")
    private let guidance = "직접 추가한 사이트는 별도 로그인 프로필을 사용합니다.\n공통 질문에서 제외되므로 사이트에서 직접 입력하세요."

    init(_ selected: [Service], order: [Service] = Service.allCases, current: Service? = nil) {
        let catalog = order + Service.catalog([]) + selected.filter(\.isCustom)
        var initial = TabOrder(order: catalog, showing: selected)
        initial.visible = Set(initial.shown.prefix(Service.maxVisible))
        self.draft = initial
        self.current = current ?? selected.first ?? .chatGPT
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let base = PaintView(Theme.chrome)
        base.frame = NSRect(x: 0, y: 0, width: 386, height: 536)
        func place(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            v.frame = NSRect(x: x, y: y, width: width, height: height)
            base.addSubview(v)
        }
        let heading = textLabel("탭 관리", 16, .semibold)
        heading.textColor = .labelColor
        place(heading, 17, 493, 66, 24)
        place(summary, 86, 496, 105, 18)
        only.outlined = true
        all.outlined = true
        only.invoke = { [weak self] in
            guard let self, self.draft.all.contains(self.current) else { return }
            self.draft.visible = [self.current]
            self.update()
            self.reveal(self.current)
        }
        all.invoke = { [weak self] in
            guard let self else { return }
            self.draft.visible = Set(self.draft.all.prefix(Service.maxVisible))
            self.update()
        }
        place(only, 209, 490, 72, 29)
        place(all, 288, 490, 82, 29)
        place(textLabel("표시할 탭과 순서를 정한 뒤 아래 보기 버튼으로 저장하세요.", 11.5), 17, 464, 356, 18)
        for y: CGFloat in [457, 166, 59] { place(PaintView(Theme.hairline), 16, y, 354, 1) }
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.horizontalScrollElasticity = .none
        scroll.verticalLineScroll = 36
        place(scroll, 12, 168, 362, 288)
        list.frame = NSRect(x: 0, y: 0, width: 344, height: 288)
        scroll.documentView = list

        let addHeading = textLabel("웹사이트 추가", 12, .semibold)
        addHeading.textColor = .labelColor
        place(addHeading, 17, 139, 91, 19)
        place(textLabel("HTTPS 시작 주소만 입력하세요.", 11), 107, 139, 255, 18)
        for (field, placeholder) in [(address, "https://example.com"), (nickname, "이름 (선택)")] {
            field.font = .systemFont(ofSize: 12)
            field.bezelStyle = .roundedBezel
            field.placeholderString = placeholder
            field.setAccessibilityLabel(field === address ? "웹사이트 시작 주소" : "탭 이름 (선택)")
            field.target = self
            field.action = #selector(insertSite)
            field.cell?.isScrollable = true
            field.cell?.wraps = false
        }
        address.nextKeyView = nickname
        let add = MandooButton("plus", title: "추가", help: "웹사이트를 탭 목록에 추가") { [weak self] in self?.insertSite() }
        add.outlined = true
        nickname.nextKeyView = add
        place(address, 15, 105, 187, 27)
        place(nickname, 207, 105, 94, 27)
        place(add, 307, 105, 63, 28)
        note.font = .systemFont(ofSize: 11)
        note.maximumNumberOfLines = 2
        place(note, 17, 65, 353, 34)
        single.outlined = true
        compare.filled = true
        single.invoke = { [weak self] in self?.commit(.single) }
        compare.invoke = { [weak self] in self?.commit(.comparison) }
        place(single, 15, 13, 174, 35)
        place(compare, 196, 13, 174, 35)
        view = base
        rebuild()
    }

    private func status(_ message: String, warning: Bool = false) {
        note.stringValue = message
        note.toolTip = message
        note.textColor = warning ? .systemOrange : .secondaryLabelColor
    }

    private func rebuild() {
        guard isViewLoaded else { return }
        let oldY = scroll.contentView.bounds.minY
        list.subviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        for s in draft.all {
            let title = s == .codex ? "Codex Cloud" : s.name
            let box = NSButton(checkboxWithTitle: title, target: self, action: #selector(changed(_:)))
            box.tag = s.rawValue
            box.font = .systemFont(ofSize: 13, weight: .medium)
            box.cell?.lineBreakMode = .byTruncatingTail
            box.toolTip = title + "\n" + s.home.absoluteString
            let logo = BrandIcon(frame: .zero)
            logo.service = s
            let badge = textLabel("", 11, .medium)
            badge.alignment = .center
            let up = MandooButton("chevron.up", help: title + " 앞쪽으로") { [weak self] in self?.shift(s, -1) }
            let down = MandooButton("chevron.down", help: title + " 뒤쪽으로") { [weak self] in self?.shift(s, 1) }
            for item in [box, logo, badge, up, down] as [NSView] { list.addSubview(item) }
            var remove: MandooButton?
            var detail: NSTextField?
            if s.isCustom {
                let button = MandooButton("trash", help: title + " 목록에서 삭제") { [weak self] in self?.removeSite(s) }
                let domain = textLabel("직접 추가   " + s.domain, 10.5)
                domain.lineBreakMode = .byTruncatingMiddle
                domain.toolTip = s.home.absoluteString
                box.setAccessibilityLabel(title + ", 직접 추가, " + s.domain)
                list.addSubview(button)
                list.addSubview(domain)
                remove = button
                detail = domain
            }
            rows[s] = Row(box: box, icon: logo, detail: detail, badge: badge, up: up, down: down, remove: remove)
        }
        update()
        list.scroll(NSPoint(x: 0, y: min(oldY, max(0, list.bounds.height - scroll.contentSize.height))))
    }

    func update() {
        guard isViewLoaded else { return }
        let items = chosen
        let limit = Service.maxVisible
        summary.stringValue = "\(items.count) / \(limit)개 표시"
        only.isEnabled = draft.all.contains(current)
        all.caption = draft.all.count > limit ? "앞 \(limit)개 선택" : "전체 선택"
        all.toolTip = draft.all.count > limit ? "목록 맨 앞 \(limit)개만 선택" : "모든 탭 선택"
        var y: CGFloat = 0
        for (index, s) in draft.all.enumerated() {
            guard let row = rows[s] else { continue }
            let number = items.firstIndex(of: s)
            let h: CGFloat = s.isCustom ? 46 : 36
            let center = y + h / 2
            row.box.state = number == nil ? .off : .on
            row.box.frame = NSRect(x: 36, y: s.isCustom ? y + 2 : center - 12, width: 169, height: 24)
            row.icon.frame = NSRect(x: 3, y: center - 12, width: 24, height: 24)
            row.icon.alphaValue = number == nil ? 0.6 : 1
            row.detail?.frame = NSRect(x: 55, y: y + 24, width: 154, height: 17)
            row.badge.frame = NSRect(x: 210, y: center - 9, width: 42, height: 18)
            row.badge.textColor = number == nil ? .secondaryLabelColor : Theme.accent
            row.badge.stringValue = number.map { "⌘" + String($0 + 1) } ?? "숨김"
            row.up.frame = NSRect(x: 254, y: center - 14, width: 28, height: 28)
            row.down.frame = NSRect(x: 284, y: center - 14, width: 28, height: 28)
            row.remove?.frame = NSRect(x: 315, y: center - 14, width: 28, height: 28)
            row.up.isEnabled = index > 0
            row.down.isEnabled = index < draft.all.count - 1
            y += h
        }
        list.setFrameSize(NSSize(width: 344, height: max(y, scroll.contentSize.height)))
        single.isEnabled = (1...limit).contains(items.count)
        compare.isEnabled = items.count > 1 && items.count <= limit
        status(items.isEmpty ? "저장하려면 탭을 하나 이상 선택하세요." : guidance, warning: items.isEmpty)
    }

    private func reveal(_ s: Service) {
        guard let row = rows[s] else { return }
        let height: CGFloat = s.isCustom ? 46 : 36
        list.scrollToVisible(NSRect(x: 0, y: row.icon.frame.midY - height/2, width: 340, height: height))
    }

    func shift(_ s: Service, _ step: Int) {
        guard let index = draft.all.firstIndex(of: s),
              step >= -index, step < draft.all.count - index else { return }
        draft.all.swapAt(index, index + step)
        update()
        reveal(s)
    }

    func setVisible(_ s: Service, _ on: Bool) {
        guard draft.all.contains(s) else { return }
        if on && !draft.visible.contains(s) && chosen.count >= Service.maxVisible {
            update()
            status("최대 \(Service.maxVisible)개까지 표시할 수 있습니다. 다른 탭의 체크를 해제하세요.", warning: true)
            return
        }
        if on { draft.visible.insert(s) } else { draft.visible.remove(s) }
        update()
    }

    @objc private func changed(_ box: NSButton) {
        guard let s = draft.all.first(where: { $0.rawValue == box.tag }) else { return }
        setVisible(s, box.state == .on)
    }

    @objc private func insertSite() {
        if addSite(address: address.stringValue, name: nickname.stringValue) {
            address.stringValue = ""
            nickname.stringValue = ""
        }
    }

    @discardableResult
    func addSite(address: String, name: String) -> Bool {
        let highest = draft.all.map(\.rawValue).max() ?? 0
        guard highest < Int.max - 2 else { status("새 사이트 번호를 만들 수 없습니다.", warning: true); return false }
        let website: Website
        do {
            website = try Website.make(address: address, name: name, id: max(100, highest + 1), storeID: UUID())
        } catch {
            status(error.localizedDescription, warning: true)
            return false
        }
        func key(_ url: URL) -> (String, String) {
            let host = (url.host ?? "").lowercased()
            let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, path)
        }
        let requested = key(website.url)
        let match = draft.all.first { key($0.home) == requested } ?? draft.all.first {
            requested.1.isEmpty && !$0.isCustom && $0 != .codex && key($0.home).0 == requested.0
        }
        if let existing = match {
            setVisible(existing, true)
            reveal(existing)
            if draft.visible.contains(existing) {
                status("이미 등록된 \(existing.name) 탭을 선택했습니다.\n" + existing.domain)
            }
            return false
        }
        let s = Service.site(website)
        let display = chosen.count < Service.maxVisible
        draft.all.append(s)
        if display { draft.visible.insert(s) }
        rebuild()
        reveal(s)
        if !display {
            status("목록에 추가했습니다. 표시하려면 다른 탭의 체크를 해제하세요.", warning: true)
        }
        return true
    }

    func removeSite(_ service: Service) {
        guard service.isCustom, draft.all.contains(service) else { return }
        draft.all.removeAll { $0 == service }
        draft.visible.remove(service)
        rebuild()
    }

    func commit(_ kind: Presentation) {
        let items = chosen
        guard (1...Service.maxVisible).contains(items.count), kind == .single || items.count > 1 else { return }
        apply?(items, kind, draft.all)
    }
}
