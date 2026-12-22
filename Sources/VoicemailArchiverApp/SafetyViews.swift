import SwiftUI
import VoicemailCore

/// The three questions for one voicemail.
struct SafetyDetails: View {
    let voicemail: Voicemail
    @Environment(AppModel.self) private var model

    var body: some View {
        if let report = model.safety(of: voicemail) {
            let isGone = voicemail.goneAt != nil
            VStack(alignment: .leading, spacing: 12) {
                Label(isGone ? (report.isSafe ? "Kept only here, and well protected" : "Kept only here, and not protected yet") : report.isSafe ? "Safe to delete for good" : "Not yet safe to delete for good",
                      systemImage: report.isSafe ? "checkmark.shield.fill" : "exclamationmark.shield")
                    .font(.headline).foregroundStyle(report.isSafe ? AnyShapeStyle(.green) : AnyShapeStyle(Palette.warningText))
                ForEach(report.checks) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: c.passed ? "checkmark.circle.fill" : "xmark.circle").foregroundStyle(c.passed ? .green : .orange).accessibilityLabel(c.passed ? "Yes" : "No")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.kind.title).fontWeight(.medium)
                            Text(c.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !report.isSafe { SafetyButtons(needsCheck: report.checks.contains { $0.kind != .backup && !$0.passed }, needsBackup: report.checks.contains { $0.kind == .backup && !$0.passed }) }
            }
        }
    }
}

private struct SafetyButtons: View {
    let needsCheck: Bool, needsBackup: Bool
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            if needsCheck { Button("Check Now") { Task { await model.check() } }.disabled(model.isChecking) }
            if needsBackup { Button("Open Backup") { model.section = .backup } }
        }
    }
}

/// One answer for the whole Deleted list of the Phone app.
struct TrashBanner: View {
    var isOnHome = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let trash = model.phoneTrash, n = trash.unsafe.count, isSafe = n == 0
        if trash.all > 0 {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSafe ? "checkmark.shield.fill" : "exclamationmark.shield").font(.title3).foregroundStyle(isSafe ? .green : .orange).frame(width: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isSafe ? "You can empty the Deleted list" : "Do not empty the Deleted list yet").fontWeight(.medium)
                    Text(isSafe ? "\(trash.all == 1 ? "The voicemail in it is" : "All \(trash.all) voicemails in it are") archived and in a checked backup. This counts what was there at the last check, \(model.status?.archivedThrough.map(Format.moment) ?? "").\(isOnHome ? "" : " Check again right before you empty it.")"
                         : "\(n) of \(Format.count(trash.all, "voicemail", "voicemails")) \(n == 1 ? "is" : "are") not safe yet. \(reason(trash.unsafe))")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if isOnHome, let first = trash.unsafe.first { Button("Show") { model.show(first) } }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(isOnHome ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.bar))
        }
    }

    /// The first thing that is in the way.
    private func reason(_ items: [Voicemail]) -> String {
        items.lazy.compactMap { model.safety(of: $0)?.checks.first { !$0.passed }?.detail }.first ?? ""
    }
}

private extension SafetyReport.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .archived: "Archived"
        case .recording: "Recording is whole"
        case .backup: "In a checked backup"
        }
    }
}
