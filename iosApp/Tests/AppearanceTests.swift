import XCTest
@testable import UPCPocket

@MainActor
final class AppearanceTests: XCTestCase {
    func testPersistenceAndDefaults() {
        let suite = "AppearanceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppearanceModel(defaults: defaults)
        XCTAssertEqual(model.mode, .system)
        XCTAssertEqual(model.surface, .glass)
        XCTAssertEqual(model.accent, .blue)
        XCTAssertEqual(model.palette, .classic)
        model.mode = .dark
        model.surface = .solid
        model.accent = .purple
        model.palette = .ocean
        let restored = AppearanceModel(defaults: defaults)
        XCTAssertEqual(restored.mode, .dark)
        XCTAssertEqual(restored.surface, .solid)
        XCTAssertEqual(restored.accent, .purple)
        XCTAssertEqual(restored.palette, .ocean)
    }

    func testInvalidValuesFallBackSafely() {
        let suite = "AppearanceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for key in ["mode", "surface", "accent", "palette"] {
            defaults.set("invalid", forKey: "appearance.\(key)")
        }
        let model = AppearanceModel(defaults: defaults)
        XCTAssertEqual(model.mode, .system)
        XCTAssertEqual(model.surface, .glass)
        XCTAssertEqual(model.accent, .blue)
        XCTAssertEqual(model.palette, .classic)
    }

    func testTransparencyHonorsAccessibility() {
        XCTAssertTrue(AppearanceSurface.glass.usesTransparency(reduceTransparency: false))
        XCTAssertFalse(AppearanceSurface.glass.usesTransparency(reduceTransparency: true))
        XCTAssertFalse(AppearanceSurface.solid.usesTransparency(reduceTransparency: false))
        XCTAssertFalse(AppearanceSurface.solid.usesTransparency(reduceTransparency: true))
    }

    func testEachCoursePaletteSupportsTheStableHashRange() {
        for palette in AppearancePalette.allCases {
            XCTAssertEqual(palette.colors.count, CoursePalette.colorCount)
        }
    }
}
