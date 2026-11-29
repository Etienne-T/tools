// The companion inside the Dopamine app (no DFU): its settings for resize-apfs's shared
// access code (Access/StorageAccess.swift there) and its start.
import UIKit

extension StorageAccess.Configuration {
    static var companion: StorageAccess.Configuration {
        let folder = "/private/var/OrchardCompanion"
        // What the installer on the computer put into the app before signing it
        // (--token and the token's 64 hex digits), separated by spaces or line ends.
        let given = Bundle.main.url(forResource: "helper-arguments", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty } ?? []
        return StorageAccess.Configuration(
            name: "Orchard Installer", state: "OrchardCompanion", folder: folder, label: "org.orchardlinux.companion.embedded",
            payloads: [("orchard-companion", "/var/jb/usr/libexec/orchard-companion/orchard-companion")],
            // The helper's status file and log are in the folder.
            arguments: ["--state-dir", folder] + given,
            lock: "/var/root/Library/OrchardCompanion/helper.lock",
            leftovers: [])
    }
}

/// Started by resize-apfs's Access/AccessBridge.m once the Dopamine app has launched.
@objc(RAFEmbeddedApp) final class EmbeddedApp: NSObject {
    private static var window: UIWindow?

    @objc(startWithBridge:) static func start(bridge: AnyObject) {
        guard window == nil else { return }
        let access = StorageAccess(bridge: unsafeBitCast(bridge, to: AccessBridge.self), configuration: .companion)
        let status = access.configuration.folder + "/status.json"
        // The helper's folder is outside what the app may read by itself.
        let controller = StatusController(gate: .checking) {
            var data: Data?
            access.privileged { data = FileManager.default.contents(atPath: status) }
            return data
        }
        func begin(_ entry: StorageAccess.Entry) {
            access.begin(entry) { phase in
                switch phase {
                case .ready: controller.gate = .open
                case .checking: controller.gate = .checking
                case .start: controller.gate = .ask
                case .getting: controller.gate = .working
                case .failed: controller.gate = .failed
                }
            }
        }
        controller.proceed = { begin(.confirmed) }
        controller.retry = { begin(.retry) }
        let window = companionWindow(UIWindow(frame: UIScreen.main.bounds), controller)
        AccessWindow.show(window)
        self.window = window
        UIApplication.shared.isIdleTimerDisabled = true
        begin(.launch)
    }
}
