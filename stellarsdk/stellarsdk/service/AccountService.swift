//
//  AccountService.swift
//  stellarsdk
//
//  Created by Razvan Chelemen on 29/01/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Result enum for account details requests.
public enum AccountResponseEnum: Sendable {
    /// Successfully retrieved account details from Horizon
    case success(details: AccountResponse)
    /// Failed to retrieve account details, contains error information
    case failure(error: HorizonRequestError)
}

/// Result enum for account data field requests.
public enum DataForAccountResponseEnum: Sendable {
    /// Successfully retrieved account data field value
    case success(details: DataForAccountResponse)
    /// Failed to retrieve account data field, contains error information
    case failure(error: HorizonRequestError)
}

/// Result enum for test account creation requests.
public enum CreateTestAccountResponseEnum: @unchecked Sendable {
    /// Successfully created and funded test account via Friendbot
    case success(details: Any)
    /// Failed to create test account, contains error information
    case failure(error: HorizonRequestError)
}

/// Service for querying account information from the Stellar Horizon API.
///
/// The AccountService provides methods to retrieve account details, query account data fields,
/// filter accounts by various criteria, and create test accounts on testnet and futurenet.
///
/// Example usage:
/// ```swift
/// let sdk = StellarSDK()
///
/// // Get account details
/// let accountResponse = await sdk.accounts.getAccountDetails(accountId: "GACCOUNT...")
/// switch accountResponse {
/// case .success(let account):
///     print("Sequence: \(account.sequenceNumber)")
///     print("Balances: \(account.balances)")
/// case .failure(let error):
///     print("Error: \(error)")
/// }
///
/// // Query accounts holding a specific asset
/// let assetAccounts = await sdk.accounts.getAccounts(
///     asset: "USD:GISSUER...",
///     limit: 20
/// )
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - AccountResponse for the account data structure
open class AccountService: @unchecked Sendable {
    let serviceHelper: ServiceHelper
    let jsonDecoder = JSONDecoder()
    
    private init() {
        serviceHelper = ServiceHelper(baseURL: "")
    }
    
    init(baseURL: String) {
        serviceHelper = ServiceHelper(baseURL: baseURL)
    }
    
    /// Retrieves detailed information about a single Stellar account.
    ///
    /// Returns account data including balances, signers, thresholds, flags, sequence number,
    /// and other account properties. Supports both regular accounts (G-addresses) and
    /// muxed accounts (M-addresses).
    ///
    /// - Parameter accountId: The Stellar account ID (public key). Accepts G-addresses for regular
    ///                        accounts or M-addresses for muxed accounts. For muxed accounts, the
    ///                        underlying ed25519 account is queried automatically.
    ///
    /// - Returns: AccountResponseEnum with account details on success or error on failure
    ///
    /// Example:
    /// ```swift
    /// let response = await sdk.accounts.getAccountDetails(accountId: "GACCOUNT...")
    /// switch response {
    /// case .success(let account):
    ///     print("Sequence: \(account.sequenceNumber)")
    ///     for balance in account.balances {
    ///         print("\(balance.assetCode): \(balance.balance)")
    ///     }
    /// case .failure(let error):
    ///     print("Error: \(error)")
    /// }
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    open func getAccountDetails(accountId: String) async -> AccountResponseEnum {
        if let refusal = ServiceHelper.secretSeedRefusal(["accountId": accountId]) {
            return .failure(error: refusal)
        }
        var requestPath = "/accounts/\(accountId.urlPathEncoded)"
        if accountId.hasPrefix("M"), let mux = try? accountId.decodeMuxedAccount() {
            requestPath = "/accounts/\(mux.ed25519AccountId.urlPathEncoded)"
        }
        let result = await serviceHelper.GETRequestWithPath(path: requestPath)
        switch result {
        case .success(let data):
            do {
                let responseMessage = try self.jsonDecoder.decode(AccountResponse.self, from: data)
                return .success(details:responseMessage)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error:error)
        }
    }

