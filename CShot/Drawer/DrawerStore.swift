import AppKit

struct DrawerItem: Codable, Identifiable, Hashable {
    var id = UUID()
    let url: URL
    let isVideo: Bool
    var date = Date.now
}

/// The list of recent captures shown in the drawer, persisted across launches.
@Observable
final class DrawerStore {
    private(set) var items: [DrawerItem] = []
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onOpen: ((DrawerItem) -> Void)?
    @ObservationIgnored var onPin: ((DrawerItem) -> Void)?

    @ObservationIgnored private let saveURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "drawer.json")
    }()

    init() {
        if let data = try? Data(contentsOf: saveURL),
           let saved = try? JSONDecoder().decode([DrawerItem].self, from: data) {
            items = saved.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        }
    }

    func add(_ url: URL, isVideo: Bool) {
        items.insert(DrawerItem(url: url, isVideo: isVideo), at: 0)
        changed()
    }

    /// Removes from the drawer; the file stays on disk.
    func remove(_ item: DrawerItem) {
        items.removeAll { $0.id == item.id }
        changed()
    }

    func trash(_ item: DrawerItem) {
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        remove(item)
    }

    /// Gives items for `url` a new identity so their thumbnails reload after the file changed.
    func refresh(_ url: URL) {
        for i in items.indices where items[i].url == url { items[i].id = UUID() }
        changed()
    }

    func clear() {
        items.removeAll()
        changed()
    }

    private func changed() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: saveURL, options: .atomic) }
        onChange?()
    }
}
