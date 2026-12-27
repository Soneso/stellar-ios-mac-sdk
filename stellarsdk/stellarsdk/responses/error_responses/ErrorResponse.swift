//
//  ErrorResponse.swift
//  stellarsdk
//
//  Created by Rogobete Christian on 09.02.18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Represents an error response from the Horizon API.
///
/// When a request fails, Horizon returns an error response with details about what went wrong.
/// Error responses include HTTP status codes, error types, descriptions, and additional debugging
/// information in the extras field.
///
/// Common error types:
/// - 400 Bad Request: Invalid parameters or malformed request
/// - 404 Not Found: Resource doesn't exist
/// - 429 Rate Limit Exceeded: Too many requests
/// - 500 Internal Server Error: Server-side problem
///
/// Example usage:
/// ```swift
/// let response = await sdk.transactions.submitTransaction(transaction: tx)
/// switch response {
/// case .success(let result):
///     print("Success: \(result.transactionHash)")
/// case .destinationRequiresMemo(let accountId):
///     print("Destination \(accountId) requires a memo (SEP-29)")
/// case .failure(let error):
///     if case .badRequest(_, let horizonError) = error,
///        let errorResponse = horizonError {
///         print("Error: \(errorResponse.title)")
///         print("Detail: \(errorResponse.detail ?? errorResponse.title)")
///
///         // Check for transaction-specific errors
///         if let extras = errorResponse.extras,
///            let resultCodes = extras.resultCodes {
///             print("Transaction result: \(resultCodes.transaction)")
///             print("Operation results: \(resultCodes.operations ?? [])")
///         }
///     }
/// }
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - HorizonRequestError for error enum types
public class ErrorResponse: Decodable, @unchecked Sendable {

    /// URL identifier for the error type. Can be visited for more information.
    public let type:String

    /// Short human-readable summary of the error.
    public let title:String

    /// HTTP status code (400, 404, 429, 500, etc.).
    public let httpStatusCode:UInt

    /// Detailed description of the error and potential solutions. Nil when Horizon omits it, such as for HTTP 406.
    public let detail:String?

    /// Unique request ID for correlating with server logs. Useful for support requests.
    public let instance:String?

    /// Additional error context including transaction result codes and XDR data.
    public let extras:ErrorResponseExtras?
    
    // Properties to encode and decode
    private enum CodingKeys: String, CodingKey {
        case type
        case title
        case httpStatusCode = "status"
        case detail
        case instance
        case extras
    }
    
    /**
     Initializer - creates a new instance by decoding from the given decoder.
     
     - Parameter decoder: The decoder containing the data
     */
    public required init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        type = try values.decode(String.self, forKey: .type)
        title = try values.decode(String.self, forKey: .title)
        httpStatusCode = try values.decode(UInt.self, forKey: .httpStatusCode)
        detail = try values.decodeIfPresent(String.self, forKey: .detail)
        instance = try values.decodeIfPresent(String.self, forKey: .instance)
        extras = try values.decodeIfPresent(ErrorResponseExtras.self, forKey: .extras)
    }
}

/// Additional error information for Horizon request and transaction submission failures.
///
/// Contains request parameter diagnostics, XDR representations, and result codes from Stellar Core.
public final class ErrorResponseExtras: Decodable, Sendable {
    /// Base64-encoded XDR of the transaction envelope that failed.
    public let envelopeXdr: String?

    /// Base64-encoded XDR of the transaction result from Stellar Core.
    public let resultXdr: String?

    /// Parsed result codes indicating why the transaction or operations failed.
    public let resultCodes: ErrorResultCodes?

    /// Hash of the submitted transaction.
    public let txHash: String?

    /// The invalid parameter name when Horizon rejects a query field.
    public let invalidField: String?

    /// The diagnostic reason when Horizon rejects request parameters.
    public let reason: String?

    /// Base64 diagnostic event XDR values when a failed submission includes Soroban diagnostics.
    public let diagnosticEvents: [String]?

    /// The error string or object when Horizon reports an async submission failure.
    public let error: ErrorResponseError?

    private enum CodingKeys: String, CodingKey {
        case error = "error"
        case diagnosticEvents = "diagnostic_events"
        case reason = "reason"
        case invalidField = "invalid_field"
        case envelopeXdr = "envelope_xdr"
        case resultXdr = "result_xdr"
        case resultCodes = "result_codes"
        case txHash = "hash"
    }
    
    /// Decodes the fields supplied by Horizon.
    public required init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        error = try values.decodeIfPresent(ErrorResponseError.self, forKey: .error)
        diagnosticEvents = try values.decodeIfPresent([String].self, forKey: .diagnosticEvents)
        reason = try values.decodeIfPresent(String.self, forKey: .reason)
        invalidField = try values.decodeIfPresent(String.self, forKey: .invalidField)
        envelopeXdr = try values.decodeIfPresent(String.self, forKey: .envelopeXdr)
        resultXdr = try values.decodeIfPresent(String.self, forKey: .resultXdr)
        resultCodes = try values.decodeIfPresent(ErrorResultCodes.self, forKey: .resultCodes)
        txHash = try values.decodeIfPresent(String.self, forKey: .txHash)
    }
}

/// Result codes explaining transaction and operation failures.
///
/// Contains error codes from Stellar Core indicating why a transaction failed.
/// Transaction result codes apply to the whole transaction, while operation result
/// codes indicate which specific operations failed and why.
///
/// Common transaction results:
/// - tx_failed: One or more operations failed
/// - tx_bad_seq: Incorrect sequence number
/// - tx_insufficient_balance: Not enough XLM to pay fee
///
/// See [Stellar developer docs](https://developers.stellar.org)
public final class ErrorResultCodes: Decodable, Sendable {
    /// Transaction-level result code (e.g., "tx_failed", "tx_bad_seq").
    public let transaction: String

    /// Array of operation result codes, one per operation. Indicates which operations failed.
    public let operations: [String]?
    
    /// The inner transaction result code when a fee bump transaction fails.
    public let innerTransaction: String?

    private enum CodingKeys: String, CodingKey {
        case innerTransaction = "inner_transaction"
        case transaction
        case operations
    }
    
    
    /// Decodes the fields supplied by Horizon.
    public required init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        innerTransaction = try values.decodeIfPresent(String.self, forKey: .innerTransaction)
        transaction = try values.decode(String.self, forKey: .transaction)
        operations = try values.decodeIfPresent([String].self, forKey: .operations)
    }
}

/// HTTP 504 Gateway Timeout error from Horizon indicating the request took too long to process.
///
/// This error occurs when:
/// - Request processing exceeded Horizon's configured timeout
/// - Stellar Core took too long to respond
/// - Database query exceeded time limits
/// - Network congestion or connectivity issues
///
/// Retry the request after a delay. For complex queries, consider narrowing the scope
/// or using pagination to reduce processing time.
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - ErrorResponse for common error properties
public class TimeoutErrorResponse: ErrorResponse, @unchecked Sendable {}

/// An async submission error supplied in Horizon's problem extras.
public enum ErrorResponseError: Decodable, Sendable {
    /// A Stellar Core exception or status error supplied as text.
    case string(String)
    /// A Go error object. Nested JSON values retain the error's fields and structure.
    case object([String: StellarJSONValue])

    /// Decodes the string or object representation supplied by Horizon.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let message = try? container.decode(String.self) {
            self = .string(message)
        } else {
            self = .object(try container.decode([String: StellarJSONValue].self))
        }
    }
}
