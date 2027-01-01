import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// One completed Home hold can prepare one idle camera during sheet presentation.
/// Permission prompts and actual capture stay with the visible view.
@MainActor final class FoodCameraPreparation {
    private var pending: Task<FoodDepthCamera?, Never>?

    init() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            pending = FoodDepthCamera.prepare()
        }
    }

    fileprivate func take() -> Task<FoodDepthCamera?, Never>? {
        defer { pending = nil }
        return pending
    }

    deinit { pending?.cancel() }
}

/// Food photos stay in memory. Only the chosen item is requested from Photos.
@MainActor struct FoodCaptureView: View {
    let preparation: FoodCameraPreparation?
    let onCapture: (Data, FoodDepthMeasurement?, Date) -> Void
    let onCancel: () -> Void

    private enum CameraState { case checking, ready, denied, unavailable }
    @Environment(\.scenePhase) private var scenePhase
    @Binding var photoServer: MealAssistantRelay?
    #if DEBUG
    var onDepthIssue: ((String?) -> Void)? = nil
    #endif
    @State private var showRecognitionSetup = false
    @State private var state = CameraState.checking
    @State private var lidar: FoodDepthCamera?
    @State private var retryDepth = false
    @State private var retake = false
    @State private var guide = FoodCameraGuide.neutral
    @State private var shutter = FoodCameraShutter()
    @State private var selection: PhotosPickerItem?
    @State private var shutterTime = Date()
    @State private var takingPhoto = false
    @State private var finished = false
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let lidar {
                FoodDepthPreview(camera: lidar)
                    .task(id: ObjectIdentifier(lidar)) {
                        guard !Task.isCancelled, !finished, self.lidar === lidar else { return }
                        let started = await lidar.start { [weak camera = lidar] hint in
                            guard let camera, self.lidar === camera, !finished, !takingPhoto,
                                  selection == nil, !showRecognitionSetup else { return }
                            guide = hint
                        }
                        guard !Task.isCancelled, !finished, self.lidar === lidar else { return }
                        if started { state = .ready }
                        else { recoverDepth() }
                    }
            } else if state == .ready {
                FoodCameraPreview(shutter: shutter, receive: { receive($0) }, cancel: cancel)
                    .ignoresSafeArea()
            }
            VStack(spacing: 16) {
                HStack {
                    Button(action: cancel) {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                    .accessibilityLabel("Luk")
                    Spacer()
                    Button { showRecognitionSetup = true } label: {
                        let automatic = photoServer?.recognizesAutomatically == true
                        let title = photoServer?.includesLabels == true ? "OpenAI · Auto" :
                            (automatic ? "Aktivér vareopslag" : "Genkendelse")
                        ViewThatFits(in: .horizontal) {
                            Label(title, systemImage: automatic ? "sparkles" : "slider.horizontal.3")
                                .fixedSize()
                            Image(systemName: automatic ? "sparkles" : "slider.horizontal.3")
                        }
                        .font(.subheadline.weight(.medium)).padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44)
                        .background(.black.opacity(0.7), in: Capsule())
                    }
                    .accessibilityLabel(photoServer?.includesLabels == true
                        ? "Automatisk madgenkendelse med OpenAI. Indstillinger"
                        : (photoServer?.recognizesAutomatically == true ? "Aktivér vareopslag og etiketter" : "Indstil madgenkendelse"))
                    .disabled(takingPhoto || selection != nil)
                    #if DEBUG
                    .disabled(FoodDepthTrial.enabled)
                    .opacity(FoodDepthTrial.enabled ? 0 : 1)
                    .accessibilityHidden(FoodDepthTrial.enabled)
                    #endif
                    Spacer()
                    photoPicker
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.65), in: Circle())
                        .opacity(state == .ready ? 1 : 0)
                        .disabled(state != .ready)
                        #if DEBUG
                        .disabled(FoodDepthTrial.enabled)
                        .opacity(FoodDepthTrial.enabled ? 0 : 1)
                        .accessibilityHidden(FoodDepthTrial.enabled)
                        #endif
                }
                #if DEBUG
                if FoodDepthTrial.enabled {
                    Text("Måleprøve · OpenAI · ingen log\nPlant underlag uden vægt i billedet.")
                        .font(.subheadline).padding(6).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
                }
                #endif
                Spacer()
                switch state {
                case .checking:
                    ProgressView()
                case .ready:
                    Text(retake && guide == .neutral ? "Tag billedet igen" : guide.rawValue)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityHint(lidar == nil ? "Kamera uden LiDAR" : "LiDAR klar")
                    Button {
                        guard !takingPhoto else { return }
                        shutterTime = Date()
                        if let lidar {
                            takingPhoto = true
                            lidar.capture { data, volume, issue in
                                guard !finished, self.lidar === lidar else { return }
                                if data == nil {
                                    takingPhoto = false
                                    retake = true
                                    recoverDepth()
                                } else {
                                    receive(data, volume: volume, issue: issue)
                                }
                            }
                        } else if let camera = shutter.camera {
                            takingPhoto = true
                            camera.takePicture()
                        }
                    } label: {
                        Circle().fill(.white).padding(5)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                            .frame(width: 72, height: 72)
                    }
                    .disabled(takingPhoto || selection != nil)
                    .accessibilityLabel("Tag billede")
                case .denied, .unavailable:
                    Image(systemName: "camera").font(.largeTitle)
                    Text(state == .denied ? "Kameraadgang er slået fra" : "Kameraet er ikke tilgængeligt")
                        .font(.headline)
                    if state == .denied && AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                        Button(Texts_HomeView.openSettings) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }.buttonStyle(.bordered)
                    }
                    photoPicker.buttonStyle(.borderedProminent).controlSize(.large)
                        #if DEBUG
                        .disabled(FoodDepthTrial.enabled)
                        .opacity(FoodDepthTrial.enabled ? 0 : 1)
                        .accessibilityHidden(FoodDepthTrial.enabled)
                        #endif
                    Spacer()
                }
            }
            .padding()
            if takingPhoto || selection != nil {
                ProgressView().padding().background(.black.opacity(0.7), in: Circle())
            }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .onAppear { photoServer = MealAssistantRelay.read() }
        .sheet(isPresented: $showRecognitionSetup) {
            RelaySetup(server: $photoServer)
        }
        .task(id: scenePhase == .background ? nil : retryDepth) {
            guard !Task.isCancelled, !finished else { return }
            guard scenePhase != .background else {
                resetCamera()
                return
            }
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            var allowed = status == .authorized
            if status == .notDetermined {
                guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                    state = .unavailable
                    return
                }
                allowed = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard !Task.isCancelled, !finished else { return }
            guard allowed else { state = .denied; return }
            let setup = preparation?.take() ?? FoodDepthCamera.prepare()
            let depthCamera = await withTaskCancellationHandler {
                await setup.value
            } onCancel: { setup.cancel() }
            guard !Task.isCancelled, !finished else { return }
            if let depthCamera { lidar = depthCamera }
            else { useRegularCamera() }
        }
        .onDisappear { resetCamera() }
        .task(id: selection) {
            guard let selection else { return }
            shutterTime = Date()
            let data = try? await selection.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            receive(data)
        }
        .alert("Billedet kunne ikke læses. Prøv igen.", isPresented: $failed) {
            Button("OK") {}
        }
    }

    private func resetCamera() {
        lidar?.stop()
        lidar = nil
        guide = .neutral
        takingPhoto = false
        retryDepth = false
        state = .checking
    }

    // Reopen once after a failed start or shutter. Never trigger a second photo
    // without a tap, and never retry a valid photo just because depth was poor.
    private func recoverDepth() {
        guard !retryDepth else { useRegularCamera(); return }
        resetCamera()
        retryDepth = true
    }

    private func useRegularCamera() {
        lidar?.stop()
        lidar = nil
        guide = .neutral
        state = UIImagePickerController.isSourceTypeAvailable(.camera) ? .ready : .unavailable
    }

    private var photoPicker: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            Label("Vælg foto", systemImage: "photo")
                .frame(minWidth: 44, minHeight: 44)
        }
        .disabled(takingPhoto || selection != nil)
    }

    private func cancel() {
        guard !finished else { return }
        finished = true
        lidar?.stop()
        onCancel()
    }

    private func receive(_ data: Data?, volume: FoodDepthMeasurement? = nil, issue: FoodDepthIssue? = nil) {
        guard !finished else { return }
        guard let data, !data.isEmpty else {
            takingPhoto = false
            selection = nil
            failed = true
            return
        }
        finished = true
        lidar?.stop()
        #if DEBUG
        if FoodDepthTrial.enabled, let onDepthIssue {
            // Report only after the accepted image has passed all cancellation
            // and camera identity checks. No measurement state outlives this shot.
            if let issue {
                onDepthIssue(issue.message)
            } else if volume == nil {
                let available = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) != nil
                onDepthIssue(available ? "Det almindelige kamera blev brugt uden dybde." : "Intet LiDAR-kamera tilgængeligt.")
            } else {
                onDepthIssue(nil)
            }
        }
        #endif
        onCapture(data, volume, shutterTime)
    }
}

