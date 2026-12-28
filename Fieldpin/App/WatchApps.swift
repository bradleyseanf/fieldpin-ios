import SwiftUI
import FieldpinKit

struct WatchProduct: Identifiable {
    let name: String
    let subtitle: String
    let id: UUID
    let destination: AppTab?
    let repository: String

    var image: String { "Icon" + name.replacingOccurrences(of: " ", with: "") }
    var download: URL {
        let section = id == Peer.wayrun.id ? "workout" : repository
        return URL(string: "https://bradleyseanf.github.io/fieldpin-ios/#\(section)")!
    }

    // Garmin assigns the listing id during publication. It differs from
    // the manifest identifier used to talk to a locally installed build.
    var listing: URL? {
        guard let ids = Bundle.main.object(forInfoDictionaryKey: "WatchStoreIDs") as? [String: String],
              let value = ids[id.uuidString.lowercased()], let uuid = UUID(uuidString: value) else { return nil }
        return URL(string: "https://apps.garmin.com/apps/" + uuid.uuidString.lowercased())
    }

    static let primary = [
        WatchProduct(name: "Wayloom", subtitle: "Offline maps", id: Peer.wayloom.id,
                     destination: .routes, repository: "wayloom"),
        WatchProduct(name: "Stillcue", subtitle: "Camera", id: Peer.stillcue.id,
                     destination: .camera, repository: "stillcue"),
        WatchProduct(name: "Roomtap", subtitle: "Home Assistant", id: Peer.roomtap.id,
                     destination: .controls, repository: "roomtap"),
        WatchProduct(name: "Thermlet", subtitle: "Temperature",
                     id: UUID(uuidString: "adc19f90-f7b6-4b38-ba62-9b2d98f397ef")!,
                     destination: nil, repository: "thermlet")
    ]
    static let workout = WatchProduct(name: "Wayloom Workout", subtitle: "Optional data field",
                                      id: Peer.wayrun.id, destination: .routes, repository: "wayloom")
    static let all = primary + [workout]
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
                } else if installed == false {
                    Text(product.listing == nil ? "Get" : "Install")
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
        .accessibilityIdentifier("watch.product." + product.repository)
    }
}

struct WatchAppDetail: View {
    let product: WatchProduct
    let installed: Bool?
    let workoutInstalled: Bool?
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
                    } else if let url = product.listing {
                        Link("Install in Connect IQ", destination: url)
                    } else {
                        Text("Choose your watch model before copying the file over USB.")
                        Link("Downloads and instructions", destination: product.download)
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
                if product.id == Peer.wayloom.id {
                    Section {
                        Text("Wayloom works on its own. The optional Wayloom Workout field shows your map inside a Garmin activity.")
                        if workoutInstalled == true {
                            Text("Add Wayloom Workout as a single data field in Run or Walk. Open its screen once near Fieldpin.")
                        } else {
                            Link("Get Wayloom Workout", destination: WatchProduct.workout.listing ?? WatchProduct.workout.download)
                        }
                    } header: { Text("During a workout").foregroundStyle(Color.quietInk) }
                }
            }
            .navigationTitle("Watch app").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(.pine).presentationDetents(product.id == Peer.wayloom.id ? [.large] : [.medium, .large])
    }
}
