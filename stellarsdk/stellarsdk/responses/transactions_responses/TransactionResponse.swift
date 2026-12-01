//
//  TransactionResponse.swift
//  stellarsdk
//
//  Created by Razvan Chelemen on 08/02/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Represents a transaction on the Stellar network with all its details and metadata.
///
/// Contains complete transaction information including operations, fees, signatures, source account,
/// and XDR-encoded transaction data. Returned when querying transaction details or lists from Horizon.
///
/// A transaction is a collection of operations that are atomically applied to the ledger.
/// If any operation fails, the entire transaction fails and no changes are made.
///
/// Example usage:
/// ```swift
/// let sdk = StellarSDK()
///
/// let response = await sdk.transactions.getTransactionDetails(transactionHash: "abc123...")
/// switch response {
/// case .success(let tx):
///     print("Transaction Hash: \(tx.transactionHash)")
///     print("Source Account: \(tx.sourceAccount)")
///     print("Fee Charged: \(tx.feeCharged) stroops")
///     print("Operations: \(tx.operationCount)")
///     print("Ledger: \(tx.ledger)")
///
///     print("Memo: \(tx.memo)")
///
///     // Check if fee bump transaction
///     if let feeBump = tx.feeBumpTransactionResponse {
///         print("Fee Bump Hash: \(feeBump.transactionHash)")
///     }
/// case .failure(let error):
///     print("Error: \(error)")
/// }
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - TransactionsService for querying transactions
public struct TransactionResponse: Decodable, Sendable {

    /// Navigation links related to this transaction (self, account, ledger, operations, effects, precedes, succeeds).
    public let links:TransactionLinksResponse

    /// Unique identifier for this transaction in Horizon's database.
    public let id:String

    /// Paging token for cursor-based pagination.
    public let pagingToken:String

    /// Hex-encoded SHA-256 hash of the transaction's XDR-encoded form. This is the transaction ID.
    public let transactionHash:String

    /// Ledger sequence number in which this transaction was included and applied.
    public let ledger:Int

    /// Timestamp when this transaction was included in the ledger (ISO 8601).
    public let createdAt:Date

    /// Account ID (public key) that originated this transaction.
    public let sourceAccount:String

    /// Multiplexed account address if the source account uses muxed accounts. Nil otherwise.
    public let sourceAccountMuxed:String?

    /// Muxed source account ID. Nil when omitted by Horizon, including for ID zero.
    public let sourceAccountMuxedId:String?

    /// Sequence number of the source account when this transaction was submitted.
    public let sourceAccountSequence:String

    /// Maximum fee (in stroops) the source account was willing to pay for this transaction.
    public let maxFee:String

    /// Actual fee (in stroops) charged for this transaction. May be less than maxFee.
    public let feeCharged:String

    /// Account that paid the transaction fee. Usually same as source account unless fee bump was used.
    public let feeAccount:String

    /// Multiplexed account address if the fee account uses muxed accounts. Nil otherwise.
    public let feeAccountMuxed:String?

    /// Muxed account ID component if the fee account uses muxed accounts. Nil otherwise.
    public let feeAccountMuxedId:String?

    /// Number of operations contained in this transaction.
    public let operationCount:Int

    /// Type of memo attached to this transaction: "none", "text", "id", "hash", or "return".
    public let memoType:String

    /// Parsed memo object, including `Memo.none` for memo type "none".
    ///
    /// A text memo is read from `memoBytes` when Horizon sends them, as display text: bytes that
    /// are not valid UTF-8 read as U+FFFD replacement characters. `memoBytes` and the memo of
    /// `transactionEnvelope` hold the exact bytes.
    public let memo:Memo

    /// The bytes of a text memo, from Horizon's `memo_bytes`. Nil for the other memo types and when
    /// Horizon does not send the field.
    public let memoBytes:Data?

    /// Array of base64-encoded signatures (decorated signatures) for this transaction.
    public let signatures:[String]

    /// Complete transaction envelope containing the transaction and all signatures (XDR decoded).
    public let transactionEnvelope: TransactionEnvelopeXDR

    /// Result of transaction execution indicating success or specific error codes (XDR decoded).
    public let transactionResult: TransactionResultXDR

    /// Metadata about ledger state changes caused by this transaction (XDR decoded). Nil if not available.
    public let transactionMeta: TransactionMetaXDR?

    /// Metadata about ledger changes from paying the transaction fee (XDR decoded). The changes may be empty.
    public let feeMeta: LedgerEntryChangesXDR

