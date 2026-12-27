import Foundation

/// A small, local .osm extract. Retain only geometry and the two classification
/// tags used for rendering. Names, contributors and edit history are ignored.
final class OSMReader: NSObject, XMLParserDelegate {
    private var nodes: [Int64: Geo] = [:]
    private var ways: [MapDetail.Response.Way] = []
    private var references: [Int64] = []
    private var tags: [String: String] = [:]
    private var insideWay = false
    private var depth = 0
    private var referencesRead = 0
    private var invalid = false

    static func read(_ data: Data) throws -> [MapDetail.Response.Way] {
        guard data.count <= 10_000_000, let text = String(data: data, encoding: .utf8),
              !data.contains(0), !text.localizedCaseInsensitiveContains("<!DOCTYPE"),
              !text.localizedCaseInsensitiveContains("<!ENTITY") else { throw TrailError.noMap }
        let reader = OSMReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), !reader.invalid else { throw TrailError.noMap }
        return reader.ways
    }

    private func reject(_ parser: XMLParser) {
        invalid = true
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        depth += 1
        guard !Task.isCancelled, depth <= 24, element.utf8.count <= 128,
              depth != 1 || element == "osm" else { reject(parser); return }
        if depth == 2 {
            if element == "node" {
                guard nodes.count < 120_000, let id = Int64(attributes["id"] ?? ""),
                      let lat = Double(attributes["lat"] ?? ""), let lon = Double(attributes["lon"] ?? ""),
                      nodes[id] == nil else { reject(parser); return }
                let geo = Geo(lat: lat, lon: lon)
                guard geo.valid else { reject(parser); return }
                nodes[id] = geo
            } else if element == "way" {
                insideWay = true
                references.removeAll(keepingCapacity: true)
                tags.removeAll(keepingCapacity: true)
            }
        } else if depth == 3 && insideWay {
            if element == "nd" {
                guard referencesRead < 130_000, let key = Int64(attributes["ref"] ?? "") else {
                    reject(parser); return
                }
                referencesRead += 1
                references.append(key)
            } else if element == "tag", let key = attributes["k"], key == "highway" || key == "natural",
                      let value = attributes["v"], value.utf8.count <= 48 {
                tags[key] = value
            }
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if depth == 2 && element == "way" {
            insideWay = false
            if !tags.isEmpty, (2...5000).contains(references.count) {
                guard ways.count < 28_000 else { reject(parser); return }
                let coordinates = references.map { nodes[$0] }
                if coordinates.allSatisfy({ $0 != nil }) {
                    ways.append(MapDetail.Response.Way(tags: tags, geometry: coordinates))
                }
            }
        }
        depth -= 1
    }
}
