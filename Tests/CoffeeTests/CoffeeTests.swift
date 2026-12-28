import StoreKit
import SwiftUI
import UIKit
import CoreText
import StoreKitTest
import XCTest

@MainActor
final class CoffeeTests: XCTestCase {
    private func startSession() async throws -> SKTestSession {
        XCTAssertNil(Bundle.main.url(forResource: "Coffee", withExtension: "storekit"))
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Coffee", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        // Fail before requesting a product if the runtime cannot start StoreKit Testing.
        try await session.setSimulatedError(nil, forAPI: .purchase)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        guard session.disableDialogs else { throw TestError.noLocalSession }
        addTeardownBlock {
            session.clearTransactions()
            session.resetToDefaultState()
        }
        let application = try await AppTransaction.shared.payloadValue
        guard application.environment == .xcode else { throw TestError.noLocalSession }
        return session
    }

    private enum TestError: Error { case noLocalSession }

    private func product() async throws -> Product {
        let offer = await CoffeeTip.product()
        let product = try XCTUnwrap(offer)
        XCTAssertEqual(product.id, "com.bradleyseanf.fieldpin.coffee")
        XCTAssertEqual(product.type, .consumable)
        XCTAssertEqual(product.price, Decimal(string: "4.99"))
        XCTAssertFalse(product.displayPrice.isEmpty)
        return product
    }

    private func expect(_ tip: CoffeeTip, _ status: CoffeeTip.Status,
                        file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while tip.status != status && .now < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertEqual(tip.status, status, file: file, line: line)
    }

    func testCoffeeScreenWithLocalStorefront() async throws {
        let session = try await startSession()
        let item = try await product()
        let font = try XCTUnwrap(Bundle.main.url(forResource: "Gabarito", withExtension: "ttf"))
        CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let prior = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        let tip = CoffeeTip(transactions: nil)
        let screen = NavigationStack(path: .constant(["support"])) {
            Color.paper.navigationTitle("About Fieldpin")
                .navigationDestination(for: String.self) { _ in CoffeeSupport() }
        }.environmentObject(tip).tint(.pine)
        window.rootViewController = UIHostingController(rootView: screen)
        window.makeKeyAndVisible()
        defer { window.isHidden = true; prior?.makeKeyAndVisible() }
        // Let the actual support screen load the local product and settle.
        try await Task.sleep(for: .seconds(3))
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        let capture = renderer.image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: capture, quality: .original)
        attachment.name = "Coffee storefront"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(item.displayName, "Buy me a coffee")
        XCTAssertTrue(session.allTransactions().isEmpty)
        XCTAssertEqual(tip.status, .ready)
    }

    func testOnePurchaseForRepeatedTapsAndRefund() async throws {
        let session = try await startSession()
        let coffee = try await product()
        let local = try await session.buyProduct(identifier: coffee.id)
        // Use the actual local consumable, never Transaction.latest. A
        // finished consumable is not guaranteed to appear in that query.
        // A separate test covers StoreKit delivery via the live listener.
        XCTAssertEqual(local.productID, coffee.id)
        XCTAssertEqual(local.environment, .xcode)
        let tip = CoffeeTip(transactions: nil)
        tip.buy(coffee) { _ in .success(.verified(local)) }
        tip.buy(coffee) { _ in XCTFail("Duplicate purchase"); return .userCancelled }
        try await expect(tip, .thanked)
        XCTAssertEqual(session.allTransactions().count, 1)
        let purchase = try XCTUnwrap(session.allTransactions().first)
        XCTAssertEqual(purchase.productIdentifier, coffee.id)
        try session.refundTransaction(identifier: purchase.identifier)
        XCTAssertNotNil(session.allTransactions().first?.cancelDate)
        tip.dismissFeedback()
        XCTAssertEqual(tip.status, .ready)
    }

    func testCancellationAndFailure() async throws {
        let session = try await startSession()
        let tip = CoffeeTip()
        let coffee = try await product()
        // A session with dialogs disabled has no Cancel button. Return StoreKit’s
        // cancellation result at the same boundary as the SwiftUI purchase action.
        tip.buy(coffee) { _ in .userCancelled }
        try await expect(tip, .ready)
        tip.buy(coffee) { _ in throw StoreKitError.unknown }
        try await expect(tip, .failed)
        XCTAssertTrue(session.allTransactions().isEmpty)
        tip.dismissFeedback()
        XCTAssertEqual(tip.status, .ready)
    }

    func testApprovalAfterDismissingAbout() async throws {
        let session = try await startSession()
        let tip = CoffeeTip()
        let coffee = try await product()
        tip.buy(coffee) { _ in .pending }
        try await expect(tip, .pending)
        tip.dismissFeedback()
        tip.buy(coffee) { _ in XCTFail("Purchase while pending"); return .userCancelled }
        // Complete the deferred transaction from outside the app. Only the
        // running Transaction.updates listener can acknowledge it.
        try await session.buyProduct(identifier: coffee.id)
        try await expect(tip, .thanked)
        XCTAssertEqual(session.allTransactions().count, 1)
    }

    func testUnavailableOfferAndRecovery() async throws {
        let session = try await startSession()
        try await session.setSimulatedError(.generic(.unknown), forAPI: .loadProducts)
        let unavailable = await CoffeeTip.product()
        XCTAssertNil(unavailable)
        try await session.setSimulatedError(nil, forAPI: .loadProducts)
        _ = try await product()
        XCTAssertTrue(session.allTransactions().isEmpty)
    }

    func testUnverifiedPurchaseDoesNotThankOrRetry() async throws {
        let session = try await startSession()
        let coffee = try await product()
        let local = try await session.buyProduct(identifier: coffee.id)
        // The local fixture is valid. Isolate the injected verification
        // failure from its separate genuine StoreKit update.
        let tip = CoffeeTip(transactions: nil)
        tip.buy(coffee) { _ in .success(.unverified(local, .invalidDeviceVerification)) }
        try await expect(tip, .unverified)
        tip.dismissFeedback()
        tip.buy(coffee) { _ in XCTFail("Retry after failed verification"); return .userCancelled }
        XCTAssertEqual(tip.status, .unverified)
    }
}
