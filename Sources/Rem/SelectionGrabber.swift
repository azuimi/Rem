import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Gets the currently selected text from the frontmost app.
/// 1. Accessibility API (instant, clipboard untouched) — skipped for browsers, whose PDF viewer
///    doesn't expose the selection (measured in Edge 158: no focused element at all).
/// 2. Simulated ⌘C: back up every clipboard item and type, press ⌘C, wait until the clipboard
///    actually changes (Edge: ~27 ms; gives up after 600 ms), read it, restore the clipboard exactly.
final class SelectionGrabber {
    enum Method: String { case accessibility = "AX", copy = "⌘C" }

    final class Grab {
        let text: String
        let method: Method
        let ms: Double
        let detail: String          // timing breakdown for the debug log
        var endedAt: Double = 0     // ms after the hotkey, when the main thread got it
        init(text: String, method: Method, ms: Double, detail: String) {
            self.text = text; self.method = method; self.ms = ms; self.detail = detail
        }
    }

    static let copyFirstApps: Set<String> = [
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.brave.Browser",
        "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
    ]

    private let queue = DispatchQueue(label: "rem.grab", qos: .userInteractive)

    /// Calls `completion` on the main thread; nil = nothing selected.
    func grab(from app: NSRunningApplication?, completion: @escaping (Grab?) -> Void) {
        let bundle = app?.bundleIdentifier ?? ""
        let pid = app?.processIdentifier
        queue.async {
            let t0 = DispatchTime.now()
            var result: Grab?
            if !Self.copyFirstApps.contains(bundle), let pid,
               let s = Self.accessibilitySelection(pid: pid),
               !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result = Grab(text: s, method: .accessibility, ms: ms(since: t0), detail: "")
            } else {
                let (s, detail) = Self.copySelection()
                if let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result = Grab(text: s, method: .copy, ms: ms(since: t0), detail: detail)
                } else {
                    Log.debug("copy gave no text (\(detail))")
                }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - Accessibility

    private static func accessibilitySelection(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let el = f as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.15)
        var sel: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &sel) == .success else { return nil }
        return sel as? String
    }

    // MARK: - Simulated copy

    private typealias Snapshot = [[(NSPasteboard.PasteboardType, Data)]]

    private static func copySelection() -> (String?, String) {
        let pb = NSPasteboard.general
        let t0 = DispatchTime.now()
        let saved = snapshot(pb)
        let bytes = saved.reduce(0) { $0 + $1.reduce(0) { $0 + $1.1.count } }
        let tSnap = ms(since: t0)
        let before = pb.changeCount
        pressCommandC()
        let deadline = DispatchTime.now() + .milliseconds(600)
        var changed = false
        while DispatchTime.now() < deadline {
            if pb.changeCount != before { changed = true; break }
            usleep(2_000)
        }
        let tWait = ms(since: t0) - tSnap
        guard changed else {                             // nothing selected: clipboard untouched
            return (nil, String(format: "backup %.0f ms %d KB, no change", tSnap, bytes / 1024))
        }
        let text = pb.string(forType: .string)
        let t1 = DispatchTime.now()
        restore(pb, saved)
        return (text, String(format: "backup %.0f ms %d KB, copy %.0f ms, restore %.0f ms", tSnap, bytes / 1024, tWait, ms(since: t1)))
    }

    private static func pressCommandC() {
        let src = CGEventSource(stateID: .privateState)
        let key = CGKeyCode(kVK_ANSI_C)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private static func snapshot(_ pb: NSPasteboard) -> Snapshot {
        (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
    }

    private static func restore(_ pb: NSPasteboard, _ saved: Snapshot) {
        pb.clearContents()
        let items: [NSPasteboardItem] = saved.compactMap { pairs in
            guard !pairs.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for (t, d) in pairs { item.setData(d, forType: t) }
            return item
        }
        if !items.isEmpty { pb.writeObjects(items) }
    }
}
