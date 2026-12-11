import Foundation
import StoreKit

/// StoreKit 2 entitlement manager for SoundJester Pro synth engines & preset packs.
@MainActor
final class AuralisStore: ObservableObject {
    /// Flip to `true` once In-App Purchases are configured in App Store Connect.
    static let enforcePaywall = false

    static let proProductID = "com.timspinops.lidarsounds.pro"
    static let packProductID = "com.timspinops.lidarsounds.packs.cinematic"

    @Published var isProUnlocked: Bool = !AuralisStore.enforcePaywall
    @Published var products: [Product] = []
    @Published var statusMessage: String = "Beta — All Pro Engines Unlocked"

    func isEngineUnlocked(_ engine: SynthEngineType) -> Bool {
        !Self.enforcePaywall || isProUnlocked || engine == .analogSynth
    }

    func loadProducts() async {
        do {
            products = try await Product.products(for: [Self.proProductID, Self.packProductID])
            await refreshEntitlements()
        } catch {
            if Self.enforcePaywall {
                statusMessage = "Store unavailable"
            }
        }
    }

    func refreshEntitlements() async {
        var unlocked = !Self.enforcePaywall
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.proProductID || transaction.productID == Self.packProductID {
                unlocked = true
            }
        }
        isProUnlocked = unlocked
        statusMessage = unlocked
            ? (Self.enforcePaywall ? "SoundJester Pro Active" : "Beta — All Pro Engines Unlocked")
            : "Free Tier (Analog VA)"
    }

    func purchase(_ product: Product) async {
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                    await refreshEntitlements()
                }
            case .userCancelled, .pending:
                break
            @unknown default:
                break
            }
        } catch {
            statusMessage = "Purchase failed"
        }
    }

    func restorePurchases() async {
        try? await AppStore.sync()
        await refreshEntitlements()
    }
}
