import SwiftUI

/// What the host knows about people, for the kit's views: the name it shows,
/// the photo it draws, and whether they're around. Every field is optional;
/// a nil answer (or no host at all, `.none`) falls back to the kit's people
/// directory, exactly as without a host.
///
/// The closures run while a view draws, so reading observable host state there
/// keeps open screens live: a rename, a new photo or a presence change redraws
/// them. Nothing a host returns is sent to the server.
public struct TraxHostPeople: Sendable {
    /// The person's display name, already formatted by the host. nil or empty:
    /// the directory's name.
    public var name: @MainActor @Sendable (UUID) -> String?
    /// A short form for tight spots. TraxKit has none today; carried so every
    /// kit's hook has one shape. A host name is never split by the kit.
    public var shortName: @MainActor @Sendable (UUID) -> String?
    /// The host draws the person's photo itself, at `size` points (a square the
    /// kit clips to a circle). nil: the directory's photo, else initials.
    public var avatar: @MainActor @Sendable (UUID, CGFloat) -> AnyView?
    /// What the host shows for the person's presence right now. nil: nothing
    /// (the kit never infers presence from location).
    public var presence: @MainActor @Sendable (UUID) -> TraxHostPresence?

    public init(name: @escaping @MainActor @Sendable (UUID) -> String? = { _ in nil },
                shortName: @escaping @MainActor @Sendable (UUID) -> String? = { _ in nil },
                avatar: @escaping @MainActor @Sendable (UUID, CGFloat) -> AnyView? = { _, _ in nil },
                presence: @escaping @MainActor @Sendable (UUID) -> TraxHostPresence? = { _ in nil }) {
        self.name = name
        self.shortName = shortName
        self.avatar = avatar
        self.presence = presence
    }

    /// No host: the directory alone, no presence.
    public static let none = TraxHostPeople()
}

/// A person's presence as the host shows it. The host has already applied
/// their privacy (appear offline, hidden from this viewer), so the kit shows
/// exactly this and never more.
public enum TraxHostPresence: Sendable, Equatable {
    /// Here now.
    case active
    /// Connected, app not in front. Hosts draw this state on a dot, not in
    /// words: in words it isn't "Online", so the line reads like `lastSeen`.
    case background(lastSeen: Date?)
    /// Away; when they were last around, if known.
    case lastSeen(Date?)

    /// The one-line text: "Online", "Just now", "5m ago", "3h ago", "2d ago",
    /// a short date past a week, or "Offline" with no time.
    public func text(now: Date) -> String {
        switch self {
        case .active: return "Online"
        case .background(let d), .lastSeen(let d):
            guard let d else { return "Offline" }
            return Self.relative(d, now: now)
        }
    }

    /// The detail line's words: `text`, with "Last seen" before a time so it
    /// can't be read as the location's own age next to it ("Last seen 2h
    /// ago" beside "Updated 6 min ago").
    public func line(now: Date) -> String {
        let t = text(now: now)
        switch self {
        case .active: return t
        case .background(let d), .lastSeen(let d):
            guard d != nil else { return t }
            return t == "Just now" ? "Last seen just now" : "Last seen \(t)"
        }
    }

    static func relative(_ date: Date, now: Date) -> String {
        let mag = max(0, now.timeIntervalSince(date))
        if mag < 60 { return "Just now" }
        if mag > 7 * 86400 {
            let cal = Calendar.current
            return cal.component(.year, from: date) == cal.component(.year, from: now)
                ? date.formatted(.dateTime.month(.defaultDigits).day())
                : date.formatted(.dateTime.month(.defaultDigits).day().year(.twoDigits))
        }
        let seconds: Double, allowed: Set<Duration.UnitsFormatStyle.Unit>
        if mag < 3600 { seconds = floor(mag / 60) * 60; allowed = [.minutes] }
        else if mag < 86400 { seconds = floor(mag / 3600) * 3600; allowed = [.hours] }
        else { seconds = floor(mag / 86400) * 86400; allowed = [.days] }
        return "\(Duration.seconds(seconds).formatted(.units(allowed: allowed, width: .narrow))) ago"
    }
}

extension EnvironmentValues {
    @Entry public var traxHostPeople: TraxHostPeople = .none
}

public extension View {
    /// Show people in the kit's views as the host does: its names, its photos,
    /// its presence. Fields left nil keep the kit's own.
    func traxHostPeople(_ people: TraxHostPeople) -> some View {
        environment(\.traxHostPeople, people)
    }
}

/// The host's presence for a person as one quiet line, kept apart from the
/// location's own "Updated …": a chat bubble, not a pin. Nothing when the host
/// has nothing to show.
struct TraxHostPresenceLine: View {
    let personID: UUID
    var font: Font = .subheadline
    @Environment(\.traxHostPeople) private var host

    var body: some View {
        if let p = host.presence(personID) {
            // Relative times age on their own, like the hub's statuses.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Label(p.line(now: context.date), systemImage: "bubble.left.fill")
                    .font(font)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(p.line(now: context.date))
                    .accessibilityIdentifier("person.presence")
            }
        }
    }
}
