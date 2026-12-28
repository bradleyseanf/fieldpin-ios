import SwiftUI
import StoreKit

struct Guide: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var coffee: CoffeeTip
    @State private var tip: Product?
    private var version: String { info("CFBundleShortVersionString") }
    private var build: String { info("CFBundleVersion") }
    private var date: String { info("FieldpinBuildDate") }

    private func info(_ name: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: name) as? String ?? "Unavailable"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image("FieldpinMark").resizable().frame(width: 54, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Fieldpin").font(.sign(25, style: .title2))
                            Text("By Bradley Florence").font(.subheadline).foregroundStyle(Color.quietInk)
                        }
                    }.padding(.vertical, 6)
                    LabeledContent("Version") { Text(version).foregroundStyle(Color.quietInk) }
                    LabeledContent("Build") { Text(build).foregroundStyle(Color.quietInk) }
                    LabeledContent("Build date") { Text(date).foregroundStyle(Color.quietInk) }
                }
                Section {
                    Text("No Fieldpin account or analytics. Watch pairing and Home Assistant access stay in this iPhone’s Keychain.")
                    Text("At sign-in, Home Assistant checks Fieldpin’s public app address on GitHub. You sign in on your server.")
                    Text("OpenFreeMap sees your rough area and IP address on map downloads. Automatic map sync is optional. Your live trail stays on your watch.")
                    Text("Photos and video save to Photos. The live view stays between your devices.")
                    Link("Privacy policy", destination: URL(string: "https://bradleyseanf.github.io/fieldpin-ios/privacy/")!)
                        .accessibilityIdentifier("guide.privacy")
                } header: { Text("Privacy").foregroundStyle(Color.quietInk) }
                Section {
                    NavigationLink("Install watch apps") { InstallContent() }
                    Link("Help and support", destination: URL(string: "https://bradleyseanf.github.io/fieldpin-ios/support/")!)
                    Link("Source on GitHub", destination: URL(string: "https://github.com/bradleyseanf/fieldpin-ios")!)
                    NavigationLink("Credits and licenses") {
                        List {
                            MapCredits()
                            Link("Home Assistant logo", destination: URL(string: "https://github.com/bradleyseanf/fieldpin-ios/blob/main/licenses/home-assistant.md")!)
                            Link("Gabarito typeface", destination: URL(string: "https://github.com/bradleyseanf/fieldpin-ios/blob/main/licenses/gabarito-OFL.txt")!)
                            Link("Garmin Connect IQ SDK", destination: URL(string: "https://github.com/garmin/connectiq-companion-app-sdk-ios")!)
                            Link("Fieldpin MIT license", destination: URL(string: "https://github.com/bradleyseanf/fieldpin-ios/blob/main/LICENSE")!)
                        }.navigationTitle("Credits and licenses").navigationBarTitleDisplayMode(.inline)
                    }
                }
                if let tip { CoffeeTipSection(product: tip) }
            }
            .scrollContentBackground(.hidden).background(Color.paper)
            .navigationTitle("About Fieldpin").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(.pine)
        .task(id: phase) {
            guard phase == .active else { return }
            let offer = await CoffeeTip.product()
            if !Task.isCancelled { tip = offer }
        }
        .onDisappear { coffee.dismissFeedback() }
    }
}

struct MapCredits: View {
    var body: some View {
        Link("OpenFreeMap", destination: URL(string: "https://openfreemap.org/")!)
        Link("© OpenMapTiles", destination: URL(string: "https://openmaptiles.org/")!)
        Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
    }
}

struct InstallGuide: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            InstallContent()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(.pine)
    }
}

private struct InstallContent: View {
    var body: some View {
        List {
            Section {
                if WatchProduct.primary.contains(where: { $0.listing == nil }) {
                    Text("Choose your watch model for the right file and USB instructions.")
                }
                ForEach(WatchProduct.primary) { item in
                    Link(destination: item.listing ?? item.download) {
                        HStack {
                            Image(item.image).resizable().scaledToFit().frame(width: 34, height: 34)
                            Text(item.name)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                        }
                    }
                }
            }
            Section {
                Link("Wayloom Workout", destination: WatchProduct.workout.listing ?? WatchProduct.workout.download)
                Text("Add this data field to see the map inside a Garmin activity.")
            } header: { Text("Optional").foregroundStyle(Color.quietInk) }
            Section {
                Text("Add your watch in Garmin Connect, then choose it in Fieldpin. The Watch tab shows your saved connection.")
                Text("Thermlet works by itself. Open Fieldpin to set up maps, your camera or home controls.")
            } header: { Text("Connect once").foregroundStyle(Color.quietInk) }
        }.navigationTitle("Install watch apps").navigationBarTitleDisplayMode(.inline)
    }
}
