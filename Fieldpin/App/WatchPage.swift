import SwiftUI

struct WatchPage: View {
    @ObservedObject var link: WatchLink
    @ObservedObject var home: HomeModel
    @ObservedObject var maps: AreaModel
    @Binding var tab: AppTab
    var explore: (() -> Void)? = nil
    @Environment(\.openURL) private var openURL
    @State private var info = false
    @State private var removing = false
    @State private var installing = false
    @State private var selected: WatchProduct?
    @Environment(\.scenePhase) private var phase

    @ViewBuilder private var pairing: some View {
        if link.needsConnect {
            Link("Get Garmin Connect", destination: URL(string: "https://apps.apple.com/app/id583446403")!)
                .buttonStyle(StrongAction())
            Button("Try again") { link.needsConnect = false; link.choose() }.frame(minHeight: 44)
        } else if link.bluetoothBlocked {
            Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                .buttonStyle(StrongAction())
        } else {
            Button(link.handoffInterrupted ? "Try again" : "Choose watch") { link.choose() }
                .buttonStyle(StrongAction()).accessibilityIdentifier("watch.choose")
        }
    }

    private var hint: String {
        if link.bluetoothBlocked { return link.connectionHint }
        if link.needsConnect { return "Install Garmin Connect and add your watch there first." }
        if link.handoffInterrupted { return "Garmin didn’t send a watch back. Sync your watch in Garmin Connect, then try again." }
        return "Select your watch in Garmin Connect. You’ll return here to confirm it."
    }

    var body: some View {
        VStack(spacing: 0) {
            PageTop(title: explore == nil ? "Watch" : "Fieldpin") { InfoAction { info = true } }
            if let explore {
                IntroPanel(artwork: "TrailWatch", title: link.handoffInterrupted ? "Let’s try again" : "Pair your watch",
                           subtitle: hint) {
                    pairing
                    Button("Explore first", action: explore)
                        .font(.headline).frame(minHeight: 44)
                        .accessibilityIdentifier("setup.explore")
                }
            } else {
                List {
                    Section {
                        WatchIdentity(link: link, showAction: false)
                        if link.model == nil {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(hint).font(.subheadline).foregroundStyle(Color.ink.opacity(0.76))
                                pairing
                            }.padding(.vertical, 8)
                        } else if !link.connected {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(link.connectionHint).font(.subheadline).foregroundStyle(Color.quietInk)
                                if link.bluetoothBlocked {
                                    Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                                } else { Button("Reconnect") { link.reconnect() } }
                            }
                        }
                    }
                    Section {
                        ForEach(WatchProduct.all) { item in
                            WatchProductRow(product: item, installed: link.installed[item.id]) {
                                if !item.hasWorkoutSettings && link.installed[item.id] == false { openURL(item.listing) }
                                else { selected = item }
                            }
                        }
                    } header: {
                        HStack {
                            Text("Watch apps").foregroundStyle(Color.quietInk)
                            Spacer()
                            if link.loadingApps { ProgressView().controlSize(.small) }
                        }
                    }
                    Section {
                        Button { installing = true } label: {
                            Label("Install watch apps", systemImage: "arrow.down.circle")
                        }.accessibilityIdentifier("watch.install")
                        Button { info = true } label: {
                            Label("About Fieldpin", systemImage: "info.circle")
                        }
                        if link.model != nil {
                            Button("Forget watch", role: .destructive) { removing = true }
                        }
                    }
                }.listStyle(.insetGrouped).scrollContentBackground(.hidden)
                .onAppear { link.checkApps() }
                .onChange(of: link.connected) { _, ready in if ready && tab == .watch { link.checkApps() } }
                .onChange(of: phase) { _, new in if new == .active && tab == .watch { link.checkApps() } }
                .refreshable { link.checkApps() }
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .sheet(isPresented: $info) { Guide() }
        .sheet(isPresented: $installing) { InstallGuide() }
        .sheet(item: $selected) { product in
            if product.id == WatchProduct.workout.id {
                WorkoutSettings(link: link, model: maps) { tab = $0 }
            } else {
                WatchAppDetail(product: product, link: link, maps: maps, tab: $tab)
            }
        }
        .confirmationDialog("Forget this watch?", isPresented: $removing, titleVisibility: .visible) {
            Button("Forget watch", role: .destructive) {
                if home.enabled { home.share(false) }
                link.forget()
            }
        } message: { Text("Fieldpin will stop sharing maps and home controls. Saved watch maps stay on the watch.") }
    }
}

struct WatchIdentity: View {
    @ObservedObject var link: WatchLink
    var showAction = true

    var body: some View {
        HStack(spacing: 12) {
            Image("TrailWatch").resizable().scaledToFit()
                .frame(width: 68, height: 74).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(link.model ?? "No watch paired").font(.sign(21, style: .headline))
                    .lineLimit(2).foregroundStyle(Color.ink).privacySensitive(link.model != nil)
                if link.model != nil || showAction {
                    Label(link.model == nil ? "Choose a watch" : link.connected ? "Connected" : "Offline",
                          systemImage: link.model == nil ? "plus.circle" : link.connected ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right.slash")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(link.connected ? Color.pine : Color.quietInk)
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 6).accessibilityElement(children: .combine)
    }
}
