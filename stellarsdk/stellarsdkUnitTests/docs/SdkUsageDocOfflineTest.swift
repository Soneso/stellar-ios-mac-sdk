//
//  SdkUsageDocOfflineTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sdk-usage.md that need no network.
//

import XCTest
import stellarsdk

class SdkUsageDocOfflineTest: XCTestCase {

    private let accountId = "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D"
    private let issuerAccountId = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    private let xlm = Asset(type: AssetType.ASSET_TYPE_NATIVE)!

    private var usdJson: String {
        #"{"credit_alphanum4":{"asset_code":"USD","issuer":"\#(issuerAccountId)"}}"#
    }

    /// docs/sdk-usage.md, "Payment Operations"
    func testBuildPayments() throws {
        try assertBody(of: try PaymentOperation(sourceAccountId: nil,
                                                destinationAccountId: accountId,
                                                asset: xlm,
                                                amount: 100),
                       #"{"payment":{"destination":"\#(accountId)","asset":"native","amount":"1000000000"}}"#)
        try assertBody(of: try PaymentOperation(sourceAccountId: nil,
                                                destinationAccountId: accountId,
                                                asset: try usd(),
                                                amount: 50.25),
                       #"{"payment":{"destination":"\#(accountId)","asset":\#(usdJson),"amount":"502500000"}}"#)
    }

    /// docs/sdk-usage.md, "Create Account" and "Merge Account"
    func testBuildCreateAndMergeAccount() throws {
        try assertBody(of: try CreateAccountOperation(sourceAccountId: nil,
                                                      destinationAccountId: accountId,
                                                      startBalance: 10),
                       #"{"create_account":{"destination":"\#(accountId)","starting_balance":"100000000"}}"#)
        try assertBody(of: try AccountMergeOperation(destinationAccountId: accountId, sourceAccountId: nil),
                       #"{"account_merge":"\#(accountId)"}"#)
        try assertBody(of: try AccountMergeOperation(destinationAccountId: accountId, sourceAccountId: issuerAccountId),
                       source: issuerAccountId,
                       #"{"account_merge":"\#(accountId)"}"#)
    }

    /// docs/sdk-usage.md, "Manage Data"
    func testBuildManageData() throws {
        try assertBody(of: ManageDataOperation(sourceAccountId: nil,
                                               name: "config",
                                               data: "production".data(using: .utf8)),
                       #"{"manage_data":{"data_name":"config","data_value":"70726f64756374696f6e"}}"#)
        try assertBody(of: ManageDataOperation(sourceAccountId: nil, name: "temp_key", data: nil),
                       #"{"manage_data":{"data_name":"temp_key","data_value":null}}"#)
    }

    /// docs/sdk-usage.md, "Set Options"
    func testBuildSetOptions() throws {
        try assertSetOptions(try SetOptionsOperation(sourceAccountId: nil, homeDomain: "example.com"),
                             ["home_domain": #""example.com""#])
        try assertSetOptions(try SetOptionsOperation(sourceAccountId: nil,
                                                     masterKeyWeight: 10,
                                                     lowThreshold: 10,
                                                     mediumThreshold: 20,
                                                     highThreshold: 30),
                             ["master_weight": "10", "low_threshold": "10", "med_threshold": "20", "high_threshold": "30"])
        try assertSetOptions(try SetOptionsOperation(sourceAccountId: nil, setFlags: 1 | 2), ["set_flags": "3"])
        try assertSetOptions(try SetOptionsOperation(sourceAccountId: nil, clearFlags: 2), ["clear_flags": "2"])
    }

    /// docs/sdk-usage.md, "Create Trustline" and "Remove Trustline"
    func testBuildTrustlines() throws {
        let usdAsset = try XCTUnwrap(ChangeTrustAsset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4,
                                                      code: "USD",
                                                      issuer: try KeyPair(accountId: issuerAccountId)))

        try assertBody(of: ChangeTrustOperation(sourceAccountId: nil, asset: usdAsset, limit: 10000),
                       #"{"change_trust":{"line":\#(usdJson),"limit":"100000000000"}}"#)
        try assertBody(of: ChangeTrustOperation(sourceAccountId: nil, asset: usdAsset),
                       #"{"change_trust":{"line":\#(usdJson),"limit":"\#(Int64.max)"}}"#)
        try assertBody(of: ChangeTrustOperation(sourceAccountId: nil, asset: usdAsset, limit: 0),
                       #"{"change_trust":{"line":\#(usdJson),"limit":"0"}}"#)
    }

    /// docs/sdk-usage.md, "Authorize Trustline (Issuer Only)"
    func testBuildTrustlineAuthorization() throws {
        for (setFlags, clearFlags) in [(1, 0), (0, 1)] as [(UInt32, UInt32)] {
            try assertBody(of: SetTrustlineFlagsOperation(sourceAccountId: nil,
                                                          asset: try usd(),
                                                          trustorAccountId: accountId,
                                                          setFlags: setFlags,
                                                          clearFlags: clearFlags),
                           #"{"set_trust_line_flags":{"trustor":"\#(accountId)","asset":\#(usdJson),"#
                            + #""clear_flags":\#(clearFlags),"set_flags":\#(setFlags)}}"#)
        }
    }

    /// docs/sdk-usage.md, "Create Claimable Balance"
    func testBuildCreateClaimableBalance() throws {
        let claimant1 = Claimant(destination: accountId, predicate: Claimant.predicateUnconditional())
        let claimant2 = Claimant(destination: issuerAccountId,
                                 predicate: Claimant.predicateBeforeAbsoluteTime(unixEpoch: 1800000000))

        try assertBody(of: CreateClaimableBalanceOperation(asset: xlm, amount: 100, claimants: [claimant1, claimant2]),
                       #"{"create_claimable_balance":{"asset":"native","amount":"1000000000","claimants":["#
                        + #"{"claimant_type_v0":{"destination":"\#(accountId)","predicate":"unconditional"}},"#
                        + #"{"claimant_type_v0":{"destination":"\#(issuerAccountId)","#
                        + #""predicate":{"before_absolute_time":"1800000000"}}}]}}"#)
    }

    /// docs/sdk-usage.md, "Predicates"
    func testCombinePredicates() throws {
        let anytime = Claimant.predicateUnconditional()
        let before = Claimant.predicateBeforeAbsoluteTime(unixEpoch: 1800000000)
        let withinOneHour = Claimant.predicateBeforeRelativeTime(seconds: 3600)
        let afterOneDay = Claimant.predicateNot(predicate: Claimant.predicateBeforeRelativeTime(seconds: 86400))
        let timeWindow = Claimant.predicateAnd(left: afterOneDay,
                                               right: Claimant.predicateBeforeRelativeTime(seconds: 86400 * 30))
        let eitherCondition = Claimant.predicateOr(left: anytime, right: before)

        XCTAssertEqual(try withinOneHour.toXdrJson(), #"{"before_relative_time":"3600"}"#)
        XCTAssertEqual(try afterOneDay.toXdrJson(), #"{"not":{"before_relative_time":"86400"}}"#)
        XCTAssertEqual(try timeWindow.toXdrJson(),
                       #"{"and":[{"not":{"before_relative_time":"86400"}},{"before_relative_time":"2592000"}]}"#)
        XCTAssertEqual(try eitherCondition.toXdrJson(),
                       #"{"or":["unconditional",{"before_absolute_time":"1800000000"}]}"#)
    }

    /// docs/sdk-usage.md, "Pool Share Trustline" and "Pool Share Assets"
    func testBuildPoolShareTrustline() throws {
        let poolShareAsset = try XCTUnwrap(try ChangeTrustAsset(assetA: xlm, assetB: try usd()))

        try assertBody(of: ChangeTrustOperation(sourceAccountId: nil, asset: poolShareAsset),
                       #"{"change_trust":{"line":{"pool_share":{"liquidity_pool_constant_product":"#
                        + #"{"asset_a":"native","asset_b":\#(usdJson),"fee":30}}},"limit":"\#(Int64.max)"}}"#)
        XCTAssertThrowsError(try ChangeTrustAsset(assetA: try usd(), assetB: xlm)) { error in
            guard case StellarSDKError.invalidArgument = error else { return XCTFail("\(error)") }
        }
    }

    /// docs/sdk-usage.md, "Deposit Liquidity" and "Withdraw Liquidity"
    func testBuildLiquidityPoolDepositAndWithdrawal() throws {
        let poolId = String(repeating: "0b", count: 32)
        let poolStrKey = "LAFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQXFAD"

        try assertBody(of: LiquidityPoolDepositOperation(sourceAccountId: nil,
                                                         liquidityPoolId: poolId,
                                                         maxAmountA: 1000,
                                                         maxAmountB: 500,
                                                         minPrice: Price(numerator: 19, denominator: 10),
                                                         maxPrice: Price(numerator: 21, denominator: 10)),
                       #"{"liquidity_pool_deposit":{"liquidity_pool_id":"\#(poolStrKey)","#
                        + #""max_amount_a":"10000000000","max_amount_b":"5000000000","#
                        + #""min_price":{"n":19,"d":10},"max_price":{"n":21,"d":10}}}"#)
        try assertBody(of: LiquidityPoolWithdrawOperation(sourceAccountId: nil,
                                                          liquidityPoolId: poolId,
                                                          amount: 100,
                                                          minAmountA: 180,
                                                          minAmountB: 90),
                       #"{"liquidity_pool_withdraw":{"liquidity_pool_id":"\#(poolStrKey)","amount":"1000000000","#
                        + #""min_amount_a":"1800000000","min_amount_b":"900000000"}}"#)
    }

    /// docs/sdk-usage.md, "Revoke Sponsorship"
    func testBuildRevokeSponsorship() throws {
        let accountKey = try RevokeSponsorshipOperation.revokeAccountSponsorshipLedgerKey(accountId: accountId)
        let trustlineKey = try RevokeSponsorshipOperation.revokeTrustlineSponsorshipLedgerKey(accountId: accountId,
                                                                                              asset: try usd())
        let dataKey = try RevokeSponsorshipOperation.revokeDataSponsorshipLedgerKey(accountId: accountId,
                                                                                    dataName: "data_key")

        try assertBody(of: RevokeSponsorshipOperation(ledgerKey: accountKey),
                       #"{"revoke_sponsorship":{"ledger_entry":{"account":{"account_id":"\#(accountId)"}}}}"#)
        try assertBody(of: RevokeSponsorshipOperation(ledgerKey: trustlineKey),
                       #"{"revoke_sponsorship":{"ledger_entry":{"trustline":"#
                        + #"{"account_id":"\#(accountId)","asset":\#(usdJson)}}}}"#)
        try assertBody(of: RevokeSponsorshipOperation(ledgerKey: dataKey),
                       #"{"revoke_sponsorship":{"ledger_entry":{"data":"#
                        + #"{"account_id":"\#(accountId)","data_name":"data_key"}}}}"#)
    }

    /// docs/sdk-usage.md, "Native XLM", "Credit Assets", "Auto-Detect Code Length" and "Canonical Form",
    /// docs/getting-started.md, "Assets"
    func testConvertAssetsToAndFromCanonicalForm() throws {
        let myToken = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM12,
                                          code: "MYTOKEN",
                                          issuer: try KeyPair(accountId: issuerAccountId)))
        let assets = [(xlm, "native"), (try usd(), "USD:\(issuerAccountId)"), (myToken, "MYTOKEN:\(issuerAccountId)")]

        for (asset, canonicalForm) in assets {
            XCTAssertEqual(asset.toCanonicalForm(), canonicalForm)
            let parsed = try XCTUnwrap(Asset(canonicalForm: canonicalForm))
            XCTAssertEqual(parsed.type, asset.type)
            XCTAssertEqual(parsed.toCanonicalForm(), canonicalForm)
        }
        XCTAssertNil(Asset(canonicalForm: "USD"))
    }

    // MARK: - Helpers

    private func usd() throws -> Asset {
        try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4,
                            code: "USD",
                            issuer: try KeyPair(accountId: issuerAccountId)))
    }

    /// Checks the operation that goes into the transaction, in its JSON form of SEP-51.
    private func assertBody(of operation: stellarsdk.Operation, source: String? = nil, _ body: String,
                            file: StaticString = #filePath, line: UInt = #line) throws {
        let sourceJson = source.map { "\"\($0)\"" } ?? "null"
        XCTAssertEqual(try operation.toXDR().toXdrJson(), #"{"source_account":\#(sourceJson),"body":\#(body)}"#,
                       file: file, line: line)
    }

    /// Checks that `operation` sets the options in `values`, given in JSON, and no other option.
    private func assertSetOptions(_ operation: SetOptionsOperation, _ values: [String: String],
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let options = ["inflation_dest", "clear_flags", "set_flags", "master_weight", "low_threshold",
                       "med_threshold", "high_threshold", "home_domain", "signer"]
        let fields = options.map { "\"\($0)\":\(values[$0] ?? "null")" }.joined(separator: ",")
        try assertBody(of: operation, #"{"set_options":{\#(fields)}}"#, file: file, line: line)
    }
}
