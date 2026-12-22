import AVKit
import SwiftUI
import VoicemailCore

struct VoicemailsView: View {
    let scope: AppModel.Scope
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let items = model.visible
        HSplitView {
            List(selection: $model.selection) {
                if model.settings.arrangement == .person {
                    ForEach(model.visiblePeople) { p in
                        Section { ForEach(p.voicemails, content: row) } header: {
                            HStack { Text(p.name).lineLimit(1); Spacer(); Text(p.voicemails.count, format: .number).monospacedDigit() }.accessibilityElement(children: .combine)
                        }
                    }
                } else { ForEach(items, content: row) }
            }
            .overlay { if items.isEmpty { empty } }
            .safeAreaInset(edge: .top, spacing: 0) { if scope == .deleted, model.query.isEmpty, !items.isEmpty { TrashBanner() } }
            .frame(minWidth: 260, idealWidth: 330, maxWidth: 460)
            Group {
                if let v = model.selected { VoicemailDetail(voicemail: v).id(v.id) } else {
                    ContentUnavailableView("No voicemail selected", systemImage: "recordingtape", description: Text("Choose one to hear and read it."))
                }
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            Picker("Arrange by", selection: Bindable(model.settings).arrangement) {
                Text("By Date").tag(AppSettings.Arrangement.date)
                Text("By Person").tag(AppSettings.Arrangement.person)
            }
            .pickerStyle(.segmented).help("Arrange by date or by person")
        }
        .searchable(text: $model.query, prompt: "Name, number or words")
        .navigationTitle(scope.rawValue).navigationSubtitle(Format.count(items.count, "voicemail", "voicemails"))
    }

    /// The tag comes last, or clicks do nothing.
    private func row(_ v: Voicemail) -> some View {
        VoicemailRow(voicemail: v, name: model.caller(v), showsBox: scope == .all || scope == .favorites, hasTwin: !model.twins(of: v).isEmpty).contextMenu { VoicemailMenu(voicemail: v) }.tag(v.id)
    }

    @ViewBuilder private var empty: some View {
        if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) } else {
            ContentUnavailableView(scope == .spam ? "No spam" : scope == .favorites ? "No favorites" : scope == .deleted ? "Nothing deleted" : "No voicemails yet", systemImage: scope.symbol,
                                   description: Text(scope == .deleted ? "Voicemails you delete in the Phone app stay here." : scope == .spam ? "Voicemails that Apple files as junk appear here." : scope == .favorites ? "Click the star on a voicemail to keep it here." : "New ones appear after a check."))
        }
    }
}

struct VoicemailRow: View {
    let voicemail: Voicemail, name: String
    var showsBox = false, hasTwin = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(name: name, isGroup: false, category: voicemail.mailbox == .spam ? "spam" : "")
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if !voicemail.isRead { Circle().fill(.tint).frame(width: 7, height: 7).accessibilityLabel("Not heard yet") }
                    Text(name).fontWeight(.semibold).lineLimit(1)
                    if voicemail.isFavorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow).accessibilityLabel("Favorite") }
                    Spacer(minLength: 4)
                    Text(Format.brief(voicemail.receivedAt)).font(.callout).foregroundStyle(.secondary)
                }
                Text(voicemail.words ?? "No transcript").font(.callout).foregroundStyle(.secondary).lineLimit(2)
                HStack(spacing: 6) {
                    if voicemail.isVideo { Label("Video", systemImage: "video").labelStyle(.titleAndIcon) }
                    Text(Format.length(voicemail.duration))
                    if showsBox, voicemail.mailbox == .deleted { Badge("Deleted", .plain) }
                    if voicemail.goneAt != nil { Badge("Only here", .good).help("No longer in the Phone app. Kept in this archive.") }
                    if voicemail.recording == nil { Badge("No recording yet", .warning) }
                    if hasTwin { Badge("Identical", .plain).help("Another voicemail has exactly the same recording") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5).accessibilityElement(children: .combine)
    }
}

