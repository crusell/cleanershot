import AppKit
import UniformTypeIdentifiers

nonisolated struct DrawerItem: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    let url: URL
    let isVideo: Bool
    var date = Date.now
    /// Public link once shared through the user's Cloudflare Worker.
    var link: URL?
    /// When `link` stops working; nil = never.
    var linkExpires: Date?

    /// What opening the item does: videos trim, PNGs annotate, anything else (GIF) opens in its default app.
    enum OpenKind { case trim, annotate, external }
    var openKind: OpenKind {
        isVideo ? .trim : url.pathExtension.lowercased() == "png" ? .annotate : .external
    }
}

/// What a drawer card can ask the app to do.
struct DrawerActions {
    let open: (DrawerItem) -> Void
    let copy: (DrawerItem) -> Void
    let pin: (DrawerItem) -> Void
    let share: (DrawerItem) -> Void
    let cancelShare: (DrawerItem) -> Void
    let unshare: (DrawerItem) -> Void
}

/// The list of recent captures shown in the drawer, persisted across launches.
@Observable
final class DrawerStore {
    private(set) var items: [DrawerItem] = []
    /// Files being uploaded and how far they are, 0...1.
    var uploads: [URL: Double] = [:]

    @ObservationIgnored private let saveURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "drawer.json")
    }()
    /// Serial, so saves land in order, and off the main thread.
    @ObservationIgnored private let io = DispatchQueue(label: "cshot.drawer.save", qos: .utility)

    init() {
        if let data = try? Data(contentsOf: saveURL),
           let saved = try? JSONDecoder().decode([DrawerItem].self, from: data) {
            items = saved.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        }
    }

    /// Adds a capture at the top, or moves it there if it's already listed (e.g. after editing).
    /// The fresh item identity also makes its thumbnail reload.
    func add(_ url: URL) {
        let isVideo = UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
        items.removeAll { $0.url == url }
        items.insert(DrawerItem(url: url, isVideo: isVideo), at: 0)
        save()
    }

    func setLink(_ link: URL?, expires: Date? = nil, for url: URL) {
        guard let i = items.firstIndex(where: { $0.url == url }) else { return }
        items[i].link = link
        items[i].linkExpires = expires
        save()
    }

    /// Removes from the drawer; the file stays on disk.
    func remove(_ item: DrawerItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func trash(_ item: DrawerItem) {
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        if item.isVideo {
            for extra in Sidecar.allCases { try? FileManager.default.trashItem(at: extra.url(for: item.url), resultingItemURL: nil) }
        }
        remove(item)
    }

    func clear() {
        items.removeAll()
        save()
    }

    private func save() {
        let items = items, url = saveURL
        io.async {
            if let data = try? JSONEncoder().encode(items) { try? data.write(to: url, options: .atomic) }
        }
    }
}
