//
//  Operation.swift
//  stellarsdk
//
//  Created by Rogobete Christian on 16.02.18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Base class for all Stellar operations.
///
/// Operations are the building blocks of Stellar transactions. Each operation represents a
/// specific action on the Stellar network such as sending payments, creating accounts, or
/// managing offers. Operations are grouped into transactions and submitted to the network.
///
/// You should never instantiate this class directly. Instead, use one of its subclasses that
/// represent specific operation types. Each operation can optionally specify a source account
/// that differs from the transaction's source account.
///
/// Common operation types:
/// - PaymentOperation: Send assets between accounts
/// - CreateAccountOperation: Create and fund new accounts
/// - ChangeTrustOperation: Establish trustlines for assets
/// - ManageSellOfferOperation: Create or modify sell offers
/// - ManageBuyOfferOperation: Create or modify buy offers
/// - SetOptionsOperation: Configure account settings
/// - And many more...
///
/// Operation-level source accounts:
/// When an operation specifies a source account, that account will be used as the source for
/// that specific operation instead of the transaction's source account. This is useful for
/// multi-signature transactions or channel accounts.
///
/// Example:
/// ```swift
/// // Payment operation using transaction source account
/// let payment1 = try PaymentOperation(
///     sourceAccountId: nil,
///     destinationAccountId: "GDEST...",
///     asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
///     amount: 100.0
/// )
///
/// // Payment operation using different source account
/// let payment2 = try PaymentOperation(
///     sourceAccountId: "GSOURCE...",
///     destinationAccountId: "GDEST...",
///     asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
///     amount: 50.0
/// )
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
public class Operation: @unchecked Sendable {
    /// The source account for this operation. If nil, uses the transaction's source account.
    public let sourceAccountId:String? //"G..." or "M..."

    /// The XDR representation of the source account (supports muxed accounts).
    public let sourceAccountXdr: MuxedAccountXDR?

    /// Creates a new operation object.
    ///
    /// - Parameter sourceAccountId: Optional source account for this operation. If provided, must be a valid
    ///   account ID (G-address or M-address). If nil or invalid, the transaction's source account will be used.
    public init(sourceAccountId:String?) {

        if let saId = sourceAccountId, let mux = try? saId.decodeMuxedAccount() {
            self.sourceAccountId = saId
            self.sourceAccountXdr = mux
        } else {
            self.sourceAccountId = nil
            self.sourceAccountXdr = nil
        }
    }
    
    /// Generates Operation XDR object.
    public func toXDR() throws -> OperationXDR {
        return try OperationXDR(sourceAccount: self.sourceAccountXdr, body: getOperationBodyXDR())
    }
    
