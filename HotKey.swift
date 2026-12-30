import Cocoa
import Carbon.HIToolbox

/// Carbon receives only the specified shortcut. Own and release on the main thread.
final class HotKey {
    private static let modifiers = UInt32(controlKey | optionKey | cmdKey)
    private static let signature: OSType = 0x4D4E444F // MNDO
    private let action: () -> Void
    private var key: EventHotKeyRef?
    private var code: Int?
    private var handler: EventHandlerRef?
    private var lastDown: EventTime?
    private var identifier = EventHotKeyID(signature: HotKey.signature, id: 0)
    private(set) var lastStatus: OSStatus = noErr
    var registered: Bool { key != nil }
    var shortcutLabel: String {
        guard registered else { return "연결 대기" }
        return code == kVK_Space ? "⌃⌥⌘Space" : "⌃⌥⌘A"
    }

    init(action: @escaping () -> Void) {
        self.action = action
    }

    /// Exclusive registration can silence a nonexclusive shortcut. Avoid Classic's key
    /// even if the OS would let us register it. Never change another app's preferences.
    private static func classicShortcut() -> Int? {
        if NSRunningApplication.runningApplications(withBundleIdentifier:"local.personal.ChatFloat").contains(where:{ !$0.isTerminated }) { return kVK_Space }
        let bundle = "com.openai.chat"
        guard [bundle, bundle + ".helper"].contains(where: { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { !$0.isTerminated }
        }) else { return nil }
        let raw = UserDefaults.standard.persistentDomain(forName: bundle)?["KeyboardShortcuts_toggleLauncher"]
        if let disabled = raw as? Bool, !disabled { return nil }
        guard let json = raw as? String, let data = json.data(using: .utf8),
              let shortcut = try? JSONSerialization.jsonObject(with: data) as? [String: Int],
              let code = shortcut["carbonKeyCode"], let flags = shortcut["carbonModifiers"] else {
            return kVK_Space // Prefer the fallback if Classic's configuration is unreadable.
        }
        return flags == Int(modifiers) ? code : nil
    }

    @discardableResult
    func connect() -> Bool {
        precondition(Thread.isMainThread)
        let occupied = Self.classicShortcut()
        for candidate in [kVK_Space, kVK_ANSI_A] where candidate != occupied {
            if registered && code == candidate { return true }
            // Never hold both shortcuts, even while upgrading from the fallback.
            unregister()
            guard installHandler() else { return false }
            identifier.id &+= 1
            lastStatus = RegisterEventHotKey(UInt32(candidate), Self.modifiers, identifier,
                                             GetApplicationEventTarget(),
                                             OptionBits(kEventHotKeyExclusive), &key)
            if lastStatus == noErr && key != nil {
                code = candidate
                return true
            }
            key = nil
            removeHandler()
        }
        return false
    }

    private func installHandler() -> Bool {
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        lastStatus = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            return hotKey.receive(event)
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        return lastStatus == noErr
    }

    private func receive(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr, id.signature == identifier.signature, id.id == identifier.id else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            lastDown = nil
        } else {
            // Refresh on repeats. Recover after a missing release, e.g. during sleep.
            let time = GetEventTime(event)
            let previous = lastDown
            lastDown = time
            if let previous, time >= previous, time - previous < 2 { return noErr }
            action()
        }
        return noErr
    }

    private func removeHandler() {
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        lastDown = nil
    }

    func unregister() {
        precondition(Thread.isMainThread)
        if let key { lastStatus = UnregisterEventHotKey(key) }
        key = nil
        code = nil
        removeHandler()
    }

    #if CHECK
    /// No global registration, keyboard injection or production callback is involved.
    func selfCheck() -> Bool {
        precondition(Thread.isMainThread)
        var calls = 0
        var visible = false
        let local = HotKey { calls += 1; visible.toggle() }
        local.identifier = EventHotKeyID(signature: 0x54455354, id: 1)
        guard local.installHandler() else { return false }
        defer { local.removeHandler() }
        func send(_ kind: Int) -> Bool {
            var event: EventRef?
            var id = local.identifier
            guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind),
                              GetCurrentEventTime(), 0, &event) == noErr, let event else { return false }
            defer { ReleaseEvent(event) }
            guard SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID),
                                    MemoryLayout<EventHotKeyID>.size, &id) == noErr else { return false }
            return SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr
        }
        return send(kEventHotKeyPressed) && calls == 1 && visible
            && send(kEventHotKeyPressed) && calls == 1 && visible
            && send(kEventHotKeyReleased) && calls == 1 && visible
            && send(kEventHotKeyPressed) && calls == 2 && !visible
            && send(kEventHotKeyReleased) && calls == 2 && !visible
    }
    #endif

    deinit { unregister() }
}
