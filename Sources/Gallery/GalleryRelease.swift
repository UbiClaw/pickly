import Foundation

struct GalleryVersion: Comparable, Equatable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ text: String) {
        let value = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
              let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]) else { return nil }
        self.major = major; self.minor = minor; self.patch = patch
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
    var description: String { "\(major).\(minor).\(patch)" }
}

struct GalleryRelease: Decodable {
    struct Asset: Decodable { let name: String; let state: String; let browser_download_url: String }
    let tag_name: String
    let html_url: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    var version: GalleryVersion? { GalleryVersion(tag_name) }
    private static func siteURL(_ text: String, path: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host == "github.com",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.absoluteString == "https://github.com/UbiClaw/pickly/releases" + path else { return nil }
        return url
    }
    var trustedURL: URL? {
        guard let version, tag_name == "v\(version.description)" else { return nil }
        return Self.siteURL(html_url, path: "/tag/\(tag_name)")
    }
    var hasInstallableAsset: Bool {
        guard let version else { return false }
        let prefix = "Pickly-v\(version.description)."
        return assets.contains {
            $0.state == "uploaded" && ($0.name == prefix + "dmg" || $0.name == prefix + "zip") &&
            Self.siteURL($0.browser_download_url, path: "/download/v\(version.description)/\($0.name)") != nil
        }
    }

    static func newest(in releases: [Self], current: GalleryVersion) -> Self? {
        releases.filter {
            !$0.draft && (!$0.prerelease || current.major == 0) && $0.trustedURL != nil && $0.hasInstallableAsset
        }.max { $0.version! < $1.version! }
    }
}

enum GalleryReleaseService {
    static let releasesURL = URL(string: "https://github.com/UbiClaw/pickly/releases")!
    static let feedURL = URL(string: "https://api.github.com/repos/UbiClaw/pickly/releases")!

    static func fetch() async throws -> [GalleryRelease] {
        var request = URLRequest(url: feedURL)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Pickly-Update-Check", forHTTPHeaderField: "User-Agent")
        // The public release request contains no library paths, photo data, account token, or device identifier.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url?.absoluteString == feedURL.absoluteString,
              data.count <= 2_000_000 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode([GalleryRelease].self, from: data)
    }
}