@MainActor private final class FoodCameraShutter {
    weak var camera: UIImagePickerController?
}

private struct FoodCameraPreview: UIViewControllerRepresentable {
    let shutter: FoodCameraShutter
    let receive: (Data?) -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.cameraCaptureMode = .photo
        camera.showsCameraControls = false
        camera.delegate = context.coordinator
        shutter.camera = camera
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let preview: FoodCameraPreview
        init(_ preview: FoodCameraPreview) { self.preview = preview }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { preview.cancel() }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage else { preview.receive(nil); return }
            Task { [weak self] in
                let data = await Task.detached(priority: .userInitiated) {
                    image.jpegData(compressionQuality: 0.9)
                }.value
                self?.preview.receive(data)
            }
        }
    }
}

/// Depth formats belong to a particular video format. Rank complete pairs,
/// keeping the original 1080p configuration first when available.
struct FoodDepthFormat {
    let width: Int32
    let binned: Bool
    let pixelType: OSType
    let depthTypes: [OSType]

    private var priority: (Int, Int, Int) {
        (binned ? 1 : 0, abs(Int(width) - 1920),
         pixelType == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ? 0 : 1)
    }

    static func candidates(_ formats: [Self]) -> [(video: Int, depth: Int)] {
        formats.indices.reversed().compactMap { video -> (video: Int, depth: Int)? in
            let types = formats[video].depthTypes
            guard let depth = types.lastIndex(of: kCVPixelFormatType_DepthFloat16)
                    ?? types.lastIndex(of: kCVPixelFormatType_DepthFloat32) else { return nil }
            return (video, depth)
        }.sorted { formats[$0.video].priority < formats[$1.video].priority }
    }
}

