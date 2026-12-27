//
//  TransferServerService.swift
//  stellarsdk
//
//  Created by Razvan Chelemen on 07/09/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Result enum for creating a TransferServerService instance from a domain's stellar.toml file.
public enum TransferServerServiceForDomainEnum: Sendable {
    /// Successfully created TransferServerService instance with endpoint from stellar.toml.
    case success(response: TransferServerService)
    /// Failed to create service due to invalid domain, malformed TOML, or missing TRANSFER_SERVER.
    case failure(error: TransferServerError)
}

/// Result enum for SEP-6 deposit requests.
public enum DepositResponseEnum: Sendable {
    /// Successfully initiated deposit, with instructions for transferring external assets to the anchor if it
    /// has them already. Otherwise they come with `GET /transaction`.
    case success(response: DepositResponse)
    /// Failed to initiate deposit due to authentication, validation, or anchor service error.
    case failure(error: TransferServerError)
}

/// Result enum for SEP-6 withdrawal requests.
public enum WithdrawResponseEnum: Sendable {
    /// Successfully initiated withdrawal with instructions for receiving off-chain assets from anchor.
    case success(response: WithdrawResponse)
    /// Failed to initiate withdrawal due to authentication, validation, or anchor service error.
    case failure(error: TransferServerError)
}

/// Result enum for SEP-6 anchor information requests.
public enum AnchorInfoResponseEnum: Sendable {
    /// Successfully retrieved anchor capabilities including supported assets and operations.
    case success(response: AnchorInfoResponse)
    /// Failed to retrieve anchor info due to network or anchor service error.
    case failure(error: TransferServerError)
}

/// Result enum for SEP-6 transaction history requests.
public enum AnchorTransactionsResponseEnum: Sendable {
    /// Successfully retrieved list of deposit and withdrawal transactions with current status.
    case success(response: AnchorTransactionsResponse)
    /// Failed to retrieve transaction history due to authentication or anchor service error.
    case failure(error: TransferServerError)
}

/// Result enum for SEP-6 individual transaction requests.
public enum AnchorTransactionResponseEnum: Sendable {
    /// Successfully retrieved detailed status and information for the requested transaction.
    case success(response: AnchorTransactionResponse)
    /// Failed to retrieve transaction details due to authentication or anchor service error.
    case failure(error: TransferServerError)
}

/// Result enum for SEP-6 fee calculation requests (deprecated, use SEP-38 /price endpoint).
public enum AnchorFeeResponseEnum: Sendable {
    /// Successfully retrieved calculated fee for the specified deposit or withdrawal operation.
    case success(response: AnchorFeeResponse)
    /// Failed to calculate fee due to invalid parameters or anchor service error.
    case failure(error: TransferServerError)
}

/// Implements SEP-0006 - Deposit and Withdrawal API.
///
/// This class provides programmatic deposit and withdrawal functionality for Stellar assets
/// without requiring user interaction in a web interface. Unlike SEP-0024, SEP-6 is designed
/// for automated workflows and server-to-server integrations.
///
/// ## Key Differences from SEP-0024
///
/// - **SEP-6**: Programmatic API for automation (no user web interface)
/// - **SEP-24**: Interactive flows with hosted web UI for user input
///
/// ## Typical Workflow
///
/// ```swift
/// // Initialize service
/// let result = await TransferServerService.forDomain(domain: "https://testanchor.stellar.org")
/// guard case .success(let service) = result else { return }
///
/// // Get info about supported assets
/// let info = await service.info()
///
/// // Deposit flow
/// var depositRequest = DepositRequest(
///     assetCode: "USDC",
///     account: accountId,
///     jwt: jwtToken
/// )
/// depositRequest.fundingMethod = "SEPA" // one of the asset's fundingMethods in info
/// let depositResult = await service.deposit(request: depositRequest)
///
/// // Withdraw flow
/// var withdrawRequest = WithdrawRequest(
///     type: "bank_account",
///     assetCode: "USDC",
///     jwt: jwtToken
/// )
/// withdrawRequest.fundingMethod = "bank_account"
/// withdrawRequest.account = accountId
/// withdrawRequest.dest = "123456789" // Bank account number
/// let withdrawResult = await service.withdraw(request: withdrawRequest)
/// ```
///
/// ## Exchange Operations
///
/// SEP-6 supports asset conversion during deposit/withdrawal using SEP-38 quotes:
///
/// ```swift
/// // Deposit with exchange (e.g., receive BRL, send USDC to Stellar)
/// let exchangeRequest = DepositExchangeRequest(
///     destinationAsset: "USDC",
///     sourceAsset: "iso4217:BRL",
///     amount: "1000",
///     account: accountId,
///     jwt: jwtToken
/// )
/// let result = await service.depositExchange(request: exchangeRequest)
/// ```
///
/// See also:
/// - [SEP-0006 Specification](https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0006.md)
/// - [InteractiveService] for SEP-24 (interactive flows)
/// - [WebAuthenticator] for SEP-10 authentication
public final class TransferServerService: @unchecked Sendable {

