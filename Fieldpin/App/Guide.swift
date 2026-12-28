import SwiftUI

struct Guide: View {
    @Environment(\.dismiss) private var dismiss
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
                    NavigationLink {
                        CoffeeSupport()
                    } label: {
                        Label("Buy me a coffee", systemImage: "cup.and.saucer.fill")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("guide.coffee")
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
            }
            .scrollContentBackground(.hidden).background(Color.paper)
            .navigationTitle("About Fieldpin").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("guide.done") } }
        }.tint(.pine)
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
    private func storeRow(_ app: WatchProduct) -> some View {
        Link(destination: app.listing) {
            HStack(spacing: 14) {
                Image(app.image).resizable().scaledToFit().frame(width: 38, height: 38)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.sign(18, style: .headline)).foregroundStyle(Color.ink)
                    Text(app.subtitle).font(.subheadline).foregroundStyle(Color.quietInk)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(app.name + ", " + app.subtitle)
        .accessibilityHint("Opens the Connect IQ listing")
        .accessibilityIdentifier("guide.store." + app.key)
    }

    var body: some View {
        List {
            Section {
                ForEach(WatchProduct.primary) { app in storeRow(app) }
            } header: {
                Text("Connect IQ").foregroundStyle(Color.quietInk)
            } footer: {
                Text("Choose an app, tap Install in Connect IQ, then sync your watch in Garmin Connect.")
            }
            Section {
                storeRow(.workout)
            } header: {
                Text("During a workout").foregroundStyle(Color.quietInk)
            } footer: {
                Text("Add this field to a single-field screen in Run or Walk to see your map while recording.")
            }
        }.navigationTitle("Install watch apps").navigationBarTitleDisplayMode(.inline)
    }
}
