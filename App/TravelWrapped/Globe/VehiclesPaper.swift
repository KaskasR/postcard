import SceneKit
import UIKit
import simd
import TripCore

/// Placeholder: returns the classic models until this set is designed.
enum PaperVehicles {
    static func make(_ transport: Transport, accent: UIColor) -> SCNNode {
        Vehicles.make(transport, set: .classic, accent: accent)
    }
}
