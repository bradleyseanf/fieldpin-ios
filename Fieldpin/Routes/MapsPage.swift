import SwiftUI
import FieldpinKit

struct MapsPage: View {
    @ObservedObject var model: AreaModel
    @ObservedObject var routes: RouteModel
    @ObservedObject var link: WatchLink
    @Binding var tab: AppTab
    @State private var plans = false
    @State private var workout = false
    @State private var about = false
    @State private var removing = false
    @State private var inspecting = false
    @Environment(\.openURL) private var openURL

    private var width: String {
        let miles = Locale.current.measurementSystem == .us || Locale.current.measurementSystem == .uk
        let size = Double((model.map?.radius ?? 0) * 2) / (miles ? 1609.344 : 1000)
        return size.formatted(.number.precision(.fractionLength(1))) + (miles ? " mi" : " km")
    }

    var body: some View {
        VStack(spacing: 0) {
            PageTop(title: "Maps") {
                Menu {
                    if model.map != nil {
                        Button { model.useMyArea() } label: { Label("Update my area", systemImage: "location") }
                            .disabled(model.busy || !model.jobs.isEmpty)
                    }
                    Button { workout = true } label: { Label("Workout map", systemImage: "figure.run") }
                        .accessibilityIdentifier("maps.workout")
                    Button { plans = true } label: { Label("Planned routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                    Button { about = true } label: { Label("Using maps", systemImage: "info.circle") }
                    if model.map != nil {
                        Button(role: .destructive) { removing = true } label: { Label("Remove map", systemImage: "trash") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 23, weight: .medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Map options")
            }
            if let area = model.map {
                savedArea(area)
            } else {
                IntroPanel(artwork: "FoldedMap", title: "Nearby streets", subtitle:
                    "Save streets offline and share a brief location estimate with Wayloom. OpenFreeMap sees the area and your IP address.") {
                    if model.busy { downloadProgress }
                    else {
                        Button("Use my area") { model.useMyArea() }.buttonStyle(StrongAction())
                            .accessibilityIdentifier("area.download")
                        Button("How maps work") { about = true }.font(.headline).frame(minHeight: 44)
                    }
                }
            }
        }
        .foregroundStyle(Color.ink)
        .background(Color.paper.ignoresSafeArea())
        .sheet(isPresented: $about) { MapHelp() }
        .sheet(isPresented: $workout) {
            NavigationStack {
                List {
                    WorkoutMap(model: model, link: link) { target in
                        workout = false
                        tab = target
                    }
                }
                .scrollContentBackground(.hidden).background(Color.paper)
                .alert("Workout map", isPresented: Binding(get: { model.problem != nil },
                                                          set: { if !$0 { model.problem = nil } })) {
                    Button("OK") { model.problem = nil }
                } message: { Text(model.problem ?? "") }
                .navigationTitle("Wayloom Workout").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { workout = false }
                } }
            }.tint(.pine).presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $plans, onDismiss: { routes.stop() }) {
            NavigationStack {
                RoutesPage(routes: routes, link: link, tab: $tab)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { plans = false }.accessibilityIdentifier("routes.close") } }
                    .onChange(of: tab) { _, _ in plans = false }
            }.tint(.pine)
        }
        .fullScreenCover(isPresented: $inspecting) {
            if let area = model.map { MapInspector(map: area, width: width) }
        }
        .alert("Map unavailable", isPresented: Binding(get: { !workout && model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            if model.needsSettings {
                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            } else if model.retryDownload {
                Button("Try again") { model.useMyArea() }
            }
            Button("Cancel", role: .cancel) { model.problem = nil }
        } message: { Text(model.problem ?? "") }
        .confirmationDialog("Remove the map from this iPhone?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove from iPhone", role: .destructive) { model.remove() }
        } message: { Text("Copies on your watch remain available offline.") }
    }

    private var downloadProgress: some View {
        VStack(spacing: 14) {
            switch model.step {
            case .locating:
                ProgressView("Finding your area")
            case .loading(let n):
                ProgressView(value: Double(n), total: 9) {
                    Text(n == 9 ? "Preparing your map" : "Downloading streets and trails")
                }.font(.headline)
            case .idle: EmptyView()
            }
            Button("Cancel", role: .cancel) { model.cancel() }.frame(minHeight: 44)
        }
    }

    private var hasWorkoutMap: Bool {
        model.installed(.wayrun) && link.installed[Peer.wayrun.id] != false
    }

    private var heading: String {
        if model.jobs[.wayloom] != nil { return "Sending map" }
        if model.installed(.wayloom) { return "On your watch" }
        if hasWorkoutMap { return "Workout map ready" }
        return "Your area"
    }

    private var instruction: String {
        if model.jobs[.wayloom] != nil { return "Keep your watch nearby." }
        if link.model == nil { return "Pair your watch to use this map offline." }
        if !model.authorized { return "Send this map to your selected watch." }
        if model.installed(.wayloom) {
            if model.map?.supportsNames == false { return "Update once to add street and trail names." }
            return "A blue dot means GPS is ready."
        }
        if hasWorkoutMap { return "Use the map screen in Run or Walk." }
        if model.workoutSync && link.installed[Peer.wayloom.id] == false {
            return "Your area is saved on this iPhone."
        }
        if !link.connected { return "Saved here. Open Wayloom when your watch reconnects." }
        return "Open Wayloom on your watch to finish syncing."
    }

    private var syncDetail: String {
        if model.deferred { return "Update paused. Your last map is still available." }
        switch model.coverage {
        case .disabled: return "Replace this map as you travel. OpenFreeMap sees your rough area and IP address."
        case .permission: return "Allow Precise Location to refresh nearby streets."
        case .foreground: return "Updates when you open Maps. For background updates, allow Always and Background App Refresh."
        case .background: return "Updates near the edge of this area, even in the background."
        case .failed: return "Boundary unavailable. Movement checks can still refresh the map if supported."
        }
    }

    private var automaticSync: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Automatic map sync", isOn: Binding(get: { model.automatic },
                                                        set: { model.setAutomatic($0) }))
                .font(.headline).tint(.pine).frame(minHeight: 44)
                .accessibilityIdentifier("area.automatic")
                .disabled(!model.automatic && model.busy)
            Text(syncDetail).font(.subheadline).foregroundStyle(Color.quietInk)
                .fixedSize(horizontal: false, vertical: true)
            if model.coverage == .permission || model.coverage == .foreground {
                Button("Location settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    .font(.headline).frame(minHeight: 44)
            }
        }
    }

    private func savedArea(_ area: NearbyArea) -> some View {
        GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Button { inspecting = true } label: {
                        AreaDrawing(area: area)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .padding(13).background(.thinMaterial, in: Circle()).padding(13)
                            }
                            .frame(height: max(204, min(space.size.height * 0.405, 364)))
                            .clipShape(RoundedRectangle(cornerRadius: 27))
                    }.accessibilityLabel("Explore saved map").privacySensitive()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(heading).font(.sign(34)).tracking(-0.8).accessibilityAddTraits(.isHeader)
                        Text(instruction).font(.body).foregroundStyle(Color.ink.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.busy { downloadProgress }
                    else if let job = model.jobs[.wayloom] {
                        ProgressView(value: Double(job.sent), total: Double(job.count))
                            .accessibilityLabel("Progress sending your map")
                    } else if link.model == nil {
                        Button("Set up watch") { tab = .watch }.buttonStyle(StrongAction())
                    } else if !model.authorized {
                        Button("Send to watch") { model.send() }.buttonStyle(StrongAction())
                    } else if link.connected && link.installed[Peer.wayloom.id] == false && !model.workoutSync {
                        Link("View Wayloom in Connect IQ", destination: WatchProduct.wayloom.listing)
                            .buttonStyle(StrongAction())
                    } else if !model.installed(.wayloom) && link.connected &&
                                (!model.workoutSync || link.installed[Peer.wayloom.id] == true) {
                        Button("Open Wayloom") { model.send() }.buttonStyle(StrongAction())
                    } else {
                        Button("Update my area") { model.useMyArea() }.buttonStyle(StrongAction())
                            .disabled(!model.jobs.isEmpty)
                    }
                    if let date = model.date {
                        HStack {
                            Text("\(width) across")
                            Spacer()
                            Text(date, format: .dateTime.month(.abbreviated).day().year())
                        }.font(.footnote).foregroundStyle(Color.quietInk)
                    }
                    if model.authorized {
                        automaticSync
                        WorkoutMap(model: model, link: link) { tab = $0 }
                    }
                    Button { about = true } label: { MapAttribution() }.buttonStyle(.plain)
                }
                .padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 32)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct MapAttribution: View {
    var body: some View {
        Text("OpenFreeMap © OpenMapTiles © OpenStreetMap contributors")
            .font(.caption2).multilineTextAlignment(.leading)
            .foregroundStyle(Color.quietInk).frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

private struct MapHelp: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Tap Use my area and open Wayloom on your watch. The map transfers automatically. Once saved, you can leave your phone behind.")
                    Text("Automatic map sync is off by default. Turn it on to replace this area as you travel. With Always access, iOS can wake Fieldpin near the edge. Otherwise, open Maps to check.")
                    Text("Turn on Workout map to sync streets with Wayloom Workout. Keep the map screen visible on your watch during the transfer.")
                } header: { Text("Before heading out").foregroundStyle(Color.quietInk) }
                Section {
                    Text("The blue dot shows your GPS position. A green line traces your walk until you exit. Drag to look around. Tap the target to return.")
                    Text("When your position matches a named street or trail, its name appears above the scale.")
                    Text("The map faces north. Streets are simplified. Planned routes add turn cues without automatic rerouting.")
                } header: { Text("On the move").foregroundStyle(Color.quietInk) }
                Section {
                    Text("Opening Maps can refresh the hollow ring on Wayloom. This iPhone estimate is rounded to 50 m and expires after two minutes. Only watch GPS draws the trail. Background map updates never send a location marker.")
                    Text("Your iPhone requests nine public tiles from OpenFreeMap. The service sees the area, your IP address and the app name. No track or exact GPS fix is sent.")
                    Link("OpenFreeMap privacy", destination: URL(string: "https://openfreemap.org/privacy/")!)
                    MapCredits()
                } header: { Text("Map downloads").foregroundStyle(Color.quietInk) }
            }.navigationTitle("Using maps").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(.pine)
    }
}

