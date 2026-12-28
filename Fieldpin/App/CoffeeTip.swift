import StoreKit
import SwiftUI

@MainActor
final class CoffeeTip: ObservableObject {
    private static let id = "com.bradleyseanf.fieldpin.coffee"
    enum Status { case ready, buying, pending, thanked, unverified, failed }
    @Published private(set) var status: Status = .ready
    private var updates: Task<Void, Never>?
    private var awaitingVerification: UInt64?

    init(transactions: StoreKit.Transaction.Transactions? = StoreKit.Transaction.updates) {
        guard let transactions else { return }
        // StoreKit also delivers unfinished purchases here at launch.
        updates = Task { [weak self] in
            for await result in transactions {
                guard !Task.isCancelled else { return }
                await self?.handle(result, direct: false)
            }
        }
    }

    deinit { updates?.cancel() }

    static func product() async -> Product? {
        guard AppStore.canMakePayments else { return nil }
        let offers = try? await Product.products(for: [id])
        return offers?.first { $0.id == id && $0.type == .consumable }
    }

    func buy(_ product: Product, using purchase: @escaping @MainActor (Product) async throws -> Product.PurchaseResult) {
        guard status == .ready, AppStore.canMakePayments,
              product.id == Self.id, product.type == .consumable else { return }
        status = .buying
        // The purchase can outlive the About sheet.
        Task {
            do {
                switch try await purchase(product) {
                case .success(let result): await handle(result, direct: true)
                case .userCancelled: status = .ready
                case .pending: status = .pending
                @unknown default: status = .unverified
                }
            } catch StoreKitError.userCancelled {
                status = .ready
            } catch is CancellationError {
                status = .ready
            } catch {
                status = .failed
            }
        }
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>, direct: Bool) async {
        if case .unverified(let transaction, _) = result, direct {
            awaitingVerification = transaction.id
            status = .unverified
            return
        }
        guard case .verified(let transaction) = result,
              transaction.productID == Self.id, transaction.productType == .consumable else {
            if direct { status = .unverified }
            return
        }
        let recovered = status == .unverified && awaitingVerification == transaction.id
        if recovered { awaitingVerification = nil }
        if transaction.revocationDate != nil {
            if direct || status == .thanked || recovered { status = .ready }
        } else if direct || status == .pending || recovered {
            status = .thanked
        }
        // A tip grants no entitlement, so there is nothing else to deliver or revoke.
        await transaction.finish()
    }

    func dismissFeedback() {
        if status == .thanked || status == .failed { status = .ready }
    }
}

// Keep the entry point visible even when this storefront has no offer.
// Only a Product returned by StoreKit can supply a price or start a purchase.
struct CoffeeSupport: View {
    @EnvironmentObject private var coffee: CoffeeTip
    @Environment(\.purchase) private var purchase
    @Environment(\.scenePhase) private var phase
    @State private var offer: Product?
    @State private var loading = true
    @State private var refresh = 0
    @State private var allowed = true

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 22) {
                    CoffeeCup().padding(.bottom, 4)
                    VStack(spacing: 11) {
                        Text("Buy me a coffee")
                            .font(.sign(34)).tracking(-0.6).accessibilityAddTraits(.isHeader)
                        Text("A one-time tip helps me keep building Fieldpin. Every feature stays free.")
                            .font(.body).foregroundStyle(Color.quietInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    action
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 350)
                .padding(.horizontal, 28).padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Color.ink)
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle("Support Fieldpin").navigationBarTitleDisplayMode(.inline)
        .task(id: refresh) {
            loading = true
            let product = await CoffeeTip.product()
            guard !Task.isCancelled else { return }
            allowed = AppStore.canMakePayments
            offer = allowed ? product : nil
            loading = false
        }
        .onChange(of: phase) { _, phase in
            if phase == .active && coffee.status == .ready { refresh += 1 }
        }
        .onDisappear { coffee.dismissFeedback() }
    }

    @ViewBuilder private var action: some View {
        if coffee.status != .ready {
            feedback.accessibilityIdentifier("guide.coffee.status")
        } else if loading {
            ProgressView("Checking the App Store")
        } else if !allowed {
            Text("Purchases are turned off on this device.").foregroundStyle(Color.quietInk)
        } else if let offer {
            Button {
                coffee.buy(offer) { try await purchase($0) }
            } label: {
                Text("Tip \(offer.displayPrice)")
            }
            .buttonStyle(StrongAction())
            .accessibilityIdentifier("guide.coffee.purchase")
        } else {
            VStack(spacing: 5) {
                Text("The App Store can’t offer tips right now.")
                    .foregroundStyle(Color.quietInk).font(.subheadline)
                    .accessibilityIdentifier("guide.coffee.unavailable")
                Button("Check again") { refresh += 1 }
                    .buttonStyle(.borderless).font(.headline).tint(.pine)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("guide.coffee.retry")
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        switch coffee.status {
        case .ready: EmptyView()
        case .buying: ProgressView("Contacting the App Store")
        case .pending: Text("Your tip is pending approval.")
        case .thanked: Label("Thanks for supporting Fieldpin.", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
        case .unverified: Text("Couldn’t verify this tip. Check your App Store purchase history.")
        case .failed: Text("The App Store couldn’t complete your tip.")
        }
    }
}

private struct CoffeeCup: View {
    var body: some View {
        ZStack {
            Ellipse().fill(Color.ink.opacity(0.09)).frame(width: 157, height: 18).offset(y: 56)
            Circle().stroke(Color.photo, lineWidth: 13).frame(width: 44, height: 44).offset(x: 49, y: 11)
            UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 34,
                                   bottomTrailingRadius: 34, topTrailingRadius: 6)
                .fill(Color.photo).frame(width: 111, height: 84).offset(x: -9, y: 12)
            Ellipse().fill(Color.night).frame(width: 100, height: 11).offset(x: -9, y: -29)
            Image("FieldpinMark").resizable().scaledToFit().frame(width: 36, height: 36).offset(x: -9, y: 12)
            HStack(spacing: 12) {
                ForEach(0..<3) { index in
                    Path { path in
                        path.move(to: CGPoint(x: 5, y: 22))
                        path.addCurve(to: CGPoint(x: 5, y: 0),
                                      control1: CGPoint(x: -6, y: 12), control2: CGPoint(x: 16, y: 10))
                    }.stroke(Color.ink.opacity(0.6), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: 10, height: 22).offset(y: index == 1 ? -5 : 0)
                }
            }.offset(x: -9, y: -58)
        }.frame(width: 172, height: 158).accessibilityHidden(true)
    }
}
