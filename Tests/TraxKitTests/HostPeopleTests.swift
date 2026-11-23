import Foundation
import SwiftUI
import Testing
@testable import TraxKit

/// The host-people hook: one path for names (the old `.traxDisplayNames`
/// writes into it), nothing from the host by default, and presence worded
/// exactly as the host words it, never more.
@MainActor
@Suite struct HostPeopleTests {
    let sam = UUID()
    var people: [UUID: TraxContact] { [sam: TraxContact(id: sam, name: "Sam Reed")] }

    @Test func noHostByDefault() {
        let env = EnvironmentValues()
        #expect(env.traxHostPeople.name(sam) == nil)
        #expect(env.traxHostPeople.avatar(sam, 40) == nil)
        #expect(env.traxHostPeople.presence(sam) == nil)
        #expect(env.traxDisplayNames.name(for: sam, people: people) == "Sam Reed")
    }

    @Test func theHostsNameIsTheOnePath() {
        var env = EnvironmentValues()
        env.traxHostPeople = TraxHostPeople(name: { [sam] in $0 == sam ? "Sunny" : nil })
        #expect(env.traxDisplayNames.name(for: sam, people: people) == "Sunny")
        // The old names-only setter lands in the same place and leaves the rest.
        env.traxHostPeople.presence = { _ in .active }
        env.traxDisplayNames = TraxDisplayNames { _ in "Sol" }
        #expect(env.traxHostPeople.name(sam) == "Sol")
        #expect(env.traxHostPeople.presence(sam) == .active)
    }

    @Test func presenceWording() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(TraxHostPresence.active.text(now: now) == "Online")
        #expect(TraxHostPresence.lastSeen(nil).text(now: now) == "Offline")
        #expect(TraxHostPresence.lastSeen(now.addingTimeInterval(-30)).text(now: now) == "Just now")
        #expect(TraxHostPresence.lastSeen(now.addingTimeInterval(-5 * 60 - 59)).text(now: now) == "5m ago")
        #expect(TraxHostPresence.lastSeen(now.addingTimeInterval(-3 * 3600 - 10)).text(now: now) == "3h ago")
        #expect(TraxHostPresence.lastSeen(now.addingTimeInterval(-2 * 86400 - 10)).text(now: now) == "2d ago")
        // Past a week: a short date, not a count.
        let old = TraxHostPresence.lastSeen(now.addingTimeInterval(-30 * 86400)).text(now: now)
        #expect(!old.hasSuffix("ago") && old != "Offline")
    }

    @Test func backgroundReadsAsAway() {
        // Connected but not in front: the host draws that state on a dot; in
        // words it isn't "Online".
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(TraxHostPresence.background(lastSeen: now.addingTimeInterval(-600)).text(now: now) == "10m ago")
        #expect(TraxHostPresence.background(lastSeen: nil).text(now: now) == "Offline")
    }

    @Test func theLineSaysLastSeen() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(TraxHostPresence.active.line(now: now) == "Online")
        #expect(TraxHostPresence.lastSeen(now.addingTimeInterval(-7200)).line(now: now) == "Last seen 2h ago")
        #expect(TraxHostPresence.background(lastSeen: now.addingTimeInterval(-10)).line(now: now) == "Last seen just now")
        #expect(TraxHostPresence.lastSeen(nil).line(now: now) == "Offline")
    }

    @Test func aFutureLastSeenIsJustNow() {
        // Clock skew between devices never shows "in 5m".
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(TraxHostPresence.lastSeen(now.addingTimeInterval(300)).text(now: now) == "Just now")
    }
}
