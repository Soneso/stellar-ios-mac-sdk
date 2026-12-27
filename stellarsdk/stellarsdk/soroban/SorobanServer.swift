//
//  SorobanServer.swift
//  stellarsdk
//
//  Created by Christian Rogobete.
//  Copyright © 2023 Soneso. All rights reserved.
//

import Foundation

/// Response enum for health check requests.
///
/// Represents the result of a Soroban RPC health check operation.
public enum GetHealthResponseEnum: Sendable {
    /// Successfully retrieved health status from Soroban RPC.
    case success(response: GetHealthResponse)
    /// Failed to retrieve health status, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for network information requests.
///
/// Returned when querying general information about the Soroban network configuration.
public enum GetNetworkResponseEnum: Sendable {
    /// Successfully retrieved network information from Soroban RPC.
    case success(response: GetNetworkResponse)
    /// Failed to retrieve network information, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for fee statistics requests.
///
/// Contains inclusion fee statistics used for transaction prioritization and spam prevention.
public enum GetFeeStatsResponseEnum: Sendable {
    /// Successfully retrieved fee statistics from Soroban RPC.
    case success(response: GetFeeStatsResponse)
    /// Failed to retrieve fee statistics, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for version information requests.
///
/// Returns RPC and Captive Core version information.
public enum GetVersionInfoResponseEnum: Sendable {
    /// Successfully retrieved version information from Soroban RPC.
    case success(response: GetVersionInfoResponse)
    /// Failed to retrieve version information, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for ledger entries requests.
///
/// Used when reading the current value of ledger entries directly, including contract state.
public enum GetLedgerEntriesResponseEnum: Sendable {
    /// Successfully retrieved ledger entries from Soroban RPC.
    case success(response: GetLedgerEntriesResponse)
    /// Failed to retrieve ledger entries, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for latest ledger requests.
///
/// Returns information about the most recent known ledger.
public enum GetLatestLedgerResponseEnum: Sendable {
    /// Successfully retrieved latest ledger information from Soroban RPC.
    case success(response: GetLatestLedgerResponse)
    /// Failed to retrieve latest ledger information, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for transaction simulation requests.
///
/// Contains simulation results including return values, resource costs, and ledger footprint
/// for a contract invocation without submitting to the network.
public enum SimulateTransactionResponseEnum: Sendable {
    /// Successfully simulated transaction on Soroban RPC.
    case success(response: SimulateTransactionResponse)
    /// Failed to simulate transaction, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for transaction submission requests.
///
/// Returned when submitting a transaction to the Soroban network.
/// Note that submission does not wait for completion.
public enum SendTransactionResponseEnum: Sendable {
    /// Successfully submitted transaction to Soroban RPC.
    case success(response: SendTransactionResponse)
    /// Failed to submit transaction, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for transaction status requests.
///
/// Used to poll for transaction completion status after submission.
public enum GetTransactionResponseEnum: Sendable {
    /// Successfully retrieved transaction status from Soroban RPC.
    case success(response: GetTransactionResponse)
    /// Failed to retrieve transaction status, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for transactions list requests.
///
/// Returns a paginated list of transactions starting from a specified ledger.
public enum GetTransactionsResponseEnum: Sendable {
    /// Successfully retrieved transactions list from Soroban RPC.
    case success(response: GetTransactionsResponse)
    /// Failed to retrieve transactions list, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for events query requests.
///
/// Returns contract events emitted within a specified ledger range.
public enum GetEventsResponseEnum: Sendable {
    /// Successfully retrieved contract events from Soroban RPC.
    case success(response: GetEventsResponse)
    /// Failed to retrieve contract events, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for account nonce requests.
///
/// Returns the current nonce for an account.
public enum GetNonceResponseEnum: Sendable {
    /// Successfully retrieved account nonce from Soroban RPC.
    case success(response: UInt64)
    /// Failed to retrieve account nonce, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for ledgers list requests.
///
/// Returns a paginated list of ledgers starting from a specified point.
public enum GetLedgersResponseEnum: Sendable {
    /// Successfully retrieved ledgers list from Soroban RPC.
    case success(response: GetLedgersResponse)
    /// Failed to retrieve ledgers list, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for contract code requests.
///
/// Returns the WebAssembly bytecode for a deployed contract.
public enum GetContractCodeResponseEnum: Sendable {
    /// Successfully retrieved contract code from Soroban RPC.
    case success(response: ContractCodeEntryXDR)
    /// Failed to retrieve contract code, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for external reference resolution requests.
///
/// Returns the 32-byte wasm hash a CAP-85 external reference names.
public enum GetExternalRefWasmHashResponseEnum: Sendable {
    /// Successfully resolved the external reference to its wasm hash.
    case success(response: Data)
    /// Failed to resolve the external reference, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for contract information requests.
///
/// Returns parsed contract metadata including spec entries, environment info, and contract metadata.
public enum GetContractInfoEnum: Sendable {
    /// Successfully retrieved and parsed contract information from Soroban RPC.
    case success(response: SorobanContractInfo)
    /// Failed to parse contract bytecode, error details in associated value.
    case parsingFailure(error: SorobanContractParserError)
    /// Failed to retrieve contract information from RPC, error details in associated value.
    case rpcFailure(error: SorobanRpcRequestError)
}

/// Response enum for account information requests.
///
/// Returns minimal account information needed for transaction construction.
public enum GetAccountResponseEnum: Sendable {
    /// Successfully retrieved account information from Soroban RPC.
    case success(response: Account)
    /// Failed to retrieve account information, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Response enum for contract data requests.
///
/// Returns the current value of contract storage entries.
public enum GetContractDataResponseEnum: Sendable {
    /// Successfully retrieved contract data from Soroban RPC.
    case success(response: LedgerEntry)
    /// Failed to retrieve contract data, error details in associated value.
    case failure(error: SorobanRpcRequestError)
}

/// Internal result type distinguishing successful RPC responses from errors.
/// Used for internal HTTP request handling before type-specific parsing.
private enum RpcResult {
    case success(data: Data)
    case failure(error: SorobanRpcRequestError)
}

/// Soroban RPC client for interacting with smart contracts on the Stellar network.
///
/// SorobanServer provides access to Soroban RPC endpoints for smart contract operations including:
/// - Contract invocation simulation and submission
/// - Reading contract state and ledger entries
/// - Querying contract events
/// - Transaction status polling
/// - Network and fee information
///
/// Initialize with your Soroban RPC endpoint URL. For testnet, use the public RPC endpoint
/// or run your own RPC server. For production, always use a reliable RPC provider.
///
/// Example usage:
/// ```swift
/// // Connect to testnet RPC
/// let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")
///
/// // Get network information
/// let networkResponse = await server.getNetwork()
/// switch networkResponse {
/// case .success(let network):
///     print("Network passphrase: \(network.passphrase)")
/// case .failure(let error):
///     print("Error: \(error)")
/// }
///
/// // Simulate a contract invocation
/// let simulateRequest = SimulateTransactionRequest(transaction: transaction)
/// let simResponse = await server.simulateTransaction(simulateTxRequest: simulateRequest)
/// switch simResponse {
/// case .success(let simulation):
///     print("Minimum resource fee: \(simulation.minResourceFee ?? 0)")
/// case .failure(let error):
///     print("Simulation failed: \(error)")
/// }
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - [SorobanClient] for high-level contract interaction
/// - [AssembledTransaction] for transaction construction
public class SorobanServer: @unchecked Sendable {
    /// Soroban RPC endpoint URL for all network requests.
    private let endpoint: String
    /// JSON decoder instance for parsing RPC responses.
    private let jsonDecoder = JSONDecoder()
    /// URL session used for every RPC request.
    ///
    /// Defaults to ``URLSession/shared`` so classes registered through
    /// ``URLProtocol/registerClass(_:)`` (the SDK's unit-test mocking
    /// convention) intercept traffic. A caller that needs an isolated
    /// transport can inject a dedicated session and own its lifecycle
    /// externally — this type does not invalidate any session it did not
    /// create itself.
    private let urlSession: URLSession

