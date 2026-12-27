//
//  TransactionsService.swift
//  stellarsdk
//
//  Created by Razvan Chelemen on 08/02/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Result enum for transaction details requests.
public enum TransactionDetailsResponseEnum: Sendable {
    /// Successfully retrieved transaction details from Horizon.
    case success(details: TransactionResponse)
    /// Failed to retrieve transaction details due to a network or server error.
    case failure(error: HorizonRequestError)
}

/// Result enum for transaction submission requests.
///
/// Includes a special case for SEP-29 compliance when a destination requires a memo.
public enum TransactionPostResponseEnum: Sendable {
    /// Successfully submitted transaction and received confirmation from Horizon.
    case success(details: SubmitTransactionResponse)
    /// Transaction rejected because destination account requires a memo per SEP-29.
    case destinationRequiresMemo(destinationAccountId: String)
    /// Failed to submit transaction due to a network, validation, or server error.
    case failure(error: HorizonRequestError)
}

/// Result enum for async transaction submission requests.
///
/// Async submission returns immediately after validation without waiting for ledger inclusion.
public enum TransactionPostAsyncResponseEnum: Sendable {
    /// Successfully validated and queued transaction for async processing.
    case success(details: SubmitTransactionAsyncResponse)
    /// Transaction rejected because destination account requires a memo per SEP-29.
    case destinationRequiresMemo(destinationAccountId: String)
    /// Failed to validate or queue transaction due to a network or validation error.
    case failure(error: HorizonRequestError)
}

/// Result enum for SEP-29 memo requirement checks.
public enum CheckMemoRequiredResponseEnum: Sendable {
    /// Destination accounts do not require memos per SEP-29.
    case noMemoRequired
    /// Destination account has config.memo_required set and requires a memo.
    case memoRequired(destination: String)
    /// Failed to check memo requirements due to a network or server error.
    case failure(error: HorizonRequestError)
}

/// Defines transaction stream filter options for real-time transaction updates.
public enum TransactionsChange: Sendable {
    /// Streams all transactions from the network
    case allTransactions(cursor:String?)
    /// Streams transactions where the specified account is the source
    case transactionsForAccount(account:String, cursor:String?)
    /// Streams transactions affecting the specified claimable balance
    case transactionsForClaimableBalance(claimableBalanceId:String, cursor:String?)
    /// Streams transactions that occurred in the specified ledger
    case transactionsForLedger(ledger:String, cursor:String?)
}


/// Service for querying and submitting transactions on the Stellar network.
///
/// The TransactionsService provides methods to retrieve transaction history, submit new
/// transactions to the network, and check SEP-29 memo requirements. Supports both synchronous
/// and asynchronous transaction submission modes.
///
/// Example usage:
/// ```swift
/// let sdk = StellarSDK()
///
/// // Get transaction details
/// let txResponse = await sdk.transactions.getTransactionDetails(
///     transactionHash: "abc123..."
/// )
///
/// // Submit a transaction
/// let submitResponse = await sdk.transactions.submitTransaction(
///     transaction: myTransaction
/// )
/// switch submitResponse {
/// case .success(let result):
///     print("Transaction successful: \(result.transactionHash)")
/// case .destinationRequiresMemo(let accountId):
///     print("Destination \(accountId) requires a memo (SEP-29)")
/// case .failure(let error):
///     print("Error: \(error)")
/// }
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - [SEP-29 Memo Required](https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0029.md)
public class TransactionsService: @unchecked Sendable {
    let serviceHelper: ServiceHelper
    let jsonDecoder = JSONDecoder()
    
    private init() {
        serviceHelper = ServiceHelper(baseURL: "")
    }
    
    init(baseURL: String) {
        serviceHelper = ServiceHelper(baseURL: baseURL)
    }
    
    /// Retrieves a paginated list of all transactions from Horizon.
    ///
    /// - Parameter cursor: Optional cursor for pagination continuation
    /// - Parameter order: Optional sort order (ascending or descending by ledger sequence)
    /// - Parameter limit: Optional maximum number of records to return (default 10, max 200)
    /// - Returns: PageResponse containing transaction records or error
    open func getTransactions(cursor:String? = nil, order:Order? = nil, limit:Int? = nil) async -> PageResponse<TransactionResponse>.ResponseEnum {
        let path = "/transactions"
        return await getTransactions(onPath: path, from:cursor, order:order, limit:limit)
    }
    
