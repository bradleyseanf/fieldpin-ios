import Foundation

/// Accept a single GPX route or track, including contiguous segments. Ignore
/// extensions, embedded HTML, waypoints and vendor metadata.
final class GPX: NSObject, XMLParserDelegate {
    private var nodes: [Geo] = []
    private var path: [String] = []
    private var tracks = 0
    private var fault: TrailError?
    private var newSegment = false

    static func read(_ data: Data) throws -> [Geo] {
        guard data.count <= 5_000_000 else { throw TrailError.oversized }
        guard let text = String(data: data, encoding: .utf8),
              !data.contains(0), text.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
              text.range(of: "<!ENTITY", options: .caseInsensitive) == nil else { throw TrailError.invalidXML }
        let reader = GPX()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), reader.fault == nil, reader.tracks == 1,
              reader.nodes.count > 1 else { throw reader.fault ?? TrailError.invalidXML }
        return reader.nodes
    }

    private func reject(_ reason: TrailError, _ parser: XMLParser) {
        fault = reason
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes values: [String: String] = [:]) {
        path.append(element)
        guard path.count <= 32, path.first == "gpx", element.utf8.count < 128,
              !Task.isCancelled else { reject(.invalidXML, parser); return }
        if path == ["gpx","trk"] || path == ["gpx","rte"] {
            tracks += 1
            if tracks > 1 { reject(.disconnected, parser) }
            return
        }
        if path == ["gpx","trk","trkseg"] { newSegment = true; return }
        guard path == ["gpx","trk","trkseg","trkpt"] || path == ["gpx","rte","rtept"] else { return }
        guard nodes.count < 30_000 else { reject(.oversized, parser); return }
        guard let lat = Double(values["lat"] ?? ""), let lon = Double(values["lon"] ?? "") else {
            reject(.invalidPoint, parser); return
        }
        let point = Geo(lat: lat, lon: lon)
        guard point.valid else { reject(.invalidPoint, parser); return }
        if newSegment, let before = nodes.last {
            let meters = hypot(lat - before.lat, (lon - before.lon) * cos(lat * .pi / 180)) * Projection.meters
            guard meters <= 35 else { reject(.disconnected, parser); return }
        }
        newSegment = false
        nodes.append(point)
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if !path.isEmpty { path.removeLast() }
    }
}
