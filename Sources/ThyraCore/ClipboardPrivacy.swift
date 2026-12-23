import AppKit

/// Apply the same concealed/transient policy to history, restoration and exporting.
@MainActor
public enum ClipboardPrivacy {
    public static func isProtected(_ pasteboard: NSPasteboard) -> Bool {
        !ClipboardHistory.allowsPasteboardTypes(Set((pasteboard.types ?? []).map(\.rawValue)))
    }

    public static func restorableItems(on pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        guard !isProtected(pasteboard) else { return [] }
        return (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }
}
