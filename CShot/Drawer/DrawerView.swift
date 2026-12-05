import SwiftUI
import AVFoundation
import ImageIO

struct DrawerView: View {
    let store: DrawerStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 8) {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(store.items) {
                            DrawerCard(item: $0, store: store).transition(cardTransition)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                HStack {
                    Text("^[\(store.items.count) capture](inflect: true)")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { store.clear() }.buttonStyle(.glass).controlSize(.small)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
            }
        }
        .padding(8)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.28), value: store.items)
    }

    private var cardTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity),
            removal: .scale(scale: 0.9).combined(with: .opacity))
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
                Image(systemName: "video.fill").font(.caption2).padding(5)
                    .glassEffect(.regular, in: .circle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(6)
            }
            if hovering { actions }
        }
        .frame(width: 200, height: 125)
        .clipShape(.rect(cornerRadius: 12))
        .padding(4)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onTapGesture(count: 2) { store.onOpen?(item) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() } preview: {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 160).clipShape(.rect(cornerRadius: 8))
            }
        }
        .contextMenu {
            Button(item.isVideo ? "Trim & Export…" : "Annotate…") { store.onOpen?(item) }
            if !item.isVideo { Button("Pin to Screen") { store.onPin?(item) } }
            Button("Copy") { copy() }
            Button("Open With Default App") { NSWorkspace.shared.open(item.url) }
            Button("Show in Finder") { reveal() }
            Divider()
            Button("Remove from Drawer") { store.remove(item) }
            Button("Move to Trash", role: .destructive) { store.trash(item) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.isVideo ? "Screen recording" : "Screenshot")
        .accessibilityValue(item.date.formatted(date: .abbreviated, time: .shortened))
        .accessibilityAddTraits(.isImage)
        .accessibilityAction(named: item.isVideo ? "Trim and Export" : "Annotate") { store.onOpen?(item) }
        .accessibilityAction(named: "Copy") { copy() }
        .accessibilityAction(named: "Show in Finder") { reveal() }
        .accessibilityAction(named: "Remove from Drawer") { store.remove(item) }
        .accessibilityAction(named: "Move to Trash") { store.trash(item) }
        .task(id: item.id) { thumbnail = await Thumbnail.load(item) }
    }

    private func copy() { Library.copyToPasteboard(item.url, isVideo: item.isVideo) }
    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    private var actions: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.15))
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    iconButton(item.isVideo ? "scissors" : "pencil.tip", item.isVideo ? "Trim & Export" : "Annotate") { store.onOpen?(item) }
                    iconButton("doc.on.doc", "Copy", action: copy)
                    if !item.isVideo { iconButton("pin", "Pin to Screen") { store.onPin?(item) } }
                }
                HStack(spacing: 8) {
                    iconButton("folder", "Show in Finder", action: reveal)
                    iconButton("trash", "Move to Trash") { store.trash(item) }
                }
            }
            VStack {
                HStack { Spacer(); iconButton("xmark", "Remove from Drawer") { store.remove(item) }.controlSize(.mini) }
                Spacer()
            }
            .padding(6)
        }
    }

    private func iconButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).labelStyle(.iconOnly) }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .help(title)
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
