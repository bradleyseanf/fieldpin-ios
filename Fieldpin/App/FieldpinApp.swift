import SwiftUI
import FieldpinKit

enum AppTab: String { case routes, camera, home, watch }

@main
struct FieldpinApp: App {
    @StateObject private var model = FieldpinModel()
    var body: some Scene {
        WindowGroup {
            AppShell(model: model, link: model.watch)
                .onOpenURL { model.watch.handleURL($0) }
        }
    }
}

@MainActor
final class FieldpinModel: ObservableObject {
    let watch = WatchLink()
    let home = HomeModel()
    let routes = RouteModel()
    let camera = CameraModel()

    init() {
        home.selectWatch(watch.identity)
        watch.receive = { [weak self] packet in
            guard let self else { return }
            switch packet.peer {
            case .roomtap: self.home.handle(packet, link: self.watch)
            case .stillcue: self.camera.handle(packet, link: self.watch)
            case .wayloom: self.routes.handle(packet, link: self.watch)
            }
        }
        watch.disconnect = { [weak self] in
            self?.routes.stop()
            self?.home.resetSession()
            self?.camera.connectionLost()
        }
    }
}

struct AppShell: View {
    @ObservedObject var model: FieldpinModel
    @ObservedObject var link: WatchLink
    @Environment(\.scenePhase) private var phase
    @State private var tab = AppTab.watch

    var body: some View {
        TabView(selection: $tab) {
            RoutesPage(routes: model.routes, link: link, tab: $tab)
                .tabItem { Label("Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }.tag(AppTab.routes)
            CameraPage(camera: model.camera, link: link)
                .tabItem { Label("Camera", systemImage: "camera") }.tag(AppTab.camera)
            HomePage(home: model.home, link: link, tab: $tab)
                .tabItem { Label("Home", systemImage: "house") }.tag(AppTab.home)
            WatchPage(link: link, home: model.home, tab: $tab)
                .tabItem { Label("Watch", systemImage: "applewatch") }.tag(AppTab.watch)
        }
        .tint(.pine)
        .onChange(of: tab) { old, _ in
            if old == .camera { model.camera.close() }
            if old == .routes { model.routes.stop() }
        }
        .onChange(of: phase) { _, new in
            if new == .background { model.routes.stop() }
        }
        .onChange(of: link.identity) { _, new in model.home.selectWatch(new) }
        .confirmationDialog("Connect this watch?", isPresented: Binding(
            get: { !link.candidates.isEmpty }, set: { if !$0 { link.cancelSelection() } }
        ), titleVisibility: .visible) {
            ForEach(Array(link.candidates.enumerated()), id: \.offset) { index, name in
                Button(name) { link.confirm(index) }
            }
            Button("Cancel", role: .cancel) { link.cancelSelection() }
        } message: {
            Text("Only choose the device you just selected in Garmin Connect.")
        }
        .alert("Watch connection", isPresented: Binding(
            get: { link.notice != nil }, set: { if !$0 { link.notice = nil } }
        )) { Button("OK") { link.notice = nil } } message: { Text(link.notice ?? "") }
    }
}
