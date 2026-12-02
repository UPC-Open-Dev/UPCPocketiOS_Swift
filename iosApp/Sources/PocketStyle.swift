import SwiftUI
import UIKit

enum PocketStyle {
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.07, green: 0.10, blue: 0.15, alpha: 1)
            : UIColor(red: 0.94, green: 0.97, blue: 0.99, alpha: 1)
    })
    static let card = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.13, green: 0.18, blue: 0.24, alpha: 1)
            : .white
    })
    static let accent = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.56, green: 0.79, blue: 1, alpha: 1)
        }
        return UIColor(red: 0.10, green: 0.34, blue: 0.55, alpha: 1)
    })
}

struct PocketBackdrop: View {
    @Environment(\.appearance) private var appearance

    var body: some View {
        let glow = appearance.accent == .blue ? Color.blue : appearance.accent.color
        ZStack {
            PocketStyle.background
            RadialGradient(colors: [glow.opacity(0.15), .clear], center: .topTrailing,
                           startRadius: 12, endRadius: 460)
            RadialGradient(colors: [Color.mint.opacity(0.15), .clear], center: .bottomLeading,
                           startRadius: 20, endRadius: 390)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct PageScroll<Content: View>: View {
    var maxWidth: CGFloat = 1120
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            content()
                .frame(maxWidth: maxWidth)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
        }
        .background { PocketBackdrop() }
    }
}

struct PocketCard<Content: View>: View {
    @Environment(\.appearance) private var appearance
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    private let shape = RoundedRectangle(cornerRadius: 22)

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background {
                if !appearance.surface.usesTransparency(reduceTransparency: reduceTransparency) {
                    shape.fill(PocketStyle.card)
                } else {
                    shape.fill(.thinMaterial)
                        .overlay { shape.fill(PocketStyle.card.opacity(scheme == .dark ? 0.60 : 0.72)) }
                }
            }
            .overlay { shape.strokeBorder(Color.primary.opacity(0.08)) }
            .shadow(color: .black.opacity(scheme == .dark ? 0.12 : 0.06), radius: 12, x: 0, y: 4)
    }
}

struct PocketIconBadge: View {
    let icon: String
    var tint: Color? = nil
    @Environment(\.appearance) private var appearance
    var size: CGFloat = 36

    var body: some View {
        let tint = tint ?? appearance.accent.color
        return Image(systemName: icon)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.32))
            .accessibilityHidden(true)
    }
}

struct PocketChip: View {
    @Environment(\.appearance) private var appearance
    let title: String
    let selected: Bool
    var expands = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? appearance.accent.color : Color.primary)
                .padding(.horizontal, 9)
                .frame(maxWidth: expands ? .infinity : nil, minHeight: 44)
                .background(selected ? appearance.accent.color.opacity(0.15) : PocketStyle.card, in: Capsule())
                .overlay { Capsule().strokeBorder(selected ? appearance.accent.color.opacity(0.55) : Color.primary.opacity(0.08)) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct StatePanel: View {
    let title: String
    let detail: String
    var icon = "info.circle"
    var actionLabel: String?
    var action: (() -> Void)?

    var body: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: icon)
                    Text(title)
                }
                .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let actionLabel, let action {
                    Button(actionLabel, action: action)
                        .buttonStyle(.bordered)
                }
            }
        }
    }
}

struct BusyPanel: View {
    let title: String

    var body: some View {
        PocketCard {
            ProgressView {
                Text(title).font(.subheadline)
            }
        }
    }
}

struct CourseRow: View {
    @Environment(\.appearance) private var appearance
    let course: CourseMeeting
    let time: BellTime?

    var body: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(CoursePalette.color(for: course, palette: appearance.palette))
                .frame(width: 4, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(course.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text([course.periods, time?.label ?? "时间待确认"].joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(appearance.accent.color)
                if let location = course.location {
                    Label(location, systemImage: "mappin")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
