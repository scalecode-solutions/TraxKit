import SwiftUI
import TraxKit
import MvAuth

struct ContentView: View {
    @State private var auth = AuthModel()

    var body: some View {
        #if DEBUG
        if let dev = DevSignIn.fromEnvironment() {
            TraxLabHost(userID: dev.user, server: .local, tokenProvider: { dev.token }, signOut: {})
        } else {
            signedIn
        }
        #else
        signedIn
        #endif
    }

    @ViewBuilder private var signedIn: some View {
        switch auth.state {
        case .loggedIn(let profile):
            if let id = UUID(uuidString: profile.userID) {
                TraxLabHost(userID: id, server: auth.server,
                            tokenProvider: { [auth] in await auth.accessToken() },
                            signOut: { auth.logOut() })
                    .id(id) // a fresh engine (and per-user store) per identity
            } else {
                // Never run as a made-up identity: a random id would get its own
                // empty store and post under nobody.
                ContentUnavailableView {
                    Label("Can't start", systemImage: "person.crop.circle.badge.exclamationmark")
                } description: {
                    Text("This account's id isn't a UUID, so mvTrax can't identify it.")
                } actions: {
                    Button("Sign out") { auth.logOut() }
                }
            }
        default:
            LoginView(auth: auth)
        }
    }
}

#if DEBUG
/// Debug-only: skip the login with a token minted from the LOCAL key (launch
/// environment TRAX_DEV_TOKEN + TRAX_DEV_USER). Only meaningful against the
/// local stack; compiled out of release builds.
struct DevSignIn {
    let token: String
    let user: UUID

    static func fromEnvironment() -> DevSignIn? {
        let e = ProcessInfo.processInfo.environment
        guard let t = e["TRAX_DEV_TOKEN"], let u = e["TRAX_DEV_USER"].flatMap(UUID.init(uuidString:)) else { return nil }
        return DevSignIn(token: t, user: u)
    }
}
#endif

/// Lab-only launch options (debug and release alike; harmless when unset).
enum LabLaunch {
    /// LAB_FRIEND=<uuid>: the person the Chats tab's conversation is with.
    static var friend: UUID? {
        ProcessInfo.processInfo.environment["LAB_FRIEND"].flatMap(UUID.init(uuidString:))
    }
    /// LAB_NICKNAME=<name>: what the Lab, as a host with its own names, calls
    /// LAB_FRIEND (handed to the kit through `traxDisplayNames`).
    static var nickname: String? {
        ProcessInfo.processInfo.environment["LAB_NICKNAME"].flatMap { $0.isEmpty ? nil : $0 }
    }
    /// LAB_HOST_PEOPLE=1: the Lab acts as a host that also draws LAB_FRIEND's
    /// photo and knows their presence (LAB_PRESENCE=active|background|away|none),
    /// through `traxHostPeople`. Me → Host people turns it off or renames them.
    static var hostPeople: Bool { ProcessInfo.processInfo.environment["LAB_HOST_PEOPLE"] == "1" }
    static var presence: String { ProcessInfo.processInfo.environment["LAB_PRESENCE"] ?? "away" }
    /// LAB_START=chats opens on the conversation, LAB_START=me on settings.
    static var startTab: LabTab {
        switch ProcessInfo.processInfo.environment["LAB_START"] {
        case "chats": .chats
        case "me": .me
        default: .trax
        }
    }
}

enum LabTab: Hashable { case chats, trax, pulse, me }

/// The dev host: builds a `TraxEngine` with the kit's own device location
/// engine (`TraxLocationEngine`, default no-op policy) and hosts it the way a
/// chat app does: a tab bar whose sheet overlaps the hub, and a conversation
/// that reads the kit's bridge. `LabSession` runs the engine app-wide from
/// sign-in; sign-out wipes it, as a production host does.
struct TraxLabHost: View {
    let userID: UUID
    let server: LabServer
    let signOut: () -> Void
    @State private var session: LabSession
    @State private var tab: LabTab = LabLaunch.startTab
    @State private var hostPeople = LabHostPeople()
    @Environment(\.scenePhase) private var phase

    init(userID: UUID, server: LabServer, tokenProvider: @escaping @Sendable () async -> String?,
         signOut: @escaping () -> Void) {
        self.userID = userID
        self.server = server
        self.signOut = signOut
        let config = TraxConfig(
            baseURL: server.traxBaseURL,
            currentUserID: userID,
            tokenProvider: tokenProvider
        )
        _session = State(initialValue: LabSession(engine: TraxEngine(config: config, host: TraxLocationEngine())))
    }

