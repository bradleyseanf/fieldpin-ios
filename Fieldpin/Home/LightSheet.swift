import SwiftUI
import FieldpinKit

private extension LightColor {
    var swatch: Color {
        Color(hue: Double(hue) / 360, saturation: Double(saturation) / 100, brightness: 1)
    }
}

struct LightRow: View {
    let state: HomeState
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: state.isOn == true ? "lightbulb.fill" : "lightbulb")
                    .font(.title2)
                    .foregroundStyle(state.isOn == true ? state.color?.swatch ?? Color.home : Color.pine)
                    .frame(width: 36, height: 36)
                    .background(state.isOn == true ? Color.night : Color.pine.opacity(0.09), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.favorite.name).font(.sign(20, style: .headline)).foregroundStyle(Color.ink)
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3").accessibilityHidden(true)
                        if let level = state.level {
                            Text("\(level)%").monospacedDigit()
                        } else {
                            Text(state.supportsColor ? "Color and brightness" : "Brightness")
                        }
                    }
                    .font(.subheadline).foregroundStyle(Color.ink.opacity(0.74))
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle()).frame(minHeight: 52)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Adjust light")
        .accessibilityIdentifier("light.settings")
    }
}

// Edits stay on this screen until Apply. An unchanged channel is omitted so
// a brightness adjustment never shifts a lamp's color temperature or effect.
struct LightSheet: View {
    @ObservedObject var home: HomeModel
    let lamp: Favorite
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var tint: LightColor?
    @State private var brightness: Int?
    @State private var sending = false
    @State private var trouble: String?

    private var state: HomeState? { home.states.first { $0.favorite == lamp && $0.available } }

    private func edit(_ info: HomeState) -> HomeChange? {
        let level = info.canDim && brightness != info.level ? brightness : nil
        let color = info.supportsColor && tint != info.color ? tint : nil
        if let color, let level { return .light(color: color, brightness: level) }
        if let color { return .color(color) }
        if let level { return .brightness(level) }
        return nil
    }

    var body: some View {
        NavigationStack {
            Group {
                if let info = state {
                    ScrollView {
                        VStack(spacing: 26) {
                            if info.supportsColor {
                                LightWheel(color: Binding(
                                    get: { tint ?? info.color },
                                    set: { tint = $0; trouble = nil }
                                ))
                                .frame(maxWidth: 310)
                                .padding(.top, 14)
                            }
                            if info.canDim { dimmer(info) }
                            if let trouble {
                                Text(trouble).foregroundStyle(.red).font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(24).disabled(sending)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .safeAreaInset(edge: .bottom) {
                        Button { apply(info) } label: {
                            if sending { ProgressView().tint(Color.paper) }
                            else { Text(info.isOn == true ? "Apply" : "Turn on and apply") }
                        }
                        .buttonStyle(StrongAction()).accessibilityIdentifier("light.apply")
                        .disabled(sending || home.working != nil || home.updating || home.busy || edit(info) == nil)
                        .padding(.horizontal, 24).padding(.vertical, 14)
                    }
                } else {
                    ContentUnavailableView("Light unavailable", systemImage: "lightbulb.slash")
                }
            }
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle(lamp.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(sending)
                }
            }
        }
        .privacySensitive().tint(.pine)
        .interactiveDismissDisabled(sending)
        .presentationDetents(state?.supportsColor == true || type.isAccessibilitySize ? [.large] : [.height(280), .large])
    }

    private func dimmer(_ info: HomeState) -> some View {
        let value = brightness ?? info.level
        return VStack(spacing: 12) {
            HStack {
                Text("Brightness").font(.sign(23, style: .headline))
                Spacer()
                Text(value.map { "\($0)%" } ?? info.reading)
                    .font(.headline.monospacedDigit())
                    .accessibilityIdentifier("light.percent")
            }
            .foregroundStyle(Color.ink)
            Slider(value: Binding(
                get: { Double(value ?? 100) },
                set: { brightness = Int($0.rounded()); trouble = nil }
            ), in: 1...100) {
                Text("Brightness")
            } minimumValueLabel: {
                Image(systemName: "sun.min")
            } maximumValueLabel: {
                Image(systemName: "sun.max.fill")
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("light.brightness")
            .accessibilityValue(value.map { "\($0) percent" } ?? info.reading)
        }
    }

    private func apply(_ info: HomeState) {
        guard let change = edit(info), !sending else { return }
        sending = true
        trouble = nil
        Task {
            await home.change(change, for: info)
            sending = false
            if let result = state, change.confirmed(by: result), home.message == nil {
                dismiss()
            } else { trouble = home.message ?? "Check your light and try again." }
        }
    }
}

private struct LightWheel: View {
    @Binding var color: LightColor?
    private static let colors = (0...72).map { Color(hue: 1 - Double($0) / 72, saturation: 1, brightness: 1) }

    var body: some View {
        GeometryReader { space in
            let radius = min(space.size.width, space.size.height) / 2
            ZStack {
                Circle().fill(AngularGradient(colors: Self.colors, center: .center))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center,
                                             startRadius: 0, endRadius: radius))
                if let color {
                    let point = color.wheelPoint
                    Circle().fill(color.swatch)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 5))
                        .overlay(Circle().strokeBorder(Color.night, lineWidth: 1.5))
                        .frame(width: 35, height: 35)
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                        .position(x: radius * (1 + point.x), y: radius * (1 + point.y))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                guard radius > 0 else { return }
                color = LightColor(wheelX: event.location.x / radius - 1, wheelY: event.location.y / radius - 1)
            })
            .accessibilityIdentifier("light.wheel")
            .accessibilityRepresentation {
                Slider(value: Binding(get: { Double(color?.hue ?? 0) }, set: {
                    color = LightColor(hue: Int($0), saturation: color?.saturation ?? 100)
                }), in: 0...359, step: 1) { Text("Hue") }
                    .accessibilityValue("\(color?.hue ?? 0) degrees")
                Slider(value: Binding(get: { Double(color?.saturation ?? 0) }, set: {
                    color = LightColor(hue: color?.hue ?? 0, saturation: Int($0))
                }), in: 0...100, step: 1) { Text("Saturation") }
                    .accessibilityValue("\(color?.saturation ?? 0) percent")
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .padding(14)
    }
}
