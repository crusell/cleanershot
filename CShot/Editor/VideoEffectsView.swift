import SwiftUI

/// Zoom choices, used in Settings and in the video editor.
struct ZoomOptions: View {
    @Binding var effects: VideoEffects

    var body: some View {
        Toggle("Zoom in on clicks", isOn: $effects.autoZoom)
        Group {
            Picker("Amount", selection: $effects.zoom.amount) {
                ForEach([1.5, 2, 2.5] as [CGFloat], id: \.self) { Text("\($0.formatted())×").tag($0) }
            }
            Picker("Speed", selection: $effects.zoom.speed) {
                Text("Slow").tag(ZoomStyle.Speed.slow)
                Text("Normal").tag(ZoomStyle.Speed.normal)
                Text("Fast").tag(ZoomStyle.Speed.fast)
            }
            Picker("Zoom out when quiet for", selection: $effects.zoom.hold) {
                ForEach([1.0, 2, 4], id: \.self) { Text("\($0.formatted()) s").tag($0) }
            }
            Toggle("Follow the mouse while zoomed in", isOn: $effects.zoom.followsMouse)
        }
        .pickerStyle(.segmented)
        .disabled(!effects.autoZoom)
    }
}

/// How the pointer is drawn in zoom recordings.
struct PointerOptions: View {
    @Binding var style: CursorStyle

    var body: some View {
        Picker("Pointer size", selection: $style.size) {
            ForEach([1, 1.5, 2, 3] as [CGFloat], id: \.self) { Text("\($0.formatted())×").tag($0) }
        }
        .pickerStyle(.segmented)
        Toggle("Hide the pointer when it's still", isOn: $style.hidesWhenStill)
    }
}

struct VideoBackgroundOptions: View {
    @Binding var effects: VideoEffects
    /// Called when a new picture replaces the old one, which `effects` alone doesn't show.
    var pictureChanged: () -> Void = {}
    @State private var picture = BackgroundPicture.load()

    var body: some View {
        Toggle("Background", isOn: $effects.background)
        HStack(spacing: 6) {
            ForEach(BackgroundStyle.gradients.indices, id: \.self) { i in
                swatch(LinearGradient(colors: BackgroundStyle.gradients[i], startPoint: .topLeading, endPoint: .bottomTrailing),
                       selected: !effects.useImage && effects.gradient == i, label: "Gradient \(i + 1)") { pick(gradient: i) }
            }
            if let picture {
                swatch(ImagePaint(image: Image(decorative: picture, scale: 1), scale: 26 / CGFloat(min(picture.width, picture.height))),
                       selected: effects.useImage, label: "Your picture") { pick(gradient: nil) }
            }
        }
        Button("Choose Picture…") {
            guard BackgroundPicture.choose() else { return }
            picture = BackgroundPicture.load()
            pick(gradient: nil)
            pictureChanged()
        }
        Slider(value: $effects.padding, in: 0.02...0.15) { Text("Padding") }.disabled(!effects.background)
    }

    /// nil = the user's picture.
    private func pick(gradient: Int?) {
        var new = effects
        new.background = true
        new.useImage = gradient == nil
        if let gradient { new.gradient = gradient }
        effects = new
    }

    private func swatch(_ fill: some ShapeStyle, selected: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 5).fill(fill).frame(width: 26, height: 26)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary, lineWidth: selected ? 2 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct WebcamOptions: View {
    @Binding var style: WebcamStyle

    var body: some View {
        Picker("Shape", selection: $style.shape) {
            Text("Circle").tag(WebcamStyle.Shape.circle)
            Text("Square").tag(WebcamStyle.Shape.square)
            Text("Wide").tag(WebcamStyle.Shape.wide)
        }
        .pickerStyle(.segmented)
        Picker("Size", selection: $style.size) {
            Text("Small").tag(WebcamStyle.Size.small)
            Text("Medium").tag(WebcamStyle.Size.medium)
            Text("Large").tag(WebcamStyle.Size.large)
        }
        .pickerStyle(.segmented)
        Picker("Position", selection: $style.corner) {
            Text("Bottom Right").tag(WebcamStyle.Corner.bottomRight)
            Text("Bottom Left").tag(WebcamStyle.Corner.bottomLeft)
            Text("Top Right").tag(WebcamStyle.Corner.topRight)
            Text("Top Left").tag(WebcamStyle.Corner.topLeft)
        }
        Toggle("Mirror", isOn: $style.mirrored)
        Toggle("White border", isOn: $style.border)
    }
}

struct WebcamZoomPicker: View {
    @Binding var style: WebcamStyle

    var body: some View {
        Picker("When the video zooms in", selection: $style.whileZoomed) {
            Text("Shrink the webcam").tag(WebcamStyle.WhileZoomed.shrink)
            Text("Keep its size").tag(WebcamStyle.WhileZoomed.same)
            Text("Hide it").tag(WebcamStyle.WhileZoomed.hide)
        }
    }
}

/// The video editor's popover.
struct VideoEffectsView: View {
    @Binding var effects: VideoEffects
    let canZoom: Bool
    let hasWebcam: Bool
    /// The recording's pointer is drawn by the editor, not part of the picture.
    let hasPointer: Bool
    let pictureChanged: () -> Void

    var body: some View {
        Form {
            Section {
                if canZoom { ZoomOptions(effects: $effects) }
                else { Text("Zoom needs clicks from Record with Zoom & Focus.").foregroundStyle(.secondary) }
            }
            if hasPointer { Section { PointerOptions(style: $effects.cursor) } }
            Section { VideoBackgroundOptions(effects: $effects, pictureChanged: pictureChanged) }
            if hasWebcam {
                Section("Webcam") {
                    WebcamOptions(style: $effects.webcam)
                    WebcamZoomPicker(style: $effects.webcam)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380, height: (hasWebcam ? 560 : canZoom ? 420 : 260) + (hasPointer ? 90 : 0))
    }
}
