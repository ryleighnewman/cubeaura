import SwiftUI
import StoreKit
import AppKit

/// The tip jar, shown as a sheet from Settings. Tips are processed entirely by
/// StoreKit (no external payment links anywhere), so the app stays compliant
/// with App Store guideline 3.1.1. One-time or monthly, both optional.
public struct TipJarView: View {
    @State private var service = TipJarService.shared
    @State private var showingThanks = false
    @State private var recurring = false
    @State private var isRestoring = false
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss

    public init() {}

    /// macOS hands subscription management off to the App Store.
    private static let manageSubscriptionsURL =
        URL(string: "macappstore://apps.apple.com/account/subscriptions")!

    public var body: some View {
        VStack(spacing: 16) {
            header
            recurringToggle
            if service.isLoading {
                ProgressView("Loading tip options…").padding(.vertical, 40)
            } else if displayedProducts.isEmpty {
                emptyState
            } else {
                productList
            }
            if recurring { subscriptionDisclosure }
            Divider()
            footer
        }
        .frame(width: 460)
        .padding(20)
        .auraSheetGlass()
        .task { await service.loadProducts() }
        .alert("Thank you!", isPresented: $showingThanks) {
            Button("You're welcome", role: .cancel) {}
        } message: {
            Text("Your support means a lot. CubeAura will keep getting better because of it.")
        }
        .alert("Donate", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: "heart.fill")
                .font(.system(size: 34))
                .foregroundStyle(.pink.opacity(0.85))
            Text("Support CubeAura")
                .font(.title2.weight(.semibold))
            Text("\(Copy.independenceNote) \(Copy.tipFundingNote)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Recurring toggle

    private var recurringToggle: some View {
        Toggle(isOn: $recurring) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Make this recurring monthly")
                Text(recurring
                     ? "Charges automatically each month until cancelled."
                     : "Switch on to support monthly instead of one time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
    }

    // MARK: - Products

    private var displayedProducts: [Product] {
        recurring ? service.subscriptionProducts : service.consumableProducts
    }

    private var productList: some View {
        VStack(spacing: 10) {
            ForEach(displayedProducts, id: \.id) { productRow($0) }
        }
    }

    @ViewBuilder
    private func productRow(_ product: Product) -> some View {
        Button {
            Task { await tip(product) }
        } label: {
            HStack(spacing: 12) {
                tierIcon(for: product.id).font(.title3).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.displayName).foregroundStyle(.primary)
                    Text(product.description).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if service.purchaseInProgress == product.id {
                    ProgressView().scaleEffect(0.7).frame(width: 90, alignment: .trailing)
                } else {
                    Text(priceLabel(for: product))
                        .font(.body.monospacedDigit()).frame(width: 90, alignment: .trailing)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(service.purchaseInProgress != nil)
    }

    private func priceLabel(for product: Product) -> String {
        product.type == .autoRenewable ? "\(product.displayPrice)/mo" : product.displayPrice
    }

    @ViewBuilder
    private func tierIcon(for productID: String) -> some View {
        if productID.contains(".small") {
            Image(systemName: "cup.and.saucer.fill").foregroundStyle(.brown.opacity(0.85))
        } else if productID.contains(".medium") {
            Image(systemName: "takeoutbag.and.cup.and.straw.fill").foregroundStyle(.orange.opacity(0.85))
        } else if productID.contains(".large") {
            Image(systemName: "fork.knife").foregroundStyle(.purple.opacity(0.85))
        } else {
            Image(systemName: "gift.fill").foregroundStyle(.pink.opacity(0.85))
        }
    }

    private var subscriptionDisclosure: some View {
        Text("Subscription auto-renews monthly at the listed price until cancelled in your App Store account. Payment is charged to your Apple ID at confirmation of purchase.")
            .font(.caption2).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Footer

    /// Terms of Use + Privacy Policy links. Required in-app for the
    /// auto-renewable subscription (App Store guideline 3.1.2); always shown so
    /// they're reachable no matter which tip type is selected.
    private var legalLinks: some View {
        HStack(spacing: 6) {
            Link("Terms of Use", destination: Copy.termsOfUseURL)
            Text("·").foregroundStyle(.tertiary)
            Link("Privacy Policy", destination: Copy.privacyPolicyURL)
            Spacer()
        }
        .font(.caption2)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            legalLinks
            if service.totalTipsCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "hands.sparkles.fill").foregroundStyle(.yellow.opacity(0.85))
                    Text("You've tipped \(service.totalTipsCount) time\(service.totalTipsCount == 1 ? "" : "s"). Thank you.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                HStack {
                    Text("Payments are processed securely by Apple.")
                        .font(.caption).foregroundStyle(.tertiary)
                    Spacer()
                }
            }
            HStack(spacing: 8) {
                Button {
                    Task { await restore() }
                } label: {
                    if isRestoring { ProgressView().scaleEffect(0.6) } else { Text("Restore Purchases") }
                }
                .auraGlassButton()
                .disabled(isRestoring)
                if service.activeSubscription != nil {
                    Button("Manage Subscription") {
                        NSWorkspace.shared.open(Self.manageSubscriptionsURL)
                    }
                    .auraGlassButton()
                }
                Spacer()
                Button("Close") { dismiss() }
                    .auraGlassButton()
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var emptyState: some View {
        // If the store loaded one-time tips but not subscriptions, the recurring
        // tab is just missing its products - say that, rather than implying the
        // whole tip jar needs a different build.
        let subsMissingButConsumablesPresent = recurring && !service.consumableProducts.isEmpty
        return VStack(spacing: 8) {
            Image(systemName: "heart.circle").font(.title).foregroundStyle(.secondary)
            Text(subsMissingButConsumablesPresent ? "Monthly tips aren't available right now"
                                                   : "Tips are temporarily unavailable")
                .font(.subheadline)
            Text(subsMissingButConsumablesPresent
                 ? "You can still leave a one-time tip - switch off \"recurring monthly\" above."
                 : "This needs the Mac App Store build. Please try again from a released copy of CubeAura.")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("Retry") { Task { await service.loadProducts() } }
                .auraGlassButton().controlSize(.small).padding(.top, 4)
        }
        .padding(.vertical, 30)
    }

    // MARK: - Actions

    private func tip(_ product: Product) async {
        do {
            switch try await service.purchase(product) {
            case .completed: showingThanks = true
            case .pending: notice = "Your tip is pending approval and will complete once it's approved."
            case .cancelled: break
            }
        } catch {
            await service.loadProducts()
            notice = "The tip didn't go through: \(error.localizedDescription)"
        }
    }

    private func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        await service.restorePurchases()
        notice = service.lastError
            ?? (service.activeSubscription != nil ? "Your monthly support was restored." : "No previous purchases to restore.")
    }
}
