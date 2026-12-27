import SwiftUI

struct WatchPage: View {
    @ObservedObject var link: WatchLink
    @ObservedObject var home: HomeModel
    @Binding var tab: AppTab
    @State private var info = false
    @State private var removing = false

    var body: some View {
        VStack(spacing: 0) {
            PageTop(title: "Fieldpin") { InfoAction { info = true } }
            if let name = link.model {
                IntroPanel(artwork: "TrailWatch", title: name,
                           subtitle: link.connected ? "Connected. Open a watch app to get started." : "Keep your watch nearby and open Garmin Connect.") {
                    Button("View routes") { tab = .routes }.buttonStyle(StrongAction())
                    Button("Forget watch", role: .destructive) { removing = true }
                        .padding(.vertical, 6)
                }
            } else {
                IntroPanel(artwork: "TrailWatch", title: "Pair your watch",
                           subtitle: "Choose your Venu 4 in Garmin Connect to use routes, the camera and Home Assistant.") {
                    if link.needsConnect {
                        Link("Get Garmin Connect", destination: URL(string: "https://apps.apple.com/app/id583446403")!)
                            .buttonStyle(StrongAction())
                        Button("Try again") { link.needsConnect = false; link.choose() }
                            .frame(minHeight: 44)
                    } else {
                        Button("Choose watch") { link.choose() }
                            .buttonStyle(StrongAction())
                            .accessibilityIdentifier("watch.choose")
                    }
                }
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .sheet(isPresented: $info) { Guide() }
        .confirmationDialog("Forget this watch?", isPresented: $removing, titleVisibility: .visible) {
            Button("Forget watch", role: .destructive) {
                if home.enabled { home.share(false) }
                link.forget()
            }
        } message: { Text("The watch will lose access to Fieldpin and your Home favorites.") }
    }
}

struct Guide: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Link("Privacy policy", destination: URL(string: "https://github.com/bradleyseanf/fieldpin-ios/blob/dev/PRIVACY.md")!)
                        .accessibilityIdentifier("guide.privacy")
                }
                Section("Install on your Garmin") {
                    Text("Choose the download for your case size on each app’s Releases page. Copy the PRG to GARMIN/APPS by USB, then disconnect.")
                    ForEach(["Wayloom", "Stillcue", "Roomtap", "Thermlet"], id: \.self) { name in
                        Link(destination: URL(string: "https://github.com/bradleyseanf/garmin-\(name.lowercased())/releases/latest")!) {
                            HStack {
                                Text(name)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                        }
                    }
                }
                Section("Connect once") {
                    Text("Pair your watch in Garmin Connect first. In Fieldpin, tap Choose watch and confirm the device you selected.")
                    Text("Open the matching app on the watch. If the connection drops, bring Fieldpin back to the foreground.")
                }
                Section("Privacy") {
                    Text("Fieldpin has no user account or analytics. Your watch and Home settings stay in this iPhone’s Keychain.")
                    Text("Routes and maps stay on your devices. Home commands go straight to the server you choose.")
                    Text("The camera only runs on its open screen. Watch previews are optional. Photos and videos go to your library.")
                }
                Section("Open source") {
                    Link("Fieldpin on GitHub", destination: URL(string: "https://github.com/bradleyseanf/fieldpin-ios")!)
                    Link("Map data © OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Link("Gabarito typeface license", destination: URL(string: "https://github.com/bradleyseanf/fieldpin-ios/blob/dev/licenses/gabarito-OFL.txt")!)
                }
            }
            .navigationTitle("Fieldpin").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(.pine)
    }
}
