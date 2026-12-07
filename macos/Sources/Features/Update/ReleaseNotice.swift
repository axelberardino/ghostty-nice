import AppKit
import UserNotifications

/// A Ghostty release version such as 1.4.1. Versions compare by number, so
/// 1.10.0 is newer than 1.9.0.
struct ReleaseVersion: Comparable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    var description: String { "\(major).\(minor).\(patch)" }

    /// The page with this version's release notes on ghostty.org, which
    /// writes the version with dashes.
    var notesURL: URL {
        URL(string: "https://ghostty.org/docs/install/release-notes/\(major)-\(minor)-\(patch)")!
    }

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    /// Reads exactly "x.y.z". Anything else, such as a commit hash or a
    /// pre release, is not a release.
    static func plain(_ text: String) -> ReleaseVersion? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2])
        else { return nil }
        return ReleaseVersion(major: major, minor: minor, patch: patch)
    }

    /// Reads the "x.y.z" at the start of a build version such as
    /// "1.4.0-master+71e6eccac", which is the release the build is based on.
    static func leading(_ text: String) -> ReleaseVersion? {
        let end = text.firstIndex { !($0.isASCII && ($0.isNumber || $0 == ".")) } ?? text.endIndex
        return plain(String(text[..<end]))
    }
}

/// Reads the official release feed, a Sparkle appcast.
enum ReleaseFeed {
    /// The highest plain version among the feed's entries, or nil when there
    /// is none or the data is not a feed.
    static func latest(in data: Data) -> ReleaseVersion? {
        let reader = ShortVersionReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { return nil }
        return reader.versions.compactMap(ReleaseVersion.plain).max()
    }

    /// Collects the text of every sparkle:shortVersionString element.
    private final class ShortVersionReader: NSObject, XMLParserDelegate {
        var versions: [String] = []
        private var current: String?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            if elementName == "sparkle:shortVersionString" { current = "" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            current? += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?
        ) {
            if elementName == "sparkle:shortVersionString", let text = current {
                versions.append(text)
                current = nil
            }
        }
    }
}

/// When to tell the user about a release.
enum ReleaseNoticeRule {
    /// The release to tell about: the latest one, when it is newer than the
    /// release this build is based on.
    static func newer(latest: ReleaseVersion?, base: ReleaseVersion?) -> ReleaseVersion? {
        guard let latest, let base, latest > base else { return nil }
        return latest
    }

    /// A notification goes out once per version, so the same release is not
    /// announced again at every launch.
    static func shouldNotify(_ version: ReleaseVersion, lastNotified: String?) -> Bool {
        lastNotified != version.description
    }
}

/// Tells the user when an official stable release is newer than the one
/// this build is based on. Updates are turned off in this fork, so this only
/// reads the release feed and never downloads or installs anything.
@MainActor
final class ReleaseNotice: ObservableObject {
    static let feedURL = URL(string: "https://release.files.ghostty.org/appcast.xml")!

    /// Where the last announced version is kept, so a release is announced
    /// once and not at every launch.
    static let lastNotifiedKey = "ReleaseNoticeLastNotified"

    /// The key a notification carries so a click on it opens the notes.
    static let notesURLKey = "releaseNotesURL"

    /// The newer release, or nil when this build is up to date. The pill
    /// shows while it is set.
    @Published private(set) var available: ReleaseVersion?

    private var timer: Timer?

    /// Creating it does nothing yet, so the app delegate can own one from
    /// the start. Checking begins with start().
    nonisolated init() {}

    /// The release this build is based on, from the start of its version.
    var base: ReleaseVersion? { ReleaseVersion.leading(Ghostty.info.version) }

    /// Checks now, then once a day while the app runs.
    func start() {
        check(manual: false)
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check(manual: false) }
        }
    }

    /// Reads the feed and updates the pill. A first sighting of a version
    /// also posts a notification. With manual set, as from the "Check for
    /// Updates" menu item, the result is also shown in a dialog. A failed
    /// read only logs, keeps what was known, and waits for the next check.
    func check(manual: Bool) {
        Task { @MainActor in
            guard let latest = await fetchLatest() else {
                if manual { showFailedAlert() }
                return
            }

            guard let base else {
                AppDelegate.logger.warning("cannot read the release this build is based on from \(Ghostty.info.version, privacy: .public)")
                if manual { showFailedAlert() }
                return
            }

            available = ReleaseNoticeRule.newer(latest: latest, base: base)
            if let version = available {
                // The version is recorded even if notifications are not
                // allowed, so a refused permission is not asked again at
                // every check. The title bar pill still shows the release.
                let defaults = UserDefaults.ghostty
                if ReleaseNoticeRule.shouldNotify(version, lastNotified: defaults.string(forKey: Self.lastNotifiedKey)) {
                    postNotification(for: version)
                    defaults.set(version.description, forKey: Self.lastNotifiedKey)
                }
            }

            if manual { showResultAlert(latest: latest) }
        }
    }

    private func fetchLatest() async -> ReleaseVersion? {
        do {
            let (data, response) = try await URLSession.shared.data(from: Self.feedURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                AppDelegate.logger.warning("release feed answered with status \(status, privacy: .public)")
                return nil
            }
            guard let latest = ReleaseFeed.latest(in: data) else {
                AppDelegate.logger.warning("release feed has no release version")
                return nil
            }
            return latest
        } catch {
            AppDelegate.logger.warning("could not read the release feed: \(error, privacy: .public)")
            return nil
        }
    }

    private func postNotification(for version: ReleaseVersion) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, error in
            if let error {
                AppDelegate.logger.warning("notification permission failed: \(error, privacy: .public)")
            }
            guard granted else { return }

            let content = UNMutableNotificationContent()
            content.title = "Ghostty \(version) is available"
            content.body = "Merge it into your fork and rebuild."
            content.userInfo = [Self.notesURLKey: version.notesURL.absoluteString]
            center.add(UNNotificationRequest(
                identifier: "ghostty-release-\(version)",
                content: content,
                trigger: nil
            ))
        }
    }

    private func showResultAlert(latest: ReleaseVersion) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        if let version = available {
            alert.messageText = "Ghostty \(version) Is Available"
            alert.informativeText = "This build is based on Ghostty \(base.map(\.description) ?? ""). Merge the new release into your fork and rebuild. Updates are not installed automatically in this build."
            alert.addButton(withTitle: "Open Release Notes")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(version.notesURL)
            }
        } else {
            alert.messageText = "Ghostty Is Up to Date"
            alert.informativeText = "This build is based on Ghostty \(base.map(\.description) ?? ""), and the latest release is \(latest)."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    private func showFailedAlert() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could Not Check for Updates"
        alert.informativeText = "Either the Ghostty release feed could not be read, or this build's version could not be read. Check your connection and try again."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
