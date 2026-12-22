import SwiftUI
import VoicemailCore

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            switch model.phase {
            case .starting: ProgressView()
            case .setup: SetupView()
            case .recovery(let key): RecoveryKeyView(key: key)
            case .needsKey: EnterKeyView()
            case .failed(let text): ContentUnavailableView("The archive could not be opened", systemImage: "exclamationmark.triangle", description: Text(text))
            // The content is taken away, not covered.
            case .ready: if model.lock.isLocked { LockView() } else { MainView() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Also reachable from setup, on a new Mac.
        .sheet(item: Bindable(model).restore) { RestoreView(restore: $0) }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            switch model.section {
            case .list(let scope): VoicemailsView(scope: scope)
            case .backup: BackupView()
            case .settings: SettingsView()
            case .home, nil: HomeView()
            }
        }
        .toolbar {
            // On every screen, so the window's top keeps one height.
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await model.check() } } label: {
                    if model.isChecking { ProgressView().controlSize(.small) } else { Label("Check Now", systemImage: "arrow.clockwise") }
                }
                .disabled(model.isChecking).help(model.isChecking ? "Checking for new voicemails" : "Check for new voicemails now")
                Button("Lock", systemImage: "lock") { model.lock.lockNow() }.help("Lock the archive")
            }
        }
        .sheet(item: $model.problemReport) { ProblemReportView(text: $0.value) }
        .alert("That did not work", isPresented: $model.actionProblem.isPresent) {} message: { Text(model.actionProblem ?? "") }
        .sheet(isPresented: Binding(get: { model.exporting != nil }, set: { if !$0 { model.closeExport() } })) { ExportView() }
    }
}

/// Something loaded for a sheet. Passing it as the `item` hands the content its value.
/// With `isPresented` the content can be built from the old, empty one.
struct Loaded<Value>: Identifiable {
    let id = UUID()
    let value: Value
}

extension Optional {
    var isPresent: Bool {
        get { self != nil }
        set { if !newValue { self = nil } }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.section) {
            row(.home)
            Section("Voicemails") { ForEach(AppModel.Scope.allCases) { s in row(.list(s), count: model.voicemails.count(where: s.includes)) } }.collapsible(false)
            Section("Archive") { row(.backup); row(.settings) }.collapsible(false)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { CheckStatusView() }
    }

    /// The tag comes last. With the badge outside it, clicks on the row do nothing.
    private func row(_ s: AppModel.Section, count: Int = 0) -> some View { Label(s.name, systemImage: s.symbol).badge(count).tag(s) }
}

struct CheckStatusView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Divider().padding(.bottom, 6)
            Text("Archived through").fontWeight(.semibold)
            Text(model.status?.archivedThrough.map(Format.moment) ?? "Never checked")
            NextCheckText(prefix: "Next check ").foregroundStyle(.secondary)
            if model.checkProblem != nil { Text("The last check failed. See Home.").foregroundStyle(Palette.warningText) }
            else if let missing = model.missingText { Text(missing).foregroundStyle(Palette.warningText) }
        }
        .font(.callout).padding(.horizontal, 16).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "in 12 min", kept current.
struct NextCheckText: View {
    let prefix: String
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let text = model.nextCheckText(now: context.date)
            Text(prefix.isEmpty ? text.prefix(1).uppercased() + text.dropFirst() : prefix + text)
        }
    }
}

private struct ProblemReportView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Report for the developer").font(.title2.bold())
            Text("It names versions and how Apple stores voicemail on this Mac. Nothing in it is about you or your voicemails. Read it, then paste it into an issue on GitHub. Issues are public.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView { Text(text).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                .frame(height: 240).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            HStack {
                Link("Open Issues", destination: URL(string: "https://github.com/AxialForge/voicemail-archiver/issues")!)
                Spacer()
                Button("Close") { dismiss() }
                Button(isCopied ? "Copied" : "Copy Report") {
                    NSPasteboard.general.clearContents()
                    isCopied = NSPasteboard.general.setString(text, forType: .string)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20).frame(width: 560)
    }
}

private struct ExportView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export").font(.title2.bold())
            switch model.exporting {
            case .running(let done, let total):
                ProgressView(value: Double(done), total: Double(max(total, 1))) { Text("\(done.formatted()) of \(Format.count(total, "voicemail", "voicemails"))") }
                HStack { Spacer(); Button("Cancel", action: model.cancelExport) }
            case .finished(let r):
                Text("\(Format.count(r.voicemails, "voicemail", "voicemails")) exported, \(Format.count(r.recordings, "recording", "recordings")). Open “Voicemails.html” in the folder to read and hear them.").fixedSize(horizontal: false, vertical: true)
                if r.problems > 0 { Text("\(Format.count(r.problems, "recording was", "recordings were")) damaged and left out.").foregroundStyle(Palette.warningText) }
                HStack {
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([r.folder]) }
                    Button("Done", action: model.closeExport).keyboardShortcut(.defaultAction)
                }
            case .failed(let text):
                Text(text).foregroundStyle(Palette.warningText).textSelection(.enabled)
                HStack { Spacer(); Button("Close", action: model.closeExport).keyboardShortcut(.defaultAction) }
            case nil: EmptyView()
            }
        }
        .padding(20).frame(width: 460).interactiveDismissDisabled(model.isExporting)
    }
}
