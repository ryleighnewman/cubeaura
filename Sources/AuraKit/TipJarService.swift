import Foundation
import StoreKit

/// Apple-compliant tip jar for CubeAura, built on StoreKit 2.
///
/// CubeAura is a free community tool for the AirCube. Nothing in the app is ever
/// locked behind a purchase; tips are an entirely optional way to fund CubeAura's
/// own continued development. This is distinct from any other app: these
/// products live under the app's own bundle id (`CubeAura.tip.*`) and the
/// money supports CubeAura specifically.
///
/// Two product families are supported:
///  * **Consumable** one-time tips, buyable any number of times.
///  * **Auto-renewable** monthly tips (a single "CubeAura Support" group) for people
///    who'd rather support development each month. Cancellation is handled by
///    the system.
///
/// Every product id below must exist in App Store Connect exactly as written.
@MainActor
@Observable
public final class TipJarService {
    public static let shared = TipJarService()

    /// One-time consumable tip ids (suggested $0.99 / $2.99 / $4.99 / $9.99).
    /// Namespaced under the app's bundle id (CubeAura); create these exact ids in
    /// App Store Connect.
    static let consumableProductIDs: [String] = [
        "CubeAura.tip.small",
        "CubeAura.tip.medium",
        // `CubeAura.tip.large` was deleted in App Store Connect and Apple never
        // lets a deleted product id be reused, so this tier is now `.larger`.
        // The monthly sub below is a separate id and stays `.large.monthly`.
        "CubeAura.tip.larger",
        "CubeAura.tip.generous"
    ]

    /// Monthly auto-renewable tip ids, all in the "CubeAura Support" group.
    static let subscriptionProductIDs: [String] = [
        "CubeAura.tip.small.monthly",
        "CubeAura.tip.medium.monthly",
        "CubeAura.tip.large.monthly",
        "CubeAura.tip.generous.monthly"
    ]

    public private(set) var consumableProducts: [Product] = []
    public private(set) var subscriptionProducts: [Product] = []
    public private(set) var isLoading = false
    public private(set) var lastError: String?
    public private(set) var totalTipsCount: Int = 0
    public private(set) var activeSubscription: Product?
    /// The product id currently mid-purchase, so the matching row can spin.
    public var purchaseInProgress: String?

    private var transactionListener: Task<Void, Never>?

    private init() {
        loadTipCount()
        transactionListener = listenForTransactions()
    }

    // The shared instance lives for the lifetime of the app, so the transaction
    // listener is intentionally never cancelled (no deinit needed).

    // MARK: - Loading

    /// Fetch product metadata from the App Store so prices are localized and
    /// current. Called when the tip jar appears.
    public func loadProducts() async {
        guard !isLoading else { return }
        isLoading = true
        lastError = nil
        let allIDs = Self.consumableProductIDs + Self.subscriptionProductIDs
        do {
            let fetched = try await Product.products(for: allIDs)
            consumableProducts = fetched.filter { $0.type == .consumable }.sorted { $0.price < $1.price }
            subscriptionProducts = fetched.filter { $0.type == .autoRenewable }.sorted { $0.price < $1.price }
        } catch {
            // Swallow load failures: the UI shows a friendly empty state rather
            // than an alarming error banner. (Common in unsigned local builds
            // where no StoreKit configuration is attached.)
            NSLog("TipJarService: product load failed: \(error.localizedDescription)")
        }
        await refreshActiveSubscription()
        isLoading = false
    }

    // MARK: - Purchase

    /// The distinguishable results of a purchase attempt, so a pending
    /// (Ask to Buy) tip can be acknowledged instead of looking like a no-op.
    public enum PurchaseOutcome: Sendable { case completed, cancelled, pending }

    /// Begin the purchase flow; throws on a verification failure.
    @discardableResult
    public func purchase(_ product: Product) async throws -> PurchaseOutcome {
        purchaseInProgress = product.id
        defer { purchaseInProgress = nil }
        let result = try await product.purchase()
        switch result {
        case .success(let verification):
            let transaction = try checkVerified(verification)
            await transaction.finish()
            // Only one-time tips bump the counter; the listener handles renewals
            // and would double-count if this did too.
            if transaction.productType != .autoRenewable { incrementTipCount() }
            await refreshActiveSubscription()
            return .completed
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            return .cancelled
        }
    }

    /// Re-sync entitlements so a previously-active monthly tip on this Apple ID
    /// is re-detected after a reinstall.
    public func restorePurchases() async {
        do {
            lastError = nil   // clear any stale failure so success doesn't show it
            try await AppStore.sync()
            await refreshActiveSubscription()
        } catch {
            lastError = "Could not restore purchases: \(error.localizedDescription)"
        }
    }

    // MARK: - Subscription state

    private func refreshActiveSubscription() async {
        var found: Product?
        var entitledID: String?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  transaction.productType == .autoRenewable else { continue }
            entitledID = transaction.productID
            if let match = subscriptionProducts.first(where: { $0.id == transaction.productID }) {
                found = match
                break
            }
        }
        if found == nil, let entitledID {
            found = try? await Product.products(for: [entitledID]).first
        }
        activeSubscription = found
    }

    // MARK: - Transaction listener

    /// Persistent task that catches purchases approved out of band (Ask to Buy,
    /// renewals). Renewals are deliberately not counted as new tips.
    private func listenForTransactions() -> Task<Void, Never> {
        Task.detached { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    if transaction.productType != .autoRenewable {
                        await MainActor.run { self.incrementTipCount() }
                    }
                    await self.refreshActiveSubscription()
                }
            }
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let safe): return safe
        case .unverified: throw TipJarError.unverifiedTransaction
        }
    }

    // MARK: - Local tip counter

    private static let tipCountKey = "Aura.tipCount"

    private func loadTipCount() {
        totalTipsCount = UserDefaults.standard.integer(forKey: Self.tipCountKey)
    }

    private func incrementTipCount() {
        totalTipsCount += 1
        UserDefaults.standard.set(totalTipsCount, forKey: Self.tipCountKey)
    }
}

public enum TipJarError: LocalizedError {
    case unverifiedTransaction
    public var errorDescription: String? {
        switch self {
        case .unverifiedTransaction:
            return "The App Store returned an unverified transaction. The tip was not processed."
        }
    }
}
