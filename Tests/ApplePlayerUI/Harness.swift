import SwiftUI

// Xcode's UI-test runner needs an application target. The test drives the
// separately compiled and installed native SpectrumVisual fixture, not this shell.
@main
struct UIHarness: App {
    var body: some Scene { WindowGroup { Color.clear } }
}
