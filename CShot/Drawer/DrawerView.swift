import SwiftUI
import AVFoundation
import ImageIO

struct DrawerView: View {
    let store: DrawerStore

    var body: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.items) { DrawerCard(item: $0, store: store) }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            HStack {
                Text("\(store.items.count) capture\(store.items.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { store.clear() }.buttonStyle(.glass).controlSize(.small)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
        }
        .padding(8)
    }
}

private struct DrawerCard: View {
    let item: DrawerItem
    let store: DrawerStore
    @State private var thumbnail: NSImage?
    @State private var hovering = false

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
            }
            if item.isVideo {
                Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.white).shadow(radius: 4)
                    .opacity(hovering ? 0 : 1)
            }
            if hovering { actions }
        }
        .frame(width: 200, height: 125)
        .clipShape(.rect(cornerRadius: 12))
        .padding(4)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button("Copy") { Library.copyToPasteboard(item.url, isVideo: item.isVideo) }
            Button("Open") { NSWorkspace.shared.open(item.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button("Remove from Drawer") { store.remove(item) }
            Button("Move to Trash", role: .destructive) { store.trash(item) }
        }
        .task(id: item.id) { thumbnail = await Thumbnail.load(item) }
    }

    private var actions: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.35))
            HStack(spacing: 8) {
                iconButton("doc.on.doc", "Copy") { Library.copyToPasteboard(item.url, isVideo: item.isVideo) }
                iconButton("folder", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                iconButton("trash", "Move to Trash") { store.trash(item) }
            }
            VStack {
                HStack { Spacer(); iconButton("xmark", "Remove from Drawer") { store.remove(item) }.controlSize(.mini) }
                Spacer()
            }
            .padding(6)
        }
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .help(help)
    }
}

enum Thumbnail {
    /// Downsampled thumbnail, decoded off the main thread.
    nonisolated static func load(_ item: DrawerItem) async -> NSImage? {
        let cg: CGImage?
        if item.isVideo {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 400, height: 400)
            cg = try? await gen.image(at: .zero).image
        } else {
            cg = await Task.detached {
                guard let src = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(src, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 400,
                ] as CFDictionary)
            }.value
        }
        return cg.map { NSImage(cgImage: $0, size: .zero) }
    }
}
