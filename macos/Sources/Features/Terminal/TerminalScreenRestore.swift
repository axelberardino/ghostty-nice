import AppKit
import GhosttyKit

/// Saves the text of every pane at quit and finds it again when windows are
/// restored, for the `custom-window-save-state-scrollback` option.
///
/// Each pane's text goes in its own file, named after the pane's ID, which
/// the window restore state already keeps. A restored pane draws its file
/// but does not delete it. The file is replaced at the next normal quit, so
/// a crash before then still brings back the text from the last quit.
enum TerminalScreenRestore {
    /// The folder that holds one file per pane. It is under the app's own
    /// bundle ID, so a test copy of the app never touches the real files.
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let id = Bundle.main.bundleIdentifier ?? "com.mitchellh.ghostty"
        return base.appendingPathComponent(id, isDirectory: true)
            .appendingPathComponent("screens", isDirectory: true)
    }

    static func file(for id: UUID) -> URL {
        folder.appendingPathComponent("\(id.uuidString).vt")
    }

    /// Whether text is saved and restored with this config. It needs both
    /// the option and window restore, since the files are only found again
    /// through restored windows. Saving when windows will not come back
    /// would only leave screen contents on disk for nothing.
    static func isEnabled(_ config: Ghostty.Config) -> Bool {
        isEnabled(
            option: config.windowSaveStateScrollback,
            saveState: config.windowSaveState,
            systemKeepsWindows: UserDefaults.ghostty.bool(forKey: "NSQuitAlwaysKeepsWindows")
        )
    }

    /// With `default`, macOS decides whether windows come back, from the
    /// "Close windows when quitting an application" system setting, which
    /// systemKeepsWindows reflects.
    static func isEnabled(option: Bool, saveState: String, systemKeepsWindows: Bool) -> Bool {
        guard option else { return false }
        switch saveState {
        case "always": return true
        case "never": return false
        default: return systemKeepsWindows
        }
    }

    /// Writes every open pane to its file, and deletes the files of panes
    /// that no longer exist. It does nothing when the feature is off.
    static func saveAll(config: Ghostty.Config) {
        guard isEnabled(config) else { return }

        do {
            try FileManager.default.createDirectory(
                at: folder,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            AppDelegate.logger.warning("could not create the screens folder: \(error)")
            return
        }

        var saved: Set<UUID> = []
        for controller in TerminalController.all {
            for view in controller.surfaceTree {
                guard let surface = view.surface else { continue }
                let path = file(for: view.id).path
                if ghostty_surface_write_restore_file(surface, path) {
                    saved.insert(view.id)
                }
            }
        }

        cleanup(keeping: saved)
    }

    /// The saved file for a pane being restored, or nil when there is none
    /// or the feature is off.
    static func pendingFile(for id: UUID, config: Ghostty.Config) -> String? {
        guard isEnabled(config) else { return nil }
        let path = file(for: id).path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// Deletes every saved file whose pane is not in ids.
    static func cleanup(keeping ids: Set<UUID>) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names {
            let stem = (name as NSString).deletingPathExtension
            if let id = UUID(uuidString: stem), ids.contains(id) { continue }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Runs once windows are restored at launch. It keeps the files of the
    /// panes that came back and deletes the rest. When the feature is off it
    /// deletes them all, so turning it off clears the saved text.
    static func cleanupAfterLaunch(config: Ghostty.Config) {
        var ids: Set<UUID> = []
        if isEnabled(config) {
            for controller in TerminalController.all {
                for view in controller.surfaceTree { ids.insert(view.id) }
            }
        }
        cleanup(keeping: ids)
    }
}