    var body: some View {
        TabView(selection: $tab) {
            LabChatsScreen(session: session, friend: LabLaunch.friend)
                .tabItem { Label("Chats", systemImage: "bubble.left.and.text.bubble.right.fill") }
                .tag(LabTab.chats)

            // The real thing, embedded: the host owns the nav chrome, so TraxKit
            // drops its own NavigationStack and we provide one for the toolbar.
            NavigationStack {
                LabHubScreen(session: session, signOut: endSession)
            }
            .tabItem { Label("Trax", systemImage: "mappin.and.ellipse") }
            .tag(LabTab.trax)

            StubScreen(title: "Pulse", systemImage: "waveform.path.ecg")
                .tabItem { Label("Pulse", systemImage: "waveform.path.ecg") }
                .tag(LabTab.pulse)

            // The kit's own settings, hosted the way a chat app's settings would.
            NavigationStack {
                TraxSettingsView(engine: session.engine) {
                    if LabLaunch.hostPeople {
                        Section("Host people") {
                            Toggle("Host people", isOn: Binding(get: { hostPeople.enabled }, set: { hostPeople.enabled = $0 }))
                                .accessibilityIdentifier("lab.host.toggle")
                            Button("Rename friend") { hostPeople.rename() }
                                .accessibilityIdentifier("lab.host.rename")
                        }
                    }
                    Section("Account") {
                        LabeledContent("Server", value: server.rawValue)
                        Button("Sign out", role: .destructive) { endSession() }
                    }
                }
            }
            .tabItem { Label("Me", systemImage: "person.crop.circle") }
            .tag(LabTab.me)
        }
        .tint(.tardisBlue)
        .modifier(LabHostPeopleModifier(model: hostPeople))
        .onAppear { session.start() }
        .onDisappear { session.stop() }
        .onChange(of: phase, initial: true) { _, p in session.setForeground(p != .background) }
    }

    /// Sign-out wipes this account's local store (production hosts do the same).
    private func endSession() {
        session.wipe()
        signOut()
    }
}

/// The kit's hub, holding the session while it's on screen.
private struct LabHubScreen: View {
    let session: LabSession
    let signOut: () -> Void
    @State private var hold = LabMapHold()

    var body: some View {
        TraxRootView(engine: session.engine, embedded: true, onSignOut: signOut)
            // The tint on the screen that owns the toolbar, as a host's
            // destination sets it: the bar uses that tint for its items.
            .tint(.tardisBlue)
            .onAppear { hold.arm(session) }
    }
}

/// Placeholder tab: gives the lab a genuine bottom tab bar that overlaps the
/// hub's sheet, mirroring a host app's chrome.
private struct StubScreen: View {
    let title: String
    let systemImage: String

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground).ignoresSafeArea()
                VStack(spacing: 12) {
                    Image(systemName: systemImage)
                        .font(.system(size: 46, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(title).font(.title2.bold())
                    Text("Stub screen, tab-bar reference only")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(title)
        }
    }
}

#Preview {
    ContentView()
        .tint(.tardisBlue)
}

/// What the Lab, as a host, knows about LAB_FRIEND. Observable, so a rename or
/// turning it off redraws the kit's open screens (the closures read it).
@MainActor @Observable
final class LabHostPeople {
    var enabled = true
    private(set) var renames = 0
    func rename() { renames += 1 }

    var nickname: String? {
        guard let n = LabLaunch.nickname else { return nil }
        return renames == 0 ? n : "\(n) \(renames + 1)"
    }
}

/// Installs the Lab's host people: names only (as before) without
/// LAB_HOST_PEOPLE, all of name, photo and presence with it, and nothing when
/// it's turned off in Me.
private struct LabHostPeopleModifier: ViewModifier {
    let model: LabHostPeople

    func body(content: Content) -> some View {
        let friend = LabLaunch.friend
        if !LabLaunch.hostPeople {
            let nickname = LabLaunch.nickname
            content.traxDisplayNames { id in id == friend ? nickname : nil }
        } else {
            content.traxHostPeople(TraxHostPeople(
                name: { [model] id in model.enabled && id == friend ? model.nickname : nil },
                avatar: { [model] id, size in
                    guard model.enabled, id == friend else { return nil }
                    return AnyView(LabHostPhoto(size: size))
                },
                presence: { [model] id in
                    guard model.enabled, id == friend else { return nil }
                    switch LabLaunch.presence {
                    case "active": return .active
                    case "background": return .background(lastSeen: Date().addingTimeInterval(-300))
                    case "none": return nil
                    default: return .lastSeen(Date().addingTimeInterval(-2 * 3600))
                    }
                }))
        }
    }
}

/// The Lab's stand-in for a host's photo: unmistakable, and findable by tests.
private struct LabHostPhoto: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Color.purple
            Image(systemName: "star.fill").font(.system(size: size * 0.45)).foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Host photo")
        .accessibilityIdentifier("lab.host.avatar")
    }
}
