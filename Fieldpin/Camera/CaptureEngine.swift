import AVFoundation
import Accelerate
import Photos
import FieldpinKit

/// Session mutation, lens selection and frame conversion are serialized on one
/// capture queue. Only the preview layer and UI callbacks run on the main actor.
final class CaptureEngine: NSObject, @unchecked Sendable {
    enum Event {
        case ready(device: AVCaptureDevice, zoom: ZoomScale, movie: Bool)
        case magnification(Int)
        case frame(Date, [Int: String])
        case viewfinder(Date, ViewfinderSample)
        case finder(Date, FinderShot)
        case noPreview
        case recording
        case saving
        case saved
        case error(String)
        case closed(String)
    }
    typealias Handler = @MainActor @Sendable (UUID, Event) -> Void
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.bradleyseanf.fieldpin.camera", qos: .userInitiated)
    private var current: UUID?
    private var input: AVCaptureDeviceInput?
    private var photos = AVCapturePhotoOutput()
    private var movie = AVCaptureMovieFileOutput()
    private var frames = AVCaptureVideoDataOutput()
    private var videoAvailable = false
    private var faces = AVCaptureMetadataOutput()
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?
    private var recordingID: UUID?
    private var photoID: UUID?
    private var lastFrameTime = CMTime.invalid
    private var nativePreview = false
    private var finderDisplay: Int?
    private var previewUntil = Date.distantPast
    private var sampler = ViewfinderSampler()
    private var byteLimit = 1100
    private var handler: Handler?
    private var interrupted: NSObjectProtocol?
    private var runtimeProblem: NSObjectProtocol?
    private static let clips = FileManager.default.temporaryDirectory.appendingPathComponent("FieldpinClips", isDirectory: true)

