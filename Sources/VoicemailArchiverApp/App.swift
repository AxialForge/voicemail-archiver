import AppKit
import SwiftUI
import UserNotifications

@main
struct VoicemailArchiverApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra { MenuPanel(openArchive: delegate.openWindow).environment(delegate.model) } label: { MenuBarLabel(model: delegate.model) }
            .menuBarExtraStyle(.window)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Open Archive", action: delegate.openWindow).keyboardShortcut("0")
                    ArchiveCommands(model: delegate.model)
                }
                CommandGroup(replacing: .appSettings) { Button("Settings…") { delegate.show(.settings) }.keyboardShortcut(",") }
                CommandGroup(replacing: .help) {
                    // These open the browser. The app itself goes online only if looking for new versions is turned on.
                    Link("Voicemail Archiver Guide", destination: URL(string: "https://github.com/AxialForge/voicemail-archiver/blob/main/docs/Guide.md")!)
                    Link("Look for a New Version", destination: URL(string: "https://github.com/AxialForge/voicemail-archiver/releases/latest")!)
                    Button("Licenses") { if let file = Bundle.main.url(forResource: "Licenses", withExtension: "txt") { NSWorkspace.shared.open(file) } }
                }
                CommandGroup(before: .sidebar) {
                    ForEach(Array(([.home] + AppModel.Scope.allCases.map(AppModel.Section.list) + [.backup]).enumerated()), id: \.element) { n, section in
                        Button(section.name) { delegate.show(section) }.keyboardShortcut(KeyEquivalent(Character("\(n + 1)")))
                    }
                    Divider()
                }
            }
    }
}

private struct MenuBarLabel: View {
    let model: AppModel
    var body: some View {
        Image(systemName: model.needsAttention ? "exclamationmark.triangle" : model.settings.isPaused ? "pause.circle" : "recordingtape")
            .accessibilityLabel(model.needsAttention ? "Voicemail Archiver, needs attention" : model.settings.isPaused ? "Voicemail Archiver, paused" : "Voicemail Archiver")
    }
}

private struct ArchiveCommands: View {
    let model: AppModel
    var body: some View {
        let isOpen = model.phase == .ready && !model.lock.isLocked
        Button("Check Now") { Task { await model.check() } }.keyboardShortcut("r").disabled(model.isChecking || model.phase != .ready)
        Divider()
        Button(model.player.isPlaying ? "Pause" : "Play") { model.player.toggle() }.keyboardShortcut("p").disabled(!isOpen || model.player.length == 0)
        Button("Save a Copy…") { if let v = model.selected { model.saveCopy(of: v) } }.keyboardShortcut("s").disabled(!isOpen || model.selected?.recording == nil)
        Button("Export Everything…") { model.export(model.voicemails, title: "Voicemails") }.keyboardShortcut("e").disabled(!isOpen || model.isExporting || model.voicemails.isEmpty)
        Divider()
        Button("Lock Archive") { model.lock.lockNow() }.keyboardShortcut("l").disabled(!isOpen)
    }
}

/// Keeps the app running in the menu bar. The window is made here, not by SwiftUI,
/// so that starting at login does not open it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    let model = AppModel()
    private var window: NSWindow?
    private var timer: Timer?

    func show(_ section: AppModel.Section) {
        if !model.lock.isLocked { model.section = section }
        openWindow()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.settings.theme.apply()
        UNUserNotificationCenter.current().delegate = self
        Reminder.register()

        // The same question at launch, on wake and on a timer: is a check overdue?
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        let leaving = #selector(didLeaveMac)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: leaving, name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: leaving, name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { [model] event in
            model.lock.noteUse()
            return event
        }
        let timer = Timer(timeInterval: 30, repeats: true) { [model] _ in Task { @MainActor in await model.checkIfDue(trigger: "timer") } }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin, !LaunchOptions.current.startsInBackground { openWindow() }
        Task {
            await model.start()
            // Without an archive there is nothing to do in the background.
            if model.phase == .setup { openWindow() }
            await model.checkIfDue(trigger: "launch")
        }
    }

    @objc private func didLeaveMac() { model.lock.handle(.leftMac) }
    @objc private func didWake() { Task { await model.checkIfDue(trigger: "wake") } }

    /// Quitting in the middle would leave an unencrypted, half-written folder behind.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = model, backup = model.backup, restore = model.latestRestore
        guard model.isExporting || backup.isRunning || restore?.isRunning == true else { return .terminateNow }
        model.cancelExport()
        backup.cancel()
        restore?.cancel()
        Task {
            while model.isExporting || backup.isRunning || restore?.isRunning == true { try? await Task.sleep(for: .milliseconds(50)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: The window

    func openWindow() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task { await model.windowOpened() }
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: RootView().environment(model).frame(minWidth: 860, minHeight: 540))
        host.sceneBridgingOptions = [.toolbars, .title]
        host.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: host)
        window.title = "Voicemail Archiver"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.isRestorable = false // macOS would save a picture of the voicemails
        window.acceptsMouseMovedEvents = true // moving over the window counts as using it
        window.delegate = self
        window.setContentSize(NSSize(width: 1080, height: 720))
        window.center()
        window.setFrameAutosaveName("main")
        return window
    }

    /// Closing the window leaves only the menu bar item. Checks go on.
    func windowWillClose(_ notification: Notification) {
        model.windowClosed()
        NSApp.setActivationPolicy(.accessory)
    }

    /// By default an open sheet refuses to let the app quit, which also blocks a restart.
    func windowWillBeginSheet(_ notification: Notification) { Task { window?.attachedSheet?.preventsApplicationTerminationWhenModal = false } }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openWindow()
        return false
    }

    // MARK: The reminder's buttons

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await model.start()
        switch response.actionIdentifier {
        case Reminder.run: await model.check(trigger: "reminder")
        case Reminder.snooze: await model.remindTomorrow()
        case UNNotificationDefaultActionIdentifier: openWindow()
        default: break
        }
    }
}
