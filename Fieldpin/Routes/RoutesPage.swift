import SwiftUI
import FieldpinKit
import UniformTypeIdentifiers

struct RoutesPage: View {
    @ObservedObject var routes: RouteModel
    @ObservedObject var link: WatchLink
    @Binding var tab: AppTab
    @State private var picking = false
    @State private var map = false
    @State private var library = false
    @State private var removing = false
    @State private var help = false
    @Environment(\.dynamicTypeSize) private var type

    private var types: [UTType] {
        if map { return [.json, .xml, UTType(filenameExtension: "osm") ?? .data] }
        return [UTType(filenameExtension: "gpx") ?? .xml, .xml]
    }

    private func chooseFile(map: Bool) {
        self.map = map
        picking = true
    }

    private func length(_ route: SavedRoute) -> String {
        let miles = Locale.current.measurementSystem == .us || Locale.current.measurementSystem == .uk
        let value = route.trail.length / (miles ? 1609.344 : 1000)
        return value.formatted(.number.precision(.fractionLength(0...2))) + (miles ? " mi" : " km")
    }

    var body: some View {
        VStack(spacing: 0) {
            PageTop(title: "Routes") {
                if routes.busy {
                    ProgressView().frame(width: 44, height: 44)
                } else if routes.offer == nil {
                    Menu {
                        Button { chooseFile(map: false) } label: { Label("Import GPX", systemImage: "doc.badge.plus") }
                        if let selected = routes.selected {
                            Button { chooseFile(map: true) } label: {
                                Label(selected.trail.hasDetail ? "Replace map" : "Add map", systemImage: "map")
                            }
                        }
                        Button { help = true } label: { Label("Using routes", systemImage: "questionmark.circle") }
                        if routes.selected != nil {
                            Button(role: .destructive) { removing = true } label: { Label("Remove route", systemImage: "trash") }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 23, weight: .medium))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Route options")
                }
            }
            GeometryReader { screen in
                ScrollView {
                    if let item = routes.selected {
                        VStack(alignment: .leading, spacing: 20) {
                            RouteMap(trail: item.trail)
                                .frame(height: max(215,min(435,screen.size.height * (type.isAccessibilitySize ? 0.34 : 0.54))))
                                .privacySensitive()
                            VStack(alignment: .leading, spacing: 9) {
                                if routes.library.count > 1 && routes.offer == nil {
                                    Button { library = true } label: {
                                        HStack {
                                            title(item)
                                            Image(systemName: "chevron.down").font(.headline.bold())
                                        }
                                    }.accessibilityHint("Choose a saved route")
                                } else { title(item) }
                                HStack(spacing: 24) {
                                    Text(length(item)).accessibilityLabel("Distance " + length(item))
                                    Label(item.trail.cues.count == 1 ? "1 turn" : "\(item.trail.cues.count) turns",
                                          systemImage: "arrow.triangle.turn.up.right.diamond")
                                }
                                .font(.body.weight(.medium)).foregroundStyle(Color.ink.opacity(0.74))
                            }
                            .privacySensitive().padding(.horizontal, 6)
                            Spacer(minLength: 0)
                            actions(item).disabled(routes.busy)
                        }
                        .frame(maxWidth: .infinity, minHeight: max(240,screen.size.height-43))
                        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 28)
                    } else if !routes.busy {
                        IntroPanel(artwork: "FoldedMap", title: "Planned routes",
                                   subtitle: "Follow a saved course with turn cues. For nearby streets, use Maps.") {
                            Button("Add a route from Files") { chooseFile(map: false) }
                                .buttonStyle(StrongAction()).accessibilityIdentifier("routes.import")
                            Button("Using routes") { help = true }.frame(minHeight: 44)
                                .accessibilityIdentifier("routes.help")
                        }.frame(minHeight: max(280, screen.size.height))
                    }
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .foregroundStyle(Color.ink)
        .background(Color.paper.ignoresSafeArea())
        .task { await routes.load() }
        .sheet(isPresented: $library) { picker }
        .sheet(isPresented: $help) { RouteHelp() }
        .fileImporter(isPresented: $picking, allowedContentTypes: types) { result in
            switch result {
            case .success(let url): routes.importFile(url, map: map)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { routes.problem = "This file couldn’t be opened." }
            }
        }
        .alert("Routes", isPresented: Binding(get: { routes.problem != nil },
              set: { if !$0 { routes.problem = nil } })) {
            Button("OK", role: .cancel) { routes.problem = nil }
        } message: { Text(routes.problem ?? "") }
        .confirmationDialog("Remove this route?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove from iPhone", role: .destructive) { routes.removeSelected() }
        } message: { Text("Copies on the watch and the original file will stay in place.") }
    }

    private func title(_ item: SavedRoute) -> some View {
        Text(item.trail.name).font(.sign(36)).tracking(-0.9)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func actions(_ item: SavedRoute) -> some View {
        VStack(spacing: 8) {
            if let job = routes.offer {
                if job.sent == 0 {
                    Text("In Wayloom, open Planned routes and tap Receive route.")
                        .multilineTextAlignment(.center).font(.body.weight(.medium))
                } else {
                    ProgressView(value: Double(job.sent), total: Double(job.count))
                    Text(job.sent == job.count ? "Waiting for the watch" : "Sending route")
                }
                Button("Cancel", role: .cancel) { routes.stop() }.frame(minHeight: 44)
            } else {
                if routes.saved {
                    Label("Saved on watch", systemImage: "checkmark.circle.fill")
                        .font(.headline).foregroundStyle(Color.pine).accessibilityAddTraits(.updatesFrequently)
                }
                Button(link.identity == nil ? "Choose watch" : "Send to watch") {
                    if link.identity == nil { tab = .watch } else { routes.begin(link) }
                }.buttonStyle(StrongAction())
                if !item.trail.hasDetail {
                    Button("Add offline map") { chooseFile(map: true) }.frame(minHeight: 44)
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private var picker: some View {
        NavigationStack {
            List(routes.library) { item in
                Button {
                    routes.select(item)
                    library = false
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.trail.name).font(.headline)
                            Text(length(item)).font(.subheadline).foregroundStyle(Color.quietInk)
                        }
                        Spacer()
                        if item.id == routes.selected?.id { Image(systemName: "checkmark") }
                    }
                }
            }
            .navigationTitle("Saved routes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { library = false } } }
        }.tint(.pine)
    }
}

private struct RouteHelp: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Import a single GPX track or route from Files. Turn cues follow bends in the line. Check them on the map before you go.")
                } header: { Text("Start with a track").foregroundStyle(Color.quietInk) }
                Section {
                    Text("Choose Add offline map and select a local OpenStreetMap file covering your route. Fieldpin reads the map on this iPhone.")
                    Link("Supported map formats", destination: URL(string: "https://github.com/bradleyseanf/fieldpin-ios/blob/dev/docs/ROUTES.md")!)
                } header: { Text("Add roads and trails").foregroundStyle(Color.quietInk) }
                Section {
                    Text("Tap Send to watch. Open Planned routes in Wayloom, then tap Receive route. Keep Fieldpin open until the route arrives.")
                } header: { Text("Send to Wayloom").foregroundStyle(Color.quietInk) }
                Section {
                    Text("Tap the watch map to zoom. Guidance works offline and won’t recalculate the route. Follow posted signs and carry a backup map.")
                } header: { Text("On the trail").foregroundStyle(Color.quietInk) }
            }
            .navigationTitle("Using routes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("routes.help.close") } }
        }.tint(.pine)
    }
}
