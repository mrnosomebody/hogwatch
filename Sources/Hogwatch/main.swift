import AppKit
import HogCore
import SwiftUI
import UserNotifications

/// Plain AppKit life: the window exists only while it is open, closed it frees its memory.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let store = Store()
    private var window: NSWindow?
    private var status: StatusItem?

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.mainMenu = menu()
        UNUserNotificationCenter.current().delegate = self
        store.openWindow = { [weak self] in self?.openWindow(.now) }
        store.onMenuBarChange = { [weak self] in self?.showStatus() }
        store.keyWindow = { [weak self] in self?.window }
        showStatus()
        store.start()
        // Started at login it stays in the menu bar. "-hidden YES" does the same by hand.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if store.menuBar, atLogin || UserDefaults.standard.bool(forKey: "hidden") { NSApp.setActivationPolicy(.accessory) } else { openWindow() }
    }

    private func showStatus() {
        if store.menuBar { if status == nil { status = StatusItem(store) } } else {
            status?.remove()
            status = nil
        }
    }

    /// A new window starts with the answer, an open one stays where it is unless asked.
    func openWindow(_ tab: Tab? = nil) {
        status?.closePanel()
        if let tab = tab ?? (window == nil ? Tab.now : nil), tab != store.tab { store.tab = tab }
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
            w.title = "Hogwatch"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 940, height: 580)
            w.delegate = self
            let host = NSHostingView(rootView: RootView(store: store))
            // The window has its own size: by default the contents of a section would stretch and shrink it.
            host.sizingOptions = []
            w.contentView = host
            w.center()
            w.setFrameAutosaveName("main")
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        store.wake()
    }

    func windowWillClose(_ note: Notification) {
        guard let w = window else { return }
        window = nil
        store.selection = []
        // After the closing itself is done.
        DispatchQueue.main.async { [store] in
            w.contentView = nil
            store.leaveScreen()
            if store.menuBar { NSApp.setActivationPolicy(.accessory) } else { NSApp.terminate(nil) }
        }
    }

    func windowDidChangeOcclusionState(_ note: Notification) { store.wake() }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openWindow()
        return false
    }

    func applicationWillTerminate(_ note: Notification) { store.shutDown() }

    // MARK: Notifications

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let id = info["id"] as? String ?? "", name = info["name"] as? String ?? "", action = response.actionIdentifier
        await store.answer(action: action, id: id, name: name)
    }

    // MARK: Menu

    private func menu() -> NSMenu {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            top.submenu = m
            main.addItem(top)
        }
        func item(_ title: String, _ action: Selector?, _ key: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }
        let delete = "\u{8}"
        sub("Hogwatch", [
            item("О программе Hogwatch", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), .separator(),
            item("Настройки…", #selector(openSettings), ",", target: self), .separator(),
            item("Скрыть Hogwatch", #selector(NSApplication.hide(_:)), "h"), item("Убрать в строку меню", #selector(leave), "q", target: self), item("Выйти совсем", #selector(NSApplication.terminate(_:)), "q", [.command, .option]),
        ])
        sub("Правка", [
            item("Вырезать", #selector(NSText.cut(_:)), "x"), item("Скопировать", #selector(NSText.copy(_:)), "c"),
            item("Вставить", #selector(NSText.paste(_:)), "v"), item("Выбрать всё", #selector(NSText.selectAll(_:)), "a"),
        ])
        sub("Процесс", [
            item("Завершить", #selector(endSelected), delete, target: self), item("Убить принудительно", #selector(killSelected), delete, [.command, .option], target: self),
            .separator(), item("Обновить сейчас", #selector(refreshNow), "r", target: self),
        ])
        sub("Окно", [
            item("Закрыть", #selector(NSWindow.performClose(_:)), "w"), item("Свернуть", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Полный экран", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        return main
    }

    @objc private func openSettings() {
        openWindow(.settings)
    }
    /// ⌘Q is pressed out of habit, and the watching and the language key would stop with it.
    @objc private func leave() {
        if store.menuBar { window?.performClose(nil) } else { NSApp.terminate(nil) }
    }
    @objc private func endSelected() { store.stop(store.selectedRows, force: false) }
    @objc private func killSelected() { store.stop(store.selectedRows, force: true) }
    @objc private func refreshNow() { store.wake() }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
