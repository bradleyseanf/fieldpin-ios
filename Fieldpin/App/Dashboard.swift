import SwiftUI

struct Dashboard: View {
    @ObservedObject var link: WatchLink
    @Binding var tab: AppTab
    @State private var info = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 0) {
            PageTop(title: "Fieldpin") { InfoAction { info = true } }
            GeometryReader { space in
                ScrollView {
                    let height = max(132, min(190, (space.size.height - 169) / 3))
                    VStack(spacing: 13) {
                        Button { tab = .watch } label: {
                            HStack(spacing: 3) {
                                WatchIdentity(link: link)
                                Image(systemName: "chevron.right").foregroundStyle(Color.quietInk)
                                    .font(.subheadline.weight(.semibold))
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.horizontal, 7)
                        .accessibilityIdentifier("dashboard.watch")
                        action("Maps", note: "Wayloom", image: "FoldedMap", tint: 0xDFF1BF, height: height) {
                            tab = .routes
                        }.accessibilityIdentifier("dashboard.map")
                        action("Camera", note: "Stillcue", image: "ShutterBody", tint: 0xFFDACB, height: height) {
                            tab = .camera
                        }.accessibilityIdentifier("dashboard.camera")
                        action("Home Assistant", note: "Roomtap", image: "HomeDial", tint: 0xFCEABD, height: height) {
                            tab = .controls
                        }.accessibilityIdentifier("dashboard.controls")
                    }
                    .padding(.top, 6).padding(.horizontal, 20).padding(.bottom, 28)
                    .frame(maxWidth: 540)
                    .frame(maxWidth: .infinity)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .sheet(isPresented: $info) { Guide() }
    }

    @ViewBuilder
    private func action(_ title: String, note: String, image: String, tint: UInt32,
                        height: CGFloat, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.sign(title.count > 9 ? 25 : 32, style: .title2))
                        .tracking(-0.7).fixedSize(horizontal: false, vertical: true)
                    Text(note).font(.subheadline.weight(.medium)).foregroundStyle(Color.night.opacity(0.69))
                }
                .padding(.leading, 23).padding(.vertical, 18).layoutPriority(1)
                Spacer(minLength: 0)
                if !type.isAccessibilitySize {
                    Image(image).resizable().scaledToFit()
                        .frame(maxWidth: min(175, height * 1.11), maxHeight: height - 12)
                        .padding(.trailing, 6).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .foregroundStyle(Color.night)
            .background(Color(hex: tint), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }.buttonStyle(.plain)
    }
}