    /// Retrieves transactions for a specific account.
    ///
    /// - Parameter accountId: The Stellar account ID to query transactions for
    /// - Parameter cursor: Optional cursor for pagination continuation
    /// - Parameter order: Optional sort order (ascending or descending by ledger sequence)
    /// - Parameter limit: Optional maximum number of records to return (default 10, max 200)
    /// - Returns: PageResponse containing transaction records or error
    open func getTransactions(forAccount accountId:String, from cursor:String? = nil, order:Order? = nil, limit:Int? = nil) async -> PageResponse<TransactionResponse>.ResponseEnum
    {
        if let refusal = ServiceHelper.secretSeedRefusal(["accountId": accountId]) {
            return .failure(error: refusal)
        }
        let path = "/accounts/" + accountId.urlPathEncoded + "/transactions"
        return await getTransactions(onPath: path, from:cursor, order:order, limit:limit)
    }
    
    /// Retrieves transactions for a specific claimable balance.
    ///
    /// - Parameter claimableBalanceId: The claimable balance ID, as a "B..." strkey or as hex
    /// in any of its widths
    /// - Parameter cursor: Optional cursor for pagination continuation
    /// - Parameter order: Optional sort order (ascending or descending by ledger sequence)
    /// - Parameter limit: Optional maximum number of records to return (default 10, max 200)
    /// - Returns: PageResponse containing transaction records, or a badRequest error naming
    /// the reason when the id holds none of those spellings
    open func getTransactions(forClaimableBalance claimableBalanceId:String, from cursor:String? = nil, order:Order? = nil, limit:Int? = nil) async -> PageResponse<TransactionResponse>.ResponseEnum {
        let id: String
        do {
            id = try ServiceHelper.claimableBalanceIdHorizonHex(claimableBalanceId)
        } catch {
            return .failure(error: error)
        }
        let path = "/claimable_balances/" + id.urlPathEncoded + "/transactions"
        return await getTransactions(onPath: path, from:cursor, order:order, limit:limit)
    }
    
    /// Retrieves transactions for a specific liquidity pool.
    ///
    /// - Parameter liquidityPoolId: The liquidity pool ID (hex or L-prefixed format, auto-decoded)
    /// - Parameter cursor: Optional cursor for pagination continuation
    /// - Parameter order: Optional sort order (ascending or descending by ledger sequence)
    /// - Parameter limit: Optional maximum number of records to return (default 10, max 200)
    /// - Returns: PageResponse containing transaction records or error
    open func getTransactions(forLiquidityPool liquidityPoolId:String, from cursor:String? = nil, order:Order? = nil, limit:Int? = nil) async -> PageResponse<TransactionResponse>.ResponseEnum {
        if let refusal = ServiceHelper.secretSeedRefusal(["liquidityPoolId": liquidityPoolId]) {
            return .failure(error: refusal)
        }
        var lidHex = liquidityPoolId
        if liquidityPoolId.hasPrefix("L"), let idHex = try? liquidityPoolId.decodeLiquidityPoolIdToHex() {
            lidHex = idHex
        }
        let path = "/liquidity_pools/" + lidHex.urlPathEncoded + "/transactions"
        return await getTransactions(onPath: path, from:cursor, order:order, limit:limit)
    }
    
    /// Retrieves transactions for a specific ledger sequence.
    ///
    /// - Parameter ledger: The ledger sequence number or "latest" for the most recent ledger
    /// - Parameter cursor: Optional cursor for pagination continuation
    /// - Parameter order: Optional sort order (ascending or descending by ledger sequence)
    /// - Parameter limit: Optional maximum number of records to return (default 10, max 200)
    /// - Returns: PageResponse containing transaction records or error
    open func getTransactions(forLedger ledger:String, from cursor:String? = nil, order:Order? = nil, limit:Int? = nil) async -> PageResponse<TransactionResponse>.ResponseEnum {
        let path = "/ledgers/" + ledger.urlPathEncoded + "/transactions"
        return await getTransactions(onPath: path, from:cursor, order:order, limit:limit)
    }
    
