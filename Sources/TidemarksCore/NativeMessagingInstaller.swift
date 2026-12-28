import Foundation

/// Installs and verifies the Chrome & Brave Native Messaging Host manifests so
/// the Tidemarks browser extension can talk to the local `tidemarks-bridge` binary.
public enum NativeMessagingInstaller {
    public static let hostName = "app.tidemarks.bridge"
    /// Official Chrome Web Store Extension ID.
    public static var extensionID = "johhmhdmhmjoinhfenonfkmadnphefbb"
    /// Deterministic local/unpacked Extension ID (from Extension/manifest.json key).
    public static let localDevExtensionID = "ndkhmibhfmefhdkbdidejabihdgfjpnc"
    /// Official Firefox Add-ons (AMO) Gecko extension ID.
    public static let firefoxExtensionID = "bridge@tidemarks.app"

    public static func manifestURL(for source: SourceID) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch source {
        case .chrome:
            return home.appendingPathComponent("Library/Application Support/Google/Chrome/NativeMessagingHosts/\(hostName).json")
        case .brave:
            return home.appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts/\(hostName).json")
        case .firefox:
            return home.appendingPathComponent("Library/Application Support/Mozilla/NativeMessagingHosts/\(hostName).json")
        case .edge:
            return home.appendingPathComponent("Library/Application Support/Microsoft Edge/NativeMessagingHosts/\(hostName).json")
        case .vivaldi:
            return home.appendingPathComponent("Library/Application Support/Vivaldi/NativeMessagingHosts/\(hostName).json")
        case .arc:
            return home.appendingPathComponent("Library/Application Support/Arc/User Data/NativeMessagingHosts/\(hostName).json")
        case .opera:
            return home.appendingPathComponent("Library/Application Support/com.operasoftware.Opera/NativeMessagingHosts/\(hostName).json")
        case .operaGX:
            return home.appendingPathComponent("Library/Application Support/com.operasoftware.OperaGX/NativeMessagingHosts/\(hostName).json")
        case .safari:
            return nil
        }
    }

    public static func install(bridgeBinaryPath: String, extraAllowedExtensionIDs: [String] = []) throws {
        var origins = [
            "chrome-extension://\(extensionID)/",
            "chrome-extension://\(localDevExtensionID)/",
        ]
        for extra in extraAllowedExtensionIDs where !extra.isEmpty {
            let o = "chrome-extension://\(extra)/"
            if !origins.contains(o) { origins.append(o) }
        }

        let manifest: [String: Any] = [
            "name": hostName,
            "description": "Tidemarks local bookmark sync bridge",
            "path": bridgeBinaryPath,
            "type": "stdio",
            "allowed_origins": origins,
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])

        for source in [SourceID.chrome, .brave, .edge, .vivaldi, .arc, .opera, .operaGX] {
            guard let url = manifestURL(for: source) else { continue }
            // Always register Chrome & Brave; register optional browsers if their support dir or app exists
            let appSupportDir = url.deletingLastPathComponent().deletingLastPathComponent()
            if source == .chrome || source == .brave || FileManager.default.fileExists(atPath: appSupportDir.path) {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            }
        }

        // Firefox uses Mozilla's NativeMessagingHosts schema (`allowed_extensions` instead of `allowed_origins`)
        if let firefoxURL = manifestURL(for: .firefox) {
            let firefoxAppExists = FileManager.default.fileExists(atPath: "/Applications/Firefox.app")
            let mozillaDirExists = FileManager.default.fileExists(atPath: firefoxURL.deletingLastPathComponent().deletingLastPathComponent().path)
            if firefoxAppExists || mozillaDirExists {
                let ffManifest: [String: Any] = [
                    "name": hostName,
                    "description": "Tidemarks local bookmark sync bridge",
                    "path": bridgeBinaryPath,
                    "type": "stdio",
                    "allowed_extensions": [firefoxExtensionID],
                ]
                let ffData = try JSONSerialization.data(withJSONObject: ffManifest, options: [.prettyPrinted, .sortedKeys])
                try FileManager.default.createDirectory(at: firefoxURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try ffData.write(to: firefoxURL, options: .atomic)
            }
        }
    }

    public static func isInstalled(for source: SourceID) -> Bool {
        guard let url = manifestURL(for: source) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}
