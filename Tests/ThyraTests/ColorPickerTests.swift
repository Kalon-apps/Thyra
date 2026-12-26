import Foundation
import Testing
import ThyraCore
@testable import Thyra

@Suite @MainActor struct ColorPickerTests {
    /// The picker is made before the config is read.
    @Test func moreColoursThanTheDefaultSurviveAStart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-colors-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("colors.json")
        let picked = (0..<120).map { PickedColor(r: Double($0) / 255, g: 0, b: 0) }
        try ColorHistory(limit: 200, entries: picked).save(to: url)
        let picker = ColorPicker(url: url)
        var settings = Config.standard.colorPicker
        settings.maxItems = 200
        picker.apply(settings)
        #expect(picker.history.entries.count == 120)
    }
}