private struct AreaDrawing: View {
    let area: NearbyArea
    var zoom: CGFloat = 1
    var offset: CGSize = .zero
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let dark = scheme == .dark
            let factor = max(size.width, size.height) / CGFloat(area.radius * 2) * zoom
            func xy(_ p: GridPoint) -> CGPoint {
                CGPoint(x: size.width * 0.5 + CGFloat(p.x) * factor + offset.width,
                        y: size.height * 0.5 + CGFloat(p.y) * factor + offset.height)
            }
            for line in area.lines {
                guard let first = line.points.first else { continue }
                var path = Path()
                path.move(to: xy(first))
                for point in line.points.dropFirst() { path.addLine(to: xy(point)) }
                if line.kind == .water {
                    context.fill(path, with: .color(Color(hex: dark ? 0x154C63 : 0x86D2E0)))
                } else {
                    let major = line.kind == .major, trail = line.kind == .path
                    let color = Color(hex: dark ? (trail ? 0x93C67F : major ? 0xD7DBCC : 0x849C99)
                                          : (trail ? 0x598E62 : major ? 0xFFFBE9 : 0xFFFFFF))
                    let weight: CGFloat = major ? 3.6 : trail ? 1.35 : 2.1
                    context.stroke(path, with: .color(color), style: StrokeStyle(
                        lineWidth: weight * min(2, sqrt(zoom)), lineCap: .round, lineJoin: .round))
                }
            }
        }.background(Color(hex: scheme == .dark ? 0x142C2B : 0xD3E1C7))
    }
}