/// Gentle framing hints only. Repeated readings prevent a single focus hunt
/// or stray depth pixel from changing the instruction under the camera.
enum FoodCameraGuide: String, Sendable {
    case neutral = "Tag billedet lige oppefra"
    case dark = "Giv maden lidt mere lys"
    case bright = "Undgå direkte lys på maden"
    case close = "Løft telefonen lidt"
    case far = "Gå tættere på maden"
    case tilt = "Hold telefonen parallelt med bordet"
    case focus = "Hold stille, mens kameraet fokuserer"

    struct Stability {
        private var previous = FoodCameraGuide.neutral
        private var shown = FoodCameraGuide.neutral

        mutating func update(_ hint: FoodCameraGuide) -> FoodCameraGuide? {
            defer { previous = hint }
            guard hint == previous, hint != shown else { return nil }
            shown = hint
            return hint
        }
    }

    // Sample a 5 × 5 grid. Opposite borders must show a consistent gradient
    // before we ask for a different angle. Heights here never affect a meal.
    static func assess(exposure: Float, focusing: Bool, depth: (Int, Int) -> Float) -> Self {
        if exposure < -1 { return .dark }
        if exposure > 1 { return .bright }
        let grid = (0..<5).map { y in (0..<5).map { x in depth(x, y) } }
        let distances = grid.flatMap { $0 }.filter { (0.05...2).contains($0) }.sorted()
        guard distances.count >= 15 else { return focusing ? .focus : .neutral }
        let median = distances[distances.count / 2]
        if median < 0.24 { return .close }
        if median > 0.70 { return .far }
        if focusing { return .focus }
        func steep(_ pairs: [(Float, Float)]) -> Bool {
            var slope = 0
            for (a, b) in pairs where (0.1...1.5).contains(a) && (0.1...1.5).contains(b) {
                if abs(a - b) > median * 0.20 { slope += a > b ? 1 : -1 }
            }
            return abs(slope) >= 4
        }
        if steep(grid.map { ($0[0], $0[4]) }) || steep(Array(zip(grid[0], grid[4]))) { return .tilt }
        return .neutral
    }