    /// Retrieves a specific data entry from an account's key-value store.
    ///
    /// Each Stellar account can store arbitrary key-value pairs using the ManageDataOperation.
    /// This method retrieves the base64-encoded value for a given key. Returns 404 if the
    /// account doesn't exist or the key is not found.
    ///
    /// - Parameters:
    ///   - accountId: The Stellar account ID containing the data entry
    ///   - key: The name of the data field to retrieve
    ///
    /// - Returns: DataForAccountResponseEnum with the base64-encoded value on success or error on failure
    ///
    /// Example:
    /// ```swift
    /// let response = await sdk.accounts.getDataForAccount(
    ///     accountId: "GACCOUNT...",
    ///     key: "user_email"
    /// )
    /// switch response {
    /// case .success(let data):
    ///     // Decode base64 value
    ///     if let decoded = Data(base64Encoded: data.value) {
    ///         print("Value: \(String(data: decoded, encoding: .utf8) ?? "")")
    ///     }
    /// case .failure(let error):
    ///     print("Error: \(error)")
    /// }
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    /// - ManageDataOperation for setting account data
    open func getDataForAccount(accountId: String, key: String) async -> DataForAccountResponseEnum {
        if let refusal = ServiceHelper.secretSeedRefusal(["accountId": accountId]) {
            return .failure(error: refusal)
        }
        let requestPath = "/accounts/\(accountId.urlPathEncoded)/data/\(key.urlPathEncoded)"
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath)
        switch result {
        case .success(let data):
            do {
                let responseMessage = try self.jsonDecoder.decode(DataForAccountResponse.self, from: data)
                return .success(details:responseMessage)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error:error)
        }
    }
    
    /// Creates and funds a test account on Stellar's testnet using Friendbot.
    ///
    /// Friendbot is a service that creates and funds new accounts on testnet with 10,000 XLM.
    /// This is useful for testing and development. Only works on testnet, not on the public network.
    ///
    /// - Parameter accountId: A Stellar account ID (public key starting with G). Generate using
    ///                        KeyPair.generateRandomKeyPair().accountId
    ///
    /// - Returns: `.success` with Friendbot's JSON answer when it funded the account, otherwise `.failure`.
    ///            The error's message is the text of Friendbot's refusal, and `horizonErrorResponse` has
    ///            its title and detail when that text is a problem document. Friendbot also refuses an
    ///            account that already holds the starting balance, with `.badRequest`.
    ///
    /// Example:
    /// ```swift
    /// // Generate a new keypair
    /// let keyPair = try KeyPair.generateRandomKeyPair()
    /// let accountId = keyPair.accountId
    ///
    /// // Create and fund the account on testnet
    /// let response = await sdk.accounts.createTestAccount(accountId: accountId)
    /// switch response {
    /// case .success:
    ///     print("Test account created: \(accountId)")
    /// case .failure(let error):
    ///     print("Error: \(error)")
    /// }
    /// ```
    ///
    /// See also:
    /// - createFutureNetTestAccount for creating accounts on futurenet
    /// - [Stellar developer docs](https://developers.stellar.org)
    open func createTestAccount(accountId:String) async -> CreateTestAccountResponseEnum {
        return await fundTestAccount(accountId: accountId, friendbotUrl: "https://horizon-testnet.stellar.org/friendbot")
    }
    
    /// Creates and funds a test account on Stellar's futurenet using Friendbot.
    ///
    /// Futurenet is used for testing upcoming protocol features before they reach testnet.
    /// This method creates and funds new accounts on futurenet for early testing.
    ///
    /// - Parameter accountId: A Stellar account ID (public key starting with G). Generate using
    ///                        KeyPair.generateRandomKeyPair().accountId
    ///
    /// - Returns: `.success` with Friendbot's JSON answer when it funded the account, otherwise `.failure`.
    ///            The error's message is the text of Friendbot's refusal, and `horizonErrorResponse` has
    ///            its title and detail when that text is a problem document. Friendbot also refuses an
    ///            account that already holds the starting balance, with `.badRequest`.
    ///
    /// Example:
    /// ```swift
    /// let keyPair = try KeyPair.generateRandomKeyPair()
    /// let response = await sdk.accounts.createFutureNetTestAccount(accountId: keyPair.accountId)
    /// switch response {
    /// case .success:
    ///     print("Futurenet account created")
    /// case .failure(let error):
    ///     print("Error: \(error)")
    /// }
    /// ```
    ///
    /// See also:
    /// - createTestAccount for creating accounts on testnet
    open func createFutureNetTestAccount(accountId:String) async -> CreateTestAccountResponseEnum {
        return await fundTestAccount(accountId: accountId, friendbotUrl: "https://friendbot-futurenet.stellar.org")
    }

    /// Requests the funding of an account from the Friendbot at `friendbotUrl`.
    private func fundTestAccount(accountId: String, friendbotUrl: String) async -> CreateTestAccountResponseEnum {
        if let refusal = ServiceHelper.secretSeedRefusal(["accountId": accountId]) {
            return .failure(error: refusal)
        }
        let result = await serviceHelper.GETRequestFromUrl(url: "\(friendbotUrl)?addr=\(accountId.urlQueryValueEncoded)")
        switch result {
        case .success(let data):
            do {
                return .success(details: try JSONSerialization.jsonObject(with: data))
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
        case .failure(let error):
            return .failure(error: error)
        }
    }
    
    /// Queries accounts with optional filtering by signer, asset, sponsor, or liquidity pool.
    ///
    /// This endpoint allows you to search for accounts that match specific criteria. All filter
    /// parameters are optional - use them individually or in combination to narrow your search.
    /// Results are returned as a paginated list.
    ///
    /// - Parameters:
    ///   - signer: Filter accounts that have this account as a signer
    ///   - asset: Filter accounts with trustlines to this asset. Use canonical form "CODE:ISSUER"
    ///            (e.g., "USD:GISSUER...") or "native" for XLM. See SEP-0011 for asset representation.
    ///   - sponsor: Filter accounts sponsored by this account ID
    ///   - liquidityPoolId: Filter accounts participating in this liquidity pool (L-address or hex)
    ///   - cursor: Pagination cursor to start from. Use nil to start from the beginning.
    ///   - order: Sort order - .ascending or .descending. Default is ascending.
    ///   - limit: Maximum number of records per page. Default is 10, maximum is 200.
    ///
    /// - Returns: PageResponse containing matching accounts or error
    ///
    /// Example:
    /// ```swift
    /// import stellarsdk
    ///
    /// let sdk = StellarSDK()
    ///
    /// // Find accounts holding a specific asset
    /// let response = await sdk.accounts.getAccounts(
    ///     asset: "USDC:GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN",
    ///     limit: 50
    /// )
    /// switch response {
    /// case .success(var page):
    ///     // Scan while the current page has records.
    ///     scan: while page.hasNextPage() {
    ///         for account in page.records {
    ///             print("Account: \(account.accountId)")
    ///         }
    ///         switch await page.getNextPage() {
    ///         case .success(let nextPage):
    ///             page = nextPage
    ///         case .failure(let error):
    ///             print("Error: \(error)")
    ///             break scan
    ///         }
    ///     }
    /// case .failure(let error):
    ///     print("Error: \(error)")
    /// }
    ///
    /// // Find accounts with a specific signer
    /// let signerAccounts = await sdk.accounts.getAccounts(
    ///     signer: "GSIGNER...",
    ///     order: .descending
    /// )
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    /// - PageResponse for pagination methods
    open func getAccounts(signer:String? = nil, asset:String? = nil, sponsor:String? = nil, liquidityPoolId:String? = nil, cursor:String? = nil, order:Order? = nil, limit:Int? = nil) async -> PageResponse<AccountResponse>.ResponseEnum {
        if let refusal = ServiceHelper.secretSeedRefusal(["signer": signer, "sponsor": sponsor, "liquidityPoolId": liquidityPoolId]) {
            return .failure(error: refusal)
        }
        var requestPath = "/accounts"
        
        var params = Dictionary<String,String>()
        params["signer"] = signer
        params["asset"] = asset
        params["sponsor"] = sponsor
        var lidHex = liquidityPoolId
        if liquidityPoolId != nil && liquidityPoolId!.hasPrefix("L"),
            let id = try? liquidityPoolId!.decodeLiquidityPoolIdToHex() {
            lidHex = id
        }
        params["liquidity_pool"] = lidHex
        params["cursor"] = cursor
        params["order"] = order?.rawValue
        if let limit = limit { params["limit"] = String(limit) }
        
        if let pathParams = params.stringFromHttpParameters(),
           pathParams.count > 0 {
            requestPath += "?\(pathParams)"
        }
        
        return await getAccountsFromUrl(url: serviceHelper.requestUrlWithPath(path: requestPath))
    }
    
    /// Loads accounts from a specific URL.
    ///
    /// Used internally for pagination. Can be called directly with URLs from PageResponse
    /// links (e.g., next, prev) to navigate paginated results.
    ///
    /// - Parameter url: The complete URL to fetch accounts from. Typically obtained from
    ///                  PageResponse.links.next.href or PageResponse.links.prev.href
    ///
    /// - Returns: PageResponse containing accounts or error
    ///
    /// Example:
    /// ```swift
    /// // Manual pagination using URL
    /// let nextUrl = accountsPage.links.next.href
    /// let nextPage = await sdk.accounts.getAccountsFromUrl(url: nextUrl)
    /// ```
    ///
    /// See also:
    /// - PageResponse.getNextPage for automatic pagination
    open func getAccountsFromUrl(url:String) async -> PageResponse<AccountResponse>.ResponseEnum {
        let result = await serviceHelper.GETRequestFromUrl(url: url)
        switch result {
        case .success(let data):
            do {
                let accounts = try self.jsonDecoder.decode(PageResponse<AccountResponse>.self, from: data)
                return .success(page: accounts)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
        case .failure(let error):
            return .failure(error:error)
        }
    }

    /// Streams the state of a single Stellar account using Server-Sent Events (SSE).
    ///
    /// Horizon sends the complete current state of the account, including balances, signers, thresholds,
    /// sequence number, and other properties, when a connection starts and again after each reconnect,
    /// about once a minute with Horizon's default connection timeout. Changes in between are not
    /// delivered one by one. An app that needs them at once streams the payments or the effects of the
    /// account with `PaymentsService.stream(for:)` or `EffectsService.stream(for:)`.
    ///
    /// The stream automatically reconnects if the connection is lost. Use the returned AccountStreamItem
    /// to receive updates via the onReceive callback and close the stream when finished.
    ///
    /// - Parameter accountId: The Stellar account ID (public key). Accepts G-addresses for regular
    ///                        accounts or M-addresses for muxed accounts. For muxed accounts, the
    ///                        underlying ed25519 account is streamed automatically.
    ///
    /// - Returns: AccountStreamItem for receiving account updates and controlling the stream
    ///
    /// Example:
    /// ```swift
    /// let accountStream = sdk.accounts.streamAccount(accountId: "GACCOUNT...")
    ///
    /// accountStream.onReceive { response in
    ///     switch response {
    ///     case .open:
    ///         print("Stream connected")
    ///     case .response(id: let id, data: let account):
    ///         print("Account update - Sequence: \(account.sequenceNumber)")
    ///         for balance in account.balances {
    ///             print("\(balance.assetCode ?? "XLM"): \(balance.balance)")
    ///         }
    ///     case .error(let error):
    ///         print("Stream error: \(error)")
    ///     }
    /// }
    ///
    /// // Keep accountStream in a property: events arrive only as long as your app holds it.
    /// // Call accountStream.closeStream() when your app no longer needs the updates.
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    /// - AccountStreamItem for stream control methods
    /// - AccountResponse for the account data structure
    open func streamAccount(accountId: String) -> AccountStreamItem {
        if let refusal = ServiceHelper.secretSeedRefusal(["accountId": accountId]) {
            return AccountStreamItem(failure: refusal)
        }
        var requestPath = "/accounts/\(accountId.urlPathEncoded)"
        if accountId.hasPrefix("M"), let mux = try? accountId.decodeMuxedAccount() {
            requestPath = "/accounts/\(mux.ed25519AccountId.urlPathEncoded)"
        }
        let streamUrl = serviceHelper.requestUrlWithPath(path: requestPath)
        return AccountStreamItem(requestUrl: streamUrl)
    }

    /// Streams real-time updates for a specific data entry on a Stellar account using Server-Sent Events (SSE).
    ///
    /// Creates a persistent connection to Horizon that delivers updates whenever the specified data entry
    /// changes on the Stellar network. Each update contains the current base64-encoded value for the key.
    ///
    /// Accounts can store arbitrary key-value pairs (up to 64 bytes per value) using the ManageDataOperation.
    /// This stream allows you to monitor changes to a specific key in real-time.
    ///
    /// The stream automatically reconnects if the connection is lost. Use the returned AccountDataStreamItem
    /// to receive updates via the onReceive callback and close the stream when finished.
    ///
    /// - Parameters:
    ///   - accountId: The Stellar account ID containing the data entry
    ///   - key: The name of the data field to stream
    ///
    /// - Returns: AccountDataStreamItem for receiving data updates and controlling the stream
    ///
    /// Example:
    /// ```swift
    /// let dataStream = sdk.accounts.streamAccountData(
    ///     accountId: "GACCOUNT...",
    ///     key: "user_settings"
    /// )
    ///
    /// dataStream.onReceive { response in
    ///     switch response {
    ///     case .open:
    ///         print("Stream connected")
    ///     case .response(id: let id, data: let dataEntry):
    ///         // Decode base64 value
    ///         if let decoded = Data(base64Encoded: dataEntry.value) {
    ///             let value = String(data: decoded, encoding: .utf8) ?? ""
    ///             print("Data updated - Value: \(value)")
    ///         }
    ///     case .error(let error):
    ///         print("Stream error: \(error)")
    ///     }
    /// }
    ///
    /// // Keep dataStream in a property: events arrive only as long as your app holds it.
    /// // Call dataStream.closeStream() when your app no longer needs the updates.
    /// ```
    ///
    /// See also:
    /// - [Stellar developer docs](https://developers.stellar.org)
    /// - AccountDataStreamItem for stream control methods
    /// - DataForAccountResponse for the data entry structure
    /// - ManageDataOperation for setting account data
    open func streamAccountData(accountId: String, key: String) -> AccountDataStreamItem {
        if let refusal = ServiceHelper.secretSeedRefusal(["accountId": accountId]) {
            return AccountDataStreamItem(failure: refusal)
        }
        let requestPath = "/accounts/\(accountId.urlPathEncoded)/data/\(key.urlPathEncoded)"
        let streamUrl = serviceHelper.requestUrlWithPath(path: requestPath)
        return AccountDataStreamItem(requestUrl: streamUrl)
    }
}