    /// HTTP header name for SDK version identification.
    static let clientVersionHeader = "X-Client-Version"
    /// HTTP header name for SDK client name identification.
    static let clientNameHeader = "X-Client-Name"
    /// HTTP header name for application name identification.
    static let clientApplicationNameHeader = "X-App-Name"
    /// HTTP header name for application version identification.
    static let clientApplicationVersionHeader = "X-App-Version"

    /// Message reported by ``getAccount(accountId:)`` when the account's ledger
    /// entry is absent from the ledger the RPC has applied. Callers that poll
    /// for eventual account visibility match this single constant instead of a
    /// duplicated literal, so a wording change here cannot silently reclassify
    /// a not-found result as a transient transport failure.
    public static let accountNotFoundMessage = "could not find account"

    /// Automatically populated HTTP headers for RPC requests including SDK and application metadata.
    lazy var requestHeaders: [String: String] = {
        var headers: [String: String] = [:]

        let mainBundle = Bundle.main
        let frameworkBundle = Bundle(for: ServiceHelper.self)
        
        if let bundleIdentifier = frameworkBundle.infoDictionary?["CFBundleIdentifier"] as? String {
            headers[SorobanServer.clientNameHeader] = bundleIdentifier
        }
        if let bundleVersion = frameworkBundle.infoDictionary?["CFBundleShortVersionString"] as? String {
            headers[SorobanServer.clientVersionHeader] = bundleVersion
        }
        if let applicationBundleID = mainBundle.infoDictionary?["CFBundleIdentifier"] as? String {
            headers[SorobanServer.clientApplicationNameHeader] = applicationBundleID
        }
        if let applicationBundleVersion = mainBundle.infoDictionary?["CFBundleShortVersionString"] as? String {
            headers[SorobanServer.clientApplicationVersionHeader] = applicationBundleVersion
        }

        return headers
    }()

    /// Enable detailed request/response logging for debugging. Default: false.
    public var enableLogging = false
    
    /// Creates a new Soroban RPC client instance.
    ///
    /// - Parameters:
    ///   - endpoint: URL of the Soroban RPC server to connect to.
    ///   - urlSession: Optional URL session used for every RPC request.
    ///     Defaults to ``URLSession/shared`` when nil; the shared session is
    ///     the only configuration that consults classes registered through
    ///     ``URLProtocol/registerClass(_:)``, which the SDK's unit tests
    ///     rely on for HTTP mocking. Inject a dedicated session when a
    ///     caller wants to own and invalidate the transport explicitly.
    public init(endpoint: String, urlSession: URLSession? = nil) {
        self.endpoint = endpoint
        self.urlSession = urlSession ?? URLSession.shared
    }

    /// Teardown hook invoked by composite owners (for example
    /// ``OZSmartAccountKit``) as part of their close-ordering sequence.
    ///
    /// The base implementation is a no-op: ``SorobanServer`` does not own
    /// the lifetime of its injected ``URLSession``. Composite owners that
    /// need transport teardown should invalidate the session they injected
    /// themselves. Subclasses may override to perform additional cleanup.
    public func close() {
        // Intentionally a no-op in the base class — see method documentation.
    }