    static func preview(_ data: AVDepthData, device: AVCaptureDevice) -> Self {
        guard data.depthDataAccuracy == .absolute else { return .neutral }
        let map = data.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32).depthDataMap
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard w > 0, h > 0, CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return .neutral }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return .neutral }
        let stride = CVPixelBufferGetBytesPerRow(map)
        return assess(exposure: device.exposureTargetOffset, focusing: device.isAdjustingFocus) { x, y in
            let row = base.advanced(by: ((2 * y + 1) * h / 10) * stride).assumingMemoryBound(to: Float.self)
            return row[(2 * x + 1) * w / 10]
        }
    }
}

/// Only the still photo's own depth map is used for volume. Nothing from the
/// preview or another photo can be reused. The regular picker remains the fallback.
final class FoodDepthCamera: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureDepthDataOutputDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private lazy var previewDepth = AVCaptureDepthDataOutput()
    private var onGuide: (@MainActor (FoodCameraGuide) -> Void)?
    private var hints = FoodCameraGuide.Stability()
    private var nextGuideTime = 0.0
    private let queue = DispatchQueue(label: "xDrip.food.depth", qos: .userInitiated)
    private var completion: (@MainActor (Data?, FoodDepthMeasurement?, FoodDepthIssue?) -> Void)?
    private var result: (Data?, FoodDepthMeasurement?, FoodDepthIssue?) = (nil, nil, nil)

    private var stopped = false

    static func prepare() -> Task<FoodDepthCamera?, Never> {
        Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled,
                  let device = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) else { return nil }
            let formats = device.formats
            let pairs = FoodDepthFormat.candidates(formats.map { format in
                FoodDepthFormat(width: format.formatDescription.dimensions.width,
                                binned: format.isVideoBinned,
                                pixelType: format.formatDescription.mediaSubType.rawValue,
                                depthTypes: format.supportedDepthDataFormats.map { $0.formatDescription.mediaSubType.rawValue })
            })
            // Bound setup work even if many advertised formats lack still depth.
            for pair in pairs.prefix(2) {
                guard !Task.isCancelled else { return nil }
                let video = formats[pair.video]
                if let camera = configure(device, video: video, depth: video.supportedDepthDataFormats[pair.depth]) {
                    return camera
                }
            }
            return nil
        }
    }

    private static func configure(_ device: AVCaptureDevice, video: AVCaptureDevice.Format,
                                  depth: AVCaptureDevice.Format) -> FoodDepthCamera? {
        guard let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        let camera = FoodDepthCamera()
        let session = camera.session
        do {
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            guard session.canAddInput(input) else { return nil }
            session.addInput(input)
            try device.lockForConfiguration()
            device.activeFormat = video
            device.activeDepthDataFormat = depth
            // Mode support can change with the selected LiDAR video format.
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
            guard session.canAddOutput(camera.output) else { return nil }
            session.addOutput(camera.output)
            if session.canAddOutput(camera.previewDepth) {
                camera.previewDepth.isFilteringEnabled = false
                camera.previewDepth.alwaysDiscardsLateDepthData = true
                session.addOutput(camera.previewDepth)
            }
        } catch { return nil }
        // Never trade still-photo depth for an optional live hint.
        if session.outputs.contains(camera.previewDepth),
           !camera.output.isDepthDataDeliverySupported || !camera.output.availablePhotoCodecTypes.contains(.jpeg) {
            session.beginConfiguration()
            session.removeOutput(camera.previewDepth)
            session.commitConfiguration()
        }
        // Check the committed graph before enabling depth on the idle output.
        guard !Task.isCancelled, camera.output.isDepthDataDeliverySupported,
              camera.output.availablePhotoCodecTypes.contains(.jpeg) else { return nil }
        camera.output.isDepthDataDeliveryEnabled = true
        return camera
    }

    // The preview is attached before the blocking start. Serialize start, shutter
    // and stop so a dismissed view cannot restart its session.
    func start(onGuide: (@MainActor (FoodCameraGuide) -> Void)? = nil) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard !stopped else { continuation.resume(returning: false); return }
                if let onGuide, session.outputs.contains(previewDepth) {
                    self.onGuide = onGuide
                    previewDepth.setDelegate(self, callbackQueue: queue)
                }
                if !session.isRunning { session.startRunning() }
                continuation.resume(returning: session.isRunning && !session.isInterrupted && output.isDepthDataDeliveryEnabled)
            }
        }
    }

    func depthDataOutput(_ output: AVCaptureDepthDataOutput, didOutput data: AVDepthData,
                         timestamp: CMTime, connection: AVCaptureConnection) {
        guard !stopped, completion == nil, let onGuide,
              timestamp.seconds.isFinite, timestamp.seconds >= nextGuideTime,
              let input = session.inputs.first as? AVCaptureDeviceInput else { return }
        nextGuideTime = timestamp.seconds + 0.30
        guard let hint = hints.update(.preview(data, device: input.device)) else { return }
        DispatchQueue.main.async { onGuide(hint) }
    }

    func capture(_ receive: @escaping @MainActor (Data?, FoodDepthMeasurement?) -> Void) {
        capture { data, volume, _ in receive(data, volume) }
    }

    func capture(_ receive: @escaping @MainActor (Data?, FoodDepthMeasurement?, FoodDepthIssue?) -> Void) {
        queue.async { [self] in
            guard !stopped, session.isRunning, !session.isInterrupted, output.isDepthDataDeliveryEnabled,
                  let connection = output.connection(with: .video), connection.isActive else {
                DispatchQueue.main.async { receive(nil, nil, nil) }
                return
            }
            completion = receive
            let settings = AVCapturePhotoSettings()
            settings.isDepthDataDeliveryEnabled = true
            settings.embedsDepthDataInPhoto = false
            settings.isDepthDataFiltered = false
            output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        queue.async { [self] in
            guard completion != nil, error == nil, let data = photo.fileDataRepresentation() else { return }
            guard let depth = photo.depthData else {
                result = (data, nil, .missingPhotoDepth)
                return
            }
            var issue: FoodDepthIssue?
            let volume = FoodDepthVolume.measure(depth, onRejection: { issue = $0 })
            result = (data, volume, issue)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        queue.async { [self] in
            guard let receive = completion else { return }
            let (data, volume, issue) = result
            result = (nil, nil, nil)
            completion = nil
            DispatchQueue.main.async { receive(error == nil ? data : nil, volume, issue) }
        }
    }

    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            if onGuide != nil { previewDepth.setDelegate(nil, callbackQueue: nil) }
            onGuide = nil
            completion = nil
            result = (nil, nil, nil)
            session.stopRunning()
        }
    }
}