private struct VoicemailMenu: View {
    let voicemail: Voicemail
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Save a Copy…") { model.saveCopy(of: voicemail) }.disabled(voicemail.recording == nil)
        Button(voicemail.isFavorite ? "Remove from Favorites" : "Add to Favorites") { Task { await model.setFavorite(!voicemail.isFavorite, voicemail) } }
        Divider()
        Button("Copy Transcript") { copy(voicemail.words) }.disabled(voicemail.words == nil)
        Button("Copy Number") { copy(voicemail.caller) }.disabled(voicemail.caller == nil)
    }
}

@MainActor private func copy(_ text: String?) {
    guard let text else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

private struct VoicemailDetail: View {
    let voicemail: Voicemail
    @Environment(AppModel.self) private var model

    /// Names stay on one line. In a narrow window the button gives way first, then the name gets smaller.
    private func header(_ name: String, isRoomy: Bool) -> some View {
        let v = voicemail
        return HStack(spacing: 14) {
            Avatar(name: name, isGroup: false, category: v.mailbox == .spam ? "spam" : "", size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.title2.bold()).lineLimit(1).minimumScaleFactor(isRoomy ? 1 : 0.7).textSelection(.enabled).help(name)
                if let number = v.caller, Format.phone(number) != name { Text(Format.phone(number)).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled) }
            }
            .fixedSize(horizontal: isRoomy, vertical: false)
            Spacer(minLength: 0)
            Button(v.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: v.isFavorite ? "star.fill" : "star") { Task { await model.setFavorite(!v.isFavorite, v) } }
                .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3).foregroundStyle(v.isFavorite ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary)).help(v.isFavorite ? "Remove from Favorites" : "Add to Favorites")
            let save = Button("Save a Copy…", systemImage: "square.and.arrow.down") { model.saveCopy(of: v) }.disabled(v.recording == nil).help("Save a copy of the recording")
            if isRoomy { save.fixedSize() } else { save.labelStyle(.iconOnly) }
        }
    }

    var body: some View {
        let v = voicemail, name = model.caller(v)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ViewThatFits(in: .horizontal) {
                    header(name, isRoomy: true)
                    header(name, isRoomy: false)
                }
                if v.recording != nil { PlayerView(voicemail: v) } else {
                    Label("The recording is \(v.problem ?? "not here yet"). Play it once in the Phone app. Every check tries again.", systemImage: "icloud.and.arrow.down").foregroundStyle(Palette.warningText)
                }
                TranscriptView(voicemail: v)
                ForEach(model.twins(of: v)) { twin in
                    HStack {
                        Label("The same recording is also in the voicemail of \(Format.moment(twin.receivedAt))\(twin.mailbox == .deleted ? ", in Deleted" : ""). It is stored once.", systemImage: "equal.square")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Show") { model.show(twin) }
                    }
                }
                Divider()
                SafetyDetails(voicemail: v)
                Divider()
                Facts(voicemail: v)
            }
            .padding(24).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
}

private struct PlayerView: View {
    let voicemail: Voicemail
    @Environment(AppModel.self) private var model
    @State private var dragged: Double?

    var body: some View {
        @Bindable var player = model.player
        let isReady = player.current == voicemail.id && player.length > 0
        VStack(spacing: 10) {
            if let video = player.video { VideoSurface(player: video).aspectRatio(4 / 3, contentMode: .fit).frame(maxHeight: 320).clipShape(.rect(cornerRadius: 10)) }
            if let problem = player.problem { Text(problem).foregroundStyle(Palette.warningText) }
            HStack(spacing: 14) {
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 20)).frame(width: 42, height: 42).foregroundStyle(.white).background(.tint, in: .circle)
                }
                .buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button("Back 5 seconds", systemImage: "gobackward.5") { player.jump(to: player.time - 5) }.labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3).help("Back 5 seconds")
                TimelineView(.animation(minimumInterval: 0.1, paused: !player.isPlaying)) { _ in
                    let _ = player.jumps, now = dragged ?? player.time
                    HStack(spacing: 10) {
                        Text(clock(now)).monospacedDigit().foregroundStyle(.secondary)
                        Slider(value: Binding(get: { min(now, max(player.length, 0.1)) }, set: { dragged = $0 }), in: 0...max(player.length, 0.1)) { isDragging in
                            if !isDragging, let t = dragged { player.jump(to: t); dragged = nil }
                        }
                        .accessibilityLabel("Position")
                        Text(clock(player.length)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Picker("Speed", selection: $player.speed) { ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { Text("\(Double($0).formatted())×").tag($0) } }
                    .labelsHidden().fixedSize().help("Speed")
            }
            .disabled(!isReady)
        }
        .padding(14).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }

    private func clock(_ s: Double) -> String { Duration.seconds(s.rounded(.down)).formatted(.time(pattern: .minuteSecond)) }
}

