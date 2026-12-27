import SwiftUI
import FieldpinKit

struct RouteMap: View {
    let trail: Trail

    var body: some View {
        Canvas { canvas, size in
            let xs = trail.points.map(\.x), ys = trail.points.map(\.y)
            guard let left = xs.min(), let right = xs.max(),
                  let top = ys.min(), let bottom = ys.max() else { return }
            let factor = min(max(1, size.width-72) / CGFloat(max(1,right-left)),
                             max(1, size.height-96) / CGFloat(max(1,bottom-top)))
            func project(_ pt: GridPoint) -> CGPoint {
                .init(x: size.width/2 + CGFloat(2*pt.x-left-right)*factor/2,
                      y: size.height/2 + CGFloat(2*pt.y-top-bottom)*factor/2 - 8)
            }
            func line(_ points: [GridPoint]) -> Path {
                var path = Path()
                path.addLines(points.map(project))
                return path
            }
            func paint(_ path: Path, _ color: Color, _ width: CGFloat) {
                canvas.stroke(path, with: .color(color),
                              style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            for feature in trail.lines {
                let path = line(feature.points)
                switch feature.kind {
                case .water: canvas.fill(path, with: .color(Color(hex: 0x165166)))
                case .path: paint(path, Color(hex: 0x35514E), 1.5)
                case .street: paint(path, Color(hex: 0x49605E), 3)
                case .major: paint(path, Color(hex: 0x667A76), 4.5)
                }
            }
            let route = line(trail.points)
            paint(route, .night, 10)
            paint(route, .trail, 5.5)
            func marker(_ point: CGPoint, _ color: Color) {
                let dot = Path(ellipseIn: CGRect(x: point.x-8,y: point.y-8,width: 16,height: 16))
                canvas.fill(dot, with: .color(color))
                paint(dot, .night, 3)
            }
            if let a = trail.points.first, let b = trail.points.last {
                let start = project(a), end = project(b)
                if hypot(start.x-end.x,start.y-end.y) > 20 { marker(end, .photo) }
                marker(start, .white)
            }
        }
        .background(Color(hex: 0x101F20))
        .overlay(alignment: .bottomLeading) {
            if trail.hasDetail {
                Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    .font(.caption2).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color.night.opacity(0.9), in: Capsule())
                    .frame(minHeight: 44)
                    .padding(.leading, 10).padding(.bottom, 4)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(trail.hasDetail ? "Offline route map, north up" : "Route outline, north up")
    }
}
