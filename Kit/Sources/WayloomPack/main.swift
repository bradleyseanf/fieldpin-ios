import FieldpinKit
import Foundation

// Optional Mac workflow. Everything runs locally, including map simplification.
func run() throws {
    let args = CommandLine.arguments
    guard (3...4).contains(args.count) else {
        print("Usage: swift run wayloom-pack course.gpx output-folder [overpass.json]")
        return
    }
    let input = URL(fileURLWithPath: args[1])
    let directory = URL(fileURLWithPath: args[2], isDirectory: true)
    var route = try Trail.readGPX(Data(contentsOf: input), named: input.deletingPathExtension().lastPathComponent)
    if args.count == 4 {
        route = try route.addingMap(Data(contentsOf: URL(fileURLWithPath: args[3])))
    }
    let package = try RoutePackage(route)
    let bytes = try route.encoded()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let json = try encoder.encode([bytes.base64EncodedString()])
    try json.write(to: directory.appendingPathComponent("course.json"), options: .withoutOverwriting)
    try encoder.encode(route).write(to: directory.appendingPathComponent("Trail.json"), options: .withoutOverwriting)
    print("\(Int(route.length.rounded())) m, \(route.points.count) track points, \(route.cues.count) cues, \(route.lines.count) map features")
    print("\(package.size) bytes in \(package.pieces.count) parts")
}

do { try run() }
catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
