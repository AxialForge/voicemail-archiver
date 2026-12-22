import AppKit
import Contacts
import Foundation
import Observation
import VoicemailCore

@MainActor @Observable
final class AppModel {
    enum Phase: Equatable { case starting, setup, recovery(String), needsKey, failed(String), ready }
    enum Section: Hashable, Identifiable {
        case home, list(Scope), backup, settings
        var id: Self { self }
        var name: String {
            switch self {
            case .home: "Home"
            case .list(let s): s.rawValue
            case .backup: "Backup"
            case .settings: "Settings"
            }
        }
        var symbol: String {
            switch self {
            case .home: "house"
            case .list(let s): s.symbol
            case .backup: "externaldrive.badge.timemachine"
            case .settings: "gearshape"
            }
        }
    }
    enum Scope: String, CaseIterable, Identifiable {
        case inbox = "Voicemail", favorites = "Favorites", deleted = "Deleted", spam = "Spam", all = "Everything"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .inbox: "recordingtape"
            case .favorites: "star"
            case .deleted: "trash"
            case .spam: "exclamationmark.octagon"
            case .all: "tray.full"
            }
        }
        /// One in a mailbox this version does not know is only under Everything.
        func includes(_ v: Voicemail) -> Bool {
            switch self {
            case .inbox: v.mailbox == .inbox
            case .favorites: v.isFavorite
            case .deleted: v.mailbox == .deleted
            case .spam: v.mailbox == .spam
            case .all: true
            }
        }
    }
    enum ExportState: Equatable { case running(done: Int, total: Int), finished(Exporter.Result), failed(String) }

    private(set) var phase = Phase.starting
    var section: Section? = .home { didSet { if section != oldValue { query = ""; fixSelection() } } }
    private(set) var library = Library()
    var voicemails: [Voicemail] { library.voicemails }
    /// A voicemail the search leaves out is not shown, and stops playing.
    var query = "" { didSet { if query != oldValue, let selection, !visible.contains(where: { $0.id == selection }) { self.selection = nil } } }
    var selection: Int64? { didSet { if selection != oldValue { selectionChanged() } } }
    private(set) var status: Archive.Status?
    private(set) var lastRun: Archive.Run?
    private(set) var names = NameBook()
    private(set) var isChecking = false
    private(set) var checkProblem: String?
    @ObservationIgnored private var checkError: Error?
    /// What is most likely to help after a failed check.
    var checkHelp: ProblemReport.Help { checkProblem == nil ? .none : checkError.map(ProblemReport.help(for:)) ?? .none }
    /// Shown before it is copied, so that people see what they share.
    var problemReport: Loaded<String>?
    var actionProblem: String?
    private(set) var exporting: ExportState?
    private(set) var folder = LaunchOptions.current.archiveFolder
    let player = Player()
    let settings = AppSettings(defaults: LaunchOptions.current.defaults)
    let lock = ArchiveLock(options: LaunchOptions.current)
    let backup = BackupModel(options: LaunchOptions.current)
    let updates = UpdateModel(options: LaunchOptions.current)
    var restore: RestoreModel? { didSet { if let restore { latestRestore = restore } } }
    /// Kept apart from the sheet: when the app quits, macOS closes the sheet before asking whether it may.
    @ObservationIgnored private(set) var latestRestore: RestoreModel?

    @ObservationIgnored private var reader: ArchiveReader?
    @ObservationIgnored private let options = LaunchOptions.current
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var isWindowOpen = false
    @ObservationIgnored private var hasNames = false
    @ObservationIgnored private var contactsReload: Task<Void, Never>?
    @ObservationIgnored private var lastSelection: Int64?
    @ObservationIgnored private let exportStop = StopFlag()
    /// Covers checks that failed before the archive could note them.
    private var lastAttempt: CheckSchedule.Attempt?

    init() {
        lock.onLock = { [weak self] in self?.forgetContent() }
        NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.contactsChanged() }
        }
    }

    // MARK: Opening and setting up

    /// Safe to call from anywhere, any number of times.
    func start() async {
        if starting == nil {
            starting = Task {
                if Archive.exists(at: folder) { await open() }
                else if options.hasRememberedFolder { phase = .failed("There is no archive in \(folder.path). If it is on another drive, attach that drive. Voicemail Archiver keeps trying.") }
                else { phase = .setup }
            }
        }
        await starting?.value
    }

    private func open() async {
        do {
            let folder = folder, options = options
            reader = try await Task.detached { ArchiveReader(try Archive.open(at: folder, keyStore: options.keyStore)) }.value
            phase = .ready
            await refreshStatus()
            if isWindowOpen { await windowOpened() }
        } catch ArchiveError.keyMissing { phase = .needsKey } catch { phase = .failed("\(error)") }
    }

    /// Voicemails and contact names are only read while there is an unlocked window to show them in.
    func windowOpened() async {
        isWindowOpen = true
        guard phase == .ready else { return }
        if lock.isLocked { await unlock() } else { await loadContent() }
    }

    func unlock(passwordOnly: Bool = false) async {
        guard await lock.unlock(passwordOnly: passwordOnly) else { return }
        await loadContent()
        if let lastSelection { selection = lastSelection }
        lastSelection = nil
    }

    /// Locking drops what was read, so nothing private is left behind the lock screen.
    private func forgetContent() {
        player.stop()
        lastSelection = selection
        selection = nil
        library = Library()
        (query, actionProblem, problemReport) = ("", nil, nil)
        if restore?.isUnderWay != true { restore = nil } // one that has finished still has to be decided on
        names = NameBook()
        hasNames = false
    }

    private func loadContent() async {
        await refresh()
        await backup.readAll() // tells whether iCloud has everything
        if !hasNames {
            hasNames = true
            await loadNames()
        }
    }

    private func loadNames() async {
        let book: NameBook = if let home = options.home { .demo(home: home) } else { await .load() }
        if !lock.isLocked { names = book }
    }

    /// macOS sends this in bursts while contacts sync.
    private func contactsChanged() async {
        guard hasNames, isWindowOpen, !lock.isLocked else { return }
        contactsReload?.cancel()
        contactsReload = Task {
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            await loadNames()
        }
    }

    func windowClosed() {
        player.stop()
        isWindowOpen = false
        lock.cancel()
        lock.handle(.windowClosed)
    }

    /// Nil if the owner did not confirm.
    func recoveryKey() async -> String? {
        guard let id = reader?.archiveID, await lock.confirm("show the recovery key") else { return nil }
        return try? options.keyStore(id).load()?.recoveryKey
    }

    func choose(folder new: URL) -> String? {
        let path = new.resolvingSymlinksInPath().path
        let isLocal = (try? new.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal ?? true
        if !isLocal || path.contains("/Library/Mobile Documents") || path.contains("/Library/CloudStorage") {
            return "Choose a folder on this Mac or an attached drive. Shared and cloud folders are for backups only."
        }
        folder = Archive.exists(at: new) ? new : new.appendingPathComponent("Voicemail Archive")
        return nil
    }

    /// Makes a new archive, or opens the one already in the chosen folder.
    func createArchive() async {
        if Archive.exists(at: folder) {
            options.remember(folder: folder)
            await open()
            return await check()
        }
        do {
            phase = .recovery(try Archive.create(at: folder, keyStore: options.keyStore).key.recoveryKey)
            options.remember(folder: folder)
        } catch { phase = .failed("\(error)") }
    }

    func recoveryKeySaved() async {
        lock.openWithoutAsking() // a new, empty archive, and its maker is here
        await open()
        guard phase == .ready else { return }
        // On by default, as the setup screen says. The Settings screen turns it off.
        LoginItem.set(true)
        await check()
    }

    func unlock(with recoveryKey: String) async -> String? {
        do {
            let key = try MasterKey(recoveryKey: recoveryKey)
            try options.keyStore(Archive.open(at: folder, key: key).id).save(key)
        } catch { return "\(error)" }
        lock.openWithoutAsking() // the recovery key is stronger proof than a fingerprint
        await open()
        return nil
    }

    func sourceState() -> VoicemailSource.State { VoicemailSource.state(home: options.sourceHome, asksMac: options.usesRealData) }

    // MARK: Restoring

    func startRestore(from set: URL? = nil) { restore = RestoreModel(options: options, near: folder, source: set) }

    /// Makes a restored archive the one this app uses. The old one stays where it is.
    func use(_ restored: URL, typedKey: MasterKey?) async -> String? {
        guard !isChecking, !backup.isRunning else { return "Wait until the check or backup that is running has finished." }
        do {
            // On a new Mac the key is not in the Keychain yet.
            if let typedKey {
                let id = try Archive.open(at: restored, key: typedKey).id
                if try options.keyStore(id).load() == nil { try options.keyStore(id).save(typedKey) }
            }
        } catch { return "\(error)" }
        if phase == .setup { LoginItem.set(true) } // as setting up a new archive does
        forgetContent()
        lastSelection = nil
        (reader, status, lastRun, lastAttempt) = (nil, nil, nil, nil)
        folder = restored
        options.remember(folder: restored)
        phase = .starting
        if typedKey != nil { lock.openWithoutAsking() } // the recovery key is stronger proof than a fingerprint
        await open()
        return nil
    }

    // MARK: Reading

    func refresh() async {
        guard let reader else { return }
        guard !lock.isLocked else { return await refreshStatus() }
        do {
            let fresh = try await reader.library()
            // It may have locked while reading.
            if !lock.isLocked, fresh != library { library = fresh }
        } catch { checkProblem = "\(error)" }
        await refreshStatus()
    }

    private func refreshStatus() async {
        guard let reader, let (status, run) = try? await reader.status() else { return }
        self.status = status
        lastRun = run
    }

    func caller(_ v: Voicemail) -> String { v.caller.map(names.label(for:)) ?? "Unknown caller" }

    var scope: Scope? { if case .list(let s)? = section { s } else { nil } }
    var selected: Voicemail? { voicemails.first { $0.id == selection } }

    /// The open list. A search looks at names, numbers and words.
    var visible: [Voicemail] {
        guard let scope else { return [] }
        let words = query.split(separator: " ").map(String.init), digits = query.filter(\.isNumber)
        return voicemails.filter { v in
            guard scope.includes(v) else { return false }
            guard !words.isEmpty else { return true }
            if digits.count >= 3, !query.contains(where: \.isLetter) { return v.caller?.filter(\.isNumber).contains(digits) == true || v.words?.contains(query) == true }
            let text = [caller(v), v.caller ?? "", v.words ?? ""].joined(separator: " ")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    struct Person: Identifiable {
        let id: String, name: String, voicemails: [Voicemail]
    }

    /// The open list by person, whoever called last first. All numbers on one contact card are one person.
    var visiblePeople: [Person] {
        var order: [String] = [], groups: [String: [Voicemail]] = [:]
        for v in visible {
            let key = v.caller.map { names.card(for: $0) ?? Archive.senderKey($0) } ?? ""
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(v)
        }
        return order.map { Person(id: $0, name: caller(groups[$0]![0]), voicemails: groups[$0]!) }
    }

    func setFavorite(_ on: Bool, _ v: Voicemail) async {
        guard !lock.isLocked, let reader else { return }
        do { try await reader.setFavorite(on, v.id) } catch { actionProblem = "\(error)" }
        await refresh()
    }

    /// Other voicemails with exactly the same recording.
    func twins(of v: Voicemail) -> [Voicemail] {
        guard let sha = v.recording?.sha256 else { return [] }
        return voicemails.filter { $0.id != v.id && $0.recording?.sha256 == sha }
    }

    // MARK: Safe to delete

    /// The state of checks and backups can change at any moment, so the answer is worked out fresh.
    func safety(of v: Voicemail) -> SafetyReport? {
        library.safety[v.id].map { .evaluate($0, checks: .init(archivedThrough: status?.archivedThrough, lastWasGood: lastRun?.status == "ok" && checkProblem == nil), backups: backup.places(archive: folder)) }
    }

    /// The voicemails in the Phone app's Deleted list, and those of them that are not safe yet.
    var phoneTrash: (all: Int, unsafe: [Voicemail]) {
        let all = voicemails.filter { $0.mailbox == .deleted && $0.goneAt == nil }
        return (all.count, all.filter { safety(of: $0)?.isSafe != true })
    }

    func show(_ v: Voicemail) {
        section = .list(scope.map { $0.includes(v) ? $0 : .all } ?? Scope.allCases.first { $0.includes(v) } ?? .all)
        selection = v.id
    }

    private func fixSelection() { if let v = selected, let scope, scope.includes(v) { return }; selection = nil }
    private func selectionChanged() {
        writeProblem = nil
        guard let v = selected else { return player.stop() }
        Task { await player.load(v, reader) }
    }

    // MARK: Copies

    func saveCopy(of v: Voicemail) {
        guard let r = v.recording else { return }
        let panel = NSSavePanel()
        let day = Date(ms: v.receivedAt).formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        panel.nameFieldStringValue = Archive.safeName("\(day) \(caller(v))") + "." + (v.isVideo ? r.type : "m4a")
        panel.message = "The copy is not encrypted. Anyone who can open the file can play it."
        guard panel.runModal() == .OK, let url = panel.url, let reader, !lock.isLocked else { return }
        let names = names
        Task { do { try await reader.save(v, to: url, names: names) } catch { actionProblem = "\(error)" } }
    }

    var isExporting: Bool { if case .running? = exporting { true } else { false } }

    func export(_ items: [Voicemail], title: String) {
        guard !lock.isLocked, phase == .ready, !isExporting, !items.isEmpty else { return }
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories, panel.prompt) = (true, false, true, "Export Here")
        panel.message = "A new folder with \(Format.count(items.count, "voicemail", "voicemails")) will be made here. It is not encrypted: anyone who can open the folder can read and hear them."
        if let test = options.exportFolder { panel.directoryURL = URL(fileURLWithPath: test) }
        guard panel.runModal() == .OK, let parent = panel.url, !lock.isLocked else { return }
        let folder = folder, options = options, names = names, stop = exportStop
        let title = title + " " + Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        stop.clear()
        exporting = .running(done: 0, total: items.count)
        let report: @Sendable (Int, Int) -> Void = { [weak self] done, total in Task { @MainActor in if self?.isExporting == true { self?.exporting = .running(done: done, total: total) } } }
        Task {
            do {
                exporting = .finished(try await Task.detached(priority: .userInitiated) {
                    let e = Exporter(archive: try Archive.open(at: folder, keyStore: options.keyStore), name: names.label(for:))
                    e.isCancelled = { stop.isSet }
                    e.progress = report
                    return try e.export(items, title: title, into: parent)
                }.value)
            } catch is Cancelled { exporting = nil } catch { exporting = .failed("\(error)") }
        }
    }

    func cancelExport() { exportStop.set() }
    func closeExport() { if !isExporting { exporting = nil } }

    // MARK: Checking

    /// The latest try, whether or not the archive could write it down.
    private var latest: CheckSchedule.Attempt? { [lastRun?.attempt, lastAttempt].compactMap { $0 }.max { $0.startedAt < $1.startedAt } }

    /// Called at launch, on wake and by the timer.
    func checkIfDue(trigger: String) async {
        // A drive that was missing may be back.
        if case .failed = phase, Archive.exists(at: folder) { await open() }
        guard phase == .ready, !isChecking else { return }
        if settings.schedule.isDue(after: latest, now: Date()) { await check(trigger: trigger) }
        // After the check, so a backup has the latest.
        backup.runIfDue(folder: folder)
        updates.lookIfDue()
    }

    func check(trigger: String = "manual") async {
        guard !isChecking, phase == .ready else { return }
        isChecking = true
        defer { isChecking = false }
        let folder = folder, options = options, startedAt = Date()
        // Keeps macOS from slowing the check down while no window is open. The Mac may still sleep.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Archiving voicemails")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var hasNews = false
        do {
            let summary = try await Task.detached(priority: .utility) {
                if options.usesRealData, !VoicemailSource.hasFullDiskAccess() { throw ArchiveError.noAccess("your voicemails") }
                return try Importer(archive: try Archive.open(at: folder, keyStore: options.keyStore), home: options.sourceHome).run(trigger: trigger)
            }.value
            lastAttempt = .init(startedAt: startedAt, succeeded: true)
            hasNews = summary.newVoicemails + summary.changed + summary.newRecordings > 0
            (checkError, checkProblem) = (nil, nil)
        } catch ArchiveError.alreadyRunning {
            lastAttempt = .init(startedAt: startedAt, succeeded: false)
        } catch {
            lastAttempt = .init(startedAt: startedAt, succeeded: false)
            (checkError, checkProblem) = (error, "\(error)")
        }
        await refreshStatus()
        if lastAttempt?.succeeded == true { await bookReminder() }
        if isWindowOpen, hasNews || trigger == "manual" { await refresh() }
        // On its own, so that a slow one never holds up the next check.
        if lastAttempt?.succeeded == true { Task { await writeTranscripts() } }
    }

    func makeProblemReport() async {
        guard let error = checkError else { return }
        let home = options.sourceHome, isReal = options.usesRealData
        problemReport = Loaded(value: await Task.detached {
            ProblemReport.text(for: error, home: home, mayRead: !isReal || VoicemailSource.hasFullDiskAccess(), app: UpdateModel.current)
        }.value)
    }

    // MARK: Missing transcripts

    private(set) var isWriting = false
    private(set) var writeProblem: String?

    /// Runs after a check, also while the window is locked: the words go straight into the archive.
    func writeTranscripts(only id: Int64? = nil) async {
        guard !isWriting, phase == .ready, id != nil || settings.writesTranscripts else { return }
        isWriting = true
        defer { isWriting = false }
        writeProblem = nil
        let folder = folder, options = options
        do {
            let n = try await Task.detached(priority: .utility) {
                switch await OnDeviceSpeech.state() {
                case .ready: return try await TranscriptWriter(archive: try Archive.open(at: folder, keyStore: options.keyStore), listen: OnDeviceSpeech.listen).run(only: id)
                case .needsNewerMacOS, .noModel: return -1
                }
            }.value
            if n < 0, id != nil { writeProblem = "This Mac has no speech model for your language, or its macOS is older than version 26." }
            if n > 0, isWindowOpen { await refresh() }
        } catch { if id != nil { writeProblem = "It did not work this time. Try again later." } }
    }

    // MARK: The reminder

    private var lastGoodCheck: Date? { status?.archivedThrough.map(Date.init(ms:)) }

    func bookReminder() async {
        guard settings.reminderDays > 0, let lastGoodCheck else { return Reminder.cancel() }
        // macOS asks only once. Do it while the user is looking, not from the background.
        if isWindowOpen, options.usesRealData { await Reminder.askPermission() }
        await Reminder.book(lastCheck: lastGoodCheck, days: settings.reminderDays)
    }

    func remindTomorrow() async { if let lastGoodCheck { await Reminder.remindTomorrow(lastCheck: lastGoodCheck) } }

    // MARK: Words for the sidebar and the menu bar

    var needsAttention: Bool {
        if checkProblem != nil || backup.isLate { return true }
        switch phase {
        case .failed, .needsKey: return true
        default: return false
        }
    }

    func nextCheckText(now: Date) -> String {
        let now = max(now, Date()) // a view can ask with a time from before the last check
        if isChecking { return "running now" }
        if settings.isPaused { return "paused" }
        guard let next = settings.schedule.next(after: latest, now: now) else { return "when you ask" }
        let minutes = Int((next.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "in a moment" }
        return minutes < 60 ? "in \(minutes) min" : "in \(Int((Double(minutes) / 60).rounded())) hr"
    }

    var lastCheckText: String {
        guard let lastRun else { return "None yet" }
        switch lastRun.status {
        case "ok": return lastRun.newVoicemails > 0 ? Format.count(lastRun.newVoicemails, "new voicemail", "new voicemails") : lastRun.newRecordings > 0 ? Format.count(lastRun.newRecordings, "recording", "recordings") : "Nothing new"
        case "running": return isChecking ? "Running" : "Interrupted"
        default: return lastRun.status.capitalized
        }
    }

    /// Nil if every recording is archived.
    var missingText: String? {
        guard let n = status?.missingRecordings, n > 0 else { return nil }
        return "\(Format.count(n, "recording", "recordings")) not on this Mac yet"
    }
}
