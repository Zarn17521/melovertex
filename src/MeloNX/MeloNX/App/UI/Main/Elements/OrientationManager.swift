import UIKit

/// Centralized orientation handling for the emulator screen.
enum OrientationManager {
    static func lockOrientation(_ mask: UIInterfaceOrientationMask,
                                rotateTo orientation: UIInterfaceOrientation) {
        AppDelegate.orientationLock = mask
        apply(orientation)
    }

    static func lockOrientation(_ mask: UIInterfaceOrientationMask,
                                rotateTo deviceOrientation: UIDeviceOrientation) {
        let orientation = interfaceOrientation(from: deviceOrientation)
        AppDelegate.orientationLock = mask
        if let orientation { apply(orientation) } else { requestRotation() }
    }

    /// Locks to the current *interface* orientation, not the raw device pose.
    /// UIDeviceOrientation can be .faceUp/.unknown while playing, which used
    /// to fall through to portrait and unexpectedly rotate the game.
    static func lockCurrentOrientation() {
        let current = AppDelegate.window?.windowScene?.interfaceOrientation
            ?? .unknown
        let mask = mask(for: current)
        guard mask != .all else { return }
        AppDelegate.orientationLock = mask
        apply(current)
    }

    static func unlockOrientation() {
        AppDelegate.orientationLock = .all
        requestRotation()
    }

    private static func apply(_ orientation: UIInterfaceOrientation) {
        guard orientation != .unknown else {
            requestRotation()
            return
        }
        if #available(iOS 16.0, *) {
            let mask = mask(for: orientation)
            AppDelegate.window?.windowScene?.requestGeometryUpdate(
                .iOS(interfaceOrientations: mask)
            ) { error in
                NSLog("[MeloVertex] Orientation update failed: %@", error.localizedDescription)
            }
        } else {
            UIDevice.current.setValue(orientation.rawValue, forKey: "orientation")
        }
        requestRotation()
    }

    private static func requestRotation() {
        UIViewController.attemptRotationToDeviceOrientation()
        if #available(iOS 16.0, *) {
            AppDelegate.window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    private static func mask(for orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask {
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return .all
        }
    }

    private static func interfaceOrientation(from device: UIDeviceOrientation) -> UIInterfaceOrientation? {
        switch device {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return nil
        }
    }
}
