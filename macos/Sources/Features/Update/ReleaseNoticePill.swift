import SwiftUI

/// A pill in the title bar that says a newer official release is out. It
/// looks like Ghostty's own update pill and opens the release notes when
/// clicked. It stays until the fork is rebuilt on that release.
struct ReleaseNoticePill: View {
    @ObservedObject var notice: ReleaseNotice

    private let textFont = NSFont.systemFont(ofSize: 11, weight: .medium)

    var body: some View {
        if let version = notice.available {
            let text = "Ghostty \(version) available"
            Button(action: {
                NSWorkspace.shared.open(version.notesURL)
            }, label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                        .frame(width: 14, height: 14)
                    Text(text)
                        .font(Font(textFont))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor))
                .foregroundColor(.white)
                .contentShape(Capsule())
            })
            .buttonStyle(.plain)
            .help("Open the release notes of Ghostty \(version)")
            .accessibilityLabel(text)
        }
    }
}