private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        (view.controlsStyle, view.player) = (.none, player)
        view.allowsPictureInPicturePlayback = false
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) { if view.player !== player { view.player = player } }
}

/// Sentences light up as they are spoken. A click jumps there.
private struct TranscriptView: View {
    let voicemail: Voicemail
    @Environment(AppModel.self) private var model
    private var isUnsure: Bool { (voicemail.own?.confidence ?? 1) < 0.6 }
    private var missing: String {
        if voicemail.hasUnreadTranscript { return "There is a transcript, but in a form this version cannot read. It is archived all the same." }
        guard let own = voicemail.own else { return "The phone made no transcript." }
        return own.problem.map { "The phone made no transcript. \($0)" } ?? "The phone made no transcript, and this Mac heard no words in it."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Transcript").font(.headline)
                Spacer()
                if voicemail.words != nil { Button("Copy", systemImage: "doc.on.doc") { copy(voicemail.words) }.buttonStyle(.borderless) }
            }
            let timed = voicemail.wordParts.filter { $0.start != nil }
            if timed.count > 1, timed.count == voicemail.wordParts.count {
                TimelineView(.animation(minimumInterval: 0.2, paused: !model.player.isPlaying)) { _ in
                    let _ = model.player.jumps, now = model.player.time, current = model.player.isPlaying || now > 0 ? timed.lastIndex { $0.start! <= now + 0.05 } : nil
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(timed.enumerated()), id: \.offset) { n, part in
                            Button { model.player.jump(to: part.start!, play: true) } label: {
                                Text(part.text).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading).padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(n == current ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6)).contentShape(.rect)
                            }
                            .buttonStyle(.plain).help("Play from here").disabled(voicemail.recording == nil)
                        }
                    }
                    .padding(.horizontal, -8)
                }
            } else if let text = voicemail.words { Text(text).textSelection(.enabled) } else {
                Text(missing).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if voicemail.isWrittenHere {
                Label(isUnsure ? "Written by this Mac, which was not sure about it. Listen to be certain." : "Written by this Mac, because the phone made no transcript. It can contain mistakes.", systemImage: "desktopcomputer")
                    .font(.callout).foregroundStyle(isUnsure ? AnyShapeStyle(Palette.warningText) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
            }
            if voicemail.transcript == nil, voicemail.recording != nil {
                HStack {
                    Button(voicemail.own == nil ? "Write Transcript" : "Write Again") { Task { await model.writeTranscripts(only: voicemail.id) } }.disabled(model.isWriting)
                    if model.isWriting { ProgressView().controlSize(.small) }
                    if let problem = model.writeProblem { Text(problem).font(.callout).foregroundStyle(Palette.warningText) }
                }
            }
        }
        .font(.system(size: 15))
    }
}

private struct Facts: View {
    let voicemail: Voicemail

    var body: some View {
        let v = voicemail
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 7) {
            fact("Received", Date(ms: v.receivedAt).formatted(date: .complete, time: .shortened))
            fact("Length", Format.length(v.duration))
            fact("Mailbox", v.mailbox == .inbox ? "Voicemail" : v.mailbox == .spam ? "Spam" : v.mailbox == .deleted ? "Deleted" : "Unknown to this version")
            if let t = v.trashedAt { fact("Deleted", "\(Format.moment(t)), or a little earlier") }
            if let t = v.goneAt { fact("Phone app", "No longer there since \(Format.moment(t)). Kept here.") }
            if let r = v.recipient { fact("Your line", Format.phone(r)) }
            if let r = v.recording { fact("File", "\(r.type.uppercased()), \(r.size.formatted(.byteCount(style: .file)))") }
        }
        .font(.callout)
    }

    private func fact(_ title: LocalizedStringKey, _ text: String) -> some View { GridRow { Text(title).foregroundStyle(.secondary); Text(text).textSelection(.enabled) } }
}
