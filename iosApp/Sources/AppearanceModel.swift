import SwiftUI
import UIKit
import Observation

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum AppearanceSurface: String, CaseIterable, Identifiable {
    case glass, solid
    var id: Self { self }
    var title: String { self == .glass ? "轻量玻璃" : "质感" }
    func usesTransparency(reduceTransparency: Bool) -> Bool { self == .glass && !reduceTransparency }
}

enum AppearanceAccent: String, CaseIterable, Identifiable {
    case blue, teal, purple, rose
    var id: Self { self }

    var title: String {
        switch self {
        case .blue: "海蓝"
        case .teal: "青绿"
        case .purple: "紫色"
        case .rose: "玫红"
        }
    }

    var color: Color {
        switch self {
        case .blue: PocketStyle.accent
        case .teal: adaptiveColor(dark: UIColor(red: 0.44, green: 0.83, blue: 0.76, alpha: 1))
        case .purple: adaptiveColor(dark: UIColor(red: 0.78, green: 0.70, blue: 1, alpha: 1))
        case .rose: adaptiveColor(dark: UIColor(red: 1, green: 0.69, blue: 0.76, alpha: 1))
        }
    }

    // White text on the selected navigation item remains legible in both schemes.
    var selection: Color { Color(uiColor: selectionColor) }

    private var selectionColor: UIColor {
        switch self {
        case .blue: UIColor(red: 0.10, green: 0.36, blue: 0.58, alpha: 1)
        case .teal: UIColor(red: 0, green: 0.38, blue: 0.35, alpha: 1)
        case .purple: UIColor(red: 0.37, green: 0.25, blue: 0.65, alpha: 1)
        case .rose: UIColor(red: 0.61, green: 0.18, blue: 0.33, alpha: 1)
        }
    }

    private func adaptiveColor(dark: UIColor) -> Color {
        let light = selectionColor
        return Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
    }
}

enum AppearancePalette: String, CaseIterable, Identifiable {
    case classic, ocean, warm
    var id: Self { self }

    var title: String {
        switch self {
        case .classic: "经典"
        case .ocean: "海洋"
        case .warm: "暖色"
        }
    }

    var colors: [Color] {
        switch self {
        case .classic: [.blue, .teal, .orange, .indigo, .pink, .green, .purple, .cyan]
        case .ocean: [.blue, .teal, .indigo, .cyan, .mint, .purple, .green, .blue]
        case .warm: [.orange, .pink, .red, .purple, .brown, .yellow, .indigo, .teal]
        }
    }
}

@Observable
final class AppearanceModel {
    private let defaults: UserDefaults

    var mode: AppearanceMode { didSet { defaults.set(mode.rawValue, forKey: "appearance.mode") } }
    var surface: AppearanceSurface { didSet { defaults.set(surface.rawValue, forKey: "appearance.surface") } }
    var accent: AppearanceAccent { didSet { defaults.set(accent.rawValue, forKey: "appearance.accent") } }
    var palette: AppearancePalette { didSet { defaults.set(palette.rawValue, forKey: "appearance.palette") } }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = AppearanceMode(rawValue: defaults.string(forKey: "appearance.mode") ?? "") ?? .system
        surface = AppearanceSurface(rawValue: defaults.string(forKey: "appearance.surface") ?? "") ?? .glass
        accent = AppearanceAccent(rawValue: defaults.string(forKey: "appearance.accent") ?? "") ?? .blue
        palette = AppearancePalette(rawValue: defaults.string(forKey: "appearance.palette") ?? "") ?? .classic
    }
}

private struct AppearanceKey: EnvironmentKey {
    static let defaultValue = AppearanceModel()
}

extension EnvironmentValues {
    var appearance: AppearanceModel {
        get { self[AppearanceKey.self] }
        set { self[AppearanceKey.self] = newValue }
    }
}
