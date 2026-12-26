import AppKit

/// Secrets on the clipboard: marked concealed and transient, so clipboard managers (and Thyra's
/// clipboard history) skip them, and cleared after a time if still there.
@MainActor
enum SecretClipboard {
    private static let ownerType = NSPasteboard.PasteboardType("dev.thyra.secret-owner")
    private static var owner: (token: String, pasteboard: NSPasteboard)?

    static func clearOwned() {
        guard let owner else { return }
        if owner.pasteboard.string(forType: ownerType) == owner.token { owner.pasteboard.clearContents() }
        self.owner = nil
    }

    static func copy(_ secret: String, clearAfter: Double, pasteboard pb: NSPasteboard = .general) {
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        pb.clearContents()
        let token = UUID().uuidString
        owner = clearAfter > 0 ? (token, pb) : nil
        pb.declareTypes([.string, concealed, transient, ownerType], owner: nil)
        pb.setString(secret, forType: .string)
        pb.setString("", forType: concealed)
        pb.setString("", forType: transient)
        pb.setString(token, forType: ownerType)
        guard clearAfter > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + clearAfter) {
            if pb.string(forType: ownerType) == token { pb.clearContents() }
        }
    }
}
