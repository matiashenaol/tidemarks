import Foundation

/// Browsers normalise URLs slightly differently (Chrome turns
/// `https://example.test` into `https://example.test/`, lower-cases hosts…).
/// Comparing raw strings would make every sync "change" those bookmarks back and
/// forth. Tidemarks compares a canonical form instead, but always stores and
/// writes the user's original string.
public enum URLCanon {
    public static func canonical(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "" }
        guard var comps = URLComponents(string: raw), let scheme = comps.scheme?.lowercased() else { return raw }
        comps.scheme = scheme
        if let host = comps.host { comps.host = host.lowercased() }
        if (scheme == "http" && comps.port == 80) || (scheme == "https" && comps.port == 443) { comps.port = nil }
        if (scheme == "http" || scheme == "https"), comps.host != nil, comps.path.isEmpty { comps.path = "/" }
        return comps.string ?? raw
    }

    public static func equivalent(_ a: String?, _ b: String?) -> Bool {
        if a == b { return true }
        return canonical(a) == canonical(b)
    }
}
