import SwiftUI
import FieldpinKit

extension HomeKind {
    var glyph: String {
        switch self {
        case .light: "lightbulb"
        case .fan: "fan"
        case .outlet: "powerplug"
        case .helper: "switch.2"
        case .sensor: "sensor"
        case .binary: "dot.radiowaves.left.and.right"
        }
    }
}

struct HomePage: View {
    @ObservedObject var home: HomeModel
    @ObservedObject var link: WatchLink
    @Binding var tab: AppTab
    @State private var editing = false
    @State private var removing = false
    @State private var info = false

    var body: some View {
        VStack(spacing: 0) {
            PageTop(title: "Home") {
                if home.address == nil { InfoAction { info = true } }
                else { Button("Edit") { editing = true }.font(.headline).frame(minHeight: 44) }
            }
            if let server = home.address {
                List {
                    Section {
                        if link.model == nil {
                            Button("Choose watch") { tab = .watch }
                        } else {
                            Toggle("Share with Roomtap", isOn: Binding(
                                get: { home.enabled }, set: { home.share($0) }
                            )).tint(.pine)
                        }
                    } footer: {
                        Text(server).privacySensitive()
                    }
                    Section("Favorites") {
                        ForEach(home.favorites) { favorite in
                            Label(favorite.watchName, systemImage: favorite.kind.glyph)
                                .font(.sign(21, style: .headline))
                                .frame(minHeight: 36)
                                .privacySensitive()
                        }
                    }
                    Section {
                        Button("Remove connection", role: .destructive) { removing = true }
                    } footer: {
                        Text("When sharing is on, this watch can control favorites even while your iPhone is locked.")
                    }
                    if let message = home.message { Text(message).foregroundStyle(.red) }
                }
                .scrollContentBackground(.hidden)
            } else {
                IntroPanel(artwork: "HomeDial", title: "Your favorites",
                           subtitle: "Choose up to eight Home Assistant devices for Roomtap on your watch.") {
                    Button("Connect Home Assistant") { editing = true }
                        .buttonStyle(StrongAction()).accessibilityIdentifier("home.connect")
                }
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .sheet(isPresented: $editing) { HomeEditor(home: home, connected: link.model != nil) }
        .sheet(isPresented: $info) { Guide() }
        .confirmationDialog("Remove Home Assistant?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove connection", role: .destructive) { home.remove() }
        } message: { Text("This removes the token and favorites from your iPhone. Revoke the token in Home Assistant to disable it there.") }
    }
}

private struct HomeEditor: View {
    @ObservedObject var home: HomeModel
    var connected: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var endpoint: HomeEndpoint?
    @State private var devices: [Favorite]?
    @State private var selection: [Favorite] = []
    @State private var search = ""
    @State private var message: String?
    @State private var loading = false
    @State private var request: Task<Void, Never>?

    private var unique: Bool {
        Set(selection.map { $0.watchName.lowercased() }).count == selection.count
    }
    private var matching: [Favorite] {
        guard let devices else { return [] }
        return devices.filter { item in
            (search.isEmpty || item.name.localizedCaseInsensitiveContains(search)
             || item.id.localizedCaseInsensitiveContains(search))
            && !selection.contains(where: { $0.id == item.id })
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if devices != nil { choices }
                else if home.address != nil {
                    if loading { ProgressView("Loading favorites") }
                    else {
                        ContentUnavailableView {
                            Label("Can’t load devices", systemImage: "house")
                        } description: { Text(message ?? "Check your connection.") }
                        actions: { Button("Try again") { load() } }
                    }
                } else { connection }
            }
            .navigationTitle(devices == nil ? "Home Assistant" : "Favorites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if devices != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save() }
                            .disabled(!unique || selection.isEmpty || selection.contains { $0.name.trimmingCharacters(in: .whitespaces).isEmpty })
                    }
                }
            }
        }
        .tint(.pine)
        .onAppear {
            selection = home.favorites
            if home.address != nil { load() }
        }
        .onDisappear { request?.cancel(); token = "" }
    }

    private var connection: some View {
        Form {
            Section {
                TextField("https://home.example", text: $address)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .privacySensitive().accessibilityLabel("Server address")
                    .accessibilityIdentifier("home.address")
                SecureField("Long-lived access token", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .privacySensitive().accessibilityIdentifier("home.token")
            } header: { Text("Your server") }
            footer: { Text("Use a trusted HTTPS address. Only this iPhone stores your token, in Keychain.") }
            Section {
                Button { load() } label: {
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    else { Text("Find devices").frame(maxWidth: .infinity) }
                }.disabled(address.isEmpty || token.isEmpty || loading)
                if let message { Text(message).foregroundStyle(.red) }
            } footer: {
                Text("Create a long-lived token under Security in your Home Assistant profile. Use a non-admin account with limited access.")
            }
        }
    }

    private var choices: some View {
        List {
            if search.isEmpty {
                Section {
                    ForEach($selection) { $item in
                        VStack(alignment: .leading) {
                            TextField("Watch name", text: $item.name)
                                .font(.headline).privacySensitive()
                            Text(item.id).font(.caption).foregroundStyle(.secondary).privacySensitive()
                        }
                    }
                    .onDelete { selection.remove(atOffsets: $0) }
                    .onMove { selection.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    HStack { Text("On watch \(selection.count)/8"); Spacer(); EditButton() }
                } footer: {
                    if !unique { Text("Use different short names for each favorite.").foregroundStyle(.red) }
                    else if connected {
                        Text("Saving shares these controls with your watch, even when your iPhone is locked.")
                    } else { Text("Pair a watch and enable sharing to use Roomtap.") }
                }
            }
            if let message { Text(message).foregroundStyle(.red) }
            Section("Available") {
                if matching.isEmpty { Text("No matching devices").foregroundStyle(.secondary) }
                ForEach(matching) { item in
                    Button {
                        guard selection.count < 8 else { return }
                        selection.append(item)
                        search = ""
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: item.kind.glyph).frame(width: 26)
                            VStack(alignment: .leading) {
                                Text(item.name).foregroundStyle(.primary)
                                Text(item.id).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "plus.circle")
                        }.privacySensitive()
                    }.disabled(selection.count >= 8)
                }
            }
        }
        .searchable(text: $search, prompt: "Find a device")
    }

    private func load() {
        request?.cancel()
        loading = true
        message = nil
        request = Task {
            defer { loading = false }
            do {
                let result: [Favorite]
                if home.address != nil { result = try await home.loadFavorites() }
                else {
                    let server = try HomeEndpoint(address: address, token: token)
                    result = try await server.entities()
                    endpoint = server
                }
                try Task.checkCancellation()
                if result.isEmpty { message = "No supported entities found." }
                devices = result
                token = ""
            } catch let error as ServiceError { message = error.localizedDescription }
            catch { if !Task.isCancelled { message = "Couldn’t load devices." } }
        }
    }

    private func save() {
        do {
            let names = selection.compactMap { Favorite(id: $0.id, name: $0.name, dimmable: $0.dimmable) }
            try home.save(names, endpoint: endpoint)
            dismiss()
        } catch { message = "Couldn’t save. Check the watch names and try again." }
    }
}