    /// General node health check request.
    /// See: https://soroban.stellar.org/api/methods/getHealth
    public func getHealth() async -> GetHealthResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "getHealth"))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let health = try self.jsonDecoder.decode(GetHealthResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: health)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// General info about the currently configured network.
    /// See: https://soroban.stellar.org/api/methods/getNetwork
    public func getNetwork() async -> GetNetworkResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "getNetwork"))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let network = try self.jsonDecoder.decode(GetNetworkResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: network)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// Statistics for charged inclusion fees. The inclusion fee statistics are calculated
    /// from the inclusion fees that were paid for the transactions to be included onto the ledger.
    /// For Soroban transactions and Stellar transactions, they each have their own inclusion fees
    /// and own surge pricing. Inclusion fees are used to prevent spam and prioritize transactions
    /// during network traffic surge.
    ///
    /// - Returns: Fee statistics for both Soroban and classic transactions
    ///
    /// See: [Stellar developer docs](https://developers.stellar.org)
    public func getFeeStats() async -> GetFeeStatsResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "getFeeStats"))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let feeStats = try self.jsonDecoder.decode(GetFeeStatsResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: feeStats)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// Version information about the RPC and Captive core. RPC manages its own,
    /// pared-down version of Stellar Core optimized for its own subset of needs.
    ///
    /// - Returns: Version details for RPC server and its embedded Stellar Core instance
    ///
    /// See: [Stellar developer docs](https://developers.stellar.org)
    public func getVersionInfo() async -> GetVersionInfoResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "getVersionInfo"))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let versionInfo = try self.jsonDecoder.decode(GetVersionInfoResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: versionInfo)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// For reading the current value of ledger entries directly. Allows you to directly inspect the current state of a contract, a contract's code, or any other ledger entry.
    /// This is a backup way to access your contract data which may not be available via events or simulateTransaction.
    /// To fetch contract wasm byte-code, use the ContractCode ledger entry key.
    ///
    /// - Parameter base64EncodedKeys: Array of base64-encoded LedgerKey XDR values
    /// - Returns: Current values of the requested ledger entries
    ///
    /// See: https://soroban.stellar.org/api/methods/getLedgerEntries
    public func getLedgerEntries(base64EncodedKeys: [String]) async -> GetLedgerEntriesResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "getLedgerEntries", args: ["keys" : base64EncodedKeys]))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let decoded = try self.jsonDecoder.decode(GetLedgerEntriesResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: decoded)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// For finding out the current latest known ledger of this node. This is a subset of the ledger info from Horizon.
    ///
    /// - Returns: Latest ledger sequence number and hash
    ///
    /// See: https://soroban.stellar.org/api/methods/getLatestLedger
    public func getLatestLedger() async -> GetLatestLedgerResponseEnum {

        let result = await request(body: try? buildRequestJson(method: "getLatestLedger"))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let response = try self.jsonDecoder.decode(GetLatestLedgerResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: response)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }

    /// Retrieve a list of ledgers starting from the specified starting point.
    /// The getLedgers method return a detailed list of ledgers starting from
    /// the user specified starting point that you can paginate as long as the pages
    /// fall within the history retention of their corresponding RPC provider.
    ///
    /// The first page needs `startLedger`. Each further page needs the cursor of the previous
    /// response in `paginationOptions`, for example
    /// `getLedgers(paginationOptions: PaginationOptions(cursor: cursor, limit: 5))`.
    ///
    /// - Parameter startLedger: Sequence number of the first ledger. Not sent when `paginationOptions` has a cursor, because the RPC server refuses a request with both.
    /// - Parameter paginationOptions: Pagination settings (limit, cursor)
    /// - Parameter format: XDR encoding format preference
    /// - Returns: List of ledger details within the requested range
    ///
    /// See: [Stellar developer docs](https://developers.stellar.org)
    public func getLedgers(startLedger: UInt32 = 0, paginationOptions: PaginationOptions? = nil, format: String? = nil) async -> GetLedgersResponseEnum {

        let result = await request(body: try? buildRequestJson(method: "getLedgers", args: buildLedgersRequestParams(startLedger: startLedger, paginationOptions: paginationOptions, format: format)))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let decoded = try self.jsonDecoder.decode(GetLedgersResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: decoded)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// Loads the contract code (wasm binary) for the given wasmId.
    ///
    /// - Parameter wasmId: Hex-encoded hash of the contract WASM
    /// - Returns: Contract code entry containing the WASM bytecode
    public func getContractCodeForWasmId(wasmId: String) async -> GetContractCodeResponseEnum {
        let contractCodeKey:LedgerKeyContractCodeXDR
        do {
            contractCodeKey = try LedgerKeyContractCodeXDR(wasmId: wasmId)
        } catch StellarSDKError.invalidArgument(let message) {
            return .failure(error: .requestFailed(message: message))
        } catch {
            return .failure(error: .requestFailed(message: "invalid wasm id"))
        }
        let ledgerKey = LedgerKeyXDR.contractCode(contractCodeKey)
        if let ledgerKeyBase64 = ledgerKey.xdrEncoded {
            let response = await self.getLedgerEntries(base64EncodedKeys: [ledgerKeyBase64])
            switch response {
            case .success(let response):
                guard let firstEntry = response.entries.first else {
                    return .failure(error: .requestFailed(message: "no contract code entry found for wasm id \(wasmId)"))
                }
                let data = try? LedgerEntryDataXDR(fromBase64: firstEntry.xdr)
                if let contractCode = data?.contractCode {
                    return .success(response: contractCode)
                }
                else {
                    return .failure(error: .requestFailed(message: "could not extract code"))
                }
            case .failure(let error):
                return .failure(error: error)
            }
        } else {
            return .failure(error: .requestFailed(message: "could not create ledger key"))
        }
    }
    
    /// Loads the contract code (wasm binary) for the given contractId.
    ///
    /// The contract instance's executable decides how the code is found: a wasm
    /// executable carries the hash directly, a CAP-85 external reference is resolved
    /// through the owner contract's tag entry via `getExternalRefWasmHash(ref:)`, and a
    /// Stellar Asset Contract has no wasm bytecode on chain and fails with a message
    /// saying so.
    ///
    /// - Parameter contractId: the contract to load, a "C..." strkey or the 64 character hex id; any other
    ///   string fails before the request with a message naming the kind of address given
    /// - Returns: Contract code entry containing the WASM bytecode
    public func getContractCodeForContractId(contractId: String) async -> GetContractCodeResponseEnum {
        if let refusal = ContractAddressGuard.contractIdRefusal(contractId, subject: "The contract to load") {
            return .failure(error: .requestFailed(message: refusal))
        }
        var contractDataKey:LedgerKeyContractDataXDR? = nil
        do {
            contractDataKey = LedgerKeyContractDataXDR(contract: try SCAddressXDR.init(contractId: contractId),
                                                           key: SCValXDR.ledgerKeyContractInstance,
                                                           durability: ContractDataDurability.persistent)
        } catch {
            return .failure(error: .requestFailed(message: "invalid contract id"))
        }

        let ledgerKey = LedgerKeyXDR.contractData(contractDataKey!)
        if let ledgerKeyBase64 = ledgerKey.xdrEncoded {
            let response = await self.getLedgerEntries(base64EncodedKeys: [ledgerKeyBase64])
            switch response {
            case .success(let response):
                guard let firstEntry = response.entries.first else {
                    return .failure(error: .requestFailed(message: "no contract instance entry found for contract id \(contractId)"))
                }
                let data = try? LedgerEntryDataXDR(fromBase64: firstEntry.xdr)
                guard let instance = data?.contractData?.val.contractInstance else {
                    return .failure(error: .requestFailed(message: "ledger entry for contract id \(contractId) is not a contract instance"))
                }
                switch instance.executable {
                case .wasm(let hash):
                    return await self.getContractCodeForWasmId(wasmId: hash.wrapped.base16EncodedString())
                case .externalRef(let ref):
                    let hashResponse = await self.getExternalRefWasmHash(ref: ref)
                    switch hashResponse {
                    case .success(let wasmHash):
                        return await self.getContractCodeForWasmId(wasmId: wasmHash.base16EncodedString())
                    case .failure(let error):
                        return .failure(error: error)
                    }
                case .token:
                    return .failure(error: .requestFailed(message: "contract \(contractId) is a Stellar Asset Contract and has no wasm bytecode on chain"))
                }
            case .failure(let error):
                return .failure(error: error)
            }
        } else {
            return .failure(error: .requestFailed(message: "could not create ledger key"))
        }
    }
    
    /// Resolves a CAP-85 external reference to the 32-byte wasm hash it names.
    ///
    /// A contract created from an external reference does not carry its own code hash.
    /// The reference names an owner contract and a tag, and the owner holds a persistent
    /// contract data entry keyed by that tag whose value is the 32-byte hash of an
    /// already uploaded wasm. This method reads that entry off the ledger; the owner
    /// contract is not invoked. The tag entry is matched byte for byte, so the tag is
    /// passed through exactly as the reference carries it.
    ///
    /// The failure message states which condition fired: the owner is not a contract
    /// address, the owner has no entry under the tag (missing or archived), the entry
    /// is not a contract data entry, or the entry value does not hold a 32-byte wasm
    /// hash. RPC transport errors are propagated unchanged.
    ///
    /// - Parameter ref: The external reference naming the owner contract and the tag
    /// - Returns: The 32-byte wasm hash on success
    public func getExternalRefWasmHash(ref: ContractExecutableExternalRefXDR) async -> GetExternalRefWasmHashResponseEnum {
        guard case .contract = ref.executableOwner, let ownerHex = ref.executableOwner.contractId else {
            let described = ref.executableOwner.accountId ?? ref.executableOwner.liquidityPoolId ?? ref.executableOwner.claimableBalanceId ?? "of an unsupported address type"
            return .failure(error: .requestFailed(message: "external reference owner \(described) is not a contract address; only a contract can hold the executable tag entry"))
        }
        let owner = (try? ref.executableOwner.toStrKey()) ?? ownerHex
        let contractDataKey = LedgerKeyContractDataXDR(contract: ref.executableOwner,
                                                       key: SCValXDR.executableTag(ref.tag),
                                                       durability: ContractDataDurability.persistent)
        let ledgerKey = LedgerKeyXDR.contractData(contractDataKey)
        guard let ledgerKeyBase64 = ledgerKey.xdrEncoded else { return .failure(error: .requestFailed(message: "could not create ledger key")) }
        let response = await self.getLedgerEntries(base64EncodedKeys: [ledgerKeyBase64])
        switch response {
        case .success(let response):
            guard let firstEntry = response.entries.first else {
                return .failure(error: .requestFailed(message: "no executable tag entry found on owner contract \(owner) for tag \(TxRepHelper.escapeBytes(ref.tag))"))
            }
            let data = try? LedgerEntryDataXDR(fromBase64: firstEntry.xdr)
            guard let contractData = data?.contractData else {
                return .failure(error: .requestFailed(message: "executable tag entry on owner contract \(owner) is not a contract data entry"))
            }
            guard let wasmHash = contractData.val.bytes, wasmHash.count == 32 else {
                return .failure(error: .requestFailed(message: "executable tag entry on owner contract \(owner) does not hold a 32-byte wasm hash"))
            }
            return .success(response: wasmHash)
        case .failure(let error):
            return .failure(error: error)
        }
    }

    /// Loads contract source byte code for the given contractId and extracts
    /// the information (Environment Meta, Contract Spec, Contract Meta).
    ///
    /// - Parameter contractId: the contract to load, a "C..." strkey or the 64 character hex id; any other
    ///   string fails before the request with a message naming the kind of address given
    /// - Returns: Parsed contract information including spec entries
    public func getContractInfoForContractId(contractId: String) async -> GetContractInfoEnum {
        let response = await getContractCodeForContractId(contractId: contractId)
        switch response {
        case .success(let response):
            do {
                let info = try SorobanContractParser.parseContractByteCode(byteCode: response.code)
                return .success(response: info)
            } catch let error as SorobanContractParserError {
                return .parsingFailure(error: error)
            } catch {
                return .parsingFailure(error: SorobanContractParserError.invalidByteCode)
            }
        case .failure(let error):
            return .rpcFailure(error: error)
        }
    }
    
    /// Loads contract source byte code for the given wasm id and extracts
    /// the information (Environment Meta, Contract Spec, Contract Meta).
    ///
    /// - Parameter wasmId: Hex-encoded hash of the contract WASM
    /// - Returns: Parsed contract information including spec entries
    public func getContractInfoForWasmId(wasmId: String) async -> GetContractInfoEnum {
        let response = await getContractCodeForWasmId(wasmId: wasmId)
        switch response {
        case .success(let response):
            do {
                let info = try SorobanContractParser.parseContractByteCode(byteCode: response.code)
                return .success(response: info)
            } catch let error as SorobanContractParserError {
                return .parsingFailure(error: error)
            } catch {
                return .parsingFailure(error: SorobanContractParserError.invalidByteCode)
            }
        case .failure(let error):
            return .rpcFailure(error: error)
        }
    }
    
    /// Fetches a minimal set of current info about a Stellar account. Needed to get the current sequence
    /// number for the account, so you can build a successful transaction. Fails if the account was not found or accountId is invalid.
    ///
    /// - Parameter accountId: Stellar account address (G...)
    /// - Returns: Account object with current sequence number
    public func getAccount(accountId:String) async -> GetAccountResponseEnum {
        if let publicKey = try? PublicKey(accountId: accountId) {
            let accountKey = LedgerKeyXDR.account(LedgerKeyAccountXDR(accountID: publicKey))
            if let ledgerKeyBase64 = accountKey.xdrEncoded {
                let response = await self.getLedgerEntries(base64EncodedKeys: [ledgerKeyBase64])
                switch response {
                case .success(let response):
                    var data:LedgerEntryDataXDR?
                    if let firstEntry = response.entries.first {
                        data = try? LedgerEntryDataXDR(fromBase64: firstEntry.xdr)
                    }
                    if let accountData = data?.account {
                        let account = Account(keyPair: KeyPair(publicKey: accountData.accountID), sequenceNumber: accountData.sequenceNumber);
                        return .success(response: account)
                    }
                    else {
                        return .failure(error: .requestFailed(message: SorobanServer.accountNotFoundMessage))
                    }
                case .failure(let error):
                    return .failure(error: error)
                }
            } else {
                return .failure(error: .requestFailed(message: "could not create ledger key"))
            }
        } else {
            return .failure(error: .requestFailed(message: "invalid accountId"))
        }
    }
    
    /// Reads the current value of contract data ledger entries directly.
    ///
    /// - Parameter contractId: the contract data owner, a "C..." strkey or the 64 character hex id; any other
    ///   string fails before the request with a message naming the kind of address given
    /// - Parameter key: Storage key as SCVal; a key that is or holds a muxed account (M...) or
    ///   muxed contract (W...) address at any depth fails before the request
    /// - Parameter durability: Storage durability type (persistent or temporary)
    /// - Returns: Current value of the contract data entry
    public func getContractData(contractId: String, key: SCValXDR, durability: ContractDataDurability) async -> GetContractDataResponseEnum {
        if let refusal = ContractAddressGuard.contractIdRefusal(contractId, subject: "The contract data owner") {
            return .failure(error: .requestFailed(message: refusal))
        }
        if ContractAddressGuard.containsMuxedAddress(key) {
            return .failure(error: .requestFailed(message: "Contract data keys cannot contain muxed account (M...) or muxed contract (W...) addresses"))
        }
        if let contractAddress = try? SCAddressXDR.init(contractId: contractId) {
            let contractDataKey = LedgerKeyContractDataXDR(contract: contractAddress, key: key, durability: durability)
            let ledgerKey = LedgerKeyXDR.contractData(contractDataKey)
            if let ledgerKeyBase64 = ledgerKey.xdrEncoded {
                let response = await self.getLedgerEntries(base64EncodedKeys: [ledgerKeyBase64])
                switch response {
                case .success(let response):
                    if let result = response.entries.first {
                        return .success(response: result)
                    }
                    else {
                        return .failure(error: .requestFailed(message: "could not find contract data"))
                    }
                case .failure(let error):
                    return .failure(error: error)
                }
            } else {
                return .failure(error: .requestFailed(message: "could not create ledger key"))
            }
        } else {
            return .failure(error: .requestFailed(message: "invalid contractId"))
        }
    }
 
    /// Simulates a contract invocation without submitting to the network.
    ///
    /// Transaction simulation is essential for Soroban contract interactions. It provides:
    /// - Return values from read-only contract calls
    /// - Resource consumption estimates (CPU instructions, memory, ledger I/O)
    /// - Required ledger footprint for the transaction
    /// - Authorization requirements for multi-party transactions
    ///
    /// Always simulate before submitting write transactions to ensure they will succeed
    /// and to obtain the correct resource limits and footprint.
    ///
    /// - Parameter simulateTxRequest: The simulation request containing the transaction to simulate
    /// - Returns: SimulateTransactionResponseEnum with simulation results or error
    ///
    /// Example:
    /// ```swift
    /// let request = SimulateTransactionRequest(transaction: transaction)
    /// let response = await server.simulateTransaction(simulateTxRequest: request)
    /// switch response {
    /// case .success(let simulation):
    ///     if let value = simulation.results?.first?.value {
    ///         print("Contract returned: \(value)")
    ///     }
    ///     print("Minimum resource fee: \(simulation.minResourceFee ?? 0)")
    /// case .failure(let error):
    ///     print("Simulation error: \(error)")
    /// }
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    public func simulateTransaction(simulateTxRequest: SimulateTransactionRequest) async -> SimulateTransactionResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "simulateTransaction", args: simulateTxRequest.buildRequestParams()))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let decoded = try self.jsonDecoder.decode(SimulateTransactionResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: decoded)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// Submits a transaction to the Stellar network for execution.
    ///
    /// This is the only way to make on-chain changes with smart contracts. Before calling this:
    /// 1. Simulate the transaction with simulateTransaction
    /// 2. Add the resource limits and footprint from simulation
    /// 3. Sign the transaction with all required signers
    ///
    /// Important: Unlike Horizon, this method does not wait for transaction completion.
    /// It validates and enqueues the transaction, then returns immediately. Use getTransaction
    /// to poll for completion status.
    ///
    /// - Parameter transaction: The signed transaction to submit
    /// - Returns: SendTransactionResponseEnum with submission result or error
    ///
    /// Example:
    /// ```swift
    /// // After simulation and signing
    /// let response = await server.sendTransaction(transaction: signedTransaction)
    /// switch response {
    /// case .success(let result):
    ///     print("Transaction hash: \(result.transactionId)")
    ///     print("Status: \(result.status)")
    ///     // Poll for completion
    /// case .failure(let error):
    ///     print("Submission failed: \(error)")
    /// }
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    /// - getTransaction(transactionHash:) for status polling
    public func sendTransaction(transaction: Transaction) async -> SendTransactionResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "sendTransaction", args: ["transaction": transaction.encodedEnvelope()]))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let decoded = try self.jsonDecoder.decode(SendTransactionResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: decoded)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// Polls for transaction completion status.
    ///
    /// After submitting a transaction with sendTransaction, use this method to check
    /// if the transaction has been included in a ledger and whether it succeeded or failed.
    ///
    /// Transaction lifecycle:
    /// 1. PENDING: Transaction received but not yet in a ledger
    /// 2. SUCCESS: Transaction successfully executed
    /// 3. FAILED: Transaction failed during execution
    /// 4. NOT_FOUND: Transaction not found (may have expired)
    ///
    /// Poll this endpoint until status is SUCCESS or FAILED. Typical polling interval is 1-2 seconds.
    ///
    /// - Parameter transactionHash: The transaction hash returned from sendTransaction
    /// - Returns: GetTransactionResponseEnum with transaction status or error
    ///
    /// Example:
    /// ```swift
    /// let response = await server.getTransaction(transactionHash: txHash)
    /// switch response {
    /// case .success(let txInfo):
    ///     switch txInfo.status {
    ///     case GetTransactionResponse.STATUS_SUCCESS:
    ///         print("Transaction succeeded!")
    ///         if let result = txInfo.resultValue {
    ///             print("Return value: \(result)")
    ///         }
    ///     case GetTransactionResponse.STATUS_FAILED:
    ///         print("Transaction failed: \(txInfo.resultXdr ?? "")")
    ///     default:
    ///         // The server does not have the transaction yet or no longer,
    ///         // pollTransaction(hash:) waits for it
    ///         print("Transaction not found")
    ///     }
    /// case .failure(let error):
    ///     print("Error: \(error)")
    /// }
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    public func getTransaction(transactionHash:String) async -> GetTransactionResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "getTransaction", args: ["hash": transactionHash]))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let decoded = try self.jsonDecoder.decode(GetTransactionResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: decoded)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }

    /// Polls Soroban RPC for transaction completion until a final state is reached.
    ///
    /// Repeatedly calls `getTransaction` for the supplied hash. The poll loop returns as
    /// soon as the transaction reaches any non-`NOT_FOUND` status (`SUCCESS` or `FAILED`).
    /// If the transaction is still `NOT_FOUND` after `maxAttempts` attempts, the last
    /// observed response is returned with its `NOT_FOUND` status preserved so callers can
    /// surface a timeout to the user.
    ///
    /// Transient RPC failures during a poll attempt (network glitches, rate limiting) are
    /// retried: polling continues, and only the most recent successful response is kept.
    /// If every poll attempt produces a transient failure, the helper returns the last
    /// per-attempt failure so the caller sees the actual cause.
    ///
    /// Argument validation: `maxAttempts` must be greater than zero. To preserve the
    /// non-throwing convention used by `simulateTransaction`, `sendTransaction`, and
    /// `getTransaction`, an invalid `maxAttempts` is reported as a `.failure` value rather
    /// than a thrown error.
    ///
    /// - Parameters:
    ///   - hash: Transaction hash returned by `sendTransaction`.
    ///   - maxAttempts: Maximum number of polling attempts. Defaults to `30`.
    ///   - sleepStrategy: Closure mapping the 1-indexed attempt number to a sleep duration in
    ///     seconds. Defaults to a constant `1.0` second per attempt.
    /// - Returns: A `GetTransactionResponseEnum` carrying either the final transaction
    ///   response or an `.failure` describing why polling could not complete.
    ///
    /// Example:
    /// ```swift
    /// // Poll with defaults (30 attempts, 1 second each).
    /// let response = await server.pollTransaction(hash: txHash)
    ///
    /// // Custom polling strategy with a linearly growing delay.
    /// let custom = await server.pollTransaction(
    ///     hash: txHash,
    ///     maxAttempts: 60,
    ///     sleepStrategy: { attempt in TimeInterval(attempt) * 0.5 }
    /// )
    /// ```
    public func pollTransaction(
        hash: String,
        maxAttempts: Int = 30,
        sleepStrategy: @Sendable (Int) -> TimeInterval = { _ in 1.0 }
    ) async -> GetTransactionResponseEnum {
        if maxAttempts <= 0 {
            return .failure(error: .requestFailed(message: "maxAttempts must be greater than 0"))
        }

        var attempts = 0
        var lastResponse: GetTransactionResponseEnum?
        var lastFailure: GetTransactionResponseEnum?

        while attempts < maxAttempts {
            let response = await getTransaction(transactionHash: hash)
            // Only retain the most recent successful RPC response; transient failures
            // are retried so a later attempt that succeeds wins, and an earlier
            // success still surfaces if every subsequent attempt fails.
            if case .success(let txResponse) = response {
                lastResponse = response
                if txResponse.status != GetTransactionResponse.STATUS_NOT_FOUND {
                    return response
                }
            } else {
                lastFailure = response
            }

            attempts += 1
            if attempts < maxAttempts {
                let sleepSeconds = sleepStrategy(attempts)
                if sleepSeconds > 0 {
                    let nanoseconds = UInt64(sleepSeconds * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: nanoseconds)
                }
            }
        }

        if let lastResponse = lastResponse {
            return lastResponse
        }
        // Every attempt failed: surface the last per-attempt failure instead of a
        // generic message so the caller sees the actual cause.
        if let lastFailure = lastFailure {
            return lastFailure
        }
        return .failure(error: .requestFailed(message: "pollTransaction: no response received"))
    }

