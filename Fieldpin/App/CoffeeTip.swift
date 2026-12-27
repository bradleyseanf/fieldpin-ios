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

struct CoffeeTipSection: View {
    let product: Product
    @EnvironmentObject private var coffee: CoffeeTip
    @Environment(\.purchase) private var purchase

    var body: some View {
        Section {
            if coffee.status == .ready {
                Button {
                    coffee.buy(product) { try await purchase($0) }
                } label: {
                    LabeledContent {
                        Text(product.displayPrice).foregroundStyle(Color.pine)
                    } label: {
                        Label("Buy me a coffee", systemImage: "cup.and.saucer")
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("guide.coffee")
            } else {
                feedback.accessibilityIdentifier("guide.coffee.status")
            }
        } footer: {
            Text("An optional, one-time tip for Fieldpin. All features are free.").foregroundStyle(Color.quietInk)
        }
    }

    @ViewBuilder private var feedback: some View {
        switch coffee.status {
        case .ready: EmptyView()
        case .buying: ProgressView("Contacting the App Store")
        case .pending: Text("Your tip is pending approval.")
        case .thanked: Text("Thanks for supporting Fieldpin.")
        case .unverified: Text("Couldn’t verify this tip. Check your App Store purchase history.")
        case .failed: Text("The App Store couldn’t complete your tip.")
        }
    }
}