    /// The base URL of the SEP-6 transfer server endpoint for programmatic deposit and withdrawal.
    public let transferServiceAddress: String
    private let serviceHelper: ServiceHelper
    private let jsonDecoder = JSONDecoder()

    /// Initializes a SEP-6 transfer server service with the specified endpoint address.
    ///
    /// - Parameter serviceAddress: The base URL of the transfer server, trailing slashes are automatically removed
    public init(serviceAddress:String) {

        if (serviceAddress.hasSuffix("/")) {
            self.transferServiceAddress = String(serviceAddress.dropLast())
        } else {
            self.transferServiceAddress = serviceAddress
        }

        serviceHelper = ServiceHelper(baseURL: self.transferServiceAddress)
        jsonDecoder.dateDecodingStrategy = .formatted(DateFormatter.iso8601)
    }
    
    /// Creates a TransferServerService instance based on information from the stellar.toml file for a given domain.
    ///
    /// Fetches the stellar.toml file from the domain and extracts the TRANSFER_SERVER URL.
    /// The load follows the rules of `StellarToml.from(domain:secure:)` and returns `.invalidToml`
    /// when it fails.
    ///
    /// - Parameter domain: The domain to fetch stellar.toml from (e.g., "https://example.com")
    /// - Returns: TransferServerServiceForDomainEnum with the service instance or an error
    public static func forDomain(domain:String) async -> TransferServerServiceForDomainEnum {
        let transferServerKey = "TRANSFER_SERVER"
        
        guard let url = URL(string: "\(domain)/.well-known/stellar.toml") else {
            return .failure(error: .invalidDomain)
        }
        
        do {
            let tomlString = try await StellarTomlLoader.load(url: url)
            let toml = try Toml(withString: tomlString)
            if let transferServerAddress = toml.string(transferServerKey) {
                let transferServerService = TransferServerService(serviceAddress: transferServerAddress)
                return .success(response: transferServerService)
            } else {
                return .failure(error: .noTransferServerSet)
            }
            
        } catch {
            return .failure(error: .invalidToml)
        }
    }

