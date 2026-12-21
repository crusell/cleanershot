import SwiftUI

/// The video editor's right-hand column: the zoom or annotation that's open, else the whole video's zoom and look.
/// It sits beside the preview, so a change shows while it's made.
struct VideoInspector: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        content.disabled(model.recording == nil || model.isExporting)
    }

    @ViewBuilder private var content: some View {
        if let id = model.openAnnotation, let n = model.annotation(id) {
            VStack(spacing: 0) {
                header(n.kind.title, symbol: n.kind.symbol) { model.openAnnotation = nil }
                AnnotationDetails(model: model, id: id)
            }
        } else if let i = model.openZoom, model.zooms.indices.contains(i) {
            VStack(spacing: 0) {
                header("Zoom \(i + 1)", symbol: "plus.magnifyingglass") { model.openZoom = nil }
                ZoomDetails(model: model, index: i)
            }
        } else {
            VideoEffectsView(effects: $model.effects, canZoom: model.canZoom, hasWebcam: model.hasWebcam, hasPointer: model.hasPointer) { model.pictureChanged() }
        }
    }

    /// What's open, and a way back to the video's own settings.
    private func header(_ title: String, symbol: String, done: @escaping () -> Void) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.headline)
            Spacer()
            Button("Done", action: done).help("Back to the video's zoom and look")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }
}
