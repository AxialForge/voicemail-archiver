import AppKit
import FinderCore
import SwiftUI

@main
struct VoicemailFinderApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var model = FinderModel()

    var body: some Scene {
        Window("Voicemail Finder", id: "main") { FinderView(model: model) }
            .defaultSize(width: 640, height: 720)
            .commands { CommandGroup(replacing: .newItem) {} }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum Answer: String, CaseIterable, Identifiable {
    case both = "Yes, they show up and play", shown = "They show up but do not play"
    case no = "No, none show up", unsure = "Not checked yet"
    var id: Self { self }
}

@MainActor @Observable
final class FinderModel {
    /// `--home <folder>` looks at a made-up home folder instead of the real one.
    let testHome: URL? = {
        let all = CommandLine.arguments
        guard let i = all.firstIndex(of: "--home"), i + 1 < all.count else { return nil }
        return URL(fileURLWithPath: all[i + 1])
    }()
    var answer = Answer.unsure
    var access = VoicemailFinder.DiskAccess.off
    var report: FinderReport?
    var place = ""
    var searching = false
    var message = ""
    private let stopper = Stopper()

    func refresh() { access = testHome != nil ? .on : VoicemailFinder.diskAccess() }

    var text: String { report?.text(answers: ["Voicemails in the Mac's Phone app: \(answer.rawValue)"]) ?? "" }

    func search() {
        refresh()
        guard !searching else { return }
        searching = true; report = nil; message = ""
        stopper.set(false)
        let home = testHome ?? URL(fileURLWithPath: NSHomeDirectory()), stopper = stopper
        Task.detached(priority: .userInitiated) {
            let result = VoicemailFinder(home: home).run(progress: { name in Task { @MainActor in self.place = name } }, stop: { stopper.isSet })
            await MainActor.run { self.report = result; self.searching = false }
        }
    }

    func stop() { stopper.set(true) }

    func copy() {
        NSPasteboard.general.clearContents()
        message = NSPasteboard.general.setString(text, forType: .string) ? "Copied." : "Could not copy."
    }

    func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Voicemail Finder Report.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try text.write(to: url, atomically: true, encoding: .utf8); message = "Saved." }
        catch { message = "Could not save: \(error.localizedDescription)" }
    }
}

/// Lets the button stop the search on the other thread.
final class Stopper: @unchecked Sendable {
    private let lock = NSLock(); private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set(_ new: Bool) { lock.withLock { value = new } }
}

struct FinderView: View {
    @Bindable var model: FinderModel

    var body: some View {
        Form {
            Section {
                Text("Looks for voicemail on this Mac and describes only where it is and how it is stored. It changes nothing, uses no internet connection, and never shows callers, numbers, transcripts or sound.")
                    .foregroundStyle(.secondary)
            }
            Section("1. Look in the Mac's Phone app") {
                Picker("Do your voicemails show up there?", selection: $model.answer) {
                    ForEach(Answer.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Section("2. Full Disk Access") {
                if model.access == .on {
                    Label(model.testHome == nil ? "Full Disk Access is on" : "Using a made-up home folder", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text("macOS keeps voicemail private. Turn on Voicemail Finder in the list, then quit and reopen this app. You can turn it off again afterwards.")
                    if model.access == .unknown { Text("This app cannot tell whether it is on. You can search anyway.") }
                    Button("Open Full Disk Access Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                }
            }
            Section("3. Search") {
                if model.searching {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(model.place).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Spacer()
                        Button("Stop") { model.stop() }
                    }
                } else {
                    Button(model.report == nil ? "Look for Voicemail" : "Look Again") { model.search() }
                }
                if model.access == .off, !model.searching {
                    Text("Full Disk Access seems to be off. You can still search, but most places will be closed.").foregroundStyle(.secondary)
                }
                if let report = model.report { Text(report.summary).textSelection(.enabled) }
            }
            if model.report != nil {
                Section("4. Read the report, then copy it into the chat") {
                    ScrollView {
                        Text(model.text).font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 260)
                    HStack {
                        Button("Copy Report") { model.copy() }.buttonStyle(.borderedProminent)
                        Button("Save…") { model.save() }
                        Text(model.message).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 480)
        .onAppear { model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }
}
