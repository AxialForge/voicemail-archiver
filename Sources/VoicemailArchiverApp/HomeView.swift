import SwiftUI
import VoicemailCore

struct HomeView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HomeSummary()
                HomeNumbers()
                HomeAttention()
                HomeTrash()
                HomeRecent()
                HomeChecks()
            }
            .padding(24).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Home").navigationSubtitle("")
    }
}

private struct HomeSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: model.needsAttention ? "exclamationmark.triangle.fill" : "checkmark.seal.fill").font(.system(size: 36))
                .foregroundStyle(model.needsAttention ? .orange : .green).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status?.archivedThrough.map { "Archived through \(Format.moment($0))" } ?? "Not archived yet").font(.title2.bold())
                if let problem = model.checkProblem {
                    Text(problem).foregroundStyle(Palette.warningText).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        switch model.checkHelp {
                        case .fullDiskAccess: Link("Open System Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!).buttonStyle(.bordered)
                        case .newVersion:
                            Link("Look for a New Version", destination: URL(string: "https://github.com/AxialForge/voicemail-archiver/releases/latest")!).buttonStyle(.bordered)
                            Button("Make a Report…") { Task { await model.makeProblemReport() } }
                        case .none: Button("Make a Report…") { Task { await model.makeProblemReport() } }
                        }
                    }
                    .padding(.top, 4)
                } else {
                    NextCheckText(prefix: "Next check ").foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct HomeNumbers: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let s = model.status {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                Tile(value: s.voicemails.formatted(), label: "voicemails archived", symbol: "recordingtape") { model.section = .list(.all) }
                Tile(value: s.withRecording.formatted(), label: "with a recording, \(s.bytes.formatted(.byteCount(style: .file)))" + (s.identical > 0 ? ", \(s.identical) identical" : ""), symbol: "waveform")
                Tile(value: s.withTranscript.formatted(), label: "with a transcript", symbol: "text.quote")
                Tile(value: s.goneButKept.formatted(), label: "gone from the Phone app, kept here", symbol: "tray.full")
            }
        }
    }
}

private struct Tile: View {
    let value: String, label: String, symbol: String
    var action: (() -> Void)?

    var body: some View { if let action { Button(action: action) { content }.buttonStyle(.plain) } else { content } }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.tint).frame(height: 22).accessibilityHidden(true)
            Text(value).font(.title.bold()).monospacedDigit()
            Text(label).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10)).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct HomeAttention: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let missing = model.voicemails.first { $0.recording == nil }, unread = model.voicemails.count { $0.hasUnreadTranscript && $0.words == nil }
        if model.updates.found != nil || model.backup.advice != nil || missing != nil || unread > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Worth a look").font(.headline)
                if let new = model.updates.found {
                    Notice(title: "Version \(new.version) is available", symbol: "arrow.down.circle",
                           detail: "You have \(UpdateModel.current). The page says what changed.", button: "See What's New") { NSWorkspace.shared.open(new.page) }
                }
                if let advice = model.backup.advice {
                    Notice(title: advice, symbol: "externaldrive.badge.exclamationmark", detail: "A backup is encrypted, and only needs your recovery key to be restored.", button: "Open Backup") { model.section = .backup }
                }
                if let missing {
                    Notice(title: model.missingText ?? "A recording is missing", symbol: "icloud.and.arrow.down", detail: "Play it once in the Phone app to bring it to this Mac. Every check tries again.", button: "Show") { model.show(missing) }
                }
                if unread > 0 {
                    Notice(title: "\(Format.count(unread, "transcript", "transcripts")) in a form this version cannot read", symbol: "text.badge.xmark", detail: "They are archived as they are, so a later version can read them.")
                }
            }
        }
    }
}

/// Whether the Phone app's Deleted list can be emptied.
private struct HomeTrash: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.phoneTrash.all > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Deleted in the Phone app").font(.headline)
                TrashBanner(isOnHome: true).clipShape(.rect(cornerRadius: 10))
            }
        }
    }
}

private struct Notice: View {
    let title: String, symbol: String, detail: LocalizedStringKey
    var button: LocalizedStringKey?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.orange).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let button { Button(button, action: action) }
        }
        .padding(12).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

private struct HomeRecent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recent = Array(model.voicemails.filter { $0.mailbox == .inbox }.prefix(4))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Latest voicemails").font(.headline)
                VStack(spacing: 0) {
                    ForEach(recent) { v in
                        Button { model.show(v) } label: { VoicemailRow(voicemail: v, name: model.caller(v)).padding(.horizontal, 12).padding(.vertical, 3).contentShape(.rect) }.buttonStyle(.plain)
                        if v.id != recent.last?.id { Divider().padding(.leading, 56) }
                    }
                }
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            }
        }
    }
}

private struct HomeChecks: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let runs = model.library.runs.prefix(6)
        if !runs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent checks").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow { Text("Time"); Text("Started by"); Text("Voicemails"); Text("Recordings"); Text("Result") }.font(.callout).foregroundStyle(.secondary)
                    ForEach(runs) { r in
                        GridRow {
                            Text(Format.moment(r.startedAt)).fontWeight(.medium)
                            Text(r.startedBy)
                            Text(r.newVoicemails.formatted()).monospacedDigit()
                            Text(r.newRecordings.formatted()).monospacedDigit()
                            Badge(r.status == "ok" ? "Complete" : r.status == "running" ? "Running" : r.status.capitalized, r.status == "ok" ? .good : .warning).help(r.note ?? "")
                        }
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            }
        }
    }
}

private extension Archive.Run {
    var startedBy: String {
        switch trigger {
        case "manual": "You"
        case "timer": "Schedule"
        case "wake": "Woke from sleep"
        case "launch": "App opened"
        case "reminder": "Reminder"
        case "settings", "resume": "Settings change"
        default: trigger.capitalized
        }
    }
}
