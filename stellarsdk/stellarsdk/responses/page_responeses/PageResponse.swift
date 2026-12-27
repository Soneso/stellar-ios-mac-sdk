//
//  PageResponse.swift
//  stellarsdk
//
//  Created by Istvan Elekes on 2/12/18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Generic paginated response wrapper for Horizon API list endpoints.
///
/// The Stellar Horizon API returns large result sets as pages to avoid overwhelming
/// clients and servers. PageResponse provides the current page of results along with
/// navigation links to access previous and next pages.
///
/// Pagination uses cursor-based navigation, where each record has a unique paging token.
/// Results are ordered by the specified sort order (ascending or descending).
///
/// Example usage:
/// ```swift
/// import stellarsdk
///
/// let sdk = StellarSDK()
///
/// // Get the first page of an account's transactions
/// let response = await sdk.transactions.getTransactions(
///     forAccount: "GA...",
///     order: .descending,
///     limit: 20
/// )
///
/// switch response {
/// case .success(var page):
///     // Scan while the current page has records.
///     scan: while page.hasNextPage() {
///         for transaction in page.records {
///             print("Hash: \(transaction.transactionHash)")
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
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - PagingLinksResponse for navigation links
public struct PageResponse<Element:Decodable & Sendable>: Decodable, Sendable {

    /// Result enum for paginated responses.
    public enum ResponseEnum: Sendable {
        /// Successfully fetched the requested page of results.
        case success(page: PageResponse)
        /// Failed to fetch the page due to an error.
        case failure(error: HorizonRequestError)
    }

    /// Pagination links for next/prev pages.
    public var links:PagingLinksResponse

    /// Array of records returned in this page.
    public var records:[Element]
    
    // Properties to encode and decode
    enum CodingKeys: String, CodingKey {
        case links = "_links"
        case embeddedRecords = "_embedded"
    }
    
    // The offers are represented by "records" within the _embedded json tag.
    private var embeddedRecords:EmbeddedResponseService
    struct EmbeddedResponseService: Decodable {
        let records: [Element]
        
        init(records:[Element]) {
            self.records = records
        }
    }
    
    /// Creates a new instance by decoding from the given decoder.
    ///
    /// - Parameter decoder: The decoder containing the data
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.links = try values.decode(PagingLinksResponse.self, forKey: .links)
        self.embeddedRecords = try values.decode(EmbeddedResponseService.self, forKey: .embeddedRecords)
        self.records = self.embeddedRecords.records
    }
    
    /// Creates a new instance with the provided records and pagination links.
    ///
    /// - Parameter records: The records for this page
    /// - Parameter links: The pagination links received from the Horizon API
    public init(records: [Element], links:PagingLinksResponse) {
        self.records = records
        self.embeddedRecords = EmbeddedResponseService(records: records)
        self.links = links
    }
    
    /// Checks the current page's previous link without making a request.
    ///
    /// Horizon supplies an empty previous href on trade aggregation pages.
    /// This check does not guarantee that the previous page contains records or that a request succeeds.
    ///
    /// - Returns: false when the current page's previous href is empty; true otherwise.
    public func hasPreviousPage() -> Bool {
        return !links.prev.href.isEmpty
    }
    
    /// Checks whether the current page contains records without making a request.
    ///
    /// The next link remains usable for a later request, for example after waiting for new records.
    /// This check does not guarantee that the next page contains records or that a request succeeds.
    ///
    /// - Returns: false when the current page contains no records; true otherwise.
    public func hasNextPage() -> Bool {
        return !records.isEmpty
    }
    
    /// Fetches the next page from Horizon's link.
    ///
    /// - Returns: ResponseEnum with the next page of results, or an error
    public func getNextPage() async -> PageResponse<Element>.ResponseEnum {
        return await getRecordsFrom(url: links.next.href)
    }
    
    /// Fetches the previous page from Horizon's link, including an empty href.
    ///
    /// - Returns: ResponseEnum with the previous page of results, or an error
    public func getPreviousPage() async -> PageResponse<Element>.ResponseEnum {
        return await getRecordsFrom(url: links.prev.href)
    }
    
    private func getRecordsFrom(url:String) async -> PageResponse<Element>.ResponseEnum {
        switch Element.self {
            case is AssetResponse.Type:
                return convert(await AssetsService(baseURL:"").getAssetsFromUrl(url:url))
            case is AccountResponse.Type:
                return convert(await AccountService(baseURL:"").getAccountsFromUrl(url:url))
            case is TradeResponse.Type:
                return convert(await TradesService(baseURL:"").getTradesFromUrl(url:url))
            case is OfferResponse.Type:
                return convert(await OffersService(baseURL:"").getOffersFromUrl(url:url))
            case is LedgerResponse.Type:
                return convert(await LedgersService(baseURL:"").getLedgersFromUrl(url:url))
            case is OperationResponse.Type:
                return convert(await PaymentsService(baseURL:"").getPaymentsFromUrl(url:url))
            case is TransactionResponse.Type:
                return convert(await TransactionsService(baseURL:"").getTransactionsFromUrl(url:url))
            case is EffectResponse.Type:
                return convert(await EffectsService(baseURL:"").getEffectsFromUrl(url:url))
            case is ClaimableBalanceResponse.Type:
                return convert(await ClaimableBalancesService(baseURL:"").getClaimableBalancesFromUrl(url:url))
            case is LiquidityPoolResponse.Type:
                return convert(await LiquidityPoolsService(baseURL:"").getLiquidityPoolsFromUrl(url:url))
            case is TradeAggregationResponse.Type:
                return convert(await TradeAggregationsService(baseURL:"").getTradeAggregationsFromUrl(url:url))
            default:
                return .failure(error: HorizonRequestError.notImplemented(message: "Page record type not implemented in SDK", horizonErrorResponse: nil))
        }
    }
    
    /// Converts the answer of a service to a page of `Element`.
    ///
    /// The conversion fails when `Element` is a subclass of `Record`, such as `PaymentOperationResponse`,
    /// and the answer holds records of another class.
    private func convert<Record>(_ response: PageResponse<Record>.ResponseEnum) -> PageResponse<Element>.ResponseEnum {
        switch response {
        case .success(let page):
            guard let records = page.records as? [Element] else {
                return .failure(error: HorizonRequestError.parsingResponseFailed(message: "Type mismatch in records"))
            }
            return .success(page: PageResponse(records: records, links: page.links))
        case .failure(let error):
            return .failure(error: error)
        }
    }
}
