import Foundation
import Testing
@testable import UniBarCore

/// Style A, "one quiet sheet".
struct QuietStyleTests {
    // No painted shine, no lines, no blue dots.
    @Test func aNewBarHasNoPaintedShine() {
        let light = BarStyle.light(depth: UniBarSettings().depth)
        #expect(light.edge == 0 && light.gloss == 0 && light.shade == 0)
        #expect(ReadyStyle.native.matches(UniBarSettings()))
    }
    @Test func openAppsAreMarkedOnlyWhereTheirNameDoesNotTell() {
        #expect(!BarStyle.marksOpen(hasName: true) && BarStyle.marksOpen(hasName: false))
    }
    @Test(arguments: BarSize.allCases, [true, false]) func theAppInFrontSitsOnARoundedShapeInsideTheBar(size: BarSize, edgeToEdge: Bool) {
        let shape = BarStyle.appShade(size), bar = BarStyle.height(size)
        #expect(shape.height <= bar - 8 && shape.height >= IconRule.app(size) + 8)
        #expect(shape.corner >= 8 && shape.corner <= shape.height / 2 && shape.inset > 0)
    }
    @Test func theBarHasTheSizesOfTheDrawing() {
        #expect(BarSize.allCases.map(BarStyle.height) == [36, 44, 56])
        #expect(IconRule.app(.medium) == 24 && BarStyle.appShade(.medium).height == 34 && BarStyle.appShade(.medium).corner == 10)
    }

    // Shades.
    @Test func everyStateLooksDifferentInLightAndDark() {
        for isDark in [true, false] {
            let all = [ItemState.rest, .hover, .front, .open].map { BarStyle.shade($0, isDark: isDark, onSolid: false) }
            #expect(Set(all.map { "\($0.isWhite) \($0.opacity)" }).count == 4)
            #expect(all[0].opacity == 0)
        }
    }
    @Test func theFrontAppIsLighterThanTheSheetAndStillSeenOnAWhiteBar() {
        #expect(BarStyle.shade(.front, isDark: true, onSolid: false).isWhite && BarStyle.shade(.front, isDark: false, onSolid: false).isWhite)
        #expect(!BarStyle.shade(.front, isDark: false, onSolid: true).isWhite, "white on white would not show")
        #expect(BarStyle.shade(.front, isDark: true, onSolid: true).isWhite)
    }
    @Test func theSheetIsCalmEnoughForItsText() {
        #expect(BarStyle.fill(background: 0, material: .frosted, isPopover: false) >= 0.25)
        #expect(BarStyle.fill(background: 0, material: .frosted, isPopover: true) > BarStyle.fill(background: 0, material: .frosted, isPopover: false))
    }

    // The clock: the date is quieter than the time.
    @Test func theClockHasTwoParts() throws {
        var clock = ClockText()
        let moment = Date(timeIntervalSince1970: 1_798_230_000), zone = try #require(TimeZone(identifier: "UTC")), us = Locale(identifier: "en_US")
        let parts = clock.parts(moment, compact: false, locale: us, timeZone: zone)
        #expect(!parts.date.isEmpty && parts.time.contains(":") && !parts.date.contains(":"))
        #expect(clock.text(moment, compact: false, locale: us, timeZone: zone) == parts.date + "  " + parts.time)
        #expect(clock.parts(moment, compact: true, locale: us, timeZone: zone).date.isEmpty)
        (clock.weekday, clock.date) = (false, false)
        #expect(clock.parts(moment, compact: false, locale: us, timeZone: zone).date.isEmpty)
    }

    // Menu bar icons in one color.
    private func picture(_ color: (UInt8, UInt8, UInt8), alpha: (Int) -> UInt8) -> [UInt8] { (0..<400).flatMap { [color.0, color.1, color.2, alpha($0)] } }
    @Test func aWhiteOrBlackSymbolIsTakenAsAStencil() {
        #expect(GlyphRule.kind(picture((255, 255, 255)) { $0 % 3 == 0 ? 255 : 0 }) == .stencil)
        #expect(GlyphRule.kind(picture((10, 10, 12)) { $0 % 3 == 0 ? 200 : 0 }) == .stencil)
    }
    @Test func aColoredSymbolKeepsItsColors() { #expect(GlyphRule.kind(picture((250, 90, 20)) { $0 % 3 == 0 ? 255 : 0 }) == .colored) }
    @Test func aPictureWithoutASymbolIsNotUsed() {
        #expect(GlyphRule.kind(picture((255, 255, 255)) { _ in 0 }) == .unusable, "empty")
        #expect(GlyphRule.kind(picture((40, 60, 90)) { _ in 255 }) == .unusable, "the bar behind it is in the picture")
        #expect(GlyphRule.kind([]) == .unusable)
    }

    // Settings from before.
    private func load(_ json: String) throws -> UniBarSettings {
        let f = SettingsFile(url: FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/settings.json"))
        try f.save(UniBarSettings())
        try Data(json.utf8).write(to: f.url)
        return f.load()
    }
    @Test(arguments: [("frosted", 0.35), ("clear", 0.5)]) func anOldReadyStyleBecomesTheNewOne(material: String, depth: Double) throws {
        let s = try load(#"{"version":2,"material":"\#(material)","background":0,"depth":\#(depth),"trayPictures":false,"size":"medium"}"#)
        #expect(ReadyStyle.native.matches(s) && s.trayPictures && s.size == .medium && s.version == UniBarSettings().version)
    }
    @Test func theNewStyleIsAppliedOnlyOnce() throws {
        let s = try load(#"{"version":3,"material":"clear","background":0,"depth":0.5}"#)
        #expect(s.material == .clear && s.depth == 0.5)
    }
    @Test func onlyDeepAndSolidHaveAPaintedLight() {
        for style in ReadyStyle.allCases {
            var s = UniBarSettings()
            style.apply(to: &s)
            #expect((BarStyle.light(depth: s.depth).gloss > 0) == (style == .deep || style == .solid), "\(style)")
        }
    }
    @Test func aStyleOfOnesOwnStays() throws {
        #expect(try load(#"{"version":2,"material":"frosted","background":0.2,"depth":1}"#).depth == 1)
        #expect(try !load(#"{"version":3,"trayPictures":false}"#).trayPictures, "turned off later, it stays off")
    }
}