    /// The getTransactions method return a detailed list of transactions starting from
    /// the user specified starting point that you can paginate as long as the pages
    /// fall within the history retention of their corresponding RPC provider.
    ///
    /// - Parameter startLedger: Starting ledger sequence number
    /// - Parameter paginationOptions: Pagination settings (limit, cursor)
    /// - Returns: List of transactions within the requested range
    ///
    /// See: [Stellar developer docs](https://developers.stellar.org)
    public func getTransactions(startLedger:Int? = nil, paginationOptions:PaginationOptions? = nil) async -> GetTransactionsResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "getTransactions", args: buildTransactionssRequestParams(startLedger: startLedger, paginationOptions: paginationOptions)))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let decoded = try self.jsonDecoder.decode(GetTransactionsResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: decoded)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// Queries contract events emitted within a specified ledger range.
    ///
    /// Contract events provide a way for smart contracts to emit structured data that can be
    /// queried by off-chain applications. Use this method to:
    /// - Monitor contract state changes
    /// - Track token transfers in custom assets
    /// - Build event-driven applications
    /// - Populate application databases with on-chain data
    ///
    /// Important notes:
    /// - By default, Soroban RPC retains only the most recent 24 hours of events
    /// - Deduplicate events by their unique ID to prevent double-processing
    /// - Use filters to narrow results to specific contracts or event types
    ///
    /// - Parameter startLedger: Starting ledger sequence number (optional)
    /// - Parameter endLedger: Ending ledger sequence number (optional)
    /// - Parameter eventFilters: Filters to narrow event results by contract ID or topics
    /// - Parameter paginationOptions: Pagination settings for large result sets
    /// - Returns: GetEventsResponseEnum with events or error
    ///
    /// Example:
    /// ```swift
    /// // Query all events from a specific contract
    /// let filter = EventFilter(
    ///     type: "contract",
    ///     contractIds: ["CCONTRACT123..."]
    /// )
    ///
    /// // Query events of the last 1,000 ledgers with filter
    /// guard case .success(let latest) = await server.getLatestLedger() else { return }
    /// let response = await server.getEvents(
    ///     startLedger: Int(latest.sequence) - 1000,
    ///     eventFilters: [filter],
    ///     paginationOptions: PaginationOptions(limit: 100)
    /// )
    /// switch response {
    /// case .success(let eventsResponse):
    ///     for event in eventsResponse.events {
    ///         print("Event ID: \(event.id)")
    ///         print("Topics: \(event.topic)")
    ///         print("Value: \(event.value)")
    ///     }
    /// case .failure(let error):
    ///     print("Error: \(error)")
    /// }
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    public func getEvents(startLedger:Int? = nil, endLedger:Int? = nil, eventFilters: [EventFilter]? = nil, paginationOptions:PaginationOptions? = nil) async -> GetEventsResponseEnum {
        
        let result = await request(body: try? buildRequestJson(method: "getEvents", args: buildEventsRequestParams(startLedger: startLedger, endLedger: endLedger, eventFilters: eventFilters, paginationOptions: paginationOptions)))
        switch result {
        case .success(let data):
            if let response = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let result = response["result"] as? [String: Any] {
                    do {
                        let decoded = try self.jsonDecoder.decode(GetEventsResponse.self, from: JSONSerialization.data(withJSONObject: result))
                        return .success(response: decoded)
                    } catch {
                        return .failure(error: .parsingResponseFailed(message: error.localizedDescription, responseData: data))
                    }
                } else if let errorDict = response["error"] as? [String: Any] {
                    return .failure(error: .errorResponse(error: SorobanRpcError(fromDictionary: errorDict)))
                } else {
                    return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
                }
            } else {
                return .failure(error: .parsingResponseFailed(message: "Invalid JSON", responseData: data))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// Constructs request parameters for the getEvents RPC call.
    /// Assembles ledger range, event filters, and pagination settings into a parameter dictionary.
    private func buildEventsRequestParams(startLedger:Int? = nil, endLedger:Int?=nil, eventFilters: [EventFilter]? = nil, paginationOptions:PaginationOptions? = nil) -> [String : Any] {
        var result: [String : Any] = [:]
        
        if (startLedger != nil) {
            result["startLedger"] = startLedger
        }
        
        if (endLedger != nil) {
            result["endLedger"] = endLedger
        }
        
        // filters
        if let eventFilters = eventFilters, !eventFilters.isEmpty {
            var arr:[[String : Any]] = []
            for event in eventFilters {
                arr.append(event.buildRequestParams())
            }
            result["filters"] = arr
        }

        // pagination options
        if let paginationOptions = paginationOptions {
            result["pagination"] = paginationOptions.buildRequestParams()
        }
        return result;
    }
    
    /// Constructs request parameters for the getTransactions RPC call.
    /// Combines starting ledger and pagination options into the RPC request parameter dictionary.
    private func buildTransactionssRequestParams(startLedger:Int? = nil, paginationOptions:PaginationOptions? = nil) -> [String : Any] {
        var result: [String : Any] = [:]

        if (startLedger != nil) {
            result["startLedger"] = startLedger
        }

        // pagination options
        if let paginationOptions = paginationOptions {
            result["pagination"] = paginationOptions.buildRequestParams()
        }

        return result;
    }

    /// Constructs request parameters for the getLedgers RPC call.
    /// Assembles starting ledger or cursor, XDR format preference, and limit into the request parameter dictionary.
    private func buildLedgersRequestParams(startLedger: UInt32, paginationOptions: PaginationOptions? = nil, format: String? = nil) -> [String : Any] {
        var result: [String : Any] = [:]

        // The RPC server refuses a request with both a start ledger and a cursor.
        if (paginationOptions?.cursor ?? "").isEmpty {
            result["startLedger"] = startLedger
        }

        // format (xdrFormat parameter)
        if let format = format {
            result["xdrFormat"] = format
        }

        // pagination options
        if let paginationOptions = paginationOptions {
            result["pagination"] = paginationOptions.buildRequestParams()
        }

        return result
    }
    
    /// Builds a JSON-RPC 2.0 request body for Soroban RPC calls.
    /// Constructs the standard JSON-RPC envelope with method name, parameters, and unique request ID.
    private func buildRequestJson(method:String, args:Any? = nil) throws -> Data? {
        var result: [String : Any] = [
            "jsonrpc": "2.0",
            "method": method
        ]
        // params
        if (args != nil) {
            result["params"] = args
        }
        // id
        result["id"] = UUID().uuidString
        return try? JSONSerialization.data(withJSONObject: result)
    }
    
    /// Executes HTTP POST request to Soroban RPC endpoint with JSON-RPC 2.0 protocol.
    /// Handles request headers, response validation, and error mapping for all RPC operations.
    private func request(body: Data?) async -> RpcResult {
        guard let url = URL(string: endpoint) else {
            return .failure(error: .requestFailed(message: "Invalid Soroban RPC endpoint URL: \(endpoint)"))
        }
        var urlRequest = URLRequest(url: url)

        requestHeaders.forEach {
            urlRequest.addValue($0.value, forHTTPHeaderField: $0.key)
        }
        urlRequest.addValue("application/json", forHTTPHeaderField: "Content-Type")

        urlRequest.httpMethod = "POST"
        if let body = body {
            urlRequest.httpBody = body
        }

        do {
            let (data, response) = try await urlSession.data(for: urlRequest)

            if enableLogging {
                let log = String(decoding: data, as: UTF8.self)
                print(log)
            }

            guard let httpResponse = response as? HTTPURLResponse else {
                return .failure(error: .requestFailed(message: "Invalid response"))
            }

            var message: String!
            message = String(data: data, encoding: String.Encoding.utf8)
            if message == nil {
                message = HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
            }

            switch httpResponse.statusCode {
            case 200, 201, 202:
                return .success(data: data)
            default:
                return .failure(error: .requestFailed(message: ServiceHelper.requestFailedMessage(status: httpResponse.statusCode, message: message, body: data)))
            }
        } catch {
            return .failure(error: .requestFailed(message: error.localizedDescription))
        }
    }
}
