import AppKit
import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// Edits a recording (cut parts, crop, camera layouts, zoom, background) and exports to MOV, MP4 or GIF.
final class VideoEditors {
    static let shared = VideoEditors()
    private let windows = FileWindows()
    var onExported: ((URL) -> Void)?

    func open(_ url: URL) {
        windows.show(url) {
            let model = VideoEditorModel(url: url) { [weak self] in self?.onExported?($0) }
            let host = NSHostingController(rootView: VideoEditorView(model: model))
            host.sceneBridgingOptions = [.toolbars]   // the view's toolbar becomes the window's; the title stays the file's name
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            w.toolbarStyle = .unified
            w.setContentSize(CGSize(width: 1000, height: 720))
            return w
        }
    }
}

/// How large MOV and MP4 exports get. GIFs have their own size.
enum ExportQuality: String, CaseIterable {
    case high, medium, small

    var title: String {
        switch self {
        case .high: "High (up to 4K)"
        case .medium: "Medium (1080p)"
        case .small: "Small (1080p, 30 fps)"
        }
    }
    var fps: Int32 { self == .small ? 30 : 60 }
    /// The 1080p one fits any shape within 1920 (tall ones too) and never enlarges.
    var preset: String { self == .high ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHEVC1920x1080 }
    /// A video of this size is fine as it is.
    func allows(_ size: CGSize) -> Bool { self == .high || (self == .medium && max(size.width, size.height) <= 1920) }
}

@Observable
final class VideoEditorModel {
    let url: URL
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private let onExported: (URL) -> Void
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private let drawn = DrawnBackground()

    private(set) var recording: Recording?   // nil while loading
    private(set) var clips = Clips(duration: 0)
    /// The part of the screen picture to show; nil for all of it.
    private(set) var crop: VideoCrop?
    /// The zooms on the timeline, in the original's time: the user's own if there are any, else the automatic ones.
    private(set) var zooms: [Zoom] = []
    private var ownZooms: [Zoom]?
    /// A zoom has the keyboard, so ⌫ removes that and not a part of the video.
    var zoomFocused = false
    /// The zoom whose details are open.
    var openZoom: Int? { didSet { if openZoom != nil { openAnnotation = nil } } }
    var hasOwnZooms: Bool { ownZooms != nil }
    /// Callouts, arrows and the like, in the original's time; drawn in this order.
    private(set) var annotations: [VideoAnnotation] = []
    /// The annotation with handles on the preview.
    var selectedAnnotation: UUID?
    /// The annotation whose details are open. The inspector shows one thing, so opening one closes the zoom, and the other way round.
    var openAnnotation: UUID? { didSet { if openAnnotation != nil { openZoom = nil } } }
    /// An annotation on the lane or the preview has the keyboard, so ⌫ removes that and not a part of the video.
    var laneAnnotationFocused = false
    var canvasAnnotationFocused = false
    var annotationFocused: Bool { laneAnnotationFocused || canvasAnnotationFocused }
    /// A text field in the inspector has the keyboard, so Space and ⌫ go to it and not to Play and Delete.
    var typingText = false
    /// What draws the preview, for placing the annotations' handles; and whether its video has a webcam.
    private(set) var renderer: FrameRenderer?
    private(set) var rendererHasWebcam = false
    /// Where the webcam was dragged to; nil for its corner.
    private(set) var webcamPlace: CGPoint?
    /// The geometry of what the preview shows.
    private(set) var canvas: VideoCanvas?
    /// The whole screen picture at the playhead while crop mode is on.
    private(set) var cropPicture: CGImage?
    @ObservationIgnored private var wholeThumbnails: [CGImage] = []
    private(set) var thumbnails: [CGImage] = []
    private(set) var position = 0.0          // playhead, in the original's time
    private(set) var isPlaying = false
    private(set) var isExporting = false
    /// 0...1 while exporting.
    private(set) var exportProgress = 0.0
    private(set) var status = ""
    var selected = 0
    var effects = Settings.shared.videoEffects {
        didSet {
            guard effects != oldValue else { return }
            if recording?.track != nil { Settings.shared.videoEffects = effects }
            refreshPreview()
        }
    }