    override init() {
        super.init()
        let center = NotificationCenter.default
        interrupted = center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
            self?.interruption()
        }
        runtimeProblem = center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in
            self?.interruption()
        }
        queue.async {
            // The app owns this private temporary directory. Clean up clips left
            // behind by termination during the preceding run.
            let files = (try? FileManager.default.contentsOfDirectory(at: Self.clips, includingPropertiesForKeys: nil)) ?? []
            for url in files where url.pathExtension == "mov" && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    deinit {
        for token in [interrupted, runtimeProblem].compactMap({ $0 }) { NotificationCenter.default.removeObserver(token) }
    }

    private func interruption() {
        queue.async {
            guard let id = self.current else { return }
            self.emit(.closed("Camera interrupted. Open it again."), id: id)
            self.stopSession()
        }
    }

    private func emit(_ event: Event, id: UUID) {
        guard let callback = handler else { return }
        Task { @MainActor in callback(id, event) }
    }

    func open(id: UUID, microphone: Bool, preview: Bool, handler: @escaping Handler) {
        queue.async {
            guard self.recordingID == nil && self.photoID == nil else {
                Task { @MainActor in handler(id, .closed("The previous capture is finishing.")) }
                return
            }
            self.handler = handler
            self.current = id
            self.lastFrameTime = .invalid
            self.previewUntil = .distantPast
            self.sampler = ViewfinderSampler()
            guard self.configure(audio: microphone, preview: preview) else {
                self.emit(.closed("Camera unavailable. Check permissions and try again."), id: id)
                self.stopSession()
                return
            }
            if preview && !self.session.outputs.contains(where: { $0 === self.frames }) {
                self.emit(.noPreview, id: id)
            }
            self.session.startRunning()
            if self.session.isRunning { self.reportReady(id) }
            else {
                self.emit(.closed("Camera unavailable. Try again."), id: id)
                self.stopSession()
            }
        }
    }

    private func configure(audio: Bool, preview: Bool) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        guard let lens = Self.lens(.back),
              let camera = try? AVCaptureDeviceInput(device: lens), session.canAddInput(camera) else { return false }
        session.addInput(camera)
        input = camera
        if audio {
            guard let mic = AVCaptureDevice.default(for: .audio),
                  let audioInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(audioInput) else { return false }
            session.addInput(audioInput)
        }
        photos = AVCapturePhotoOutput()
        movie = AVCaptureMovieFileOutput()
        frames = AVCaptureVideoDataOutput()
        guard session.canAddOutput(photos) else { return false }
        session.addOutput(photos)
        // Prefer the live viewfinder on devices with fewer simultaneous
        // outputs. Only advertise video if its output can also be attached.
        if preview && session.canAddOutput(frames) {
            frames.alwaysDiscardsLateVideoFrames = true
            session.addOutput(frames)
            let formats = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                           kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            if let format = formats.first(where: { frames.availableVideoPixelFormatTypes.contains($0) }) {
                frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
                frames.setSampleBufferDelegate(self, queue: queue)
            } else { session.removeOutput(frames) }
        }
        videoAvailable = session.canAddOutput(movie)
        if videoAvailable { session.addOutput(movie) }
        faces = AVCaptureMetadataOutput()
        if session.canAddOutput(faces) { session.addOutput(faces) }
        if session.hardwareCost > 1, session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        }
        align()
        return true
    }

    private static func lens(_ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let kinds: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTrueDepthCamera]
        for kind in kinds {
            if let lens = AVCaptureDevice.default(kind, for: .video, position: position) { return lens }
        }
        return nil
    }

    private static func scale(_ device: AVCaptureDevice) -> ZoomScale {
        let factor: CGFloat
        if #available(iOS 18.0, *) {
            factor = device.displayVideoZoomFactorMultiplier
        } else if device.constituentDevices.contains(where: { $0.deviceType == .builtInUltraWideCamera }),
                  let wide = device.virtualDeviceSwitchOverVideoZoomFactors.first {
            factor = 1 / CGFloat(truncating: wide)
        } else { factor = 1 }
        return ZoomScale(minimum: device.minAvailableVideoZoomFactor,
                         maximum: device.maxAvailableVideoZoomFactor,
                         current: device.videoZoomFactor, multiplier: factor)
    }

    private func align() {
        guard let device = input?.device else { return }
        let front = device.position == .front
        if let maximum = device.activeFormat.supportedMaxPhotoDimensions.max(by: {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        }) {
            photos.maxPhotoDimensions = maximum
        }
        photos.maxPhotoQualityPrioritization = .quality
        if faces.availableMetadataObjectTypes.contains(.face) { faces.metadataObjectTypes = [.face] }
        // A newly selected lens should never inherit the zoom of a prior session.
        if (try? device.lockForConfiguration()) != nil {
            let limits = Self.scale(device)
            let start = front ? device.minAvailableVideoZoomFactor : limits.hardware(10)
            device.videoZoomFactor = start
            Self.aim(device, at: nil)
            device.unlockForConfiguration()
        }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotation = coordinator
        applyRotation(coordinator.videoRotationAngleForHorizonLevelCapture)
        observation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] sender, change in
            guard let degrees = change.newValue else { return }
            self?.queue.async { [weak self] in
                guard let self, self.rotation === sender, self.recordingID == nil, self.photoID == nil else { return }
                self.applyRotation(degrees)
            }
        }
    }

    private func applyRotation(_ angle: CGFloat) {
        for output in session.outputs where output !== faces {
            guard let video = output.connection(with: .video) else { continue }
            if video.isVideoRotationAngleSupported(angle) { video.videoRotationAngle = angle }
            if video.isVideoMirroringSupported {
                video.automaticallyAdjustsVideoMirroring = false
                video.isVideoMirrored = input?.device.position == .front
            }
        }
    }

    private func reportReady(_ id: UUID) {
        guard let device = input?.device else { return }
        emit(.ready(device: device, zoom: Self.scale(device), movie: videoAvailable), id: id)
    }

    // Native continuous autofocus and autoexposure follow faces by default.
    // A tap selects a point on a single face until it leaves the preview.
    private static func aim(_ device: AVCaptureDevice, at point: CGPoint?) {
        let focus = point ?? CGPoint(x: 0.5, y: 0.5)
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.automaticallyAdjustsFaceDrivenAutoFocusEnabled = false
            device.isFaceDrivenAutoFocusEnabled = point == nil
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = focus }
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.automaticallyAdjustsFaceDrivenAutoExposureEnabled = false
            device.isFaceDrivenAutoExposureEnabled = point == nil
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = focus }
            device.exposureMode = .continuousAutoExposure
        }
    }

    func focus(_ point: CGPoint?, device: AVCaptureDevice) {
        queue.async {
            guard self.input?.device === device, self.session.isRunning else { return }
            if let point, !(0...1).contains(point.x) || !(0...1).contains(point.y) { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                Self.aim(device, at: point)
            } catch { return }
        }
    }

    func setZoom(_ value: Int, id: UUID) {
        queue.async {
            guard self.current == id, self.session.isRunning, let device = self.input?.device else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let limits = Self.scale(device)
                device.videoZoomFactor = limits.hardware(value)
                self.emit(.magnification(Self.scale(device).current), id: id)
            } catch { self.emit(.magnification(Self.scale(device).current), id: id) }
        }
    }

    // Only sample when a watch is actively viewing the camera. Dropping
    // the last sample is preferable to delaying a shutter behind a queue.
    func requestFrames(id: UUID, native: Bool, budget: Int, display: Int? = nil) {
        queue.async { [weak self] in
            guard let self, self.current == id else { return }
            if self.nativePreview != native || self.finderDisplay != display || self.previewUntil < Date() {
                self.sampler = ViewfinderSampler()
                self.lastFrameTime = .invalid
            }
            self.nativePreview = native
            self.finderDisplay = display
            self.previewUntil = Date().addingTimeInterval(5)
            self.byteLimit = budget
        }
    }

    func suspendFrames() {
        queue.async { [weak self] in
            self?.previewUntil = .distantPast
            self?.finderDisplay = nil
            self?.sampler = ViewfinderSampler()
        }
    }

    func close() { queue.async { self.stopSession() } }

    private func stopSession() {
        current = nil
        previewUntil = .distantPast
        finderDisplay = nil
        sampler = ViewfinderSampler()
        observation?.invalidate()
        observation = nil
        rotation = nil
        faces.setMetadataObjectsDelegate(nil, queue: nil)
        frames.setSampleBufferDelegate(nil, queue: nil)
        if movie.isRecording { movie.stopRecording() }
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        input = nil
        session.commitConfiguration()
    }

    func capture(_ operation: String, id: UUID) {
        queue.async {
            guard self.current == id, self.session.isRunning, let input = self.input else {
                self.emit(.closed("Open the camera again."), id: id)
                return
            }
            if operation == "stop", self.movie.isRecording {
                self.movie.stopRecording()
                return
            }
            guard self.photoID == nil, self.recordingID == nil else {
                self.emit(.error("Capture in progress."), id: id)
                return
            }
            switch operation {
            case "photo":
                self.photoID = id
                let settings = AVCapturePhotoSettings()
                settings.maxPhotoDimensions = self.photos.maxPhotoDimensions
                settings.photoQualityPrioritization = .quality
                self.photos.capturePhoto(with: settings, delegate: self)
            case "start":
                guard self.videoAvailable else { self.emit(.error("Video unavailable."), id: id); return }
                do {
                    try FileManager.default.createDirectory(at: Self.clips, withIntermediateDirectories: true,
                       attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                    let file = Self.clips.appendingPathComponent(UUID().uuidString + ".mov")
                    self.recordingID = id
                    self.movie.startRecording(to: file, recordingDelegate: self)
                } catch { self.emit(.error("Check available storage."), id: id) }
            case "flip":
                self.sampler = ViewfinderSampler()
                self.lastFrameTime = .invalid
                let position: AVCaptureDevice.Position = input.device.position == .front ? .back : .front
                guard let device = Self.lens(position),
                      let alternate = try? AVCaptureDeviceInput(device: device) else {
                    self.emit(.error("Lens unavailable."), id: id)
                    return
                }
                self.session.beginConfiguration()
                self.observation?.invalidate()
                self.session.removeInput(input)
                if self.session.canAddInput(alternate) {
                    self.session.addInput(alternate)
                    self.input = alternate
                    self.align()
                    self.session.commitConfiguration()
                    self.reportReady(id)
                } else {
                    if self.session.canAddInput(input) { self.session.addInput(input); self.align() }
                    self.session.commitConfiguration()
                    self.emit(.error("Lens unavailable."), id: id)
                }
            default: self.emit(.error("Action unavailable."), id: id)
            }
        }
    }

    private func saved(_ success: Bool, id: UUID) {
        emit(success ? .saved : .error("Couldn’t save to Photos."), id: id)
    }
}