private struct MapInspector: View {
    let map: NearbyArea
    let width: String
    @State private var scale: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    @GestureState private var drag: CGSize = .zero
    @Environment(\.dismiss) private var dismiss

    private func bounded(_ p: CGSize, size: CGSize, scale: CGFloat) -> CGSize {
        let edge = max(size.width, size.height) * scale
        let w = max(0, (edge - size.width) / 2), h = max(0, (edge - size.height) / 2)
        return CGSize(width: min(w, max(-w, p.width)), height: min(h, max(-h, p.height)))
    }

    var body: some View {
        GeometryReader { space in
            let current = min(8, max(1, scale * magnification))
            let moving = CGSize(width: pan.width + drag.width, height: pan.height + drag.height)
            AreaDrawing(area: map, zoom: current, offset: bounded(moving, size: space.size, scale: current))
                .privacySensitive()
                .accessibilityLabel("Saved area, \(width) across")
                .gesture(DragGesture().updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        let next = CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height)
                        pan = bounded(next, size: space.size, scale: scale)
                    })
                .simultaneousGesture(MagnifyGesture().updating($magnification) { value, state, _ in
                    state = value.magnification
                }.onEnded { value in
                    scale = min(8, max(1, scale * value.magnification))
                    pan = bounded(pan, size: space.size, scale: scale)
                })
        }
        .overlay(alignment: .top) {
            HStack {
                Button("Reset") { pan = .zero; scale = 1 }
                Spacer()
                Button("Done") { dismiss() }
            }.buttonStyle(.borderedProminent).tint(.pine).padding()
        }
        .safeAreaInset(edge: .bottom) { MapAttribution().padding(.horizontal, 10).background(.regularMaterial) }
    }
}