    /// Initiates a SEP-6 deposit flow to convert external assets into Stellar tokens via an anchor.
    ///
    /// - Parameter request: Deposit request containing asset code, destination account, and optional parameters
    /// - Returns: DepositResponseEnum with instructions for transferring external assets to the anchor if it has them
    ///   already (otherwise they come with `GET /transaction`), or an error
    public func deposit(request: DepositRequest) async -> DepositResponseEnum {
        var requestPath = "/deposit?asset_code=\(request.assetCode.urlQueryValueEncoded)&account=\(request.account.urlQueryValueEncoded)"
        if let memoType = request.memoType {
            requestPath += "&memo_type=\(memoType.urlQueryValueEncoded)"
        }
        if let memo = request.memo {
            requestPath += "&memo=\(memo.urlQueryValueEncoded)"
        }
        if let emailAddress = request.emailAddress {
            requestPath += "&email_address=\(emailAddress.urlQueryValueEncoded)"
        }
        if let type = request.type {
            requestPath += "&type=\(type.urlQueryValueEncoded)"
        }
        if let fundingMethod = request.fundingMethod {
            requestPath += "&funding_method=\(fundingMethod.urlQueryValueEncoded)"
        }
        if let walletName = request.walletName {
            requestPath += "&wallet_name=\(walletName.urlQueryValueEncoded)"
        }
        if let walletUrl = request.walletUrl {
            requestPath += "&wallet_url=\(walletUrl.urlQueryValueEncoded)"
        }
        if let lang = request.lang {
            requestPath += "&lang=\(lang.urlQueryValueEncoded)"
        }
        if let onChangeCallback = request.onChangeCallback {
            requestPath += "&on_change_callback=\(onChangeCallback.urlQueryValueEncoded)"
        }
        if let amount = request.amount {
            requestPath += "&amount=\(amount.urlQueryValueEncoded)"
        }
        if let countryCode = request.countryCode {
            requestPath += "&country_code=\(countryCode.urlQueryValueEncoded)"
        }
        if let claimableBalanceSupported = request.claimableBalanceSupported {
            requestPath += "&claimable_balance_supported=\(claimableBalanceSupported)"
        }
        if let customerId = request.customerId {
            requestPath += "&customer_id=\(customerId.urlQueryValueEncoded)"
        }
        if let locationId = request.locationId {
            requestPath += "&location_id=\(locationId.urlQueryValueEncoded)"
        }
        if let extraFields = request.extraFields {
            extraFields.forEach {
                requestPath += "&\($0.key.urlQueryValueEncoded)=\($0.value.urlQueryValueEncoded)"
            }
        }
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath, jwtToken: request.jwt)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(DepositResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error))
        }
    }
    
    /// Initiates a SEP-6 deposit with asset conversion using SEP-38 quotes for non-equivalent token exchange.
    ///
    /// - Parameter request: Exchange deposit request specifying source asset, destination asset, amount, and account
    /// - Returns: DepositResponseEnum with instructions for transferring external assets to the anchor if it has them
    ///   already (otherwise they come with `GET /transaction`), or an error
    public func depositExchange(request: DepositExchangeRequest) async -> DepositResponseEnum {
        var requestPath = "/deposit-exchange?destination_asset=\(request.destinationAsset.urlQueryValueEncoded)&source_asset=\(request.sourceAsset.urlQueryValueEncoded)&amount=\(request.amount.urlQueryValueEncoded)&account=\(request.account.urlQueryValueEncoded)"
        if let quoteId = request.quoteId {
            requestPath += "&quote_id=\(quoteId.urlQueryValueEncoded)"
        }
        if let memoType = request.memoType {
            requestPath += "&memo_type=\(memoType.urlQueryValueEncoded)"
        }
        if let memo = request.memo {
            requestPath += "&memo=\(memo.urlQueryValueEncoded)"
        }
        if let emailAddress = request.emailAddress {
            requestPath += "&email_address=\(emailAddress.urlQueryValueEncoded)"
        }
        if let type = request.type {
            requestPath += "&type=\(type.urlQueryValueEncoded)"
        }
        if let fundingMethod = request.fundingMethod {
            requestPath += "&funding_method=\(fundingMethod.urlQueryValueEncoded)"
        }
        if let walletName = request.walletName {
            requestPath += "&wallet_name=\(walletName.urlQueryValueEncoded)"
        }
        if let walletUrl = request.walletUrl {
            requestPath += "&wallet_url=\(walletUrl.urlQueryValueEncoded)"
        }
        if let lang = request.lang {
            requestPath += "&lang=\(lang.urlQueryValueEncoded)"
        }
        if let onChangeCallback = request.onChangeCallback {
            requestPath += "&on_change_callback=\(onChangeCallback.urlQueryValueEncoded)"
        }
        if let countryCode = request.countryCode {
            requestPath += "&country_code=\(countryCode.urlQueryValueEncoded)"
        }
        if let claimableBalanceSupported = request.claimableBalanceSupported {
            requestPath += "&claimable_balance_supported=\(claimableBalanceSupported)"
        }
        if let customerId = request.customerId {
            requestPath += "&customer_id=\(customerId.urlQueryValueEncoded)"
        }
        if let locationId = request.locationId {
            requestPath += "&location_id=\(locationId.urlQueryValueEncoded)"
        }
        if let extraFields = request.extraFields {
            extraFields.forEach {
                requestPath += "&\($0.key.urlQueryValueEncoded)=\($0.value.urlQueryValueEncoded)"
            }
        }
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath, jwtToken: request.jwt)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(DepositResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error))
        }
    }
    
    /// Initiates a SEP-6 withdrawal flow to convert Stellar tokens into off-chain assets via an anchor.
    ///
    /// - Parameter request: Withdrawal request with asset code, withdrawal type, destination, and optional account details
    /// - Returns: WithdrawResponseEnum with instructions for receiving off-chain assets, or an error
    public func withdraw(request: WithdrawRequest) async -> WithdrawResponseEnum {
        var requestPath = "/withdraw?type=\(request.type.urlQueryValueEncoded)&asset_code=\(request.assetCode.urlQueryValueEncoded)"
        if let fundingMethod = request.fundingMethod {
            requestPath += "&funding_method=\(fundingMethod.urlQueryValueEncoded)"
        }
        if let dest = request.dest {
            requestPath += "&dest=\(dest.urlQueryValueEncoded)"
        }
        if let destExtra = request.destExtra {
            requestPath += "&dest_extra=\(destExtra.urlQueryValueEncoded)"
        }
        if let account = request.account {
            requestPath += "&account=\(account.urlQueryValueEncoded)"
        }
        if let memo = request.memo {
            requestPath += "&memo=\(memo.urlQueryValueEncoded)"
        }
        if let memoType = request.memoType {
            requestPath += "&memo_type=\(memoType.urlQueryValueEncoded)"
        }
        if let walletName = request.walletName {
            requestPath += "&wallet_name=\(walletName.urlQueryValueEncoded)"
        }
        if let walletUrl = request.walletUrl {
            requestPath += "&wallet_url=\(walletUrl.urlQueryValueEncoded)"
        }
        if let lang = request.lang {
            requestPath += "&lang=\(lang.urlQueryValueEncoded)"
        }
        if let onChangeCallback = request.onChangeCallback {
            requestPath += "&on_change_callback=\(onChangeCallback.urlQueryValueEncoded)"
        }
        if let amount = request.amount {
            requestPath += "&amount=\(amount.urlQueryValueEncoded)"
        }
        if let countryCode = request.countryCode {
            requestPath += "&country_code=\(countryCode.urlQueryValueEncoded)"
        }
        if let refundMemo = request.refundMemo {
            requestPath += "&refund_memo=\(refundMemo.urlQueryValueEncoded)"
        }
        if let refundMemoType = request.refundMemoType {
            requestPath += "&refund_memo_type=\(refundMemoType.urlQueryValueEncoded)"
        }
        if let customerId = request.customerId {
            requestPath += "&customer_id=\(customerId.urlQueryValueEncoded)"
        }
        if let locationId = request.locationId {
            requestPath += "&location_id=\(locationId.urlQueryValueEncoded)"
        }
        if let extraFields = request.extraFields {
            extraFields.forEach {
                requestPath += "&\($0.key.urlQueryValueEncoded)=\($0.value.urlQueryValueEncoded)"
            }
        }
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath, jwtToken: request.jwt)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(WithdrawResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error)) 
        }
    }
    
    /// Initiates a SEP-6 withdrawal with asset conversion using SEP-38 quotes for non-equivalent token exchange.
    ///
    /// - Parameter request: Exchange withdrawal request specifying source asset, destination asset, amount, and withdrawal details
    /// - Returns: WithdrawResponseEnum with conversion details and instructions, or an error
    public func withdrawExchange(request: WithdrawExchangeRequest) async -> WithdrawResponseEnum {
        var requestPath = "/withdraw-exchange?type=\(request.type.urlQueryValueEncoded)&source_asset=\(request.sourceAsset.urlQueryValueEncoded)&destination_asset=\(request.destinationAsset.urlQueryValueEncoded)&amount=\(request.amount.urlQueryValueEncoded)"
        if let fundingMethod = request.fundingMethod {
            requestPath += "&funding_method=\(fundingMethod.urlQueryValueEncoded)"
        }
        if let quoteId = request.quoteId {
            requestPath += "&quote_id=\(quoteId.urlQueryValueEncoded)"
        }
        if let dest = request.dest {
            requestPath += "&dest=\(dest.urlQueryValueEncoded)"
        }
        if let destExtra = request.destExtra {
            requestPath += "&dest_extra=\(destExtra.urlQueryValueEncoded)"
        }
        if let account = request.account {
            requestPath += "&account=\(account.urlQueryValueEncoded)"
        }
        if let memo = request.memo {
            requestPath += "&memo=\(memo.urlQueryValueEncoded)"
        }
        if let memoType = request.memoType {
            requestPath += "&memo_type=\(memoType.urlQueryValueEncoded)"
        }
        if let walletName = request.walletName {
            requestPath += "&wallet_name=\(walletName.urlQueryValueEncoded)"
        }
        if let walletUrl = request.walletUrl {
            requestPath += "&wallet_url=\(walletUrl.urlQueryValueEncoded)"
        }
        if let lang = request.lang {
            requestPath += "&lang=\(lang.urlQueryValueEncoded)"
        }
        if let onChangeCallback = request.onChangeCallback {
            requestPath += "&on_change_callback=\(onChangeCallback.urlQueryValueEncoded)"
        }
        if let countryCode = request.countryCode {
            requestPath += "&country_code=\(countryCode.urlQueryValueEncoded)"
        }
        if let refundMemo = request.refundMemo {
            requestPath += "&refund_memo=\(refundMemo.urlQueryValueEncoded)"
        }
        if let refundMemoType = request.refundMemoType {
            requestPath += "&refund_memo_type=\(refundMemoType.urlQueryValueEncoded)"
        }
        if let customerId = request.customerId {
            requestPath += "&customer_id=\(customerId.urlQueryValueEncoded)"
        }
        if let locationId = request.locationId {
            requestPath += "&location_id=\(locationId.urlQueryValueEncoded)"
        }
        if let extraFields = request.extraFields {
            extraFields.forEach {
                requestPath += "&\($0.key.urlQueryValueEncoded)=\($0.value.urlQueryValueEncoded)"
            }
        }
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath, jwtToken: request.jwt)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(WithdrawResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error))
        }
    }
    
    /// Retrieves SEP-6 anchor capabilities including supported assets, operations, and authentication requirements.
    ///
    /// - Parameter language: RFC 4646 language code for localized responses, defaults to English
    /// - Parameter jwtToken: Optional SEP-10 authentication token if required by the anchor
    /// - Returns: AnchorInfoResponseEnum with anchor capabilities and configuration, or an error
    public func info(language: String? = nil, jwtToken:String? = nil) async -> AnchorInfoResponseEnum {
        var requestPath = "/info"
        if let language = language {
            requestPath += "?lang=\(language.urlQueryValueEncoded)"
        }
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath, jwtToken: jwtToken)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(AnchorInfoResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error))
        }
    }
    
    /// Retrieves fee information for SEP-6 deposit or withdrawal operations (deprecated, use SEP-38 /price endpoint).
    ///
    /// - Parameter request: Fee request containing operation type, asset code, and transaction amount
    /// - Returns: AnchorFeeResponseEnum with calculated fee details for the specified operation, or an error
    public func fee(request: FeeRequest) async -> AnchorFeeResponseEnum {
        var requestPath = "/fee?operation=\(request.operation.urlQueryValueEncoded)&asset_code=\(request.assetCode.urlQueryValueEncoded)&amount=\(SepRequestAmount.format(request.amount).urlQueryValueEncoded)"

        if let type = request.type {
            requestPath += "&type=\(type.urlQueryValueEncoded)"
        }
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath, jwtToken: request.jwt)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(AnchorFeeResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error))
        }
    }

    /// Retrieves transaction history for SEP-6 deposits and withdrawals filtered by account and asset.
    ///
    /// - Parameter request: Transaction query request with account, asset code, optional filters, and SEP-10 JWT token
    /// - Returns: AnchorTransactionsResponseEnum with list of deposit and withdrawal transactions, or an error
    public func getTransactions(request: AnchorTransactionsRequest) async -> AnchorTransactionsResponseEnum {
        var requestPath = "/transactions?asset_code=\(request.assetCode.urlQueryValueEncoded)&account=\(request.account.urlQueryValueEncoded)"
        if let noOlderThanDate = request.noOlderThan {
            let noOlderThan = DateFormatter.iso8601.string(from: noOlderThanDate)
            requestPath += "&no_older_than=\(noOlderThan.urlQueryValueEncoded)"
        }
        if let limit = request.limit {
            requestPath += "&limit=\(limit)"
        }
        if let kind = request.kind {
            requestPath += "&kind=\(kind.urlQueryValueEncoded)"
        }
        if let pagingId = request.pagingId {
            requestPath += "&paging_id=\(pagingId.urlQueryValueEncoded)"
        }
        if let lang = request.lang {
            requestPath += "&lang=\(lang.urlQueryValueEncoded)"
        }
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath, jwtToken: request.jwt)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(AnchorTransactionsResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error))
        }
    }
    
    /// Retrieves detailed status and information for a specific SEP-6 transaction by ID or Stellar transaction hash.
    ///
    /// - Parameter request: Transaction lookup request with transaction ID, Stellar hash, or external ID, and SEP-10 JWT token
    /// - Returns: AnchorTransactionResponseEnum with detailed transaction status and processing information, or an error
    public func getTransaction(request: AnchorTransactionRequest) async -> AnchorTransactionResponseEnum {
        var requestPath = "/transaction?"

        var first = true
        if let id = request.id {
            requestPath += "id=\(id.urlQueryValueEncoded)"
            first = false
        }
        if let stellarTransactionId = request.stellarTransactionId {
            if !first {
                requestPath += "&"
            }
            requestPath += "stellar_transaction_id=\(stellarTransactionId.urlQueryValueEncoded)"
            first = false
        }
        if let externalTransactionId = request.externalTransactionId {
            if !first {
                requestPath += "&"
            }
            requestPath += "external_transaction_id=\(externalTransactionId.urlQueryValueEncoded)"
            first = false
        }
        if let lang = request.lang {
            if !first {
                requestPath += "&"
            }
            requestPath += "lang=\(lang.urlQueryValueEncoded)"
        }
        
        let result = await serviceHelper.GETRequestWithPath(path: requestPath, jwtToken: request.jwt)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(AnchorTransactionResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error))
        }
    }
    
    /// Corrects values of a SEP-6 transaction that the wallet sent for the `fields` of the anchor's `/info`.
    ///
    /// SEP-6 deprecates these `fields`, so this method is for anchors that still use them. Call it when the
    /// transaction has the status `pending_transaction_info_update`; its `required_info_updates` names the
    /// values to correct. An anchor should reject an update that it did not ask for.
    ///
    /// Corrections of bank and personal data go through SEP-12 with `KycService.putCustomerInfo(request:)`. The
    /// status for them is `pending_customer_info_update`.
    ///
    /// - Parameter id: The anchor's ID of the transaction
    /// - Parameter jwt: SEP-10 authentication token for the transaction owner
    /// - Parameter contentType: HTTP content type for the request body (e.g., application/json or multipart/form-data)
    /// - Parameter body: Encoded request body. For `application/json` it is an object with the member `transaction`, which holds the values by the names in `required_info_updates`, for example `{"transaction": {"dest": "12345678901234"}}`
    /// - Returns: AnchorTransactionResponseEnum with updated transaction details, or an error
    public func patchTransaction(id:String, jwt:String?, contentType:String, body:Data) async -> AnchorTransactionResponseEnum {
        let requestPath = "/transactions/\(id.urlPathEncoded)"
        
        let result = await serviceHelper.PATCHRequestWithPath(path: requestPath, jwtToken: jwt, contentType: contentType, body: body)
        switch result {
        case .success(let data):
            do {
                let response = try self.jsonDecoder.decode(AnchorTransactionResponse.self, from: data)
                return .success(response:response)
            } catch {
                return .failure(error: .parsingResponseFailed(message: error.localizedDescription))
            }
            
        case .failure(let error):
            return .failure(error: self.errorFor(horizonError: error))
        }
    }

    /// Converts Horizon HTTP errors into SEP-6 specific transfer server errors, handling authentication and customer info requirements.
    ///
    /// - Parameter horizonError: The raw HTTP error from the anchor's transfer server endpoint
    /// - Returns: A TransferServerError with parsed customer information needs or authentication requirements
    private func errorFor(horizonError:HorizonRequestError) -> TransferServerError {
        switch horizonError {
        case .forbidden(let message, _):
            if let data = message.data(using: .utf8) {
                do {
                    if let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any], let type = json["type"] as? String {
                        if type == "non_interactive_customer_info_needed" {
                            let response = try self.jsonDecoder.decode(CustomerInformationNeededNonInteractive.self, from: data)
                            return .informationNeeded(response: .nonInteractive(info: response))
                        } else if type == "customer_info_status" {
                            let response = try self.jsonDecoder.decode(CustomerInformationStatus.self, from: data)
                            return.informationNeeded(response: .status(info: response))
                        } else if type == "authentication_required" {
                            return.authenticationRequired
                        } else {
                            return .parsingResponseFailed(message: horizonError.localizedDescription)
                        }
                    }
                } catch let error {
                    return .parsingResponseFailed(message: error.localizedDescription)
                }
            }
        case .requestFailed(let message, _),
             .badRequest(let message, _),
             .notFound(let message, _),
             .notAcceptable(let message, _),
             .beforeHistory(let message, _),
             .rateLimitExceeded(let message, _),
             .internalServerError(let message, _),
             .notImplemented(let message, _),
             .staleHistory(let message, _):
            if let data = message.data(using: .utf8) {
                do {
                    if let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any], let error = json["error"] as? String {
                        return .anchorError(message: error)
                    }
                } catch {
                    return .horizonError(error: horizonError)
                }
            }
        default:
            return .horizonError(error: horizonError)
        }
        return .horizonError(error: horizonError)
    }
    
}