    /// Creates a new Operation object from the given OperationXDR object.
    ///
    /// - Parameter operationXDR: the OperationXDR object to be used for creating the new Operation object.
    ///
    /// - Returns the created Operation object
    ///
    /// - Throws: `StellarSDKError.invalidArgument` if a change-trust liquidity pool share has two native assets
    ///   or assets in the wrong protocol order; `StellarSDKError.xdrDecodingError` if an asset code is empty,
    ///   too short for its type, or not valid UTF-8.
    ///
    public static func fromXDR(operationXDR:OperationXDR) throws -> Operation {
        var mSourceAccountId: String?
        if let mux = operationXDR.sourceAccount {
            mSourceAccountId = mux.accountId
        }
        switch operationXDR.body {
        case .createAccountOp(let account):
            return CreateAccountOperation(fromXDR: account, sourceAccountId: mSourceAccountId)
        case .paymentOp(let payment):
            return try PaymentOperation(validatingXDR: payment, sourceAccountId: mSourceAccountId)
        case .pathPaymentStrictReceiveOp(let pathPaymentStrictReceive):
            return try PathPaymentStrictReceiveOperation(validatingXDR: pathPaymentStrictReceive, sourceAccountId: mSourceAccountId)
        case .pathPaymentStrictSendOp(let pathPaymentStrictSend):
            return try PathPaymentStrictSendOperation(validatingXDR: pathPaymentStrictSend, sourceAccountId: mSourceAccountId)
        case .manageSellOfferOp(let manageOffer):
            return try ManageSellOfferOperation(validatingXDR: manageOffer, sourceAccountId: mSourceAccountId)
        case .manageBuyOfferOp(let manageOffer):
            return try ManageBuyOfferOperation(validatingXDR: manageOffer, sourceAccountId: mSourceAccountId)
        case .createPassiveSellOfferOp(let passiveOffer):
            return try CreatePassiveSellOfferOperation(validatingXDR: passiveOffer, sourceAccountId: mSourceAccountId)
        case .setOptionsOp(let setOptions):
            return SetOptionsOperation(fromXDR: setOptions, sourceAccountId: mSourceAccountId)
        case .changeTrustOp(let changeTrust):
            return try ChangeTrustOperation(fromXDR: changeTrust, sourceAccountId: mSourceAccountId)
        case .allowTrustOp(let allowTrust):
            return AllowTrustOperation(fromXDR: allowTrust, sourceAccountId: mSourceAccountId)
        case .accountMerge(let destination):
            return try AccountMergeOperation(destinationAccountId: destination.accountId, sourceAccountId: mSourceAccountId)
        case .inflation:
            return InflationOperation(sourceAccountId: mSourceAccountId)
        case .manageDataOp(let manageData):
            return ManageDataOperation(fromXDR: manageData, sourceAccountId: mSourceAccountId)
        case .bumpSequenceOp(let bumpSequenceData):
            return BumpSequenceOperation(fromXDR: bumpSequenceData, sourceAccountId: mSourceAccountId)
        case .createClaimableBalanceOp(let data):
            return try CreateClaimableBalanceOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        case .claimClaimableBalanceOp(let data):
            return try ClaimClaimableBalanceOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        case .beginSponsoringFutureReservesOp(let data):
            return try BeginSponsoringFutureReservesOperation(fromXDR: data, sponsoringAccountId: mSourceAccountId)
        case .endSponsoringFutureReserves:
            return EndSponsoringFutureReservesOperation(sponsoredAccountId: mSourceAccountId)
        case .revokeSponsorshipOp(let data):
            return try RevokeSponsorshipOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        case .clawbackOp(let data):
            return try ClawbackOperation(validatingXDR: data, sourceAccountId: mSourceAccountId)
        case .clawbackClaimableBalanceOp(let data):
            return try ClawbackClaimableBalanceOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        case .setTrustLineFlagsOp(let data):
            return try SetTrustlineFlagsOperation(validatingXDR: data, sourceAccountId: mSourceAccountId)
        case .liquidityPoolDepositOp(let data):
            return LiquidityPoolDepositOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        case .liquidityPoolWithdrawOp(let data):
            return LiquidityPoolWithdrawOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        case .invokeHostFunctionOp(let data):
            return try InvokeHostFunctionOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        case .extendFootprintTTLOp(let data):
            return ExtendFootprintTTLOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        case .restoreFootprintOp(let data):
            return RestoreFootprintOperation(fromXDR: data, sourceAccountId: mSourceAccountId)
        }
    }

    /// Encodes the operation to a base64-encoded XDR string for serialization or transmission.
    public func toXDRBase64() throws -> String {
        let xdr = try toXDR()
        return try Data(XDREncoder.encode(xdr)).base64EncodedString()
    }
    
    func getOperationBodyXDR() throws -> OperationBodyXDR {
        throw StellarSDKError.invalidArgument(message: "Method must be overridden by subclass")
    }
    
    static func toXDRAmount(amount:Decimal) throws -> Int64 {
        guard amount >= 0 else {
            throw StellarSDKError.invalidArgument(message: "Amount must be non-negative, got: \(amount)")
        }
        let multiplied = amount * Decimal(StellarProtocolConstants.stroopsPerXlm)
        let maxStroops = Decimal(Int64.max)
        guard multiplied <= maxStroops else {
            throw StellarSDKError.invalidArgument(message: "Amount too large, exceeds Int64 range: \(amount)")
        }
        let decimalNumber = NSDecimalNumber(decimal: multiplied)
        let handler = NSDecimalNumberHandler(roundingMode: NSDecimalNumber.RoundingMode.bankers, scale: 0, raiseOnExactness: false, raiseOnOverflow: true, raiseOnUnderflow: false, raiseOnDivideByZero: false)
        let rounded = decimalNumber.rounding(accordingToBehavior: handler)

        return rounded.int64Value
    }

    /// Converts a decimal amount string to stroops (1 XLM = 10,000,000 stroops).
    ///
    /// Parses `amount` as a `Decimal`, then delegates to `toXDRAmount(amount: Decimal)` for
    /// the actual conversion. The `Decimal` overload applies non-negative and Int64-range
    /// guards, and rounds using bankers rounding (rounds half to even).
    ///
    /// - Parameter amount: Amount in XLM as a decimal string (e.g. `"100"` or `"0.5"`).
    /// - Returns: Amount in stroops as `Int64`.
    /// - Throws: `StellarSDKError.invalidArgument` when the string cannot be parsed as a
    ///           valid decimal number, or when the parsed value is out of the allowed range.
    static func toXDRAmount(amount: String) throws -> Int64 {
        guard let decimal = Decimal(string: amount) else {
            throw StellarSDKError.invalidArgument(
                message: "Invalid amount string — cannot parse as a decimal number: \(amount)"
            )
        }
        return try toXDRAmount(amount: decimal)
    }

    static func fromXDRAmount(_ xdrAmount:Int64) -> Decimal {
        var decimal = Decimal(xdrAmount)
        decimal = decimal / Decimal(StellarProtocolConstants.stroopsPerXlm)

        return decimal
    }
}
