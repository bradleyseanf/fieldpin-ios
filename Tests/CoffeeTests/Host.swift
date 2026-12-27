import SwiftUI

// Keep Fieldpin’s launch listener out of the simulator until SKTestSession is ready.
@main
struct CoffeeTestHost: App {
    var body: some Scene {
        WindowGroup { Color.clear }
    }
}
