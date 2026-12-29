import SwiftUI
import FieldpinKit

struct WatchProduct: Identifiable {
    let name: String
    let subtitle: String
    let id: UUID
    let destination: AppTab?
    let key: String

    var hasWorkoutSettings: Bool { id == Peer.wayloom.id || id == Peer.wayrun.id }
    var image: String { "Icon" + name.replacingOccurrences(of: " ", with: "") }
    // Connect IQ uses the manifest ID for messages and a separate listing ID
    // for the store. WatchRadio reads the same mapping when it binds a device.
    var listing: URL {
        let ids = Bundle.main.object(forInfoDictionaryKey: "WatchStoreIDs") as? [String: String]
        let store = URL(string: "https://apps.garmin.com")!
        guard let value = ids?[id.uuidString.lowercased()], let uuid = UUID(uuidString: value) else { return store }
        return store.appending(path: "apps").appending(path: uuid.uuidString.lowercased())
    }

    static let wayloom = WatchProduct(name: "Wayloom", subtitle: "Offline maps", id: Peer.wayloom.id,
                                      destination: .routes, key: "wayloom")
    static let primary = [
        wayloom,
        WatchProduct(name: "Stillcue", subtitle: "Camera", id: Peer.stillcue.id,
                     destination: .camera, key: "stillcue"),
        WatchProduct(name: "Roomtap", subtitle: "Home Assistant", id: Peer.roomtap.id,
                     destination: .controls, key: "roomtap"),
        WatchProduct(name: "Thermlet", subtitle: "Temperature",
                     id: UUID(uuidString: "adc19f90-f7b6-4b38-ba62-9b2d98f397ef")!,
                     destination: nil, key: "thermlet")
    ]
    static let workout = WatchProduct(name: "Wayloom Workout", subtitle: "Map in Run or Walk",
                                      id: Peer.wayrun.id, destination: .routes, key: "workout")
    static let all = [wayloom, workout] + primary.dropFirst()
}

struct WatchProductRow: View {
    let product: WatchProduct
    let installed: Bool?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(product.image).resizable().scaledToFit()
                    .frame(width: 40, height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(product.name).font(.sign(19, style: .headline)).foregroundStyle(Color.ink)
                    Text(product.subtitle).font(.subheadline).foregroundStyle(Color.quietInk)
                }
                Spacer(minLength: 1)
                if installed == true {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.pine)
                        .accessibilityLabel("Installed")
                } else if installed == false && !product.hasWorkoutSettings {
                    Text("Get")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.pine)
                        .padding(.vertical, 7).padding(.horizontal, 12)
                        .background(Color.pine.opacity(0.10), in: Capsule())
                } else {
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }.padding(.vertical, 1)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }.buttonStyle(.plain)
        .accessibilityIdentifier("watch.product." + product.key)
    }
}

struct WatchAppDetail: View {
    let product: WatchProduct
    @ObservedObject var link: WatchLink
    @ObservedObject var maps: AreaModel
    private var installed: Bool? { link.installed[product.id] }
    @Environment(\.dismiss) private var dismiss
    @Binding var tab: AppTab

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 15) {
                        Image(product.image).resizable().scaledToFit().frame(width: 50, height: 50)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(product.name).font(.sign(23, style: .title2))
                            Text(product.subtitle).foregroundStyle(Color.quietInk)
                        }
                    }
                    if installed == true {
                        Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
                    } else {
                        Link(destination: product.listing) {
                            Label("View in Connect IQ", systemImage: "arrow.up.right")
                        }
                        .accessibilityIdentifier("watch.store." + product.key)
                    }
                }
                Section {
                    if product.destination == nil {
                        Text("In Thermlet, select Check now for the sensor reading. Wrist heat affects it. A dated sample is shown if the sensor is unavailable.")
                    }
                    if let next = product.destination {
                        Button(next == .routes ? "Open Maps" : next == .camera ? "Open Camera" : "Open Controls") {
                            dismiss()
                            tab = next
                        }
                    }
                }
                if product.hasWorkoutSettings {
                    Section {
                        WorkoutMap(model: maps, link: link) { target in
                            dismiss()
                            tab = target
                        }
                    }
                }
            }
            .alert("Workout map", isPresented: Binding(get: { product.hasWorkoutSettings && maps.problem != nil },
                                                      set: { if !$0 { maps.problem = nil } })) {
                Button("OK") { maps.problem = nil }
            } message: { Text(maps.problem ?? "") }
            .navigationTitle("Watch app").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(.pine).presentationDetents(product.hasWorkoutSettings ? [.large] : [.medium, .large])
    }
}