    var subtitles = Subtitles() {
        didSet {
            guard recording != nil, subtitles != oldValue else { return }
            subtitles.save(to: url)
            refreshPreview()
        }
    }
    private(set) var subtitleStatus = ""
    private(set) var isTranscribing = false
    /// 0...1 when Eave can tell how far it is.
    private(set) var subtitleProgress: Double?
    @ObservationIgnored private var transcription: Task<Void, Never>?

    var canZoom: Bool { recording?.track?.clicks.isEmpty == false }
    var hasWebcam: Bool { recording?.webcam != nil }
    var hasPointer: Bool { recording?.plain != nil }

    init(url: URL, onExported: @escaping (URL) -> Void) {
        self.url = url
        self.onExported = onExported
    }

    func load() async {
        guard recording == nil else { return }
        do {
            let recording = try await Recording.load(url)
            // Only zoom recordings start with effects: plain ones stay plain, and an export already has them.
            if recording.track == nil { effects.autoZoom = false; effects.background = false }
            clips = Clips.load(from: url, duration: recording.duration.seconds)
            crop = VideoCrop.load(from: url)
            webcamPlace = WebcamPlace.load(from: url)
            ownZooms = Zooms.load(from: url, duration: recording.duration.seconds)
            annotations = VideoAnnotations.load(from: url, duration: recording.duration.seconds)
            subtitles = Subtitles.load(from: url)
            self.recording = recording
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
                MainActor.assumeIsolated { self?.tick(time.seconds) }
            }
            await show()
            await loadThumbnails(recording)
        } catch { status = error.localizedDescription }
    }

    func close() {
        transcription?.cancel()
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
    }

    private func loadThumbnails(_ recording: Recording) async {
        let gen = AVAssetImageGenerator(asset: recording.screen)
        gen.maximumSize = CGSize(width: 200, height: 120)
        let count = 14
        let times = (0..<count).map { CMTime(seconds: recording.duration.seconds * (Double($0) + 0.5) / Double(count), preferredTimescale: 600) }
        for await result in gen.images(for: times) {
            if let image = try? result.image { wholeThumbnails.append(image); thumbnails.append(cropped(image)) }
        }
    }

    /// `image` is the whole screen picture at any size.
    private func cropped(_ image: CGImage) -> CGImage {
        guard let crop else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height), r = crop.rect
        return image.cropping(to: CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h).integral) ?? image
    }

    /// nil: back to the corner from Settings.
    func moveWebcam(to place: CGPoint?) {
        guard place != webcamPlace else { return }
        webcamPlace = place
        WebcamPlace.save(place, to: url)
        refreshPreview()
    }

    // MARK: Zooms

    var canAddZoom: Bool {
        recording?.track != nil
            && Zooms.adding(at: position, length: 3, amount: effects.zoom.amount, to: zooms, duration: clips.duration) != nil
    }

    /// A new zoom at the playhead; returns its number.
    func addZoom() -> Int? {
        guard let new = Zooms.adding(at: position, length: 3, amount: effects.zoom.amount, to: zooms, duration: clips.duration) else { return nil }
        setZooms(new.zooms)
        return new.index
    }

    var canSplitZoom: Bool { Zooms.splitting(at: position, in: zooms) != nil }

    /// The zoom at the playhead.
    var currentZoom: Int? { zooms.firstIndex { position >= $0.start && position < $0.end } }

    /// Splits the zoom at the playhead; returns the second part's number.
    func splitZoom() -> Int? {
        guard let new = Zooms.splitting(at: position, in: zooms) else { return nil }
        setZooms(new.zooms)
        return new.index
    }

    /// Moves the split between zoom `i` and the one before it.
    func moveZoomSplit(_ i: Int, to time: Double) {
        guard Zooms.isSplit(i, in: zooms) else { return }
        setZooms(Zooms.movingSplit(i, in: zooms, to: time))
    }

    func removeZoom(_ i: Int) {
        guard zooms.indices.contains(i) else { return }
        openZoom = nil
        var new = zooms
        new.remove(at: i)
        setZooms(new)
    }

    func moveZoom(_ i: Int, start: Double, end: Double) {
        guard zooms.indices.contains(i) else { return }
        setZooms(Zooms.moving(i, in: zooms, start: start, end: end, duration: clips.duration))
    }

    func setZoom(_ i: Int, amount: CGFloat, focus: CGPoint?) {
        guard zooms.indices.contains(i) else { return }
        var new = zooms
        new[i].amount = min(max(amount, Zooms.amounts.lowerBound), Zooms.amounts.upperBound)
        new[i].focus = focus
        setZooms(new)
    }

    /// Back to the zooms CleanerShot places itself.
    func automaticZooms() { setZooms(nil) }

    /// From the first change on, the zooms shown are the recording's own.
    private func setZooms(_ new: [Zoom]?) {
        guard new != ownZooms else { return }
        ownZooms = new
        if let new { zooms = new }
        Zooms.save(new, to: url)
        refreshPreview()
    }

    // MARK: Annotations

    func annotation(_ id: UUID?) -> VideoAnnotation? { annotations.first { $0.id == id } }

    /// The part of the whole screen that's shown.
    var view: CGRect { crop?.rect ?? CGRect(x: 0, y: 0, width: 1, height: 1) }

    func canAddAnnotation(_ kind: VideoAnnotation.Kind) -> Bool {
        recording != nil && VideoAnnotations.make(kind, at: position, duration: clips.duration, view: view, number: 1) != nil
    }

    /// A new annotation at the playhead, selected, with its details open.
    func addAnnotation(_ kind: VideoAnnotation.Kind) {
        guard let new = VideoAnnotations.make(kind, at: position, duration: clips.duration, view: view,
                                              number: VideoAnnotations.nextNumber(annotations, at: position)) else { return }
        player.pause()
        isPlaying = false
        setAnnotations(annotations + [new])
        selectedAnnotation = new.id
        openAnnotation = new.id
    }

    /// The selected annotation if it's at the playhead, else the top one there.
    var currentAnnotation: UUID? {
        if let n = annotation(openAnnotation ?? selectedAnnotation), n.visible(at: position) { return n.id }
        return annotations.last { $0.visible(at: position) }?.id
    }

    var canSplitAnnotation: Bool { annotation(currentAnnotation).flatMap { VideoAnnotations.split($0, at: position) } != nil }

    /// Splits the current annotation at the playhead and selects the second part.
    func splitAnnotation() {
        guard let i = annotations.firstIndex(where: { $0.id == currentAnnotation }),
              let (first, second) = VideoAnnotations.split(annotations[i], at: position) else { return }
        var new = annotations
        new[i] = first
        new.insert(second, at: i + 1)
        setAnnotations(new)
        selectedAnnotation = second.id
        openAnnotation = nil
    }

    func removeAnnotation(_ id: UUID?) {
        guard let id, annotation(id) != nil else { return }
        if openAnnotation == id { openAnnotation = nil }
        if selectedAnnotation == id { selectedAnnotation = nil }
        setAnnotations(annotations.filter { $0.id != id })
    }

    /// Replaces the annotation with the same id.
    func update(_ annotation: VideoAnnotation) {
        guard let i = annotations.firstIndex(where: { $0.id == annotation.id }), annotations[i] != annotation else { return }
        var new = annotations
        new[i] = annotation
        setAnnotations(new)
    }

    func timeAnnotation(_ id: UUID, start: Double, end: Double) {
        guard let n = annotation(id) else { return }
        update(VideoAnnotations.timed(n, start: start, end: end, duration: clips.duration))
    }

    /// Selects it and, if the playhead isn't on it, moves there so the preview shows it.
    func select(_ id: UUID) {
        selectedAnnotation = id
        guard let n = annotation(id), !n.visible(at: position) || clips.edited(position) == nil else { return }
        player.pause()
        isPlaying = false
        seek(min(n.start + VideoAnnotations.fade + 0.05, (n.start + n.end) / 2))
    }

    private func setAnnotations(_ new: [VideoAnnotation]) {
        guard new != annotations else { return }
        annotations = new
        VideoAnnotations.save(new, to: url)
        refreshPreview()
    }

    /// The middle of the picture as shown, in the whole screen's terms.
    var middle: CGPoint { crop?.whole(CGPoint(x: 0.5, y: 0.5)) ?? CGPoint(x: 0.5, y: 0.5) }

    /// The timeline's picture nearest `time` (in the original).
    func thumbnail(at time: Double) -> CGImage? {
        guard !thumbnails.isEmpty else { return nil }
        return thumbnails[min(max(Int(time / max(clips.duration, 0.001) * Double(thumbnails.count)), 0), thumbnails.count - 1)]
    }

    // MARK: Crop

    /// Shows the whole picture at the playhead with the crop rectangle on it.
    func startCropping() {
        guard let recording, cropPicture == nil else { return }
        player.pause()
        isPlaying = false
        let gen = AVAssetImageGenerator(asset: recording.screen)
        gen.maximumSize = CGSize(width: 2400, height: 2400)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let time = CMTime(seconds: min(position, max(0, clips.duration - 0.05)), preferredTimescale: 600)
        Task {
            for await result in gen.images(for: [time]) {
                do { cropPicture = try result.image } catch { status = error.localizedDescription }
            }
        }
    }

    func cancelCropping() { cropPicture = nil }

    /// Leaves crop mode with `new` as the crop; nil for the whole picture.
    func endCropping(_ new: VideoCrop?) {
        cropPicture = nil
        guard new != crop else { return }
        crop = new
        VideoCrop.save(crop, to: url)
        thumbnails = wholeThumbnails.map(cropped)
        refreshPreview()
    }

    // MARK: Playback

    private func tick(_ edited: Double) {
        isPlaying = player.rate != 0
        guard isPlaying else { return }   // while paused the playhead may rest inside a cut part
        position = clips.original(edited)
        selected = clips.index(at: min(position, clips.duration - 0.001))
    }

    func playPause() {
        if player.rate != 0 { player.pause(); isPlaying = false; return }
        if clips.nearestEdited(position) >= clips.editedDuration - 0.05 { seek(0) }
        player.play()
        isPlaying = true
    }

    /// `time` is in the original.
    func seek(_ time: Double) {
        position = min(max(time, 0), clips.duration)
        selected = clips.index(at: min(position, clips.duration - 0.001))
        player.seek(to: CMTime(seconds: clips.nearestEdited(position), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: Editing

    var canSplit: Bool { clips.canSplit(at: position) }

    func split() {
        guard let second = clips.split(at: position) else { return }
        selected = second
        clips.save(to: url)   // the video itself is the same
    }

    func toggleCut() {
        clips.setCut(!clips.all[selected].isCut, selected)
        clipsChanged()
    }

    var layout: VideoLayout {
        get { clips.all[selected].layout }
        set { clips.setLayout(newValue, selected); clipsChanged() }
    }

    func reset() {
        clips = Clips(duration: clips.duration)
        selected = 0
        clipsChanged()
    }

    private func clipsChanged() {
        clips.save(to: url)
        player.pause()
        isPlaying = false
        refreshPreview()
    }

    /// Puts the edited video in the player, at the playhead.
    private func show() async {
        guard let recording else { return }
        do {
            let video = try await EditedVideo(recording, clips, crop: crop, webcamPlace: webcamPlace, zooms: ownZooms)
            let item = AVPlayerItem(asset: video.asset)
            let shown = effects.zooms(for: video)
            item.videoComposition = try await effects.composition(for: video, zooms: shown, subtitles: visibleSubtitles, annotations: annotations, drawn: drawn)
            guard !Task.isCancelled else { return }
            renderer = (item.videoComposition?.instructions.first as? EffectsInstruction)?.renderer
            rendererHasWebcam = video.webcam != nil
            canvas = effects.canvas(for: video)
            let placed = ownZooms ?? clips.original(shown)
            if ownZooms == nil, placed != zooms { openZoom = nil }   // re-planned: the open one's number may be another zoom now
            zooms = placed
            player.replaceCurrentItem(with: item)
            await player.seek(to: CMTime(seconds: clips.nearestEdited(position), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        } catch { if !Task.isCancelled { status = error.localizedDescription } }
    }

    func pictureChanged() {
        drawn.clear()
        refreshPreview()
    }

    /// Shows the changed video; if it was playing, it plays on.
    private func refreshPreview() {
        guard recording != nil else { return }
        refresh?.cancel()
        refresh = Task {
            try? await Task.sleep(for: .milliseconds(100))   // dragging a slider changes it many times a second
            guard !Task.isCancelled else { return }
            let playing = player.rate != 0
            await show()
            if playing, !Task.isCancelled { player.play() }
        }
    }

    // MARK: Subtitles

    private var visibleSubtitles: [Cue] { subtitles.inVideo ? subtitles.edited(clips) : [] }

    func createSubtitles() {
        guard recording?.hasSound == true, !isTranscribing else { return }
        let settings = Settings.shared, engine = settings.subtitleEngine, login = EaveAccount.shared.login
        let language = settings.subtitleLanguage, translation = settings.subtitleTranslation
        // Deleted parts aren't sent anywhere. On this Mac they're transcribed too, so restoring one brings its subtitles.
        let silenced = engine == .eave ? clips.all.filter(\.isCut).map { $0.start...$0.end } : []
        isTranscribing = true
        subtitleStatus = "Reading the sound…"
        subtitleProgress = nil
        transcription = Task {
            do {
                if engine == .eave, login == nil { throw SubtitleError.notConnected }
                let audio = try await SpeechAudio.extract(from: url, silenced: silenced)
                defer { try? FileManager.default.removeItem(at: audio) }
                let cues = if engine == .eave, let login {
                    try await login.transcribe(audio, language: language, translation: translation.isEmpty ? nil : translation) { self.subtitleStatus = $0; self.subtitleProgress = $1 }
                } else {
                    try await LocalTranscriber.transcribe(audio, language: language) { self.subtitleStatus = $0 }
                }
                try Task.checkCancellation()
                if cues.isEmpty { throw SubtitleError.noSpeech }
                subtitles = Subtitles(cues: cues)
                subtitleStatus = ""
            } catch { subtitleStatus = Task.isCancelled ? "" : error.localizedDescription }
            isTranscribing = false
        }
    }

    func cancelSubtitles() { transcription?.cancel() }

    func saveSRT() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try Data(Subtitles.srt(subtitles.edited(clips)).utf8).write(to: file)
            status = "Saved \(file.lastPathComponent)"
        } catch { status = error.localizedDescription }
    }

    // MARK: Export

    func saveMOV() { export(ext: "mov", type: .mov) }
    func exportMP4() { export(ext: "mp4", type: .mp4) }

    private func export(ext: String, type: AVFileType) {
        let quality = Settings.shared.exportQuality
        run("Exporting…", fps: quality.fps) { recording, video, composition in
            // An untouched MOV is copied as is. Anything else is re-encoded, so cut parts and what's cropped away are
            // really gone from the file.
            let untouched = type == .mov && composition == nil && !video.clips.hasCuts && video.crop == nil && quality.allows(video.source.size)
            guard let session = AVAssetExportSession(asset: untouched ? recording.screen : video.asset,
                                                     presetName: untouched ? AVAssetExportPresetPassthrough : quality.preset)
            else { throw CaptureError.writeFailed }
            session.videoComposition = composition
            let out = Library.newURL(ext: ext)
            let watch = Task {
                for await state in session.states(updateInterval: 0.1) {
                    if case .exporting(let progress) = state { self.exportProgress = progress.fractionCompleted }
                }
            }
            defer { watch.cancel() }
            try await session.export(to: out, as: type)
            return out
        }
    }

    func exportGIF() {
        run("Making GIF…") { _, video, composition in
            let out = Library.newURL(ext: "gif")
            nonisolated(unsafe) let asset = video.asset   // made for this export; nothing changes it
            try await GIFMaker.make(from: asset, composition: composition, range: CMTimeRange(start: .zero, duration: asset.load(.duration)), to: out) {
                self.exportProgress = $0
            }
            return out
        }
    }

    private func run(_ message: String, fps: Int32 = 60, _ work: @escaping (Recording, EditedVideo, AVVideoComposition?) async throws -> URL) {
        guard let recording, !isExporting else { return }
        player.pause()
        isPlaying = false
        status = message
        isExporting = true
        exportProgress = 0
        let clips = clips, crop = crop, place = webcamPlace, zooms = ownZooms, effects = effects, subtitles = visibleSubtitles, annotations = annotations
        Task {
            do {
                let video = try await EditedVideo(recording, clips, crop: crop, webcamPlace: place, zooms: zooms)
                let out = try await work(recording, video, effects.composition(for: video, zooms: effects.zooms(for: video), subtitles: subtitles,
                                                                         annotations: annotations, drawn: drawn, fps: fps))
                status = "Saved \(out.lastPathComponent)"
                onExported(out)
            } catch { status = error.localizedDescription }
            isExporting = false
        }
    }
}

private struct VideoEditorView: View {
    @Bindable var model: VideoEditorModel
    @Bindable private var settings = Settings.shared
    @State private var showInspector = false
    @State private var showSubtitles = false

    var body: some View {
        VStack(spacing: 0) {
            if let picture = model.cropPicture {
                VideoCropView(picture: picture, crop: model.crop) { model.endCropping($0) } cancel: { model.cancelCropping() }
            } else {
                PlayerView(player: model.player)
                    .overlay {
                        if let canvas = model.canvas, canvas.webcam != nil, !isCut, model.layout == .overlay, !model.isExporting {
                            WebcamHandle(canvas: canvas, place: model.webcamPlace) { model.moveWebcam(to: $0) }
                        }
                    }
                    .overlay {
                        if !model.isPlaying, !model.isExporting, !isCut, model.layout != .camera { AnnotationHandles(model: model) }
                    }
                Divider()
                VStack(spacing: 10) {
                    Transport(model: model)
                    TimelinePanel(model: model)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .disabled(model.recording == nil || model.isExporting)
            }
        }
        .inspector(isPresented: $showInspector) {
            VideoInspector(model: model).inspectorColumnWidth(min: 300, ideal: 340, max: 400)
        }
        .toolbar { toolbar }
        .frame(minWidth: 760, minHeight: 520)
        .onChange(of: model.openZoom) { if model.openZoom != nil { showInspector = true } }
        .onChange(of: model.openAnnotation) { if model.openAnnotation != nil { showInspector = true } }
        // An inspector that shows an annotation follows the selection. Opening one from Zoom & Look takes a double-click,
        // so a click on the preview keeps the keyboard there for ⌫ and the arrow keys.
        .onChange(of: model.selectedAnnotation) { if model.openAnnotation != nil || model.selectedAnnotation == nil { model.openAnnotation = model.selectedAnnotation } }
        .task { await model.load() }
        .onDisappear { model.close() }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        let busy = model.recording == nil || model.isExporting || model.cropPicture != nil
        ToolbarItem {
            Button("Crop", systemImage: "crop") { model.startCropping() }
                .disabled(busy)
                .help(model.crop == nil ? "Show only a part of the screen" : "Change or remove the crop")
        }
        ToolbarItem {
            Button("Subtitles", systemImage: "captions.bubble") { showSubtitles.toggle() }
                .disabled(busy || model.recording?.hasSound != true)
                .help(model.recording?.hasSound == false ? "This recording has no sound" : "Turn speech into subtitles")
                .popover(isPresented: $showSubtitles, arrowEdge: .bottom) { SubtitlesView(model: model) }
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Toggle("Inspector", systemImage: "sidebar.trailing", isOn: $showInspector)
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help("Zoom, pointer, background and webcam, and the selected zoom or annotation (⌥⌘I)")
        }
        ToolbarSpacer(.fixed)
        ToolbarItem(placement: .primaryAction) {
            Menu("Export", systemImage: "square.and.arrow.up") {
                Section("Export As") {
                    Button("Movie (.mov)", systemImage: "film") { model.saveMOV() }
                    Button("MP4", systemImage: "play.rectangle") { model.exportMP4() }
                    Button("GIF", systemImage: "photo.stack") { model.exportGIF() }
                }
                Section("Movie and MP4 Quality") {
                    Picker("Quality", selection: $settings.exportQuality) {
                        ForEach(ExportQuality.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .labelStyle(.titleAndIcon)
            .disabled(busy)
            .help("Save the edited video as a new file. The recording itself isn't changed.")
        }
    }

    private var isCut: Bool { model.clips.all[model.selected].isCut }
}

/// The selected part's tools, play and time, and what's going on. A view of its own, so the playhead's ticks redraw only this.
private struct Transport: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Button("Split", systemImage: "square.split.2x1") { model.split() }
                    .keyboardShortcut("b")
                    .disabled(!model.canSplit)
                    .help("Split at the playhead (⌘B)")
                Button(isCut ? "Restore" : "Delete", systemImage: isCut ? "arrow.uturn.backward" : "trash") { model.toggleCut() }
                    .keyboardShortcut(model.zoomFocused || model.annotationFocused || model.typingText ? nil : KeyboardShortcut(.delete, modifiers: []))
                    .disabled(!model.clips.canCut(model.selected))
                    .help(isCut ? "Bring the selected part back" : "Leave the selected part out of the video (⌫). Split first to mark it.")
                    .accessibilityLabel(isCut ? "Restore Part" : "Delete Part")
                if model.hasWebcam {
                    Picker("Layout", selection: $model.layout) {
                        ForEach(VideoLayout.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(isCut)
                    .help("What the selected part shows")
                }
                if model.webcamPlace != nil {
                    Button("Webcam to Its Corner", systemImage: "arrow.down.right.circle") { model.moveWebcam(to: nil) }
                        .labelStyle(.iconOnly)
                        .help("Put the webcam back in the corner chosen in Settings")
                }
                Button("Reset", systemImage: "arrow.counterclockwise") { model.reset() }
                    .labelStyle(.iconOnly)
                    .disabled(model.clips.all.count == 1 && model.clips.all[0].layout == .overlay)
                    .help("Undo all splits, deleted parts and layouts")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button(model.isPlaying ? "Pause" : "Play", systemImage: model.isPlaying ? "pause.fill" : "play.fill") { model.playPause() }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .keyboardShortcut(model.typingText ? nil : KeyboardShortcut(.space, modifiers: []))
                    .help("Play or pause (Space)")
                (Text(time(model.clips.nearestEdited(model.position))).foregroundStyle(.primary)
                 + Text(" / \(time(model.clips.editedDuration))").foregroundStyle(.secondary))
                    .font(.callout.monospacedDigit())
                    .fixedSize()
                    .accessibilityLabel("Time")
            }
            HStack(spacing: 8) {
                Text(model.status).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if model.isExporting { ProgressView(value: model.exportProgress).frame(width: 120) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(.glass)
    }

    private var isCut: Bool { model.clips.all[model.selected].isCut }

    private func time(_ t: Double) -> String { Duration.seconds(t).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1))) }
}

/// The ruler and the lanes, each with its name on the left, and one playhead across them all.
private struct TimelinePanel: View {
    let model: VideoEditorModel
    private static let header: CGFloat = 150, gap: CGFloat = 8

    var body: some View {
        VStack(spacing: 5) {
            row { Color.clear.frame(height: 18) } lane: { TimeRuler(model: model).frame(height: 18) }
            row { LaneHeader(title: "Video", symbol: "film") { EmptyView() } } lane: { Timeline(model: model).frame(height: 48) }
            if model.recording?.track != nil {
                row { LaneHeader(title: "Zoom", symbol: "plus.magnifyingglass") { ZoomLaneButtons(model: model) } } lane: { ZoomLane(model: model).frame(height: 24) }
            }
            row { LaneHeader(title: "Annotations", symbol: "text.bubble") { AnnotationLaneButtons(model: model) } } lane: { AnnotationLane(model: model) }
        }
        .overlay {
            GeometryReader { geo in
                let x = Self.header + Self.gap + model.position * (geo.size.width - Self.header - Self.gap) / max(model.clips.duration, 0.001)
                Playhead().frame(width: 11, height: geo.size.height).offset(x: x - 5.5)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func row(@ViewBuilder header: () -> some View, @ViewBuilder lane: () -> some View) -> some View {
        HStack(spacing: Self.gap) {
            header().frame(width: Self.header)
            lane()
        }
    }
}

/// A knob in the ruler and a line down through the lanes.
private struct Playhead: View {
    var body: some View {
        VStack(spacing: 0) {
            UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 5.5, bottomTrailingRadius: 5.5, topTrailingRadius: 3)
                .fill(.red).frame(width: 11, height: 13)
            Rectangle().fill(.red).frame(width: 1.5)
        }
        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
    }
}

/// A lane's name and its buttons, left of the lane.
private struct LaneHeader<Buttons: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(.secondary)
            Text(title).lineLimit(1)
            Spacer(minLength: 0)
            buttons
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .font(.subheadline)
        .accessibilityElement(children: .contain)
    }
}

/// Seconds along the top of the lanes: click or drag to move the playhead.
private struct TimeRuler: View {
    let model: VideoEditorModel

    var body: some View {
        GeometryReader { geo in
            let duration = max(model.clips.duration, 0.001), scale = geo.size.width / duration
            // The first step that keeps the labels apart.
            let step = [1.0, 2, 5, 10, 15, 30, 60, 120, 300, 600].first { $0 * scale >= 64 } ?? 1200
            Canvas { ctx, size in
                var t = 0.0
                while t <= duration {
                    let x = t * scale
                    ctx.fill(Path(CGRect(x: x, y: size.height - 6, width: 1, height: 6)), with: .color(.secondary.opacity(0.6)))
                    if x + 30 < size.width {
                        let label = Text(Duration.seconds(t).formatted(.time(pattern: .minuteSecond))).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        ctx.draw(label, at: CGPoint(x: x + 4, y: size.height / 2 - 1), anchor: .leading)
                    }
                    for k in 1..<4 where t + step * Double(k) / 4 <= duration {
                        ctx.fill(Path(CGRect(x: (t + step * Double(k) / 4) * scale, y: size.height - 3, width: 1, height: 3)), with: .color(.secondary.opacity(0.35)))
                    }
                    t += step
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { model.seek($0.location.x / scale) })
        }
        .accessibilityHidden(true)   // the Video lane is the adjustable timeline
    }
}

/// The whole recording with its parts: click or drag to move the playhead and select a part. Deleted parts are dimmed.
private struct Timeline: View {
    let model: VideoEditorModel

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / max(model.clips.duration, 0.001)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(model.thumbnails.indices, id: \.self) { i in
                        Image(decorative: model.thumbnails[i], scale: 1).resizable().scaledToFill()
                            .frame(width: geo.size.width / CGFloat(model.thumbnails.count), height: geo.size.height).clipped()
                    }
                }
                .clipShape(.rect(cornerRadius: 7))
                ForEach(Array(model.clips.all.enumerated()), id: \.offset) { i, clip in
                    part(clip, selected: i == model.selected)
                        .frame(width: max(2, clip.length * scale - 2), height: geo.size.height)
                        .offset(x: clip.start * scale + 1)
                }
            }
            .background(.quaternary, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { model.seek($0.location.x / scale) })
        }
        .accessibilityElement()
        .accessibilityLabel("Timeline")
        .accessibilityValue("\(Int(model.position)) of \(Int(model.clips.duration)) seconds")
        .accessibilityAdjustableAction { model.seek(model.position + ($0 == .increment ? 1 : -1)) }
    }

    private func part(_ clip: Clip, selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(clip.isCut ? Color.black.opacity(0.75) : .clear)
            .strokeBorder(selected ? Color.accentColor : .white.opacity(0.5), lineWidth: selected ? 2.5 : 1)
            .overlay {
                if clip.isCut { Image(systemName: "trash").foregroundStyle(.white.opacity(0.7)) }
            }
            .overlay(alignment: .bottomLeading) {
                if model.hasWebcam, !clip.isCut {
                    Text(clip.layout.title).font(.caption2).lineLimit(1).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.6), in: .capsule).padding(5)
                }
            }
            .clipped()
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .none
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {}
}

enum GIFMaker {
    /// 15 fps, max 960 px wide, looping.
    @concurrent
    nonisolated static func make(from asset: AVAsset, composition: AVVideoComposition?, range: CMTimeRange, to url: URL, fps: Int = 15,
                                 progress: @MainActor @Sendable (Double) -> Void) async throws {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.videoComposition = composition
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 960, height: 960)
        let tol = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol

        let count = max(1, Int(range.duration.seconds * Double(fps)))
        let times = (0..<count).map { range.start + CMTime(value: CMTimeValue($0), timescale: CMTimeScale(fps)) }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw CaptureError.writeFailed
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / Double(fps)]] as CFDictionary
        var done = 0
        for await result in gen.images(for: times) {
            if let image = try? result.image { CGImageDestinationAddImage(dest, image, frameProps) }
            done += 1
            await progress(Double(done) / Double(count))
        }
        guard CGImageDestinationFinalize(dest) else { throw CaptureError.writeFailed }
    }
}