    /// Details about the fee bump transaction if this transaction was wrapped in a fee bump. Nil otherwise.
    public let feeBumpTransactionResponse:FeeBumpTransactionResponse?

    /// Details about the inner transaction if this response is for a fee bump transaction. Nil otherwise.
    public let innerTransactionResponse:InnerTransactionResponse?

    /// Preconditions that must be met for this transaction to be valid (time bounds, ledger bounds, etc.). Nil if none.
    public let preconditions:TransactionPreconditionsResponse?
    
    /// Whether the transaction succeeded, sent by Horizon for queried transactions and synchronous submissions.
    public let successful:Bool

    private enum CodingKeys: String, CodingKey {
        case successful
        case links = "_links"
        case id
        case pagingToken = "paging_token"
        case transactionHash = "hash"
        case ledger
        case createdAt = "created_at"
        case sourceAccount = "source_account"
        case sourceAccountMuxed = "account_muxed"
        case legacySourceAccountMuxed = "source_account_muxed"
        case sourceAccountMuxedId = "account_muxed_id"
        case legacySourceAccountMuxedId = "source_account_muxed_id"
        case sourceAccountSequence = "source_account_sequence"
        case maxFee = "max_fee"
        case feeCharged = "fee_charged"
        case feeAccount = "fee_account"
        case feeAccountMuxed = "fee_account_muxed"
        case feeAccountMuxedId = "fee_account_muxed_id"
        case operationCount = "operation_count"
        case memoType = "memo_type"
        case memo = "memo"
        case memoBytes = "memo_bytes"
        case signatures
        case envelopeXDR = "envelope_xdr"
        case transactionResult = "result_xdr"
        case transactionMeta = "result_meta_xdr"
        case feeMeta = "fee_meta_xdr"
        case feeBumpTransaction = "fee_bump_transaction"
        case innerTransaction = "inner_transaction"
        case preconditions = "preconditions"
    }
    
    /// Decodes the fields supplied by Horizon.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        successful = try values.decode(Bool.self, forKey: .successful)
        links = try values.decode(TransactionLinksResponse.self, forKey: .links)
        id = try values.decode(String.self, forKey: .id)
        pagingToken = try values.decode(String.self, forKey: .pagingToken)
        transactionHash = try values.decode(String.self, forKey: .transactionHash)
        ledger = try values.decode(Int.self, forKey: .ledger)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        sourceAccount = try values.decode(String.self, forKey: .sourceAccount)
        sourceAccountMuxed = try values.decodeIfPresent(String.self, forKey: values.contains(.sourceAccountMuxed) ? .sourceAccountMuxed : .legacySourceAccountMuxed)
        sourceAccountMuxedId = try values.decodeIfPresent(String.self, forKey: values.contains(.sourceAccountMuxedId) ? .sourceAccountMuxedId : .legacySourceAccountMuxedId)
        sourceAccountSequence = try values.decode(String.self, forKey: .sourceAccountSequence)
        feeAccount = try values.decode(String.self, forKey: .feeAccount)
        feeAccountMuxed = try values.decodeIfPresent(String.self, forKey: .feeAccountMuxed)
        feeAccountMuxedId = try values.decodeIfPresent(String.self, forKey: .feeAccountMuxedId)
        maxFee = try Self.decodeFee(from: values, forKey: .maxFee)
        feeCharged = try Self.decodeFee(from: values, forKey: .feeCharged)
        operationCount = try values.decode(Int.self, forKey: .operationCount)
        memoType = try values.decode(String.self, forKey: .memoType)

        // The Memo initializers used below never return nil; invalid text or hash lengths throw.
        switch memoType {
        case "none":
            memoBytes = nil
            memo = .none
        case "text":
            // memo_bytes preserves bytes that Horizon's display string may replace or remove.
            if values.contains(.memoBytes) {
                let encodedBytes = try Self.decodeMemoString(from: values, forKey: .memoBytes)
                guard let bytes = Data(base64Encoded: encodedBytes) else {
                    throw HorizonRequestError.parsingResponseFailed(message: "Invalid base64 in memo_bytes")
                }
                memoBytes = bytes
                memo = Memo(memoXDR: .text(bytes))!
            } else {
                memoBytes = nil
                let text = values.contains(.memo) ? try Self.decodeMemoString(from: values, forKey: .memo) : ""
                do {
                    memo = try Memo(text: text)!
                } catch {
                    throw HorizonRequestError.parsingResponseFailed(message: "Invalid text in memo: \(error)")
                }
            }
        case "id":
            memoBytes = nil
            let text = try Self.decodeMemoString(from: values, forKey: .memo)
            guard let id = UInt64(text) else {
                throw HorizonRequestError.parsingResponseFailed(message: "Invalid UInt64 in memo")
            }
            memo = .id(id)
        case "hash", "return":
            memoBytes = nil
            let text = try Self.decodeMemoString(from: values, forKey: .memo)
            guard let bytes = Data(base64Encoded: text) else {
                throw HorizonRequestError.parsingResponseFailed(message: "Invalid base64 in memo")
            }
            do {
                memo = try (memoType == "hash" ? Memo(hash: bytes) : Memo(returnHash: bytes))!
            } catch {
                throw HorizonRequestError.parsingResponseFailed(message: "Invalid \(memoType) in memo: \(error)")
            }
        default:
            throw StellarSDKError.decodingError(message: "Unknown memo type.")
        }

