import SwiftUI
import FieldpinKit

/// Compact controls on a saved area and on the standalone Wayloom page.
struct WorkoutMap: View {
    @ObservedObject var model: AreaModel
    @ObservedObject var link: WatchLink
    let navigate: (AppTab) -> Void
    @State private var instructions = false

    var body: some View {
        WorkoutSharing(model: model, link: link, navigate: navigate, showSetup: { instructions = true })
            .sheet(isPresented: $instructions) {
                WorkoutSettings(link: link, model: model, navigate: navigate)
            }
    }
}

/// Garmin reports installation, not which activities contain a map screen.
private struct WorkoutSharing: View {
    @ObservedObject var model: AreaModel
    @ObservedObject var link: WatchLink
    let navigate: (AppTab) -> Void
    let showSetup: (() -> Void)?
    @Environment(\.scenePhase) private var phase

    private var fieldInstalled: Bool? { link.installed[Peer.wayrun.id] }
    private var syncing: Bool { model.jobs[.wayrun] != nil }
    private var synced: Bool { model.installed(.wayrun) && fieldInstalled != false }
    private var canShare: Bool { link.identity != nil }
    private var missing: Bool { link.connected && fieldInstalled == false && !syncing }

    private var note: String {
        if !canShare { return "Pair your watch to send offline streets." }
        if !model.workoutSync { return "Send offline streets to Wayloom Workout. Your GPS trail works without them." }
        if syncing { return "Sending streets. Keep the workout map visible." }
        if synced { return "Map synced" }
        if missing { return "Install Wayloom Workout and sync in Garmin Connect." }
        if model.map == nil { return "Save your area in Maps to send streets." }
        if !model.authorized { return "In Maps, choose Send to watch for this watch." }
        if !link.connected { return "Waiting for your watch to reconnect." }
        return "On your watch, scroll to the map in Run or Walk to sync streets."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Workout map", isOn: Binding(get: { model.workoutSync }, set: { enabled in
                model.setWorkoutSync(enabled)
            }))
            .font(.headline).tint(.pine).frame(minHeight: 44)
            .disabled(!canShare)
            .accessibilityIdentifier("area.workout")

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if synced { Image(systemName: "checkmark.circle.fill").accessibilityHidden(true) }
                Text(note).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(synced ? Color.pine : Color.quietInk)
            .font(.subheadline)
            .accessibilityIdentifier("area.workout.status")

            if let job = model.jobs[.wayrun] {
                ProgressView(value: Double(job.sent), total: Double(job.count))
                    .accessibilityLabel("Sending workout map")
            } else if !canShare {
                Button("Pair watch") { navigate(.watch) }
                    .accessibilityIdentifier("workout.pair")
            } else if model.workoutSync && !missing && (model.map == nil || !model.authorized) {
                Button("Go to Maps") { navigate(.routes) }
                    .accessibilityIdentifier("workout.maps")
            }
            if let showSetup {
                Button("Wayloom Workout setup", action: showSetup)
                    .accessibilityIdentifier("workout.help")
            } else if model.workoutSync && model.authorized && link.connected && !missing && !syncing && !synced {
                Button("Retry sync") { model.notifyWorkout() }
            }
        }
        .buttonStyle(WorkoutLinkStyle())
        .onAppear { refresh() }
        .onChange(of: phase) { _, phase in if phase == .active { refresh() } }
        .onChange(of: link.connected) { _, ready in if ready { link.checkApps() } }
        .onChange(of: fieldInstalled) { old, new in
            if new == true && old != true && !model.installed(.wayrun) { model.notifyWorkout() }
        }
    }

    private func refresh() {
        guard link.connected else { return }
        link.checkApps()
    }
}

private struct WorkoutLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.pine)
            .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Keep a menu pair together. For large text, follow the path down the page.
private struct WatchStep: View {
    let from: String
    let to: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                Text(from)
                Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(Color.pine)
                Text(to)
            }.fixedSize()
            VStack(alignment: .leading, spacing: 5) {
                Text(from)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "arrow.turn.down.right")
                        .flipsForRightToLeftLayoutDirection(true)
                        .font(.caption.bold()).foregroundStyle(Color.pine)
                    Text(to)
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(from), then \(to)")
    }
}

/// Reused beside the Connect IQ download and the workout sharing setting.
struct WorkoutScreenSetup: View {
    var body: some View {
        Text("Sync in Garmin Connect. If your watch asks, choose Run or Walk. Garmin adds a map screen to each activity you select.")
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("workout.automatic")
        DisclosureGroup("Map screen missing?") {
            VStack(alignment: .leading, spacing: 12) {
                WatchStep(from: "Run or Walk", to: "Settings")
                WatchStep(from: "Data Screens", to: "Add New")
                Text("Choose a one-field layout and tap the field.")
                    .font(.subheadline).foregroundStyle(Color.quietInk)
                    .accessibilityIdentifier("workout.layout")
                WatchStep(from: "Connect IQ Fields", to: "Wayloom Workout")
                Text("Repeat for each activity you use.")
                    .font(.subheadline).foregroundStyle(Color.quietInk)
            }
            .padding(.vertical, 6)
        }
    }
}

struct WorkoutSettings: View {
    @ObservedObject var link: WatchLink
    @ObservedObject var model: AreaModel
    let navigate: (AppTab) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(WatchProduct.workout.image).resizable().scaledToFit()
                            .frame(width: 44, height: 44).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Wayloom Workout").font(.sign(22, style: .title2))
                            Text("No Wayloom app required.").font(.subheadline).foregroundStyle(Color.quietInk)
                        }
                    }
                    if link.installed[Peer.wayrun.id] == true {
                        Label("Data field installed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
                    } else {
                        Link(destination: WatchProduct.workout.listing) {
                            Label("Install in Connect IQ", systemImage: "arrow.up.right")
                        }.accessibilityIdentifier("watch.store.workout")
                    }
                }
                Section {
                    WorkoutScreenSetup()
                } header: { Text("On your watch").foregroundStyle(Color.quietInk) }
                Section {
                    WorkoutSharing(model: model, link: link, navigate: { target in
                        dismiss()
                        navigate(target)
                    }, showSetup: nil)
                } footer: {
                    if model.workoutSync {
                        Text("Turning off sync leaves your last map on the watch.")
                    }
                }
            }
            .alert("Workout map", isPresented: Binding(get: { model.problem != nil },
                                                      set: { if !$0 { model.problem = nil } })) {
                Button("OK") { model.problem = nil }
            } message: { Text(model.problem ?? "") }
            .navigationTitle("Workout map").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(Color.paper)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier("workout.done")
            } }
        }.tint(.pine)
    }
}