private struct FoodDepthPreview: UIViewRepresentable {
    let camera: FoodDepthCamera
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let connection = preview.connection, connection.isVideoOrientationSupported,
                  let orientation = window?.windowScene?.interfaceOrientation else { return }
            switch orientation {
            case .landscapeLeft: connection.videoOrientation = .landscapeLeft
            case .landscapeRight: connection.videoOrientation = .landscapeRight
            case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
            default: connection.videoOrientation = .portrait
            }
        }
    }
    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.preview.videoGravity = .resizeAspect
        view.preview.session = camera.session
        return view
    }
    func updateUIView(_ uiView: Preview, context: Context) {}
}

/// Alternative geometric interpretations of the same capture. The food review
/// decides whether the optional whole-fruit model fits the recognized food.
struct FoodDepthMeasurement: Equatable, Sendable {
    let moundML: Double
    let wholeFruitML: Double?
}

/// First failed check for a single still image. No pixel values or images.
enum FoodDepthIssue: Sendable {
    case missingPhotoDepth, relativeDepth, quality, calibration, unreadable
    case coverage, plane, distance, angle, height, centerHoles, rim, behind
    case tooSmall, tooLarge, offCenter, edge, disconnected, volume

    #if DEBUG
    case sensitiveBase
    var message: String {
        switch self {
        case .sensitiveBase: return "Målingen afhænger for meget af underlaget. Brug en samlet portion på en plan flade."
        case .missingPhotoDepth: return "Fotoet mangler dybdedata."
        case .relativeDepth: return "Fotoet mangler absolutte afstande."
        case .quality: return "Dybdekvaliteten er for lav."
        case .calibration: return "Kalibreringen mangler eller passer ikke til dybdekortet."
        case .unreadable: return "Dybdekortet kunne ikke læses."
        case .coverage: return "Under 98 % af dybdepunkterne er brugbare."
        case .plane: return "Underlaget kan ikke bestemmes ved kanten."
        case .distance: return "Afstanden til underlaget er uden for 24–70 cm."
        case .angle: return "Kameraet er vinklet for skråt mod underlaget."
        case .height: return "En målt højde er mindst 16 cm."
        case .centerHoles: return "Der mangler for mange dybdepunkter i midten."
        case .rim: return "Underlaget er for ujævnt langs kanten."
        case .behind: return "For mange punkter ligger under det beregnede plan."
        case .tooSmall: return "Højder over 1 cm fylder under 2 % af billedet."
        case .tooLarge: return "Det hævede område fylder over 40 % af billedet."
        case .offCenter: return "Det hævede område ligger for langt fra midten."
        case .edge: return "Det hævede område når ud til kantzonen."
        case .disconnected: return "De hævede områder hænger ikke tilstrækkeligt sammen."
        case .volume: return "Det målte rumfang er uden for 15–1.500 ml."
        }
    }
    #endif
}

