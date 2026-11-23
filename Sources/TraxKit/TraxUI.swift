import SwiftUI
import UIKit

// Shared UI primitives for TraxKit — the glass pane and the member avatar.
// Themeable: the accent is the host's tint (the `.tint` style, which a host sets
// with `.tint(_:)`), not the app's AccentColor asset (`Color.accentColor`),
// no hard-coded brand colors, so the SPM matches whatever app embeds it. Mirrors
// PulseKit's PulseUI conventions.

extension View {
    /// Inline nav title.
    func traxInlineNavTitle(_ title: String) -> some View {
        self.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }

    /// The cardless glass pane (iOS 26 Liquid Glass; material fallback otherwise).
    @ViewBuilder
    func traxGlassPane(_ cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26, *) {
            self.glassEffect(.clear, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }
}

/// Member avatar: the host's photo when it draws one (`traxHostPeople.avatar`),
/// else the base64 thumbnail synced from the people directory
/// (`TraxContact.avatar` / `ContactEntity.avatar`), else an initials circle.
/// The directory's thumbnail is decoded once per person and cached.
public struct TraxAvatar: View {
    let id: UUID?
    let name: String?
    let avatarBase64: String?
    var size: CGFloat = 40

    @State private var image: UIImage?
    @Environment(\.traxHostPeople) private var host

    public init(id: UUID?, name: String?, avatarBase64: String?, size: CGFloat = 40) {
        self.id = id; self.name = name; self.avatarBase64 = avatarBase64; self.size = size
    }

    public var body: some View {
        Group {
            // The host's own photo first (it draws it from its own cache, so
            // nothing is decoded or read here), then the directory's, then
            // initials.
            if let id, let hosted = host.avatar(id, size) {
                hosted.scaledToFill()
            } else if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                // Initials on a wash of the host's tint. The text is .primary,
                // not white: the kit can't know the host's tint (it can't be
                // resolved to a colour), and white on a light tint, or on a
                // mid one in dark mode, misses AA. Primary on a 28% wash
                // clears 4.5:1 for any tint in both schemes (ContrastTests).
                Text(Self.initials(name))
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.5)   // a fixed-size disc: the only place text may shrink
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.tint.opacity(Self.washOpacity))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        // Keyed on the data too: an avatar that arrives (or changes) after the
        // first render replaces the initials.
        .task(id: AvatarKey(id: id, base64: avatarBase64)) { image = TraxAvatarCache.image(id: id, base64: avatarBase64) }
    }

    /// The tint wash behind initials (ContrastTests pins it).
    static let washOpacity = 0.28

    /// First and last name's initials ("Ada Byron King" → "AK", a middle name
    /// doesn't count); one name gives one letter; none gives "?".
    static func initials(_ name: String?) -> String {
        let words = (name ?? "").split(whereSeparator: \.isWhitespace)
        guard let first = words.first?.first else { return "?" }
        guard words.count > 1, let last = words.last?.first else { return String(first).uppercased() }
        return (String(first) + String(last)).uppercased()
    }
}

/// Identifies an avatar image cheaply: a new or changed image changes its
/// length or its tail, without hashing tens of KB on every render.
private struct AvatarKey: Hashable {
    let id: UUID?
    let length: Int
    let tail: Substring
    init(id: UUID?, base64: String?) {
        self.id = id
        length = base64?.utf8.count ?? 0
        tail = base64?.suffix(64) ?? ""
    }
    var cacheKey: NSString { "\(id?.uuidString ?? "-")-\(length)-\(tail)" as NSString }
}

/// Decodes + caches avatar thumbnails (base64 → UIImage once per image).
enum TraxAvatarCache {
    nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()

    static func image(id: UUID?, base64: String?) -> UIImage? {
        guard let id, let b64 = base64, !b64.isEmpty else { return nil }
        let key = AvatarKey(id: id, base64: b64).cacheKey // a new image is a new key
        if let cached = cache.object(forKey: key) { return cached }
        guard let data = Data(base64Encoded: b64), let img = UIImage(data: data) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
}
