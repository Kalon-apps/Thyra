import Carbon

/// Which key to press for a shortcut such as Command + V: it depends on the keyboard layout.
@MainActor
enum KeyboardLayout {
    /// The key that types `character` while Command is held: the usual one (of a US keyboard) if it does,
    /// else the first that does, and the usual one for a layout without that letter.
    static func keyCode(_ character: Character, usual: CGKeyCode,
                        in source: TISInputSource? = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()) -> CGKeyCode {
        guard let source, let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return usual }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return usual }
            func types(_ code: CGKeyCode) -> Bool {
                var dead: UInt32 = 0, length = 0
                var text = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, text.count, &length, &text)
                return status == noErr && String(utf16CodeUnits: text, count: length) == String(character)
            }
            return types(usual) ? usual : (0..<128).first(where: types) ?? usual
        }
    }
}