/// A geometric estimate of the space above a flat support, never weight or nutrition.
/// Only one centered, isolated mound is eligible. Bowls, multiple items, holes,
/// steep camera angles and scenes without a visible flat margin should fall back.
enum FoodDepthVolume {
    static func measure(_ depth: AVDepthData, onRejection: (FoodDepthIssue) -> Void = { _ in }) -> FoodDepthMeasurement? {
        guard depth.depthDataAccuracy == .absolute else { onRejection(.relativeDepth); return nil }
        guard depth.depthDataQuality == .high else { onRejection(.quality); return nil }
        guard let calibration = depth.cameraCalibrationData else { onRejection(.calibration); return nil }
        let map = depth.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32).depthDataMap
        let width = CVPixelBufferGetWidth(map), height = CVPixelBufferGetHeight(map)
        let size = calibration.intrinsicMatrixReferenceDimensions
        guard size.width > 0, size.height > 0,
              abs(Double(width) / Double(height) - size.width / size.height) < 0.02 else { onRejection(.calibration); return nil }
        guard CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { onRejection(.unreadable); return nil }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { onRejection(.unreadable); return nil }
        let matrix = calibration.intrinsicMatrix
        let fx = Double(matrix[0][0]) * Double(width) / size.width
        let fy = Double(matrix[1][1]) * Double(height) / size.height
        let stride = CVPixelBufferGetBytesPerRow(map)
        // Subsample the original calibrated axes equally for bounded work on large depth maps.
        let step = max(1, (max(width, height) + 319) / 320)
        #if DEBUG
        let checkSupport = FoodDepthTrial.enabled
        #else
        let checkSupport = false
        #endif
        return measure(width: width / step, height: height / step, fx: fx / Double(step), fy: fy / Double(step),
                       checkSupport: checkSupport, onRejection: onRejection) { x, y in
            Double(base.advanced(by: y * step * stride).assumingMemoryBound(to: Float.self)[x * step])
        }
    }

    static func measure(width w: Int, height h: Int, fx: Double, fy: Double,
                        checkSupport: Bool = false, onRejection: (FoodDepthIssue) -> Void = { _ in },
                        depth: (Int, Int) -> Double) -> FoodDepthMeasurement? {
        guard (40...320).contains(w), (40...320).contains(h),
              (0.45...2.5).contains(fx / Double(w)), (0.45...2.5).contains(fy / Double(h)),
              (0.95...1.05).contains(fx / fy) else { onRejection(.calibration); return nil }
        let total = w * h
        func ray(_ x: Int, _ y: Int) -> SIMD3<Double> {
            SIMD3((Double(x) + 0.5 - Double(w) / 2) / fx, (Double(y) + 0.5 - Double(h) / 2) / fy, 1)
        }
        func border(_ x: Int, _ y: Int) -> Bool {
            x < w / 10 || x >= w - w / 10 || y < h / 10 || y >= h - h / 10
        }
        // A plane has affine inverse depth in normalized camera coordinates.
        var matrix = simd_double3x3(diagonal: .zero)
        var rhs = SIMD3<Double>.zero
        var valid = 0, rim = 0
        for y in 0..<h {
            for x in 0..<w {
                let z = depth(x, y)
                guard (0.15...0.85).contains(z) else { continue }
                valid += 1
                guard border(x, y) else { continue }
                let r = ray(x, y)
                matrix += simd_double3x3(columns: (r * r.x, r * r.y, r))
                rhs += r / z
                rim += 1
            }
        }
        guard valid * 100 >= 98 * total else { onRejection(.coverage); return nil }
        guard rim > total / 4, matrix.determinant > 0 else { onRejection(.plane); return nil }
        let plane = matrix.inverse * rhs
        guard (0.24...0.70).contains(1 / plane.z) else { onRejection(.distance); return nil }
        guard hypot(plane.x, plane.y) < plane.z * 0.28 else { onRejection(.angle); return nil }
        var heights = [Double](repeating: 0, count: total)
        var count = 0, badRim = 0, behind = 0, centerHoles = 0
        var seed = 0, closest = 1.0
        for y in 0..<h {
            for x in 0..<w {
                let z = depth(x, y)
                let r = ray(x, y)
                let distance = hypot(r.x, r.y)
                guard (0.15...0.85).contains(z) else {
                    if distance < 0.2 { centerHoles += 1 }
                    heights[y * w + x] = .nan
                    continue
                }
                let base = 1 / simd_dot(plane, r)
                let height = base - z
                if border(x, y) {
                    if abs(height) > 0.006 { badRim += 1 }
                    continue
                }
                if height < -0.008 { behind += 1 }
                guard height > 0.010 else { continue }
                guard height < 0.16 else { onRejection(.height); return nil }
                let index = y * w + x
                heights[index] = height
                count += 1
                if distance < closest { closest = distance; seed = index }
            }
        }
        guard centerHoles * 500 <= total else { onRejection(.centerHoles); return nil }
        guard badRim * 100 <= rim * 2 else { onRejection(.rim); return nil }
        guard behind * 100 <= total else { onRejection(.behind); return nil }
        guard count * 100 >= total * 2 else { onRejection(.tooSmall); return nil }
        guard count * 100 <= total * 40 else { onRejection(.tooLarge); return nil }
        guard closest < 0.06 else { onRejection(.offCenter); return nil }
        var pending = [seed], volume = 0.0, connected = 0
        var silhouette = FruitSilhouette()
        heights[seed] = -heights[seed]
        while let index = pending.popLast() {
            let x = index % w, y = index / w
            guard !border(x - 1, y), !border(x + 1, y), !border(x, y - 1), !border(x, y + 1) else {
                onRejection(.edge)
                return nil
            }
            let objectHeight = -heights[index]
            let base = 1 / simd_dot(plane, ray(x, y))
            let z = base - objectHeight
            // Integrate the frustum between the observed top and the plane, m³ to mL.
            volume += (base * base * base - z * z * z) * 1e6 / (3 * fx * fy)
            connected += 1
            silhouette.include(x, y, height: objectHeight)
            for neighbour in [index - w, index + w, index - 1, index + 1] where heights[neighbour] > 0 {
                heights[neighbour] = -heights[neighbour]
                pending.append(neighbour)
            }
        }
        guard connected * 100 >= 97 * count else { onRejection(.disconnected); return nil }
        guard (15...1500).contains(volume) else { onRejection(.volume); return nil }
        #if DEBUG
        // Trial-only sensitivity test. A low layer or a second support can
        // dominate the integral. Revisit only the connected foreground of
        // this same exposure, never a later preview frame. Neither integral
        // below is used as a replacement measurement. Vary the normal
        // 10 mm cutoff by ±7 mm. Withhold a depth estimate if this changes
        // the volume by over one third. Experimental, not a sensor spec.
        if checkSupport {
            var low = 0.0, high = 0.0
            var seen = [Bool](repeating: false, count: total)
            pending.append(seed)
            seen[seed] = true
            while let index = pending.popLast() {
                let x = index % w, y = index / w
                if border(x, y) { continue }
                let base = 1 / simd_dot(plane, ray(x, y))
                let z = depth(x, y)
                guard (0.15...0.85).contains(z), base - z > 0.003 else { continue }
                let v = base * base * base - z * z * z
                low += v
                if base - z > 0.017 { high += v }
                for n in [index - w, index + w, index - 1, index + 1] where !seen[n] {
                    seen[n] = true
                    pending.append(n)
                }
            }
            guard low > 0, high * 3 >= low * 2 else { onRejection(.sensitiveBase); return nil }
        }
        #endif
        var wholeFruit: Double?
        if connected == count && hypot(plane.x, plane.y) < plane.z * 0.12 {
            let centerX = (silhouette.left + silhouette.right) / 2
            let centerY = (silhouette.top + silhouette.bottom) / 2
            let base = 1 / simd_dot(plane, ray(centerX, centerY))
            wholeFruit = silhouette.ellipsoidML(heights: heights, width: w, count: connected, fx: fx, fy: fy, base: base)
        }
        return FoodDepthMeasurement(moundML: volume, wholeFruitML: wholeFruit)
    }

    /// The mound model includes the air beneath the curved underside of a whole fruit.
    /// For an isolated, apple-shaped surface use an ellipsoid, and reject incompatible
    /// outlines, flat tops and missing depth. The actual fruit shape is still uncertain.
    private struct FruitSilhouette {
        var left = Int.max, right = 0, top = Int.max, bottom = 0
        var heightBins = [Int](repeating: 0, count: 161)

        mutating func include(_ x: Int, _ y: Int, height: Double) {
            left = min(left, x)
            right = max(right, x)
            top = min(top, y)
            bottom = max(bottom, y)
            heightBins[Int((height * 1000).rounded())] += 1
        }

        func ellipsoidML(heights: [Double], width: Int, count: Int,
                         fx: Double, fy: Double, base: Double) -> Double? {
            let columns = Double(right - left + 1), rows = Double(bottom - top + 1)
            guard min(columns, rows) >= 12, (0.72...1.39).contains(columns / rows) else { return nil }
            // The 98th percentile resists a protruding stem or individual depth spikes.
            let required = (count * 98 + 99) / 100
            var accumulated = 0
            let percentile = heightBins.indices.first { bin in
                accumulated += heightBins[bin]
                return accumulated >= required
            }
            guard let peakMM = percentile, (35...115).contains(peakMM) else { return nil }
            let height = Double(peakMM) / 1000
            let middle = base - height / 2
            // For a centered ellipsoid, its perspective silhouette at the image plane
            // subtends area pi*a*b / (middle² - c²), where c = height/2.
            let area = Double(count) * (middle * middle - height * height / 4) / (fx * fy)
            let diameter = 2 * sqrt(area / .pi)
            guard (0.045...0.115).contains(diameter), (0.65...1.25).contains(height / diameter) else { return nil }
            let centerX = Double(left + right) / 2, centerY = Double(top + bottom) / 2
            var mismatch = 0, profileError = 0.0, interior = 0
            for y in top...bottom {
                let ny = (Double(y) - centerY) * 2 / rows
                for x in left...right {
                    let nx = (Double(x) - centerX) * 2 / columns
                    let radiusSquared = nx * nx + ny * ny
                    let observed = -heights[y * width + x]
                    if radiusSquared < 1 && observed.isNaN { return nil }
                    if radiusSquared < 0.75 && observed <= 0 { return nil }
                    if (observed > 0) != (radiusSquared <= 1) { mismatch += 1 }
                    if observed > 0 && radiusSquared <= 1 {
                        // Relative height of the visible upper half above a tangent support.
                        let expected = 0.5 * (1 + sqrt(1 - radiusSquared))
                        profileError += abs(observed / height - expected)
                        interior += 1
                    }
                }
            }
            guard interior > 0, mismatch <= count / 12,
                  profileError / Double(interior) <= 0.085 else { return nil }
            return 2 * area * height * 1e6 / 3
        }
    }
}
