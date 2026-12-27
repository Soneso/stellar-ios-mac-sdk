//
//  AmmTestCase.swift
//  stellarsdkIntegrationTests
//
//  Created by Christian Rogobete on 10.09.21.
//  Copyright © 2021 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class AmmTestCase: XCTestCase {

    /// A new pool without reserves. Its owner holds 1000 of each issued asset and the only
    /// trustline for the pool shares.
    private struct EmptyPool {
        let owner: KeyPair
        let ownerAccount: AccountResponse
        /// The ID in the hexadecimal form Horizon uses.
        let id: String
        /// The ID in the "L..." form.
        let strKey: String
        /// The transaction that created the pool with the trustline for its shares.
        let creation: TransactionResponse
    }

    /// Creates the pool of the two assets, of which `assetA` comes first in the order of the
    /// network. Each issued asset has the key pair of a new issuer.
    private func makeEmptyPool(assetA: ChangeTrustAsset, assetB: ChangeTrustAsset) async throws -> EmptyPool {
        let owner = try KeyPair.generateRandomKeyPair()
        let issuers = [assetA, assetB].compactMap(\.issuer)
        try await withThrowingTaskGroup(of: Void.self) { funding in
            for accountId in ([owner] + issuers).map(\.accountId) {
                funding.addTask {
                    try await fundTestAccountAndAwaitVisibility(accountId: accountId, horizon: sdk)
                }
            }
            try await funding.waitForAll()
        }

        var distribution: [stellarsdk.Operation] = []
        for asset in [assetA, assetB] {
            if let issuer = asset.issuer {
                distribution.append(ChangeTrustOperation(sourceAccountId: owner.accountId, asset: asset))
                distribution.append(try PaymentOperation(sourceAccountId: issuer.accountId, destinationAccountId: owner.accountId, asset: asset, amount: 1000))
            }
        }
        let ownerAccount = try await sdk.accounts.getAccountDetails(accountId: owner.accountId).get()
        _ = try await sdk.submit(distribution, source: ownerAccount, signers: [owner] + issuers)

        let poolShare = try XCTUnwrap(ChangeTrustAsset(assetA: assetA, assetB: assetB))
        let creation = try await sdk.submit([ChangeTrustOperation(sourceAccountId: owner.accountId, asset: poolShare, limit: 5000)], source: ownerAccount, signers: [owner])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: creation.transactionHash).get()
        }
        let pools = try await sdk.liquidityPools.getLiquidityPools(reserveAssetA: assetA, reserveAssetB: assetB).get()
        XCTAssertEqual(pools.records.count, 1)
        let id = try XCTUnwrap(pools.records.first).poolId
        XCTAssertEqual(poolShare.toCanonicalForm(), id + ":lp")
        return EmptyPool(owner: owner, ownerAccount: ownerAccount, id: id, strKey: try id.encodeLiquidityPoolIdHex(), creation: creation)
    }

    /// Deposits 1000 of both assets and waits until Horizon serves the reserves.
    private func fill(_ pool: EmptyPool) async throws {
        let price = Price(numerator: 1, denominator: 1)
        let deposit = try await sdk.submit([
            LiquidityPoolDepositOperation(sourceAccountId: pool.owner.accountId, liquidityPoolId: pool.strKey, maxAmountA: 1000, maxAmountB: 1000, minPrice: price, maxPrice: price)
        ], source: pool.ownerAccount, signers: [pool.owner])
        _ = try await readIngested(marker: (\.lastModifiedLedger, atLeast: deposit.ledger)) {
            try await sdk.liquidityPools.getLiquidityPool(poolId: pool.id).get()
        }
    }

    /// Each reserve as its asset and its amount.
    private func text(_ reserves: [ReserveResponse]) throws -> [String] {
        return try reserves.map { "\(try XCTUnwrap($0.asset).toCanonicalForm()) \($0.amount)" }
    }

    func testDepositAndWithdraw() async throws {
        let cool = try XCTUnwrap(ChangeTrustAsset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "COOL", issuer: try KeyPair.generateRandomKeyPair()))
        let soneso = try XCTUnwrap(ChangeTrustAsset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM12, code: "SONESO", issuer: try KeyPair.generateRandomKeyPair()))
        let pool = try await makeEmptyPool(assetA: cool, assetB: soneso)
        let ownerId = pool.owner.accountId
        func amounts(_ coolAmount: String, _ sonesoAmount: String) -> [String] {
            return ["\(cool.toCanonicalForm()) \(coolAmount)", "\(soneso.toCanonicalForm()) \(sonesoAmount)"]
        }

        let price = Price(numerator: 1, denominator: 4)
        let deposit = LiquidityPoolDepositOperation(sourceAccountId: ownerId, liquidityPoolId: pool.strKey, maxAmountA: 100, maxAmountB: 400, minPrice: price, maxPrice: price)
        let withdrawal = LiquidityPoolWithdrawOperation(sourceAccountId: ownerId, liquidityPoolId: pool.strKey, amount: 50, minAmountA: 20, minAmountB: 80)
        let effectStream = sdk.effects.stream(for: .effectsForLiquidityPool(liquidityPool: pool.strKey, cursor: "now"))
        let operationStream = sdk.operations.stream(for: .operationsForLiquidityPool(liquidityPoolId: pool.strKey, cursor: "now"))
        var submitted: [TransactionResponse] = []
        try await withStream(effectStream.onReceive, close: effectStream.closeStream) { effects in
            try await effects.waitForOpen()
            try await withStream(operationStream.onReceive, close: operationStream.closeStream) { operations in
                try await operations.waitForOpen()
                let depositTransaction = try await sdk.submit([deposit], source: pool.ownerAccount, signers: [pool.owner])
                let effect = try await effects.next()
                let deposited = try XCTUnwrap(effect as? LiquidityPoolDepositedEffectResponse)
                XCTAssertEqual(deposited.liquidityPool.poolId, pool.id)
                XCTAssertEqual(deposited.sharesReceived, "200.0000000")
                let depositOperation = try await operations.next()
                XCTAssertEqual(depositOperation.transactionHash, depositTransaction.transactionHash)

                let withdrawalTransaction = try await sdk.submit([withdrawal], source: pool.ownerAccount, signers: [pool.owner])
                let withdrawalOperation = try await operations.next()
                let withdrawn = try XCTUnwrap(withdrawalOperation as? LiquidityPoolWithdrawOperationResponse)
                XCTAssertEqual(withdrawn.transactionHash, withdrawalTransaction.transactionHash)
                XCTAssertEqual(withdrawn.liquidityPoolId, pool.id)
                XCTAssertEqual(withdrawn.shares, "50.0000000")
                submitted = [depositTransaction, withdrawalTransaction]
            }
        }

        let lastLedger = try XCTUnwrap(submitted.last).ledger
        let byId = try await readIngested(marker: (\.lastModifiedLedger, atLeast: lastLedger)) {
            try await sdk.liquidityPools.getLiquidityPool(poolId: pool.id).get()
        }
        let byStrKey = try await sdk.liquidityPools.getLiquidityPool(poolId: pool.strKey).get()
        for details in [byId, byStrKey] {
            XCTAssertEqual(details.poolId, pool.id)
            XCTAssertEqual(details.type, "constant_product")
            XCTAssertEqual(details.fee, 30)
            XCTAssertEqual(details.totalTrustlines, "1")
            // The first deposit gives the root of the product, 200 shares for 100 and 400. The
            // withdrawal of 50 shares takes a quarter of both reserves.
            XCTAssertEqual(details.totalShares, "150.0000000")
            XCTAssertEqual(try text(details.reserves), amounts("75.0000000", "300.0000000"))
            XCTAssertEqual(details.lastModifiedLedger, lastLedger)
        }
        let byReserves = try await sdk.liquidityPools.getLiquidityPools(reserveAssetA: cool, reserveAssetB: soneso).get()
        XCTAssertEqual(byReserves.records.map(\.poolId), [pool.id])
        let byAccount = try await sdk.liquidityPools.getLiquidityPools(account: ownerId).get()
        XCTAssertEqual(byAccount.records.map(\.poolId), [pool.id])
        let owner = try await sdk.accounts.getAccountDetails(accountId: ownerId).get()
        let shares = try XCTUnwrap(owner.balances.first { $0.assetType == AssetTypeAsString.POOL_SHARE })
        XCTAssertEqual(shares.liquidityPoolId, pool.id)
        XCTAssertEqual(shares.balance, "150.0000000")

        let transactions = try await sdk.transactions.getTransactions(forLiquidityPool: pool.strKey, order: .ascending).get()
        XCTAssertEqual(transactions.records.map(\.transactionHash), ([pool.creation] + submitted).map(\.transactionHash))

        let operations = try await sdk.operations.getOperations(forLiquidityPool: pool.strKey, order: .ascending).get().records
        XCTAssertEqual(operations.map(\.operationTypeString), ["change_trust", "liquidity_pool_deposit", "liquidity_pool_withdraw"])
        let trust = try XCTUnwrap(operations.first as? ChangeTrustOperationResponse)
        XCTAssertEqual(trust.trustor, ownerId)
        XCTAssertEqual(trust.assetType, AssetTypeAsString.POOL_SHARE)
        XCTAssertEqual(trust.liquidityPoolId, pool.id)
        XCTAssertEqual(trust.limit, "5000.0000000")
        let depositResponse = try XCTUnwrap(operations.dropFirst().first as? LiquidityPoolDepostOperationResponse)
        XCTAssertEqual(depositResponse.liquidityPoolId, pool.id)
        XCTAssertEqual(try text(depositResponse.reservesMax), amounts("100.0000000", "400.0000000"))
        XCTAssertEqual(try text(depositResponse.reservesDeposited), amounts("100.0000000", "400.0000000"))
        for (limit, fraction) in [(depositResponse.minPrice, depositResponse.minPriceR), (depositResponse.maxPrice, depositResponse.maxPriceR)] {
            XCTAssertEqual(limit, "0.2500000")
            XCTAssertEqual("\(fraction.n)/\(fraction.d)", "1/4")
        }
        XCTAssertEqual(depositResponse.sharesReceived, "200.0000000")
        let withdrawalResponse = try XCTUnwrap(operations.last as? LiquidityPoolWithdrawOperationResponse)
        XCTAssertEqual(withdrawalResponse.liquidityPoolId, pool.id)
        XCTAssertEqual(try text(withdrawalResponse.reservesMin), amounts("20.0000000", "80.0000000"))
        XCTAssertEqual(try text(withdrawalResponse.reservesReceived), amounts("25.0000000", "100.0000000"))
        XCTAssertEqual(withdrawalResponse.shares, "50.0000000")

        let effects = try await sdk.effects.getEffects(forLiquidityPool: pool.strKey, order: .ascending).get().records
        XCTAssertEqual(effects.map(\.effectTypeString), ["trustline_created", "liquidity_pool_created", "liquidity_pool_deposited", "liquidity_pool_withdrew"])
        let trustlineCreated = try XCTUnwrap(effects.first as? TrustlineCreatedEffectResponse)
        XCTAssertEqual(trustlineCreated.liquidityPoolId, pool.id)
        let created = try XCTUnwrap(effects.dropFirst().first as? LiquidityPoolCreatedEffectResponse)
        XCTAssertEqual(created.liquidityPool.poolId, pool.id)
        XCTAssertEqual(try text(created.liquidityPool.reserves), amounts("0.0000000", "0.0000000"))
        let deposited = try XCTUnwrap(effects.dropFirst(2).first as? LiquidityPoolDepositedEffectResponse)
        XCTAssertEqual(try text(deposited.reservesDeposited), amounts("100.0000000", "400.0000000"))
        XCTAssertEqual(deposited.sharesReceived, "200.0000000")
        let withdrew = try XCTUnwrap(effects.last as? LiquidityPoolWithdrewEffectResponse)
        XCTAssertEqual(try text(withdrew.reservesReceived), amounts("25.0000000", "100.0000000"))
        XCTAssertEqual(withdrew.sharesRedeemed, "50.0000000")
    }

    /// One side of a trade. The side of a pool has no account, the side of an account no pool.
    private struct TradeSide: Equatable {
        let account: String?
        let poolId: String?
        let assetType: String
        let assetCode: String?
        let assetIssuer: String?
        let amount: String
    }

    func testTradeThroughPool() async throws {
        let native = try XCTUnwrap(ChangeTrustAsset(type: AssetType.ASSET_TYPE_NATIVE))
        let cool = try XCTUnwrap(ChangeTrustAsset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "COOL", issuer: try KeyPair.generateRandomKeyPair()))
        let pool = try await makeEmptyPool(assetA: native, assetB: cool)
        try await fill(pool)

        let ownerId = pool.owner.accountId
        let payment = try PathPaymentStrictSendOperation(sourceAccountId: ownerId, sendAsset: native, sendMax: 10, destinationAccountId: ownerId, destAsset: cool, destAmount: 9, path: [])
        let stream = sdk.liquidityPools.streamTrades(forPoolId: pool.strKey)
        var streamed: [TradeResponse] = []
        var submitted: TransactionResponse?
        try await withStream(stream.onReceive, close: stream.closeStream) { trades in
            try await trades.waitForOpen()
            submitted = try await sdk.submit([payment], source: pool.ownerAccount, signers: [pool.owner])
            streamed.append(try await trades.next())
        }
        let transaction = try XCTUnwrap(submitted)
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: transaction.transactionHash).get()
        }

        // CAP-38 with a fee of 30 basis points, in stroops:
        // floor(9970 * 10^10 * 10^8 / (10^4 * 10^10 + 9970 * 10^8)) = 98715803
        let paidByPool = "9.8715803"
        let paidByOwner = "10.0000000"
        // The trades of an operation are counted from 0 on.
        let tradeId = "\(try transaction.firstOperationId())-0"
        let ofPool = try await sdk.liquidityPools.getLiquidityPoolTrades(poolId: pool.id).get().records
        let byFilter = try await sdk.trades.getTrades(forLiquidityPool: pool.strKey).get().records
        for trades in [streamed, ofPool, byFilter] {
            XCTAssertEqual(trades.count, 1)
            let trade = try XCTUnwrap(trades.first)
            XCTAssertEqual(trade.id, tradeId)
            XCTAssertEqual(trade.tradeType, "liquidity_pool")
            XCTAssertEqual(trade.liquidityPoolFeeBp, 30)
            let base = TradeSide(account: trade.baseAccount,
                                 poolId: trade.baseLiquidityPoolId,
                                 assetType: trade.baseAssetType,
                                 assetCode: trade.baseAssetCode,
                                 assetIssuer: trade.baseAssetIssuer,
                                 amount: trade.baseAmount)
            let counter = TradeSide(account: trade.counterAccount,
                                    poolId: trade.counterLiquidityPoolId,
                                    assetType: trade.counterAssetType,
                                    assetCode: trade.counterAssetCode,
                                    assetIssuer: trade.counterAssetIssuer,
                                    amount: trade.counterAmount)
            // Horizon decides which side is the base. The pool is always the seller.
            let (seller, buyer) = trade.baseIsSeller ? (base, counter) : (counter, base)
            XCTAssertEqual(seller, TradeSide(account: nil,
                                             poolId: pool.id,
                                             assetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                             assetCode: "COOL",
                                             assetIssuer: cool.issuer?.accountId,
                                             amount: paidByPool))
            XCTAssertEqual(buyer, TradeSide(account: ownerId,
                                            poolId: nil,
                                            assetType: AssetTypeAsString.NATIVE,
                                            assetCode: nil,
                                            assetIssuer: nil,
                                            amount: paidByOwner))
        }

        let effects = try await sdk.effects.getEffects(forTransaction: transaction.transactionHash).get()
        let tradeEffects = effects.records.compactMap { $0 as? LiquidityPoolTradeEffectResponse }
        XCTAssertEqual(tradeEffects.count, 1)
        let tradeEffect = try XCTUnwrap(tradeEffects.first)
        XCTAssertEqual(tradeEffect.liquidityPool.poolId, pool.id)
        XCTAssertEqual(try text([tradeEffect.sold]), ["\(cool.toCanonicalForm()) \(paidByPool)"])
        XCTAssertEqual(try text([tradeEffect.bought]), ["native \(paidByOwner)"])
    }

    func testPagesOfPools() async throws {
        let (owner, issuer) = try await sdk.twoFundedKeyPairs()
        let native = try XCTUnwrap(ChangeTrustAsset(type: AssetType.ASSET_TYPE_NATIVE))
        let cool = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "COOL:" + issuer.accountId))
        let soneso = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "SONESO:" + issuer.accountId))
        let poolShares = try [(native, cool), (native, soneso), (cool, soneso)].map { assetA, assetB in
            try XCTUnwrap(ChangeTrustAsset(assetA: assetA, assetB: assetB))
        }
        let ownerAccount = try await sdk.accounts.getAccountDetails(accountId: owner.accountId).get()
        let creation = try await sdk.submit(([cool, soneso] + poolShares).map {
            ChangeTrustOperation(sourceAccountId: owner.accountId, asset: $0)
        }, source: ownerAccount, signers: [owner])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: creation.transactionHash).get()
        }

        // Horizon orders pools by their ID.
        let poolIds = poolShares.map { String($0.toCanonicalForm().dropLast(":lp".count)) }.sorted()
        let first = try await sdk.liquidityPools.getLiquidityPools(account: owner.accountId, limit: 1).get()
        XCTAssertEqual(first.records.map(\.poolId), [poolIds[0]])
        let second = try await first.getNextPage().get()
        XCTAssertEqual(second.records.map(\.poolId), [poolIds[1]])
        let third = try await second.getNextPage().get()
        XCTAssertEqual(third.records.map(\.poolId), [poolIds[2]])
        let previous = try await third.getPreviousPage().get()
        XCTAssertEqual(previous.records.map(\.poolId), [poolIds[1]])
    }

    func testPagesOfPoolTrades() async throws {
        let native = try XCTUnwrap(ChangeTrustAsset(type: AssetType.ASSET_TYPE_NATIVE))
        let cool = try XCTUnwrap(ChangeTrustAsset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "COOL", issuer: try KeyPair.generateRandomKeyPair()))
        let pool = try await makeEmptyPool(assetA: native, assetB: cool)
        try await fill(pool)

        let ownerId = pool.owner.accountId
        let payment = try PathPaymentStrictSendOperation(sourceAccountId: ownerId, sendAsset: native, sendMax: 10, destinationAccountId: ownerId, destAsset: cool, destAmount: 9, path: [])
        let transaction = try await sdk.submit([payment, payment, payment], source: pool.ownerAccount, signers: [pool.owner])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: transaction.transactionHash).get()
        }

        // The operations of a transaction have consecutive IDs, and each payment makes one trade.
        let firstOperationId = try XCTUnwrap(Int64(try transaction.firstOperationId()))
        let tradeIds = (firstOperationId..<firstOperationId + 3).map { "\($0)-0" }
        let first = try await sdk.liquidityPools.getLiquidityPoolTrades(poolId: pool.strKey, limit: 1).get()
        XCTAssertEqual(first.records.map(\.id), [tradeIds[0]])
        let second = try await first.getNextPage().get()
        XCTAssertEqual(second.records.map(\.id), [tradeIds[1]])
        let third = try await second.getNextPage().get()
        XCTAssertEqual(third.records.map(\.id), [tradeIds[2]])
        let previous = try await third.getPreviousPage().get()
        XCTAssertEqual(previous.records.map(\.id), [tradeIds[1]])
        let firstByHexId = try await sdk.liquidityPools.getLiquidityPoolTrades(poolId: pool.id, limit: 1).get()
        XCTAssertEqual(firstByHexId.records.map(\.id), [tradeIds[0]])
    }
}
