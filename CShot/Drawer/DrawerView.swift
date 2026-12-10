import SwiftUI
import AVFoundation
import ImageIO

struct DrawerView: View {
    let store: DrawerStore
    let actions: DrawerActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Bumped when the Mac, its displays or the user's session wake up, so the cards decode their pictures again:
    /// after a long while open the drawer could show gray cards until hovered (#1).
    @State private var wakes = 0

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 8) {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.items) {
                            DrawerCard(item: $0, store: store, actions: actions, wakes: wakes).transition(cardTransition)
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
        .onReceive(Self.wakeUps) { _ in wakes += 1 }
    }

    private static let wakeUps = {
        let center = NSWorkspace.shared.notificationCenter
        return center.publisher(for: NSWorkspace.didWakeNotification)
            .merge(with: center.publisher(for: NSWorkspace.screensDidWakeNotification),
                   center.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
    }()

    private var cardTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity),
            removal: .scale(scale: 0.9).combined(with: .opacity))
    }
}

private struct CardAction: Identifiable {
    let title: String
    let symbol: String
    var destructive = false
    /// Also shown as a button on the card (the toolbar fits five).
    var inToolbar = true
    var beta = false
    let run: () -> Void
    var id: String { title }
}

private struct DrawerCard: View {
    let item: DrawerItem
    let store: DrawerStore
    let actions: DrawerActions
    let wakes: Int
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
            if let done = store.uploads[item.url] { UploadBar(done: done) { actions.cancelShare(item) } }
            else if hovering { toolbar.transition(.opacity) }
        }
        .frame(width: 200, height: 125)
        .clipShape(.rect(cornerRadius: 12))
        .padding(4)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contextMenu {
            ForEach(cardActions) { a in
                Button(a.title, role: a.destructive ? .destructive : nil, action: a.run)
                    .badge(a.beta ? Text("Beta") : nil)
            }
            Divider()
            if store.uploads[item.url] != nil { Button("Cancel Upload") { actions.cancelShare(item) } }
            if item.link != nil {
                Button("Delete Shared Link") { actions.unshare(item) }.badge(Text("Beta"))
            }
            Button("Open With Default App") { NSWorkspace.shared.open(item.url) }
            Button("Remove from Drawer") { store.remove(item) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.isVideo ? "Screen recording" : "Screenshot")
        .accessibilityValue(store.uploads[item.url].map { "Uploading, \(Int($0 * 100)) percent" } ?? item.date.formatted(date: .abbreviated, time: .shortened))
        .accessibilityAddTraits(.isImage)
        .accessibilityActions {
            ForEach(cardActions) { a in Button(a.title, action: a.run) }
            if store.uploads[item.url] != nil { Button("Cancel Upload") { actions.cancelShare(item) } }
            Button("Remove from Drawer") { store.remove(item) }
        }
        .task(id: "\(item.id) \(wakes)") { thumbnail = await Thumbnail.load(item) }
    }

    /// The card's actions, shared by the hover toolbar, context menu and VoiceOver.
    private var cardActions: [CardAction] {
        let (openTitle, openSymbol) = switch item.openKind {
        case .trim: ("Edit & Export", "scissors")
        case .annotate: ("Annotate", "pencil.tip")
        case .external: ("Open", "arrow.up.forward.app")
        }
        var list = [
            CardAction(title: openTitle, symbol: openSymbol) { actions.open(item) },
            CardAction(title: "Copy", symbol: "doc.on.doc") { actions.copy(item) },
            CardAction(title: "Copy Link", symbol: "link", beta: true) { actions.share(item) },
        ]
        if !item.isVideo { list.append(CardAction(title: "Pin to Screen", symbol: "pin") { actions.pin(item) }) }
        list.append(CardAction(title: "Show in Finder", symbol: "folder", inToolbar: item.isVideo) {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        })
        list.append(CardAction(title: "Move to Trash", symbol: "trash", destructive: true) { store.trash(item) })
        return list
    }

    private var thumbnailLayer: some View {
        ZStack {
            // The whole capture, whatever its shape: a wide, short one would lose its sides if it filled the card.
            Rectangle().fill(.quaternary)
            if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFit() }
        }
        .frame(width: 200, height: 125)
        .contentShape(.rect)
        .onTapGesture(count: 2) { actions.open(item) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() } preview: {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 160).clipShape(.rect(cornerRadius: 8))
            }
        }
    }

    /// Bottom toolbar over a dark gradient, plus a remove button top-right.
    /// Only the buttons hit-test, so double-click and drag still reach the thumbnail between them.
    private var toolbar: some View {
        ZStack {
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            HStack(spacing: 6) {
                ForEach(cardActions.filter(\.inToolbar)) { CardIconButton(symbol: $0.symbol, title: $0.beta ? "\($0.title) (Beta)" : $0.title, action: $0.run) }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 7)
            CardIconButton(symbol: "xmark", title: "Remove from Drawer", diameter: 22) { store.remove(item) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(3)
        }
    }
}

/// Over a card while its capture uploads.
private struct UploadBar: View {
    let done: Double
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: min(max(done, 0), 1)).tint(.white)
            Text(done, format: .percent.precision(.fractionLength(0))).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.white)
            CardIconButton(symbol: "xmark", title: "Cancel Upload", diameter: 22, action: cancel)
        }
        .padding(.leading, 10).padding(.trailing, 3)
        .background(.black.opacity(0.7))
        .frame(maxHeight: .infinity, alignment: .bottom)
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
    /// Downsampled thumbnail (decoded at reduced size), off the main thread.
    static func load(_ item: DrawerItem) async -> NSImage? {
        await decode(item).map { NSImage(cgImage: $0, size: .zero) }
    }

    @concurrent
    private nonisolated static func decode(_ item: DrawerItem) async -> CGImage? {
        if item.isVideo {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 400, height: 400)
            return try? await gen.image(at: .zero).image
        }
        guard let src = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 400,
        ] as CFDictionary)
    }
}
