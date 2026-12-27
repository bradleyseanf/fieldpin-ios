import SwiftUI

struct ZoomDial: View {
    @ObservedObject var camera: CameraModel
    @State private var origin: Int?
    @State private var moving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var value: String {
        (Double(camera.zoom) / 10).formatted(.number.precision(.fractionLength(0...1))) + "×"
    }

    private func move(to level: Int) {
        camera.magnify(min(camera.limits.high, max(camera.limits.low, level)))
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(value).font(.system(.headline, design: .rounded, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Color.photo).padding(.top, 5)
            Canvas { context, size in
                let middle = size.width / 2
                for k in -16...16 {
                    let position = camera.zoom + k
                    if !(camera.limits.low...camera.limits.high).contains(position) { continue }
                    let step = CGFloat(k) / 17
                    let x = middle + step * middle
                    let y = 5 + 19 * step * step
                    let major = position.isMultiple(of: 10)
                    let height: CGFloat = k == 0 ? 19 : major ? 16 : position.isMultiple(of: 5) ? 12 : 7
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x - step * 4, y: y + height))
                    let tone: Color = k == 0 ? .photo : .white.opacity(major ? 1 : 0.61)
                    context.stroke(path, with: .color(tone), style: StrokeStyle(lineWidth: k == 0 ? 3 : 1.5, lineCap: .round))
                }
            }.frame(height: 37).padding(.horizontal, 11)
        }
        .frame(maxWidth: moving ? 334 : 250)
        .background(.black.opacity(0.77), in: Capsule())
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 1).onChanged { event in
            if origin == nil { origin = camera.zoom }
            moving = true
            move(to: (origin ?? camera.zoom) - Int((event.translation.width / 7).rounded()))
        }.onEnded { _ in
            origin = nil
            moving = false
        })
        .onTapGesture(count: 2) { move(to: 10) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Zoom")
        .accessibilityValue(value)
        .accessibilityHint("Drag to adjust. Double tap to reset.")
        .accessibilityAdjustableAction { action in
            move(to: camera.zoom + (action == .increment ? 1 : -1))
        }
        .sensoryFeedback(.selection, trigger: camera.zoom / 10)
        .animation(reduceMotion ? nil : .snappy(duration: 0.21), value: moving)
        .disabled(camera.phase != .ready && camera.phase != .video)
    }
}
