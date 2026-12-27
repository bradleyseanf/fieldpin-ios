import SwiftUI
import AuthenticationServices
import FieldpinKit

extension HomeKind {
    var caption: String {
        switch self {
        case .light: "Light"
        case .fan: "Fan"
        case .outlet: "Switch"
        case .helper: "Helper"
        case .sensor, .binary: "Sensor"
        }
    }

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
    @Environment(\.webAuthenticationSession) private var browser
    @Environment(\.scenePhase) private var phase
    @State private var address = ""
    @State private var signingIn = false
    @State private var signInTask: Task<Void, Never>?
    @State private var errorText: String?
    @State private var selectedLight: Favorite?
    @Environment(\.dynamicTypeSize) private var type
    @State private var guide = false
    @FocusState private var typing: Bool

    private var server: HomeAddress? { try? HomeAddress(address) }

    var body: some View {
        Group {
            if editing && home.address != nil {
                HomeEditor(home: home, connected: link.model != nil) { editing = false }
                    .toolbar(.hidden, for: .tabBar)
            } else {
                VStack(spacing: 0) {
                    PageTop(title: "Controls") {
                        if home.address != nil {
                            Menu {
                                Button("Edit favorites", systemImage: "slider.horizontal.3") { editing = true }
                                Button("Remove connection", systemImage: "trash", role: .destructive) { removing = true }
                            } label: {
                                Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
                            }.accessibilityLabel("Control settings")
                        } else if typing {
                            Button("Done") { typing = false }.font(.headline).frame(minHeight: 44)
                                .accessibilityIdentifier("home.keyboard.done")
                        } else { InfoAction { guide = true } }
                    }
                    if let current = home.address { connected(current) }
                    else { setup }
                }
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .sheet(isPresented: $guide) { Guide() }
        .sheet(item: $selectedLight) { lamp in LightSheet(home: home, lamp: lamp) }
        .onChange(of: home.address) { _, server in
            if server == nil { editing = false }
        }
        .onDisappear { signInTask?.cancel() }
        .confirmationDialog("Remove Home Assistant?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove connection", role: .destructive) { home.remove() }
        } message: { Text("Sign out on this iPhone and remove Roomtap access and favorites.") }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Home Assistant").font(.sign(36, style: .largeTitle))
                .tracking(-0.8).accessibilityAddTraits(.isHeader)
            if !typing {
                Text("Control lights and fans from your watch.")
                    .foregroundStyle(Color.ink.opacity(0.76)).fixedSize(horizontal: false, vertical: true)
                Link(destination: URL(string: "https://www.home-assistant.io/")!) {
                    HStack(spacing: 8) {
                        Image("HomeAssistantMark").resizable().scaledToFit()
                            .frame(width: 22, height: 22).accessibilityHidden(true)
                        Text("What is Home Assistant?")
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityHint("Opens home-assistant.io")
                .accessibilityIdentifier("home.learn")
            }
        }
    }

    private var setup: some View {
        GeometryReader { size in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !type.isAccessibilitySize && !typing {
                        let fraction = type >= .xxLarge ? 0.21 : 0.30
                        let extra = server?.localHTTP == true ? 68.0 : (server == nil ? 0 : 30.0)
                        Image("HomeDial").resizable().scaledToFit()
                            .frame(maxWidth: .infinity)
                            .frame(height: min(320, max(80, size.size.height * fraction - extra)))
                            .accessibilityHidden(true)
                    }
                    introduction
                    Text("Enter your server’s IP address or domain.")
                        .foregroundStyle(Color.ink.opacity(0.76)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Image(systemName: "network").foregroundStyle(Color.quietInk).accessibilityHidden(true)
                        TextField("Server address", text: $address,
                                  prompt: Text("homeassistant.local").foregroundColor(.quietInk))
                            .keyboardType(.URL).textContentType(.URL).focused($typing)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityLabel("Server address").accessibilityIdentifier("home.address")
                            .submitLabel(.go).onSubmit { begin() }
                            .onChange(of: address) { _, _ in errorText = nil }
                            .disabled(signingIn).privacySensitive()
                    }
                    .padding(.horizontal, 17).frame(minHeight: 58)
                    .background(.background, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.secondary.opacity(0.25)))
                    if let server, server.localHTTP {
                        Label("Unencrypted connection. Use trusted Wi-Fi or enter an HTTPS address.", systemImage: "lock.open")
                            .font(.footnote).foregroundStyle(Color.ink.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let text = errorText ?? home.message {
                        Text(text).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    Button(action: begin) {
                        if signingIn { ProgressView().tint(Color.paper) }
                        else { Text("Sign in") }
                    }
                    .buttonStyle(StrongAction())
                    .accessibilityIdentifier("home.signin")
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || signingIn)
                    VStack(alignment: .leading, spacing: 7) {
                        if let server {
                            Text(server.origin.absoluteString)
                                .privacySensitive().font(.footnote.weight(.medium))
                                .accessibilityIdentifier("home.destination")
                        }
                        Text("Home Assistant checks GitHub for Fieldpin’s return address. Your token is stored in this iPhone’s Keychain and sent only to your server.")
                            .foregroundStyle(Color.ink.opacity(0.78)).font(.footnote)
                            .accessibilityIdentifier("home.privacy")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 26).padding(.vertical, 16)
                .frame(maxWidth: 540, minHeight: size.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively).scrollBounceBehavior(.basedOnSize)
        }
    }

    private func begin() {
        typing = false
        guard !signingIn else { return }
        guard let server else { errorText = ServiceError.invalidAddress.localizedDescription; return }
        signingIn = true
        errorText = nil
        home.message = nil
        signInTask = Task {
            defer { signingIn = false }
            do {
                let auth = try HomeAuthorization(server: server)
                let callback: URL
                if #available(iOS 17.4, *) {
                    callback = try await browser.authenticate(using: auth.url,
                        callback: .customScheme(HomeAuthorization.callbackScheme),
                        preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
                } else {
                    callback = try await browser.authenticate(using: auth.url,
                        callbackURLScheme: HomeAuthorization.callbackScheme, preferredBrowserSession: .ephemeral)
                }
                try Task.checkCancellation()
                let endpoint = try await auth.complete(callback)
                do {
                    try Task.checkCancellation()
                    try home.connect(endpoint)
                } catch {
                    Task { try? await endpoint.revoke() }
                    throw error
                }
                address = ""
                editing = true
            } catch is CancellationError {
                return
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                return
            } catch let error as ServiceError {
                errorText = error.localizedDescription
            } catch {
                errorText = "Couldn’t finish signing in. Check the address and try again."
            }
        }
    }

    private func connected(_ current: String) -> some View {
        List {
            Section {
                if home.favorites.isEmpty {
                    Button("Choose favorites") { editing = true }
                }
                ForEach(home.favorites) { favorite in
                    let state = home.states.first { $0.favorite == favorite }
                    HStack(spacing: 14) {
                        if let state, state.available, state.canDim || state.supportsColor {
                            LightRow(state: state) { selectedLight = favorite }
                        } else {
                            Image(systemName: favorite.kind.glyph)
                                .foregroundStyle(Color.pine).font(.title2).frame(width: 36)
                            Text(favorite.name).font(.sign(20, style: .headline))
                            Spacer(minLength: 4)
                        }
                        if let state, state.available, favorite.kind.canControl, let on = state.isOn {
                            Toggle(favorite.name, isOn: Binding(get: { on }, set: { new in
                                Task { await home.power(state, on: new) }
                            })).labelsHidden().tint(.pine).accessibilityLabel(favorite.name)
                                .disabled(home.working != nil || home.busy || home.updating)
                        } else if let state {
                            Text(state.reading).foregroundStyle(Color.quietInk)
                        } else if home.updating { ProgressView() }
                    }.frame(minHeight: 44).privacySensitive()
                }
            } header: { Text("Favorites").foregroundStyle(Color.quietInk) }
            if let message = home.message { Text(message).foregroundStyle(.red) }
            Section {
                if link.model == nil { Button("Set up watch") { tab = .watch } }
                else {
                    Toggle("Share with Roomtap", isOn: Binding(
                        get: { home.enabled }, set: { home.share($0) }
                    )).tint(.pine).disabled(home.favorites.isEmpty)
                }
            } footer: {
                if home.enabled { Text("This watch can use favorites while your iPhone is locked.").foregroundStyle(Color.quietInk) }
                Text(current).foregroundStyle(Color.quietInk).privacySensitive()
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await home.refreshStates() }
        .task(id: home.favorites) { await home.refreshStates() }
        .onChange(of: phase) { _, new in
            if new == .active && tab == .controls && !editing { Task { await home.refreshStates() } }
        }
    }
}

private struct HomeEditor: View {
    @ObservedObject var home: HomeModel
    var connected: Bool
    let dismiss: () -> Void
    @State private var devices: [Favorite]?
    @State private var selection: [Favorite] = []
    @State private var duplicateNames = Set<String>()
    @State private var search = ""
    @State private var message: String?
    @State private var loading = false
    @State private var request: Task<Void, Never>?
    @State private var sharing = false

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
                else {
                    if loading { ProgressView("Loading favorites") }
                    else {
                        ContentUnavailableView {
                            Label("Can’t load devices", systemImage: "house")
                        } description: { Text(message ?? "Check your connection.") }
                        actions: { Button("Try again") { load() } }
                    }
                }
            }
            .navigationTitle("Favorites")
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
            sharing = connected && (home.favorites.isEmpty || home.enabled)
            load()
        }
        .onDisappear { request?.cancel() }
    }

    private var choices: some View {
        List {
            if search.isEmpty {
                if connected {
                    Toggle("Share with Roomtap", isOn: $sharing).tint(.pine)
                }
                Section {
                    ForEach($selection) { $item in
                        VStack(alignment: .leading) {
                            TextField("Short name", text: $item.name)
                                .font(.headline).privacySensitive()
                            if duplicateNames.contains(item.name.lowercased()) {
                                Text(duplicateNames.contains(item.name.lowercased()) ? item.id : item.kind.caption)
                                    .font(.caption).foregroundStyle(Color.quietInk).privacySensitive()
                            }
                        }
                    }
                    .onDelete { selection.remove(atOffsets: $0) }
                    .onMove { selection.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    HStack {
                        Text("Selected \(selection.count) of 8").foregroundStyle(Color.quietInk)
                        Spacer()
                        if !selection.isEmpty { EditButton() }
                    }
                } footer: {
                    if !unique { Text("Use different short names for each favorite.").foregroundStyle(.red) }
                    else if connected && sharing { Text("Roomtap can use these favorites while your iPhone is locked.").foregroundStyle(Color.quietInk) }
                }
            }
            if let message { Text(message).foregroundStyle(.red) }
            Section {
                if matching.isEmpty { Text("No matching devices").foregroundStyle(Color.quietInk) }
                ForEach(matching) { item in
                    Button {
                        guard selection.count < 8 else { return }
                        selection.append(item)
                        search = ""
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: item.kind.glyph).frame(width: 26)
                            VStack(alignment: .leading) {
                                Text(item.name).foregroundStyle(Color.primary).lineLimit(2)
                                Text(duplicateNames.contains(item.name.lowercased()) ? item.id : item.kind.caption)
                                    .font(.caption).foregroundStyle(Color.quietInk)
                            }
                            Spacer()
                            Image(systemName: "plus.circle").font(.title3)
                        }.privacySensitive()
                    }.disabled(selection.count >= 8)
                }
            } header: { Text("Available").foregroundStyle(Color.quietInk) }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a device")
    }

    private func load() {
        request?.cancel()
        loading = true
        message = nil
        request = Task {
            defer { loading = false }
            do {
                let result = try await home.loadFavorites()
                try Task.checkCancellation()
                if result.isEmpty { message = "No supported entities found." }
                var seen = Set<String>()
                duplicateNames = Set(result.compactMap { item in
                    let name = item.name.lowercased()
                    return seen.insert(name).inserted ? nil : name
                })
                devices = result.filter { $0.kind.canControl } + result.filter { !$0.kind.canControl }
            } catch let error as ServiceError { message = error.localizedDescription }
            catch { if !Task.isCancelled { message = "Couldn’t load devices." } }
        }
    }

    private func save() {
        do {
            let names = selection.compactMap { Favorite(id: $0.id, name: $0.name, dimmable: $0.dimmable) }
            try home.save(names, sharing: sharing && connected)
            dismiss()
        } catch { message = "Couldn’t save. Check the watch names and try again." }
    }
}
