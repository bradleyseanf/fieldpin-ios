import AppIntents
import SwiftUI

@MainActor
final class CameraLaunch: ObservableObject {
    static let shared = CameraLaunch()
    @Published var pending = false
}

/// An intentional foreground shortcut. It never takes a photo or starts recording.
struct OpenFieldpinCamera: AppIntent {
    static let title: LocalizedStringResource = "Open remote camera"
    static let description = IntentDescription("Open the iPhone viewfinder to use Stillcue on your Garmin watch.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
        CameraLaunch.shared.pending = true
        return .result()
    }
}

struct FieldpinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenFieldpinCamera(), phrases: [
            "Open the \(.applicationName) camera",
            "Open remote camera in \(.applicationName)"
        ], shortTitle: "Open remote camera", systemImageName: "camera")
    }
}
