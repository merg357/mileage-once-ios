import UIKit
import Capacitor

/// Bridge view controller for Mileage Once. Registers the app-local
/// MileageBridgePlugin plugin before the page loads.
class ViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(MileageBridgePlugin())
    }
}
