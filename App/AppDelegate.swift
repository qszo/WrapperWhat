import UIKit
import AVFoundation

@UIApplicationMain
final class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {

        // Audio route suitable for WebRTC calls (speaker by default, Bluetooth allowed).
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playAndRecord,
                mode: .videoChat,
                options: [.defaultToSpeaker, .allowBluetooth]
            )
        } catch {
            NSLog("AVAudioSession category error: \(error)")
        }

        // No UIScene: a plain window keeps iOS 13, 14 and 15 on one code path.
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = Theme.background
        window.rootViewController = ViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

enum Theme {
    /// WhatsApp dark-theme background; shown while the page loads and behind the keyboard.
    static let background = UIColor(red: 0.067, green: 0.106, blue: 0.129, alpha: 1)
}
