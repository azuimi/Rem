import AppKit

/// Menu-bar icon: the cat-in-nightcap silhouette cut from the app icon artwork
/// (tools/make_status_icon.swift → Resources/StatusIcon.png + @2x). Template image: the system tints it
/// for light/dark menu bars; the cap is half-transparent so it reads apart from the head.
enum StatusIcon {
    static func image() -> NSImage {
        if let img = NSImage(named: "StatusIcon") {
            img.size = NSSize(width: 18, height: 18)
            img.isTemplate = true
            img.accessibilityDescription = "Rem"
            return img
        }
        let fallback = NSImage(systemSymbolName: "character.book.closed", accessibilityDescription: "Rem") ?? NSImage()
        fallback.isTemplate = true
        return fallback
    }
}
