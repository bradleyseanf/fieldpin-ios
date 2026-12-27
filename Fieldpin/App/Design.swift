import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255,
                  green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let paper = Color(uiColor: UIColor { mode in
        mode.userInterfaceStyle == .dark
            ? UIColor(red: 0.048, green: 0.087, blue: 0.085, alpha: 1)
            : UIColor(red: 0.966, green: 0.970, blue: 0.941, alpha: 1)
    })
    static let ink = Color(uiColor: UIColor { mode in
        mode.userInterfaceStyle == .dark
            ? UIColor(red: 0.975, green: 0.982, blue: 0.947, alpha: 1)
            : UIColor(red: 0.055, green: 0.129, blue: 0.123, alpha: 1)
    })
    // Keeps labels legible on both grouped surfaces and the app's paper color.
    static let quietInk = Color(uiColor: UIColor { mode in
        if mode.accessibilityContrast == .high { return .label }
        return mode.userInterfaceStyle == .dark
            ? UIColor(red: 0.714, green: 0.779, blue: 0.751, alpha: 1)
            : UIColor(red: 0.309, green: 0.392, blue: 0.375, alpha: 1)
    })
    static let pine = Color(uiColor: UIColor { mode in
        mode.userInterfaceStyle == .dark
            ? UIColor(red: 0.72, green: 0.949, blue: 0.422, alpha: 1)
            : UIColor(red: 0.102, green: 0.35, blue: 0.274, alpha: 1)
    })
    static let trail = Color(hex: 0xBCF662)
    static let photo = Color(hex: 0xFF8665)
    static let home = Color(hex: 0xFFD16C)
    static let night = Color(hex: 0x101C1C)
}

extension Font {
    static func sign(_ size: CGFloat, style: TextStyle = .largeTitle) -> Font {
        .custom("Gabarito-Regular", size: size, relativeTo: style).weight(.bold)
    }
}

struct StrongAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    var accent: Color = .ink
    var lettering: Color = .paper

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.sign(20, style: .headline))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 15)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(lettering)
            .background(accent, in: Capsule())
            .opacity(!enabled ? 0.42 : configuration.isPressed ? 0.85 : 1)
            .scaleEffect(!reduced && configuration.isPressed ? 0.976 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct PageTop<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            if title == "Fieldpin" {
                Image("FieldpinMark").resizable().frame(width: 36, height: 36).accessibilityHidden(true)
            }
            Text(title).font(.sign(33, style: .title)).tracking(-0.8)
                .accessibilityAddTraits(.isHeader).lineLimit(1).minimumScaleFactor(0.68)
            Spacer(minLength: 6)
            trailing()
        }
        .foregroundStyle(Color.ink)
        .frame(minHeight: 48)
        .padding(.horizontal, 24)
        .padding(.top, 10)
    }
}

struct IntroPanel<Footer: View>: View {
    let artwork: String
    let title: String
    let subtitle: String
    @ViewBuilder var footer: () -> Footer
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 12)
                    Image(artwork)
                        .resizable().scaledToFit()
                        .frame(maxWidth: min(space.size.width - 36, 440))
                        .frame(height: min(360, max(142, space.size.height * (type.isAccessibilitySize ? 0.22 : (type >= .xxLarge ? 0.40 : 0.49)))))
                        .accessibilityHidden(true)
                    Spacer(minLength: 28)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(title)
                            .font(.sign(40)).tracking(-1.15)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(subtitle).font(.body).foregroundStyle(Color.ink.opacity(0.74))
                            .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                        VStack(spacing: 14) { footer() }.padding(.top, 14)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 26)
                    .padding(.bottom, 32)
                }
                .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Color.ink)
    }
}

struct InfoAction: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "info.circle")
                .font(.system(size: 23, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }.accessibilityLabel("Help and privacy")
    }
}