extension CaptureEngine: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async {
            guard output === self.photos, let id = self.photoID else { return }
            self.photoID = nil
            guard let data else { self.emit(.error("Photo failed."), id: id); return }
            self.emit(.saving, id: id)
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            } completionHandler: { ok, _ in
                self.queue.async { self.saved(ok, id: id) }
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard error != nil else { return }
        queue.async {
            guard output === self.photos, let id = self.photoID else { return }
            self.photoID = nil
            self.emit(.error("Photo failed."), id: id)
        }
    }
}

extension CaptureEngine: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        queue.async {
            guard output === self.movie, let id = self.recordingID else { return }
            if self.current != id { self.movie.stopRecording() }
            else { self.emit(.recording, id: id) }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        let usable = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        queue.async {
            guard let id = self.recordingID else { try? FileManager.default.removeItem(at: url); return }
            self.recordingID = nil
            guard usable else {
                try? FileManager.default.removeItem(at: url)
                self.emit(.error("Recording failed."), id: id)
                return
            }
            self.emit(.saving, id: id)
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            } completionHandler: { ok, _ in
                try? FileManager.default.removeItem(at: url)
                self.queue.async { self.saved(ok, id: id) }
            }
        }
    }
}

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let sampledAt = Date()
        guard output === frames, let id = current, sampledAt <= previewUntil else { return }
        let stamp = CMSampleBufferGetPresentationTimeStamp(buffer)
        if lastFrameTime.isValid, stamp >= lastFrameTime, (stamp - lastFrameTime).seconds < (nativePreview ? 0.063 : 0.22) { return }
        guard let pixels = CMSampleBufferGetImageBuffer(buffer),
              CVPixelBufferGetPlaneCount(pixels) == 2,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        let format = CVPixelBufferGetPixelFormatType(pixels)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
              format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              let lumaBase = CVPixelBufferGetBaseAddressOfPlane(pixels, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(pixels, 1) else { return }
        let video = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let matrix = CVBufferCopyAttachment(pixels, kCVImageBufferYCbCrMatrixKey, nil) as? String
        let hd = matrix == kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String
        let width = CVPixelBufferGetWidthOfPlane(pixels, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let rowY = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let rowUV = CVPixelBufferGetBytesPerRowOfPlane(pixels, 1)
        guard rowY >= width, rowUV >= width + (width % 2),
              CVPixelBufferGetWidthOfPlane(pixels, 1) >= (width + 1) / 2,
              CVPixelBufferGetHeightOfPlane(pixels, 1) >= (height + 1) / 2 else { return }
        lastFrameTime = stamp
        if nativePreview {
            let y = vImage_Buffer(data: lumaBase, height: UInt(height), width: UInt(width), rowBytes: rowY)
            let uv = vImage_Buffer(data: chromaBase, height: UInt(height / 2), width: UInt(width / 2), rowBytes: rowUV)
            if let finderDisplay {
                if let shot = FinderShot(light: y, color: uv, video: video, hd: hd, display: finderDisplay) {
                    emit(.finder(sampledAt, shot), id: id)
                }
                return
            }
            if let sample = sampler.sample(y: y, uv: uv, video: video, hd: hd,
                                           time: stamp.seconds, limit: byteLimit) {
                emit(.viewfinder(sampledAt, sample), id: id)
                return
            }
            // A malformed pixel buffer is not a reason to renegotiate.
            return
        }
        let luma = lumaBase.assumingMemoryBound(to: UInt8.self)
        let chroma = chromaBase.assumingMemoryBound(to: UInt8.self)
        func sample(_ x: Int, _ y: Int) -> Preview.RGB {
            let i = (y / 2) * rowUV + (x / 2) * 2
            return Preview.rgb(y: Int(luma[y * rowY + x]), cb: Int(chroma[i]),
                               cr: Int(chroma[i + 1]), videoRange: video, hd: hd)
        }
        if let fast = Preview.pack(width: width, height: height, side: 24, sample: sample),
           let compact = Preview.pack(width: width, height: height, side: 32, sample: sample),
           let detailed = Preview.pack(width: width, height: height, side: 48, sample: sample) {
            emit(.frame(sampledAt, [24: fast.base64EncodedString(), 32: compact.base64EncodedString(),
                                    48: detailed.base64EncodedString()]), id: id)
        }
    }
}
