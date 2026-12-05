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
            // Drag + double-click live on the thumbnail layer only. The action buttons are siblings
            // above it, not descendants: `.onDrag` on an ancestor swallows their mouse-downs on macOS.
            thumbnailLayer
            if item.isVideo {
                Image(systemName: "video.fill").font(.caption2).foregroundStyle(.white).padding(5)
                    .background(.black.opacity(0.6), in: .circle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(6)
                    .allowsHitTesting(false)
            }
            if hovering { actions.transition(.opacity) }
        }
        .frame(width: 200, height: 125)
        .clipShape(.rect(cornerRadius: 12))
        .padding(4)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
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

    private var thumbnailLayer: some View {
        ZStack {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: 200, height: 125)
        .contentShape(.rect)
        .onTapGesture(count: 2) { store.onOpen?(item) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() } preview: {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 160).clipShape(.rect(cornerRadius: 8))
            }
        }
    }

    /// Bottom toolbar over a dark gradient, plus a remove button top-right.
    /// Only the buttons hit-test, so double-click and drag still reach the thumbnail between them.
    private var actions: some View {
        ZStack {
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            HStack(spacing: 6) {
                CardIconButton(symbol: item.isVideo ? "scissors" : "pencil.tip",
                               title: item.isVideo ? "Trim & Export" : "Annotate") { store.onOpen?(item) }
                CardIconButton(symbol: "doc.on.doc", title: "Copy", action: copy)
                if !item.isVideo { CardIconButton(symbol: "pin", title: "Pin to Screen") { store.onPin?(item) } }
                CardIconButton(symbol: "folder", title: "Show in Finder", action: reveal)
                CardIconButton(symbol: "trash", title: "Move to Trash") { store.trash(item) }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 7)
            CardIconButton(symbol: "xmark", title: "Remove from Drawer", diameter: 22) { store.remove(item) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(3)
        }
    }
}

/// High-contrast circular icon button: white glyph on a dark disc, legible over any screenshot.
private struct CardIconButton: View {
    let symbol: String
    let title: String
    var diameter: CGFloat = 30
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        }
        .buttonStyle(Style(diameter: diameter, hovering: hovering))
        .onHover { hovering = $0 }
        .help(title)
    }

    private struct Style: ButtonStyle {
        let diameter: CGFloat
        let hovering: Bool
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        func makeBody(configuration: Configuration) -> some View {
            let base = reduceTransparency ? 1.0 : 0.68
            configuration.label
                .font(.system(size: diameter * 0.43, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: diameter, height: diameter)
                .background(
                    Color(white: configuration.isPressed ? 0.45 : hovering ? 0.28 : 0, opacity: hovering ? 0.95 : base),
                    in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(hovering ? 0.7 : 0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                // Hit target is never smaller than 28pt, whatever the visual size.
                .frame(width: max(diameter, 28), height: max(diameter, 28))
                .contentShape(.rect)
        }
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
