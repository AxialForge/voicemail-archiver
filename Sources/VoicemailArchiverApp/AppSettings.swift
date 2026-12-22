import VoicemailCore
import Foundation
import Observation
import SwiftUI

/// The user's choices. Saved as they are made.
@MainActor @Observable
final class AppSettings {
    enum Interval: Int, CaseIterable, Identifiable {
        case quarterHour = 900, fiveMinutes = 300, minute = 60, day = 86_400, never = 0
        var id: Self { self }
        var name: String {
            switch self {
            case .quarterHour: "Every 15 minutes"
            case .fiveMinutes: "Every 5 minutes"
            case .minute: "Every minute"
            case .day: "Once a day"
            case .never: "Only when I ask"
            }
        }
    }

    var interval: Interval { didSet { defaults.set(interval.rawValue, forKey: "checkInterval") } }
    var isPaused: Bool { didSet { defaults.set(isPaused, forKey: "checksPaused") } }
    /// 0 means never.
    var reminderDays: Int { didSet { defaults.set(reminderDays, forKey: "reminderDays") } }

    enum Arrangement: String, CaseIterable, Identifiable {
        case date = "Date", person = "Person"
        var id: Self { self }
    }
    /// Whether this Mac writes down voicemails that came without words.
    var writesTranscripts: Bool { didSet { defaults.set(writesTranscripts, forKey: "writesTranscripts") } }
    /// How the lists are arranged.
    var arrangement: Arrangement { didSet { defaults.set(arrangement.rawValue, forKey: "arrangement") } }

    var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: "theme"); theme.apply() } }

    var schedule: CheckSchedule { CheckSchedule(interval: interval == .never ? nil : TimeInterval(interval.rawValue), isPaused: isPaused) }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        interval = (defaults.object(forKey: "checkInterval") as? Int).flatMap(Interval.init) ?? .quarterHour
        isPaused = defaults.bool(forKey: "checksPaused")
        writesTranscripts = defaults.object(forKey: "writesTranscripts") as? Bool ?? true
        arrangement = defaults.string(forKey: "arrangement").flatMap(Arrangement.init) ?? .date
        theme = defaults.string(forKey: "theme").flatMap(Theme.init) ?? .system
        reminderDays = defaults.object(forKey: "reminderDays") as? Int ?? 3
    }
}
