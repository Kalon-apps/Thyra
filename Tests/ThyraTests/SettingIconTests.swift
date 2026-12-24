import AppKit
import Testing
import ThyraCore
@testable import Thyra

/// Some panes of System Settings name an icon that only Apple's own programs can draw. Such a row once showed
/// the icon's name, cut off, where the icon belongs.
@MainActor
@Suite struct SettingIconTests {
    @Test func everySettingOfThisMacHasAnIconThatCanBeDrawn() {
        let names = Set(SystemSettings.load().map(\.symbol))
        #expect(names.count > 10)
        for name in names {
            let icon = SystemSettingsExtension.icon(named: name)
            #expect(NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil, "\(name ?? "none") became \(icon)")
        }
    }

    @Test func anIconThatExistsIsKeptAndAnUnknownOneBecomesTheGear() {
        #expect(SystemSettingsExtension.icon(named: "wifi") == "wifi")
        #expect(SystemSettingsExtension.icon(named: "photos") == "photo")
        #expect(SystemSettingsExtension.icon(named: "no.such.icon") == "gearshape")
        #expect(SystemSettingsExtension.icon(named: nil) == "gearshape")
    }
}
