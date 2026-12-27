import AVFoundation
import Photos
import FieldpinKit

/// Session mutation, lens selection and frame conversion are serialized on one
/// capture queue. Only the preview layer and UI callbacks run on the main actor.
final class CaptureEngine: NSObject, @unchecked Sendable {
    enum Event {
        case ready(front: Bool, zoom: Int, movie: Bool)
        case frame(String)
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
    private var recordingID: UUID?
    private var photoID: UUID?
    private var lastFrameTime = 0.0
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
            self.lastFrameTime = 0
            guard self.configure(audio: microphone, preview: preview) else {
                self.emit(.closed("Camera unavailable. Check permissions and try again."), id: id)
                self.stopSession()
                return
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
        guard let lens = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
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
        videoAvailable = session.canAddOutput(movie)
        if videoAvailable { session.addOutput(movie) }
        if preview && session.canAddOutput(frames) {
            frames.alwaysDiscardsLateVideoFrames = true
            session.addOutput(frames)
            let format = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            if frames.availableVideoPixelFormatTypes.contains(format) {
                frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
                frames.setSampleBufferDelegate(self, queue: queue)
            }
        }
        align()
        return true
    }

    private func align() {
        for output in session.outputs {
            guard let video = output.connection(with: .video) else { continue }
            if video.isVideoRotationAngleSupported(90) { video.videoRotationAngle = 90 }
            if output === frames && video.isVideoMirroringSupported {
                video.automaticallyAdjustsVideoMirroring = false
                video.isVideoMirrored = input?.device.position == .front
            }
        }
    }

    private func reportReady(_ id: UUID) {
        emit(.ready(front: input?.device.position == .front, zoom: Int(input?.device.videoZoomFactor ?? 1),
                    movie: videoAvailable), id: id)
    }

    func close() { queue.async { self.stopSession() } }

    private func stopSession() {
        current = nil
        frames.setSampleBufferDelegate(nil, queue: nil)
        if movie.isRecording { movie.stopRecording() }
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        input = nil
        session.commitConfiguration()
    }

    func capture(_ operation: String, zoom: Int, id: UUID) {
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
                self.photos.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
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
                let position: AVCaptureDevice.Position = input.device.position == .front ? .back : .front
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
                      let alternate = try? AVCaptureDeviceInput(device: device) else {
                    self.emit(.error("Lens unavailable."), id: id)
                    return
                }
                self.session.beginConfiguration()
                self.session.removeInput(input)
                if self.session.canAddInput(alternate) {
                    self.session.addInput(alternate)
                    self.input = alternate
                    self.align()
                    self.session.commitConfiguration()
                    self.reportReady(id)
                } else {
                    if self.session.canAddInput(input) { self.session.addInput(input) }
                    self.session.commitConfiguration()
                    self.emit(.error("Lens unavailable."), id: id)
                }
            case "zoom":
                do {
                    let device = input.device
                    try device.lockForConfiguration()
                    defer { device.unlockForConfiguration() }
                    device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor,
                                                 max(device.minAvailableVideoZoomFactor, CGFloat(zoom)))
                    self.reportReady(id)
                } catch { self.emit(.error("Zoom unavailable."), id: id) }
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
            guard let id = self.photoID else { return }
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
            guard let id = self.recordingID else { return }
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
        guard output === frames, let id = current else { return }
        let instant = ProcessInfo.processInfo.systemUptime
        guard instant - lastFrameTime >= 0.65, let pixels = CMSampleBufferGetImageBuffer(buffer),
              CVPixelBufferGetPlaneCount(pixels) >= 1,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return }
        let width = CVPixelBufferGetWidthOfPlane(pixels, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        guard stride >= width else { return }
        lastFrameTime = instant
        let plane = base.assumingMemoryBound(to: UInt8.self)
        if let bytes = Preview.pack(width: width, height: height, sample: { x, y in plane[y * stride + x] }) {
            emit(.frame(bytes.base64EncodedString()), id: id)
        }
    }
}
