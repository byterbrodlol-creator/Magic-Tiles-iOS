import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

struct TouchBoard: UIViewRepresentable {
    let onDown: (Double,Double,ObjectIdentifier,Double)->Void
    let onMove: (ObjectIdentifier,Double,Double)->Void
    let onUp: (ObjectIdentifier)->Void
    let onCancel:(ObjectIdentifier)->Void
    func makeUIView(context:Context)->BoardView {
        let v = BoardView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true
        v.onDown = onDown; v.onMove = onMove; v.onUp = onUp;v.onCancel=onCancel
        return v
    }
    func updateUIView(_ uiView:BoardView,context:Context) {
        uiView.onDown = onDown; uiView.onMove = onMove; uiView.onUp = onUp;uiView.onCancel=onCancel
    }
    final class BoardView:UIView {
        var onDown: ((Double,Double,ObjectIdentifier,Double)->Void)?
        var onMove: ((ObjectIdentifier,Double,Double)->Void)?
        var onUp: ((ObjectIdentifier)->Void)?
        var onCancel:((ObjectIdentifier)->Void)?
        override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches {
                let point = touch.location(in:self)
                let x = Double(point.x/max(1,bounds.width))
                onDown?(x,Double(point.y/max(1,bounds.height)),ObjectIdentifier(touch),touch.timestamp)
            }
        }
        override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches {
                let point = touch.location(in:self)
                onMove?(ObjectIdentifier(touch),Double(point.x/max(1,bounds.width)),Double(point.y/max(1,bounds.height)))
            }
        }
        override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches {
                let point=touch.location(in:self),finger=ObjectIdentifier(touch)
                onMove?(finger,Double(point.x/max(1,bounds.width)),Double(point.y/max(1,bounds.height)))
                onUp?(finger)
            }
        }
        override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches { onCancel?(ObjectIdentifier(touch)) }
        }
    }
}