    /// Retrieves detailed information for a specific transaction by hash.
    ///
    /// - Parameter transactionHash: The unique transaction hash identifier (hex-encoded)
    /// - Returns: TransactionDetailsResponseEnum with transaction details or error
    open func getTransactionDetails(transactionHash:String) async -> TransactionDetailsResponseEnum {
        if let refusal = ServiceHelper.secretSeedRefusal(["transactionHash": transactionHash]) {
            return .failure(error: refusal)
        }
        let requestPath = "/transactions/" + transactionHash.urlPathEncoded

        let result = await serviceHelper.GETRequestWithPath(path: requestPath)
        switch result {
        case .success(let data):
            do {
                self.jsonDecoder.dateDecodingStrategy = .formatted(DateFormatter.iso8601)
                let transaction = try self.jsonDecoder.decode(TransactionResponse.self, from: data)
                return .success(details: transaction)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
        case .failure(let error):
            return .failure(error:error)
        }
    }
    
    /// Submits a transaction to the Stellar network with optional SEP-29 memo validation.
    ///
    /// - Parameter transaction: The signed transaction to submit
    /// - Parameter skipMemoRequiredCheck: Set to true to bypass SEP-29 memo requirement validation (default: false)
    /// - Returns: TransactionPostResponseEnum with submission result, memo requirement notice, or error
    open func submitTransaction(transaction:Transaction, skipMemoRequiredCheck:Bool = false) async -> TransactionPostResponseEnum {
        let envelope: String
        do {
            envelope = try transaction.encodedEnvelope()
        } catch {
            return .failure(error: .requestFailed(message: "could not encode transaction", horizonErrorResponse: nil))
        }
        return await postTransaction(transactionEnvelope: envelope, skipMemoRequiredCheck: skipMemoRequiredCheck)
    }
    
    /// Submits a transaction asynchronously, returning immediately after validation.
    ///
    /// The transaction is validated and queued but the method returns before ledger inclusion.
    ///
    /// - Parameter transaction: The signed transaction to submit
    /// - Parameter skipMemoRequiredCheck: Set to true to bypass SEP-29 memo requirement validation (default: false)
    /// - Returns: TransactionPostAsyncResponseEnum with async submission result, memo requirement notice, or error
    open func submitAsyncTransaction(transaction:Transaction, skipMemoRequiredCheck:Bool = false) async -> TransactionPostAsyncResponseEnum {
        let envelope: String
        do {
            envelope = try transaction.encodedEnvelope()
        } catch {
            return .failure(error: .requestFailed(message: "could not encode transaction", horizonErrorResponse: nil))
        }
        return await postTransactionAsync(transactionEnvelope: envelope, skipMemoRequiredCheck: skipMemoRequiredCheck)
    }
    
    /// Submits a fee bump transaction, which wraps a signed inner transaction and pays its fee from the fee source account.
    ///
    /// The SEP-29 memo requirement check runs against the inner transaction of the encoded
    /// envelope, which is the payload that is posted, because the fee bump wrapper carries neither
    /// a memo nor operations.
    ///
    /// - Parameter transaction: The signed fee-bump transaction to submit
    /// - Parameter skipMemoRequiredCheck: Set to true to bypass SEP-29 memo requirement validation (default: false)
    /// - Returns: TransactionPostResponseEnum with submission result, memo requirement notice, or error
    open func submitFeeBumpTransaction(transaction:FeeBumpTransaction, skipMemoRequiredCheck:Bool = false) async -> TransactionPostResponseEnum {
        let envelope: String
        do {
            envelope = try transaction.encodedEnvelope()
        } catch {
            return .failure(error: .requestFailed(message: "could not encode fee bump transaction", horizonErrorResponse: nil))
        }
        return await postTransaction(transactionEnvelope: envelope, skipMemoRequiredCheck: skipMemoRequiredCheck)
    }
    
    /// Submits a fee bump transaction asynchronously, returning immediately after validation.
    ///
    /// The SEP-29 memo requirement check runs against the inner transaction of the encoded
    /// envelope, which is the payload that is posted, because the fee bump wrapper carries neither
    /// a memo nor operations.
    ///
    /// - Parameter transaction: The signed fee-bump transaction to submit
    /// - Parameter skipMemoRequiredCheck: Set to true to bypass SEP-29 memo requirement validation (default: false)
    /// - Returns: TransactionPostAsyncResponseEnum with async submission result, memo requirement notice, or error
    open func submitFeeBumpAsyncTransaction(transaction:FeeBumpTransaction, skipMemoRequiredCheck:Bool = false) async -> TransactionPostAsyncResponseEnum {
        let envelope: String
        do {
            envelope = try transaction.encodedEnvelope()
        } catch {
            return .failure(error: .requestFailed(message: "could not encode fee bump transaction", horizonErrorResponse: nil))
        }
        return await postTransactionAsync(transactionEnvelope: envelope, skipMemoRequiredCheck: skipMemoRequiredCheck)
    }
    
    /// Posts a transaction envelope directly to Horizon with optional SEP-29 memo validation.
    ///
    /// The check decodes the envelope with its line breaks (`\r` and `\n`) removed, because
    /// Horizon's base64 decoder skips them, and the envelope is posted as passed. A fee bump
    /// envelope is checked against its inner transaction. An envelope that the check cannot
    /// decode is not checked and is submitted unchanged. Horizon decides the result.
    ///
    /// - Parameter transactionEnvelope: The base64-encoded transaction envelope XDR
    /// - Parameter skipMemoRequiredCheck: Set to true to submit the envelope string without decoding it and without SEP-29 memo requirement validation (default: false)
    /// - Returns: TransactionPostResponseEnum with submission result, memo requirement notice, or error
    open func postTransaction(transactionEnvelope:String, skipMemoRequiredCheck:Bool = false) async -> TransactionPostResponseEnum {
        if !skipMemoRequiredCheck, let transaction = memoCheckTransaction(envelope: transactionEnvelope) {
            let checkMemoRequiredEnum = await checkMemoRequired(transaction: transaction)
            switch checkMemoRequiredEnum {
            case .noMemoRequired:
                return await postTransactionCore(transactionEnvelope: transactionEnvelope)
            case .memoRequired(let destination):
                return .destinationRequiresMemo(destinationAccountId: destination)
            case .failure(let error):
                return .failure(error: error)
            }
        } else {
            return await postTransactionCore(transactionEnvelope: transactionEnvelope)
        }
    }
    
    /// Posts a transaction envelope asynchronously, returning immediately after validation.
    ///
    /// The check decodes the envelope with its line breaks (`\r` and `\n`) removed, because
    /// Horizon's base64 decoder skips them, and the envelope is posted as passed. A fee bump
    /// envelope is checked against its inner transaction. An envelope that the check cannot
    /// decode is not checked and is submitted unchanged. Horizon decides the result.
    ///
    /// - Parameter transactionEnvelope: The base64-encoded transaction envelope XDR
    /// - Parameter skipMemoRequiredCheck: Set to true to submit the envelope string without decoding it and without SEP-29 memo requirement validation (default: false)
    /// - Returns: TransactionPostAsyncResponseEnum with async submission result, memo requirement notice, or error
    open func postTransactionAsync(transactionEnvelope:String, skipMemoRequiredCheck:Bool = false) async -> TransactionPostAsyncResponseEnum {

        if !skipMemoRequiredCheck, let transaction = memoCheckTransaction(envelope: transactionEnvelope) {
            let checkMemoRequiredEnum = await checkMemoRequired(transaction: transaction)
            switch checkMemoRequiredEnum {
            case .noMemoRequired:
                return await postTransactionAsyncCore(transactionEnvelope: transactionEnvelope)
            case .memoRequired(let destination):
                return .destinationRequiresMemo(destinationAccountId: destination)
            case .failure(let error):
                return .failure(error: error)
            }
        } else {
            return await postTransactionAsyncCore(transactionEnvelope: transactionEnvelope)
        }
    }
    
    /// Decodes the envelope for the SEP-29 check, a fee bump as its inner transaction, with every `\r`
    /// and `\n` removed, the only characters Horizon's base64 decoder skips. Nil if it does not decode.
    private func memoCheckTransaction(envelope: String) -> Transaction? {
        let scalars = envelope.unicodeScalars.filter { $0 != "\r" && $0 != "\n" }
        return try? Transaction(envelopeXdr: String(String.UnicodeScalarView(scalars)))
    }

    /// Checks if a transaction requires a memo according to SEP-29 requirements.
    ///
    /// Examines payment, path payment, and account merge operations to find destination accounts
    /// that have the `config.memo_required` flag set.
    ///
    /// - Parameter transaction: The transaction to validate for memo requirements
    /// - Returns: CheckMemoRequiredResponseEnum indicating if memo is required, not required, or error
    private func checkMemoRequired(transaction: Transaction) async -> CheckMemoRequiredResponseEnum {
        if transaction.memo != Memo.none {
            return .noMemoRequired
        }

        var destinations = [String]()
        for operation in transaction.operations {

            var destination = ""
            if let paymentOp = operation as? PaymentOperation, paymentOp.destinationAccountId.hasPrefix("G") {
                destination = paymentOp.destinationAccountId
            } else if let paymentOp = operation as? PathPaymentOperation, paymentOp.destinationAccountId.hasPrefix("G") {
                destination = paymentOp.destinationAccountId
            } else if let accountMergeOp = operation as? AccountMergeOperation, accountMergeOp.destinationAccountId.hasPrefix("G") {
                destination = accountMergeOp.destinationAccountId
            }

            if destination.isEmpty || destinations.contains(destination) {
                continue
            }

            destinations.append(destination)
        }

        if (destinations.count == 0) {
            return .noMemoRequired
        }

        return await checkMemoRequiredForDestinations(destinations: destinations)
    }
    
    /// Recursively checks destination accounts for SEP-29 memo requirements.
    ///
    /// - Parameter destinations: Array of destination account IDs to check
    /// - Returns: CheckMemoRequiredResponseEnum indicating if memo is required, not required, or error
    private func checkMemoRequiredForDestinations(destinations: [String]) async -> CheckMemoRequiredResponseEnum {

        var remainingDestinations = destinations
        if let firstDestination = remainingDestinations.first {
            let requestPath = "/accounts/\(firstDestination.urlPathEncoded)"

            let result = await serviceHelper.GETRequestWithPath(path: requestPath)
            switch result {
            case .success(let data):
                do {
                    let accountDetails = try self.jsonDecoder.decode(AccountResponse.self, from: data)
                    // "MQ==" is the base64 encoding of "1".
                    if let value = accountDetails.data["config.memo_required"], value == "MQ==" {
                        return .memoRequired(destination: accountDetails.accountId)
                    } else {
                        remainingDestinations.removeFirst()
                        return await checkMemoRequiredForDestinations(destinations: remainingDestinations);
                    }
                } catch {
                    return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
                }

            case .failure(let error):
                switch error {
                case .notFound( _, _):
                    // account not found => no memo required for this account.
                    remainingDestinations.removeFirst()
                    return await checkMemoRequiredForDestinations(destinations: remainingDestinations);
                default:
                    return .failure(error:error)
                }
            }
        } else {
            return .noMemoRequired
        }
    }
    
    /// Core transaction submission to Horizon without SEP-29 validation.
    ///
    /// - Parameter transactionEnvelope: The base64-encoded transaction envelope XDR
    /// - Returns: TransactionPostResponseEnum with submission result or error
    private func postTransactionCore(transactionEnvelope:String) async -> TransactionPostResponseEnum {

        let requestPath = "/transactions"
        if let encoded = transactionEnvelope.urlEncoded {
            let data1 = ("tx=" + encoded).data(using: .utf8)

            let result = await serviceHelper.POSTRequestWithPath(path: requestPath, body: data1)
            switch result {
            case .success(let data):
                do {
                    //print("SUCCESS: " + String(data: data, encoding: .utf8)!)
                    self.jsonDecoder.dateDecodingStrategy = .formatted(DateFormatter.iso8601)
                    let transaction = try self.jsonDecoder.decode(SubmitTransactionResponse.self, from: data)
                    return .success(details: transaction)
                } catch {
                    return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
                }
            case .failure(let error):
                return .failure(error:error)
            }
        } else {
            return .failure(error: .parsingResponseFailed(message: "Failed to URL encode the xdr enveloper"))
        }
    }
    
    /// Core async transaction submission to Horizon without SEP-29 validation.
    ///
    /// - Parameter transactionEnvelope: The base64-encoded transaction envelope XDR
    /// - Returns: TransactionPostAsyncResponseEnum with async submission result or error
    private func postTransactionAsyncCore(transactionEnvelope:String) async -> TransactionPostAsyncResponseEnum {

        let requestPath = "/transactions_async"
        if let encoded = transactionEnvelope.urlEncoded {
            let data1 = ("tx=" + encoded).data(using: .utf8)

            let result = await serviceHelper.POSTRequestWithPath(path: requestPath, body: data1)
            switch result {
            case .success(let data):
                do {
                    //print("SUCCESS: " + String(data: data, encoding: .utf8)!)
                    self.jsonDecoder.dateDecodingStrategy = .formatted(DateFormatter.iso8601)
                    let transaction = try self.jsonDecoder.decode(SubmitTransactionAsyncResponse.self, from: data)
                    return .success(details: transaction)
                } catch {
                    return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
                }
            case .failure(let error):
                var responseData:Data? = nil

                switch error {
                case .badRequest(let message, _):
                    responseData = message.data(using: .utf8)
                case .duplicate(let message, _):
                    responseData = message.data(using: .utf8)
                case .staleHistory(let message, _):
                    responseData = message.data(using: .utf8)
                default:
                    break
                }
                if let data = responseData {
                    self.jsonDecoder.dateDecodingStrategy = .formatted(DateFormatter.iso8601)
                    if let transaction = try? self.jsonDecoder.decode(SubmitTransactionAsyncResponse.self, from: data) {
                        return .success(details: transaction)
                    }
                }
                return .failure(error:error)
            }
        } else {
            return .failure(error: .parsingResponseFailed(message: "Failed to URL encode the xdr enveloper"))
        }
    }

    /// Streams real-time transaction updates via Server-Sent Events from Horizon.
    ///
    /// - Parameter transactionsType: The filter specifying which transactions to stream (all, by account, claimable balance, or ledger)
    /// - Returns: TransactionsStreamItem for receiving streaming transaction updates
    open func stream(for transactionsType:TransactionsChange) -> TransactionsStreamItem {
        var subpath: String
        switch transactionsType {
        case .allTransactions(let cursor):
            subpath = "/transactions"
            if let cursor = cursor {
                subpath = subpath + "?cursor=" + cursor.urlQueryValueEncoded
            }
        case .transactionsForAccount(let accountId, let cursor):
            if let refusal = ServiceHelper.secretSeedRefusal(["account": accountId]) {
                return TransactionsStreamItem(failure: refusal)
            }
            subpath = "/accounts/" + accountId.urlPathEncoded + "/transactions"
            if let cursor = cursor {
                subpath = subpath + "?cursor=" + cursor.urlQueryValueEncoded
            }
        case .transactionsForClaimableBalance(let claimableBalanceId, let cursor):
            let idHex: String
            do {
                idHex = try ServiceHelper.claimableBalanceIdHorizonHex(claimableBalanceId)
            } catch {
                return TransactionsStreamItem(failure: error)
            }
            subpath = "/claimable_balances/" + idHex.urlPathEncoded + "/transactions"
            if let cursor = cursor {
                subpath = subpath + "?cursor=" + cursor.urlQueryValueEncoded
            }
        case .transactionsForLedger(let ledger, let cursor):
            subpath = "/ledgers/" + ledger.urlPathEncoded + "/transactions"
            if let cursor = cursor {
                subpath = subpath + "?cursor=" + cursor.urlQueryValueEncoded
            }
        }

        let streamItem = TransactionsStreamItem(requestUrl: serviceHelper.requestUrlWithPath(path: subpath))
        return streamItem
    }
    
    /// Internal method to retrieve transactions from a specific Horizon API path.
    ///
    /// - Parameter path: The Horizon API path to query
    /// - Parameter cursor: Optional cursor for pagination continuation
    /// - Parameter order: Optional sort order (ascending or descending by ledger sequence)
    /// - Parameter limit: Optional maximum number of records to return
    /// - Returns: PageResponse containing transaction records or error
    private func getTransactions(onPath path:String, from cursor:String? = nil, order:Order? = nil, limit:Int? = nil) async -> PageResponse<TransactionResponse>.ResponseEnum {
        var requestPath = path

        var params = Dictionary<String,String>()
        params["cursor"] = cursor
        params["order"] = order?.rawValue
        if let limit = limit { params["limit"] = String(limit) }

        if let pathParams = params.stringFromHttpParameters(),
           pathParams.count > 0 {
            requestPath += "?\(pathParams)"
        }

        return await getTransactionsFromUrl(url: serviceHelper.requestUrlWithPath(path: requestPath))
    }
    
    /// Retrieves transactions from a complete Horizon URL.
    ///
    /// Useful for pagination navigation with "next" or "prev" links from a PageResponse.
    ///
    /// - Parameter url: The complete Horizon URL to fetch transactions from
    /// - Returns: PageResponse containing transaction records or error
    open func getTransactionsFromUrl(url:String) async -> PageResponse<TransactionResponse>.ResponseEnum {
        let result = await serviceHelper.GETRequestFromUrl(url: url)
        switch result {
        case .success(let data):
            do {
                self.jsonDecoder.dateDecodingStrategy = .formatted(DateFormatter.iso8601)
                let transactions = try self.jsonDecoder.decode(PageResponse<TransactionResponse>.self, from: data)
                return .success(page: transactions)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
        case .failure(let error):
            return .failure(error:error)
        }
    }
}
