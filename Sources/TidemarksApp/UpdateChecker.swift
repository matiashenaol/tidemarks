import Foundation

struct AppUpdateInfo: Equatable, Sendable {
    let latestVersion: String
    let releaseURL: URL
    let releaseNotes: String?
}

enum UpdateCheckResult: Equatable, Sendable {
    case idle
    case checking
    case upToDate(current: String)
    case updateAvailable(AppUpdateInfo)
    case failed(String)
}

/// Privacy-first, read-only update checker against public GitHub Releases.
/// Sends zero user identifiers, zero telemetry, and no bookmark data.
enum UpdateChecker {
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/matiashenaol/tidemarks/releases/latest")!

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    static func checkForUpdates() async -> UpdateCheckResult {
        var req = URLRequest(url: latestReleaseAPI)
        req.timeoutInterval = 10
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Tidemarks/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return .failed("Invalid response")
            }
            if http.statusCode == 404 {
                // No release published on GitHub yet
                return .upToDate(current: currentVersion)
            }
            guard http.statusCode == 200 else {
                return .failed("HTTP \(http.statusCode)")
            }
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = obj["tag_name"] as? String,
                  let htmlURLStr = obj["html_url"] as? String,
                  let releaseURL = URL(string: htmlURLStr) else {
                return .failed("Malformed release data")
            }

            let latest = normalizeVersion(tagName)
            let current = normalizeVersion(currentVersion)
            if isNewer(latest, than: current) {
                let notes = obj["body"] as? String
                return .updateAvailable(AppUpdateInfo(
                    latestVersion: latest,
                    releaseURL: releaseURL,
                    releaseNotes: notes
                ))
            } else {
                return .upToDate(current: current)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func normalizeVersion(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        let n = max(a.count, b.count)
        for i in 0..<n {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}
