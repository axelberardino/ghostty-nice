import Foundation
import Testing
@testable import Ghostty

struct ReleaseNoticeTests {
    private func v(_ major: Int, _ minor: Int, _ patch: Int) -> ReleaseVersion {
        ReleaseVersion(major: major, minor: minor, patch: patch)
    }

    private func feed(_ versions: [String]) -> Data {
        let items = versions.map {
            "<item><sparkle:shortVersionString>\($0)</sparkle:shortVersionString></item>"
        }.joined()
        return Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
        <channel>\(items)</channel></rss>
        """.utf8)
    }

    @Test func plainAcceptsOnlyXYZ() {
        #expect(ReleaseVersion.plain("1.4.1") == v(1, 4, 1))
        #expect(ReleaseVersion.plain(" 1.4.1\n") == v(1, 4, 1))
        #expect(ReleaseVersion.plain("1.4") == nil)
        #expect(ReleaseVersion.plain("1.4.1-beta") == nil)
        #expect(ReleaseVersion.plain("663205b5 (2024-12-20)") == nil)
        #expect(ReleaseVersion.plain("") == nil)
    }

    @Test func baseIgnoresTheSuffix() {
        #expect(ReleaseVersion.leading("1.4.0-master+71e6eccac") == v(1, 4, 0))
        #expect(ReleaseVersion.leading("1.4.0") == v(1, 4, 0))
        #expect(ReleaseVersion.leading("1.4") == nil)
        #expect(ReleaseVersion.leading("1.4.0.1") == nil)
    }

    @Test func versionsCompareByNumber() {
        #expect(v(1, 10, 0) > v(1, 9, 0))
        #expect(v(1, 4, 1) > v(1, 4, 0))
        #expect(v(2, 0, 0) > v(1, 99, 99))
    }

    @Test func latestIgnoresEntriesThatAreNotPlainVersions() {
        #expect(ReleaseFeed.latest(in: feed(["663205b5 (2024-12-20)", "1.3.1", "1.10.0", "1.4.0"])) == v(1, 10, 0))
        #expect(ReleaseFeed.latest(in: feed(["663205b5 (2024-12-20)"])) == nil)
        #expect(ReleaseFeed.latest(in: Data("not xml".utf8)) == nil)
    }

    @Test func newerOnlyWhenLatestIsAhead() {
        #expect(ReleaseNoticeRule.newer(latest: v(1, 4, 1), base: v(1, 4, 0)) == v(1, 4, 1))
        #expect(ReleaseNoticeRule.newer(latest: v(1, 4, 0), base: v(1, 4, 0)) == nil)
        #expect(ReleaseNoticeRule.newer(latest: v(1, 3, 1), base: v(1, 4, 0)) == nil)
        #expect(ReleaseNoticeRule.newer(latest: nil, base: v(1, 4, 0)) == nil)
    }

    @Test func notifiesOncePerVersion() {
        #expect(ReleaseNoticeRule.shouldNotify(v(1, 4, 1), lastNotified: nil))
        #expect(ReleaseNoticeRule.shouldNotify(v(1, 4, 1), lastNotified: "1.4.0"))
        #expect(!ReleaseNoticeRule.shouldNotify(v(1, 4, 1), lastNotified: "1.4.1"))
    }

    @Test func notesURLUsesDashes() {
        #expect(v(1, 4, 1).notesURL.absoluteString == "https://ghostty.org/docs/install/release-notes/1-4-1")
    }
}
