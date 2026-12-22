import AppKit
import Carbon
import HogCore

/// Changes the input language at once on a tap of Fn (the Globe key).
/// Listens to modifier keys only. What is typed never reaches the app: it asks the system just how long ago the last key was.
@MainActor
final class FnSwitcher {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var state = FnTap()

    static var allowed: Bool { CGPreflightListenEventAccess() }
    /// The first call shows the system's question, later ones do nothing.
    static func ask() { CGRequestListenEventAccess() }

    /// The system's own reaction to Fn; anything but 0 would switch the language a second time.
    static var systemReacts: Bool {
        (UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int ?? 1) != 0
    }

    var running: Bool { tap != nil }

    /// Returns false when macOS has not allowed it.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard Self.allowed else { return false }
        let callback: CGEventTapCallBack = { _, type, event, info in
            let me = Unmanaged<FnSwitcher>.fromOpaque(info!).takeUnretainedValue()
            // The tap is attached to the main run loop.
            MainActor.assumeIsolated { me.handle(type, event) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: 1 << CGEventType.flagsChanged.rawValue, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Function) else { return state.cancel() }
        if event.flags.contains(.maskSecondaryFn) {
            let others: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
            if event.flags.isDisjoint(with: others) { state.down(at: now) }
            return
        }
        // 14 is a media key: brightness, volume and the like.
        let kinds = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, CGEventType(rawValue: 14)].compactMap { $0 }
        let last = kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 1
        if state.up(at: now, sinceOtherInput: last) { Self.next() }
    }

    static func next() {
        let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!, kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        guard let all = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource], all.count > 1,
              let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        let i = all.firstIndex { CFEqual($0, current) } ?? -1
        TISSelectInputSource(all[(i + 1) % all.count])
    }
}
