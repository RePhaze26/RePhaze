import AppKit
import SwiftUI

/// RePhaze's brand colours and images. See brand/BRAND.md in the project files.
enum Brand {
    /// Signal blue, #2F5BFF: the app icon's tile, and RePhaze's accent.
    static let signal = Color(red: 0x2F / 255, green: 0x5B / 255, blue: 0xFF / 255)

    /// The menu bar icon: the RePhaze loop as a template image, so macOS tints it for light
    /// and dark menu bars. `alert` adds a small badge for unread changes. Falls back to
    /// symbols when run without the app bundle (`swift run`).
    @MainActor static func menuBarImage(alert: Bool) -> Image {
        let name = alert ? "MenuBarIconAlert" : "MenuBarIcon"
        if let image = NSImage(named: name) {
            image.isTemplate = true
            image.size = NSSize(width: 18, height: 18)
            return Image(nsImage: image)
        }
        return Image(systemName: alert ? "exclamationmark.arrow.circlepath" : "arrow.circlepath")
    }

    /// The standard About window, with the credit line from the website. The line under the
    /// version ("RePhaze · rephaze.app") comes from NSHumanReadableCopyright in Info.plist.
    @MainActor static func showAbout() {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: center,
        ]
        let credits = NSMutableAttributedString(string: "Designed by humans, built with Claude.\n", attributes: body)
        credits.append(NSAttributedString(string: "Free and open source under the ", attributes: body))
        var link = body
        link[.link] = URL(string: "https://github.com/RePhaze26/RePhaze/blob/main/LICENSE")!
        credits.append(NSAttributedString(string: "MIT License", attributes: link))
        credits.append(NSAttributedString(string: ".\nThe license text is also inside the app, in Contents/Resources/LICENSE.", attributes: body))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
