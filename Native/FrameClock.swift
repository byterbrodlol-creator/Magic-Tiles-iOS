import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

// A display-link runs only while the board is active and follows display refresh.
struct FrameClock: UIViewRepresentable {
    let running: Bool
    let tick: () -> Void
    func makeCoordinator() -> Driver { Driver() }
    func makeUIView(context: Context) -> UIView { let view=UIView(frame:.zero);view.isUserInteractionEnabled=false;return view }
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.tick = tick
        context.coordinator.setRunning(running)
    }
    static func dismantleUIView(_ uiView: UIView, coordinator: Driver) {
        coordinator.setRunning(false)
    }
    final class Driver: NSObject {
        var tick: (() -> Void)?
        private var link: CADisplayLink?
        func setRunning(_ running: Bool) {
            if running && link == nil {
                let display = CADisplayLink(target: self, selector: #selector(frame))
                let requested=GamePreferences.fps==0 ? 120:GamePreferences.fps
                let maximum = Float(min(requested, UIScreen.main.maximumFramesPerSecond))
                display.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
                display.add(to: .main, forMode: .common)
                link = display
            } else if !running {
                link?.invalidate()
                link = nil
            }
        }
        @objc private func frame() { tick?() }
    }
}
