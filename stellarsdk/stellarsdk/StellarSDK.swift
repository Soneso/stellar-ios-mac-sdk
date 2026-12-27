//
//  StellarSDK.swift
//  stellarsdk
//
//  Created by Razvan Chelemen on 29/01/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// The main entry point for interacting with the Stellar network via the Horizon API.
///
/// StellarSDK provides access to all Horizon API services including accounts, transactions,
/// operations, payments, assets, and more. Create an instance configured for your target
/// network (public, testnet, or futurenet) or connect to a custom Horizon server.
///
/// The SDK uses the Horizon REST API to query network state and submit transactions. Each
/// instance maintains a connection to a single Horizon server and provides access to
/// specialized service objects for different resource types.
///
/// Example:
/// ```swift
/// // Connect to testnet (default)
/// let sdk = StellarSDK()
///
/// // Connect to public network
/// let publicSdk = StellarSDK.publicNet()
///
/// // Connect to futurenet
/// let futureSdk = StellarSDK.futureNet()
///
/// // Connect to custom Horizon URL
/// let customSdk = StellarSDK(withHorizonUrl: "https://custom-horizon.example.com")
///
/// // Query account information
/// let response = await sdk.accounts.getAccountDetails(accountId: "GACCOUNT...")
/// switch response {
/// case .success(let account):
///     print("Balances: \(account.balances)")
/// case .failure(let error):
///     print("Error: \(error)")
/// }
///
/// // Stream payment events, which arrive as long as the app holds the stream
/// final class PaymentsModel {
///     private let sdk = StellarSDK()
///     private var paymentStream: OperationsStreamItem?
///
///     // Call when the screen appears
///     func start() {
///         let stream = sdk.payments.stream(for: .paymentsForAccount(account: "GACCOUNT...", cursor: nil))
///         stream.onReceive { response in
///             if case .response(_, let payment) = response {
///                 print("Payment received: \(payment)")
///             }
///         }
///         paymentStream = stream
///     }
///
///     // Call when the screen goes away
///     func stop() {
///         paymentStream?.closeStream()
///         paymentStream = nil
///     }
/// }
/// ```
///
/// See also:
/// - [Network] for network passphrase configuration
/// - [Stellar developer docs](https://developers.stellar.org)
/// - Individual service classes for specific operations
public final class StellarSDK: Sendable {
    
    /// Default Horizon URL for Stellar's public network.
    public static let publicNetUrl = "https://horizon.stellar.org"

    /// Default Horizon URL for Stellar's test network.
    public static let testNetUrl = "https://horizon-testnet.stellar.org"

    /// Default Horizon URL for Stellar's future network.
    public static let futureNetUrl = "https://horizon-futurenet.stellar.org"

    /// The Horizon server URL this SDK instance is connected to.
    public let horizonURL: String

    /// Service for querying and managing account information.
    public let accounts: AccountService

    /// Service for querying asset information and statistics.
    public let assets: AssetsService

    /// Service for querying network fee statistics.
    public let feeStats: FeeStatsService

    /// Service for querying effects (results of operations).
    public let effects: EffectsService

    /// Service for checking Horizon server health status.
    public let health: HealthService

    /// Service for querying ledger information.
    public let ledgers: LedgersService

    /// Service for querying operations.
    public let operations: OperationsService

    /// Service for querying payments and payment paths.
    public let payments: PaymentsService

    /// Service for querying and submitting transactions.
    public let transactions: TransactionsService

    /// Service for querying individual trades.
    public let trades: TradesService

    /// Service for querying aggregated trade data (OHLC).
    public let tradeAggregations: TradeAggregationsService

    /// Service for querying offers on the decentralized exchange.
    public let offers: OffersService

    /// Service for querying orderbook data.
    public let orderbooks: OrderbookService

    /// Service for finding payment paths between assets.
    public let paymentPaths: PaymentPathsService

    /// Service for querying claimable balances.
    public let claimableBalances: ClaimableBalancesService

    /// Service for querying liquidity pools.
    public let liquidityPools: LiquidityPoolsService

    /// Creates a new SDK instance connected to the test network.
    ///
    /// This is the default initializer and connects to Stellar's test network
    /// at https://horizon-testnet.stellar.org.
    public init() {
        horizonURL = StellarSDK.testNetUrl

        accounts = AccountService(baseURL: horizonURL)
        assets = AssetsService(baseURL: horizonURL)
        feeStats = FeeStatsService(baseURL: horizonURL)
        effects = EffectsService(baseURL: horizonURL)
        health = HealthService(baseURL: horizonURL)
        ledgers = LedgersService(baseURL: horizonURL)
        operations = OperationsService(baseURL: horizonURL)
        payments = PaymentsService(baseURL: horizonURL)
        transactions = TransactionsService(baseURL: horizonURL)
        trades = TradesService(baseURL: horizonURL)
        tradeAggregations = TradeAggregationsService(baseURL: horizonURL)
        offers = OffersService(baseURL: horizonURL)
        orderbooks = OrderbookService(baseURL: horizonURL)
        paymentPaths = PaymentPathsService(baseURL: horizonURL)
        claimableBalances = ClaimableBalancesService(baseURL: horizonURL)
        liquidityPools = LiquidityPoolsService(baseURL: horizonURL)
    }

    /// Creates a new SDK instance connected to a custom Horizon server.
    ///
    /// Use this initializer when connecting to a custom Horizon server such as
    /// a private network or a local development instance.
    ///
    /// - Parameter horizonURL: The base URL of the Horizon server (e.g., "https://horizon.example.com")
    public init(withHorizonUrl horizonURL:String) {
        self.horizonURL = horizonURL

        accounts = AccountService(baseURL: horizonURL)
        assets = AssetsService(baseURL: horizonURL)
        feeStats = FeeStatsService(baseURL: horizonURL)
        effects = EffectsService(baseURL: horizonURL)
        health = HealthService(baseURL: horizonURL)
        ledgers = LedgersService(baseURL: horizonURL)
        operations = OperationsService(baseURL: horizonURL)
        payments = PaymentsService(baseURL: horizonURL)
        transactions = TransactionsService(baseURL: horizonURL)
        trades = TradesService(baseURL: horizonURL)
        tradeAggregations = TradeAggregationsService(baseURL: horizonURL)
        offers = OffersService(baseURL: horizonURL)
        orderbooks = OrderbookService(baseURL: horizonURL)
        paymentPaths = PaymentPathsService(baseURL: horizonURL)
        claimableBalances = ClaimableBalancesService(baseURL: horizonURL)
        liquidityPools = LiquidityPoolsService(baseURL: horizonURL)
    }

    /// Creates a new SDK instance connected to Stellar's public network.
    ///
    /// - Returns: An SDK instance configured for the public network at https://horizon.stellar.org
    public static func publicNet() -> StellarSDK {
        return StellarSDK(withHorizonUrl: StellarSDK.publicNetUrl)
    }

    /// Creates a new SDK instance connected to Stellar's test network.
    ///
    /// - Returns: An SDK instance configured for the test network at https://horizon-testnet.stellar.org
    public static func testNet() -> StellarSDK {
        return StellarSDK(withHorizonUrl: StellarSDK.testNetUrl)
    }

    /// Creates a new SDK instance connected to Stellar's future network.
    ///
    /// The future network is used for testing upcoming protocol changes before they
    /// are deployed to testnet or the public network.
    ///
    /// - Returns: An SDK instance configured for the future network at https://horizon-futurenet.stellar.org
    public static func futureNet() -> StellarSDK {
        return StellarSDK(withHorizonUrl: StellarSDK.futureNetUrl)
    }
}
