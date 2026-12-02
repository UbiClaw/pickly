import Foundation

@main
struct UpdateTests {
    static func release(_ version: String, prerelease: Bool = false, draft: Bool = false,
                        url: String? = nil, asset: String? = nil, assetURL: String? = nil) -> GalleryRelease {
        let name = asset ?? "Pickly-v\(version).dmg"
        return GalleryRelease(tag_name: "v\(version)", html_url: url ?? "https://github.com/UbiClaw/pickly/releases/tag/v\(version)",
                       draft: draft, prerelease: prerelease,
                       assets: [.init(name: name, state: "uploaded", browser_download_url: assetURL ?? "https://github.com/UbiClaw/pickly/releases/download/v\(version)/\(name)")])
    }

    @MainActor static func main() async throws {
        assert(GalleryVersion("v0.10.0")! > GalleryVersion("0.9.99")!)
        assert(GalleryVersion("1.0.0")! > GalleryVersion("0.99.99")!)
        for invalid in ["", "1.0", "1.0.0.0", "1..0", "1.0.-1", "1.0.0-beta", "１.0.0", "../1.0.0"] {
            assert(GalleryVersion(invalid) == nil)
        }
        let releases = [release("0.2.0", prerelease: true), release("1.0.0"), release("2.0.0", prerelease: true), release("9.0.0", draft: true)]
        assert(GalleryRelease.newest(in: releases, current: GalleryVersion("0.1.0")!)?.tag_name == "v2.0.0")
        assert(GalleryRelease.newest(in: releases, current: GalleryVersion("1.0.0")!)?.tag_name == "v1.0.0")
        let notes = "https://github.com/UbiClaw/pickly/releases/tag/v9.0.0"
        for url in [notes.replacingOccurrences(of: "https:", with: "http:"),
                    notes.replacingOccurrences(of: "github.com", with: "github.com.evil.test"),
                    "https://talk-zero.pages.dev/updates/v9.0.0.html",
                    "https://github.com/UbiClaw/pickly/releases/tag/v1.0.0",
                    notes.replacingOccurrences(of: "https://", with: "https://attacker@"),
                    notes + "?redirect=1", notes + "#fragment",
                    "https://github.com:443/UbiClaw/pickly/releases/tag/v9.0.0"] {
            assert(release("9.0.0", url: url).trustedURL == nil)
        }
        let download = "https://github.com/UbiClaw/pickly/releases/download/v9.0.0/Pickly-v9.0.0.dmg"
        for url in [download.replacingOccurrences(of: "https:", with: "http:"),
                    download.replacingOccurrences(of: "github.com", with: "evil.test"),
                    download.replacingOccurrences(of: "https://", with: "https://attacker@"),
                    download.replacingOccurrences(of: "/v9.0.0/", with: "/v1.0.0/"),
                    download + "?token=private", download + "#fragment",
                    "https://github.com/UbiClaw/pickly/releases/download/v9.0.0/../Pickly-v9.0.0.dmg"] {
            assert(!release("9.0.0", assetURL: url).hasInstallableAsset)
        }
        assert(GalleryReleaseService.releasesURL.absoluteString == "https://github.com/UbiClaw/pickly/releases")
        assert(GalleryReleaseService.feedURL.absoluteString == "https://api.github.com/repos/UbiClaw/pickly/releases")

        assert(GalleryRelease.newest(in: [release("9.0.0", asset: "source.zip")], current: GalleryVersion("0.1.0")!) == nil)
        assert(release("0.1.0", asset: "Pickly-v0.1.0.zip").hasInstallableAsset)
        let suite = "Pickly.UpdateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = GalleryUpdateController(defaults: defaults, fetchReleases: { [] })
        assert(initial.automaticallyChecks)
        initial.setAutomaticChecks(false)
        assert(!GalleryUpdateController(defaults: defaults).automaticallyChecks)
        let newer = GalleryUpdateController(defaults: defaults, fetchReleases: { [release("9.0.0")] })
        newer.check()
        while newer.isChecking { await Task.yield() }
        assert(newer.availableRelease?.tag_name == "v9.0.0" && newer.lastChecked != nil)
        let failed = GalleryUpdateController(defaults: defaults, fetchReleases: { throw URLError(.notConnectedToInternet) })
        failed.check()
        while failed.isChecking { await Task.yield() }
        assert(failed.availableRelease == nil && failed.status.contains("확인하지 못했습니다"))
        let empty = GalleryUpdateController(defaults: defaults, fetchReleases: { [] })
        empty.check()
        while empty.isChecking { await Task.yield() }
        assert(empty.availableRelease == nil && empty.status.contains("찾지 못했습니다"))
        assert(!empty.status.contains("최신 버전"))
        print("Update tests passed: numeric versions, release channels, trusted links, installable assets, saved preferences, update/error/empty states")
    }
}
