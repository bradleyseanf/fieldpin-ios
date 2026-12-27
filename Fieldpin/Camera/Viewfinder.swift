import AVFoundation
import SwiftUI

// The capture pipeline owns the frames. This view only holds transient
// focus rectangles from AVFoundation and the ID of a face selected by a tap.
private final class FocusRing: CAShapeLayer {
    func show(_ bounds: CGRect, chosen: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w = min(18, bounds.width * 0.23)
        let path = UIBezierPath()
        for xSide in [-1.0, 1.0] {
            for ySide in [-1.0, 1.0] {
                let x = xSide < 0 ? bounds.minX : bounds.maxX
                let y = ySide < 0 ? bounds.minY : bounds.maxY
                path.move(to: CGPoint(x: x - xSide * w, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y - ySide * w))
            }
        }
        self.path = path.cgPath
        strokeColor = chosen ? UIColor.systemYellow.cgColor : UIColor.white.withAlphaComponent(0.8).cgColor
        lineWidth = chosen ? 2.4 : 1.6
        fillColor = UIColor.clear.cgColor
        lineCap = .round
        shadowColor = UIColor.black.cgColor
        shadowOpacity = 0.35
        shadowRadius = 1.5
        isHidden = false
        CATransaction.commit()
    }
}

final class LensLayer: UIView, AVCaptureMetadataOutputObjectsDelegate {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    private var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var orientation: NSKeyValueObservation?
    private weak var camera: CameraModel?
    private weak var device: AVCaptureDevice?
    private var metadata: AVCaptureMetadataOutput?
    private var targets: [Int: CGRect] = [:]
    private var rings: [Int: FocusRing] = [:]
    private let manual = FocusRing()
    private var followed: Int?
    private var lastAim: CGPoint?
    private var lastSeen = 0.0
    private var visibility: Task<Void, Never>?
    private var lastAimTime = 0.0
    private var releaseTask: Task<Void, Never>?
    private var zoomStart = 10

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        preview.addSublayer(manual)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(selectPoint(_:))))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(zoom(_:))))
    }

    required init?(coder: NSCoder) { nil }

    func bind(_ model: CameraModel, fit: Bool) {
        camera = model
        let gravity: AVLayerVideoGravity = fit ? .resizeAspect : .resizeAspectFill
        if preview.videoGravity != gravity { preview.videoGravity = gravity }
        if preview.session !== model.engine.session { preview.session = model.engine.session }
        guard let active = model.device else { return }
        if device !== active {
            clearTracking()
            device = active
            let coordinator = AVCaptureDevice.RotationCoordinator(device: active, previewLayer: preview)
            rotation = coordinator
            orientation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.align() }
            }
            metadata = model.engine.session.outputs.compactMap { $0 as? AVCaptureMetadataOutput }.first
            metadata?.setMetadataObjectsDelegate(self, queue: .main)
            align()
        }
    }

    private func align() {
        guard let connection = preview.connection, let rotation, let device else { return }
        let angle = rotation.videoRotationAngleForHorizonLevelPreview
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = device.position == .front
        }
    }

    private func clearTracking() {
        visibility?.cancel()
        visibility = nil
        releaseTask?.cancel()
        metadata?.setMetadataObjectsDelegate(nil, queue: nil)
        metadata = nil
        orientation?.invalidate()
        rotation = nil
        for ring in rings.values { ring.removeFromSuperlayer() }
        rings = [:]
        targets = [:]
        followed = nil
        lastAim = nil
        manual.isHidden = true
    }

    func close() {
        clearTracking()
        preview.session = nil
        device = nil
        camera = nil
    }

    @objc private func zoom(_ gesture: UIPinchGestureRecognizer) {
        guard let camera else { return }
        if gesture.state == .began { zoomStart = camera.zoom }
        let value = Int((CGFloat(zoomStart) * min(20, gesture.scale)).rounded())
        camera.magnify(min(camera.limits.high, max(camera.limits.low, value)))
    }

    @objc private func selectPoint(_ gesture: UITapGestureRecognizer) {
        guard let camera, let device else { return }
        let p = gesture.location(in: self)
        let match = targets.filter { $0.value.insetBy(dx: -12, dy: -12).contains(p) }.min {
            hypot($0.value.midX - p.x, $0.value.midY - p.y) < hypot($1.value.midX - p.x, $1.value.midY - p.y)
        }
        releaseTask?.cancel()
        manual.isHidden = true
        lastAim = nil
        if let match {
            followed = followed == match.key ? nil : match.key
            if followed != nil { follow(match.value, force: true) }
            else { camera.engine.focus(nil, device: device) }
            drawRings()
        } else {
            followed = nil
            drawRings()
            manual.show(CGRect(x: p.x - 34, y: p.y - 34, width: 68, height: 68), chosen: true)
            camera.engine.focus(preview.captureDevicePointConverted(fromLayerPoint: p), device: device)
            releaseTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled, let self, let device = self.device else { return }
                self.manual.isHidden = true
                self.camera?.engine.focus(nil, device: device)
            }
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func follow(_ rect: CGRect, force: Bool = false) {
        guard let device else { return }
        let now = CACurrentMediaTime()
        lastSeen = now
        checkVisibility()
        let target = preview.captureDevicePointConverted(fromLayerPoint: CGPoint(x: rect.midX, y: rect.midY))
        if !force, let old = lastAim,
           now - lastAimTime < 0.25 || hypot(old.x - target.x, old.y - target.y) < 0.025 { return }
        lastAimTime = now
        lastAim = target
        camera?.engine.focus(target, device: device)
    }

    // Some cameras stop delivering metadata when the last face leaves.
    // One pending timer also covers that case without keeping a face ID.
    private func checkVisibility() {
        guard visibility == nil else { return }
        visibility = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1050))
            guard let self, !Task.isCancelled else { return }
            self.visibility = nil
            if CACurrentMediaTime() - self.lastSeen < 1.0 {
                self.checkVisibility()
                return
            }
            self.targets = [:]
            if self.followed != nil, let device = self.device {
                self.followed = nil
                self.lastAim = nil
                self.camera?.engine.focus(nil, device: device)
            }
            self.drawRings()
        }
    }

    private func drawRings() {
        for id in Array(rings.keys) where targets[id] == nil {
            rings.removeValue(forKey: id)?.removeFromSuperlayer()
        }
        for (id, rect) in targets {
            let ring = rings[id] ?? FocusRing()
            if ring.superlayer == nil { preview.addSublayer(ring) }
            rings[id] = ring
            ring.show(rect, chosen: followed == id)
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard metadata === output else { return }
        targets = [:]
        for case let face as AVMetadataFaceObject in objects.prefix(8) {
            guard let rect = preview.transformedMetadataObject(for: face)?.bounds, bounds.intersects(rect) else { continue }
            targets[face.faceID] = rect
        }
        if !targets.isEmpty {
            if followed == nil { lastSeen = CACurrentMediaTime() }
            checkVisibility()
        }
        if let selected = followed, let device {
            if let rect = targets[selected] { follow(rect) }
            else if CACurrentMediaTime() - lastSeen > 1.0 {
                followed = nil
                lastAim = nil
                camera?.engine.focus(nil, device: device)
            }
        }
        drawRings()
    }
}

struct Viewfinder: UIViewRepresentable {
    @ObservedObject var camera: CameraModel
    let fit: Bool
    func makeUIView(context: Context) -> LensLayer {
        let view = LensLayer()
        view.bind(camera, fit: fit)
        return view
    }
    func updateUIView(_ view: LensLayer, context: Context) { view.bind(camera, fit: fit) }
    static func dismantleUIView(_ view: LensLayer, coordinator: ()) { view.close() }
}
