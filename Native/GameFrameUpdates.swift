import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

// Only active gameplay views subscribe to the high-frequency state.
final class GameFrameUpdates: ObservableObject {
    @Published var clock = -2.0
    @Published var holds:[Int:ActiveHold]=[:]
    @Published var releasedHolds:[Int:ReleasedHold]=[:]
    @Published var shieldRemaining:Double=0
}

struct GameFrameView<Content:View>:View {
    @ObservedObject var updates:GameFrameUpdates
    @ViewBuilder let content:()->Content
    var body:some View {content()}
}
