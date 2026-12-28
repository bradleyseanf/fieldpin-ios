import SwiftUI
import FieldpinKit

/// One setting for the selected watch. Garmin owns the activity's screen layout.
struct WorkoutMap: View {
    @ObservedObject var model: AreaModel
    @ObservedObject var link: WatchLink
    let navigate: (AppTab) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var instructions = false

    private var fieldInstalled: Bool? { link.installed[Peer.wayrun.id] }
    private var syncing: Bool { model.jobs[.wayrun] != nil }
    private var synced: Bool { model.installed(.wayrun) && fieldInstalled != false }
    private var canShare: Bool { link.identity != nil }
    private var missing: Bool { link.connected && fieldInstalled == false && !syncing }

    private var note: String {
        if !canShare { return "Pair your watch to send streets to Wayloom Workout." }
        if !model.workoutSync { return "Send streets to Wayloom Workout for runs and walks." }
        if syncing { return "Sending streets. Keep the workout map visible." }
        if synced { return "Map synced" }
        if missing { return "Add Wayloom Workout to your watch." }
        if model.map == nil { return "Save your area in Maps to send streets." }
        if !model.authorized { return "In Maps, choose Send to watch for this watch." }
        if !link.connected { return "Waiting for your watch to reconnect." }
        return "Show the map in Run or Walk to finish syncing."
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
            } else if model.workoutSync && missing {
                workoutStoreLink
            } else if model.workoutSync && (model.map == nil || !model.authorized) {
                Button("Go to Maps") { navigate(.routes) }
                    .accessibilityIdentifier("workout.maps")
            }
            if !syncing && !synced {
                Button("How to add the map") { instructions = true }
                    .accessibilityIdentifier("workout.help")
            }
        }
        .buttonStyle(WorkoutLinkStyle())
        .onAppear { refresh() }
        .onChange(of: phase) { _, phase in if phase == .active { refresh() } }
        .onChange(of: link.connected) { _, ready in if ready { link.checkApps() } }
        .onChange(of: fieldInstalled) { old, new in
            if new == true && old != true && !model.installed(.wayrun) { model.notifyWorkout() }
        }
        .sheet(isPresented: $instructions) {
            WorkoutInstructions(link: link, model: model)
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

private var workoutStoreLink: some View {
    Link(destination: WatchProduct.workout.listing) {
        Label("Wayloom Workout in Connect IQ", systemImage: "arrow.up.right")
    }
    .accessibilityIdentifier("watch.store.workout")
}

struct WorkoutInstructions: View {
    @ObservedObject var link: WatchLink
    @ObservedObject var model: AreaModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(WatchProduct.workout.image).resizable().scaledToFit()
                            .frame(width: 44, height: 44).accessibilityHidden(true)
                        Text("Wayloom Workout").font(.sign(22, style: .title2))
                    }
                    if link.installed[Peer.wayrun.id] == true {
                        Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
                    } else {
                        workoutStoreLink
                    }
                }
                Section {
                    Text("When Garmin asks, choose Run or Walk. Sync your watch in Garmin Connect.")
                    DisclosureGroup("Add the screen manually") {
                        Text("On your watch, open Run or Walk settings. Choose Data Screens, then Add New.")
                        Text("Use a one-field layout. Tap the field and choose Connect IQ Fields, then Wayloom Workout.")
                        Text("Repeat for each activity you use.")
                    }.accessibilityIdentifier("workout.manual")
                } header: { Text("On your watch").foregroundStyle(Color.quietInk) }
                Section {
                    Text("Turn on Workout map and save your area in Maps. Open the workout map on your watch near this iPhone. Streets sync when the screen is visible.")
                    if model.workoutSync && model.authorized && link.connected &&
                        model.jobs[.wayrun] == nil && !model.installed(.wayrun) {
                        Button("Retry sync") { model.notifyWorkout(); dismiss() }
                    }
                } footer: {
                    Text("Turning off sync leaves your last map on the watch.")
                }
            }
            .navigationTitle("Workout map").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(Color.paper)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier("workout.done")
            } }
        }.tint(.pine)
    }
}
