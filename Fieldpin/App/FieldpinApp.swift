import SwiftUI
import FieldpinKit

enum AppTab: String { case home, routes, camera, controls, watch }

@main
@MainActor
struct FieldpinApp: App {
    @StateObject private var model: FieldpinModel

    init() {
        // iOS can resume an opted-in map boundary without presenting a view.
        let services = FieldpinModel()
        _model = StateObject(wrappedValue: services)
    }
    var body: some Scene {
        WindowGroup {
            AppShell(model: model, link: model.watch)
                .environmentObject(model.coffee)
                .onOpenURL { url in
                    if url.scheme == "fieldpin-ciq" { model.watch.handleURL(url) }
                }
        }
    }
}

@MainActor
final class FieldpinModel: ObservableObject {
    let coffee = CoffeeTip()
    let watch = WatchLink()
    let home = HomeModel()
    let routes = RouteModel()
    let maps = AreaModel()
    let camera = CameraModel()

    init() {
        home.selectWatch(watch.identity)
        camera.selectWatch(watch.identity)
        maps.configure(watch)
        watch.receive = { [weak self] packet in
            guard let self else { return }
            switch packet.peer {
            case .roomtap: self.home.handle(packet, link: self.watch)
            case .stillcue: self.camera.handle(packet, link: self.watch)
            case .wayloom, .wayrun:
                if ["area", "apart", "astored"].contains(packet.operation) {
                    self.maps.handle(packet, link: self.watch)
                } else if packet.peer == .wayloom {
                    self.routes.handle(packet, link: self.watch)
                }
            }
        }
        // SDK callbacks also fire when no SwiftUI scene is active. Do not
        // depend on AppShell.onChange to deliver a pending area after reconnect.
        watch.reconnectReady = { [weak self] in
            self?.maps.resume()
            self?.maps.notifyWatch(forcePrimary: true)
        }
        if watch.connected { maps.notifyWatch(forcePrimary: true) }
        watch.disconnect = { [weak self] in
            self?.routes.stop()
            self?.maps.stopTransfers()
            self?.home.resetSession()
            self?.camera.connectionLost()
        }
    }
}

struct AppShell: View {
    @ObservedObject var model: FieldpinModel
    @ObservedObject var link: WatchLink
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var launch = CameraLaunch.shared
    @State private var tab = AppTab.home
    @State private var exploring = false

    private func followShortcut() {
        guard launch.pending, phase == .active, link.candidates.isEmpty, link.identity != nil || exploring else { return }
        launch.pending = false
        tab = .camera
        if link.identity == nil { model.camera.open() }
        else { model.camera.quickOpen(on: link) }
    }

    var body: some View {
        Group {
            if link.identity == nil && !exploring {
                WatchPage(link: link, home: model.home, maps: model.maps, tab: $tab) {
                    exploring = true
                    tab = .home
                }
            } else {
                mainTabs
            }
        }
        .tint(.pine)
        .onReceive(model.maps.showMaps) {
            guard phase == .active, link.identity != nil, tab == .home || tab == .watch else { return }
            tab = .routes
        }
        .onChange(of: exploring) { _, _ in followShortcut() }
        .onChange(of: tab) { old, new in
            if new == .camera { model.camera.quickOpen(on: link) }
            if old == .camera { model.camera.close() }
            if old == .routes { model.routes.stop() }
            model.maps.showMap(new == .routes && phase == .active)
        }
        .onChange(of: launch.pending, initial: true) { _, _ in followShortcut() }
        .onChange(of: phase) { _, new in
            if new == .active { model.maps.resume(); link.checkReturn(); followShortcut() }
            if new == .background { model.routes.stop() }
            model.maps.showMap(tab == .routes && new == .active)
        }
        .onChange(of: link.connected, initial: true) { _, _ in
            model.maps.showMap(tab == .routes && phase == .active)
        }
        .onChange(of: link.identity) { _, new in
            model.home.selectWatch(new)
            model.camera.selectWatch(new)
            if new != nil { model.maps.selectionChanged() }
            exploring = false
            if new == nil {
                model.maps.forgetRecipient()
                model.camera.close()
                model.routes.stop()
                tab = .home
            } else {
                tab = .home
                followShortcut()
            }
        }
        .sheet(isPresented: Binding(
            get: { !link.candidates.isEmpty }, set: { if !$0 { link.cancelSelection() } }
        )) { confirmation }
        .alert("Watch connection", isPresented: Binding(
            get: { link.notice != nil }, set: { if !$0 { link.notice = nil } }
        )) { Button("OK") { link.notice = nil } } message: { Text(link.notice ?? "") }
    }

    private var mainTabs: some View {
        TabView(selection: $tab) {
            Dashboard(link: link, tab: $tab)
                .tabItem { Label("Home", systemImage: "house") }.tag(AppTab.home)
            MapsPage(model: model.maps, routes: model.routes, link: link, tab: $tab)
                .tabItem { Label("Maps", systemImage: "map") }.tag(AppTab.routes)
            CameraPage(camera: model.camera, link: link, tab: $tab)
                .tabItem { Label("Camera", systemImage: "camera") }.tag(AppTab.camera)
            HomePage(home: model.home, link: link, tab: $tab)
                .tabItem { Label("Controls", systemImage: "switch.2") }.tag(AppTab.controls)
            WatchPage(link: link, home: model.home, maps: model.maps, tab: $tab)
                .tabItem { Label("Watch", systemImage: "applewatch") }.tag(AppTab.watch)
        }
    }

    private var confirmation: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "applewatch").font(.system(size: 38)).foregroundStyle(Color.pine)
                Text("Connect this watch?").font(.sign(28)).accessibilityAddTraits(.isHeader)
                Text("Confirm the watch you chose in Garmin Connect.")
                    .multilineTextAlignment(.center).foregroundStyle(Color.quietInk)
                ForEach(Array(link.candidates.enumerated()), id: \.offset) { index, name in
                    Button("Connect \(name)") { link.confirm(index) }.buttonStyle(StrongAction())
                }
                Button("Cancel", role: .cancel) { link.cancelSelection() }.frame(minHeight: 44)
            }.padding(28)
        }
        .presentationDetents(link.candidates.count > 1 ? [.large] : [.medium, .large])
    }
}