        signatures = try values.decode([String].self, forKey: .signatures)

        let encodedEnvelope = try values.decode(String.self, forKey: .envelopeXDR)
        guard let data = Data(base64Encoded: encodedEnvelope) else {
            throw HorizonRequestError.parsingResponseFailed(message: "Invalid base64 in envelope_xdr")
        }
        transactionEnvelope = try XDRDecoder.decode(TransactionEnvelopeXDR.self, data:data)

        let encodedResult = try values.decode(String.self, forKey: .transactionResult)
        guard let resultData = Data(base64Encoded: encodedResult) else {
            throw HorizonRequestError.parsingResponseFailed(message: "Invalid base64 in result_xdr")
        }
        transactionResult = try XDRDecoder.decode(TransactionResultXDR.self, data:resultData)

        let encodedMeta = try values.decodeIfPresent(String.self, forKey: .transactionMeta)
        if let eMeta = encodedMeta, let metaData = Data(base64Encoded: eMeta) {
            transactionMeta = try? XDRDecoder.decode(TransactionMetaXDR.self, data:metaData)
        } else {
            transactionMeta = nil
        }

        let encodedFeeMeta = try values.decode(String.self, forKey: .feeMeta)
        guard let feeMetaData = Data(base64Encoded: encodedFeeMeta) else {
            throw HorizonRequestError.parsingResponseFailed(message: "Invalid base64 in fee_meta")
        }
        feeMeta = try XDRDecoder.decode(LedgerEntryChangesXDR.self, data: feeMetaData)

        feeBumpTransactionResponse = try values.decodeIfPresent(FeeBumpTransactionResponse.self, forKey: .feeBumpTransaction)
        innerTransactionResponse = try values.decodeIfPresent(InnerTransactionResponse.self, forKey: .innerTransaction)
        preconditions = try values.decodeIfPresent(TransactionPreconditionsResponse.self, forKey: .preconditions)
    }

    private static func decodeFee(from values: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) throws -> String {
        do {
            return try values.decode(String.self, forKey: key)
        } catch DecodingError.typeMismatch {
            if let fee = try? values.decode(Int.self, forKey: key) {
                return String(fee)
            }
            throw HorizonRequestError.parsingResponseFailed(message: "Invalid string or integer in \(key.rawValue)")
        }
    }

    private static func decodeMemoString(from values: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) throws -> String {
        do {
            return try values.decode(String.self, forKey: key)
        } catch DecodingError.typeMismatch {
            throw HorizonRequestError.parsingResponseFailed(message: "Invalid string in \(key.rawValue)")
        }
    }

    /// The id of the claimable balance created by the operation at `operationIndex`, as a
    /// "B..." strkey.
    ///
    /// For a fee bump transaction the inner transaction's operation results are read.
    ///
    /// - Parameter operationIndex: the position of the CreateClaimableBalance operation
    /// within the transaction, 0 for the first
    /// - Returns: the created balance id, or nil when the transaction did not succeed, when
    /// no operation sits at the index, or when the operation there is not a
    /// CreateClaimableBalance
    public func getCreatedClaimableBalanceId(operationIndex: Int = 0) -> String? {
        let operationResults: [OperationResultXDR]
        switch transactionResult.result {
        case .success(let results):
            operationResults = results
        case .feeBumpInnerSuccess(let pair):
            guard case .success(let results) = pair.result.result else {
                return nil
            }
            operationResults = results
        default:
            return nil
        }

        guard operationResults.indices.contains(operationIndex),
              case .tr(let operationResult) = operationResults[operationIndex],
              case .createClaimableBalanceResult(let createResult) = operationResult,
              case .balanceID(let balanceId) = createResult else {
            return nil
        }
        return try? balanceId.claimableBalanceIdString.encodeClaimableBalanceIdHex()
    }
}
