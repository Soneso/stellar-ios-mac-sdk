//
//  Sep24TransactionResponseMock.swift
//  stellarsdkTests
//
//  Created by Soneso on 05.02.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import Foundation

class Sep24TransactionResponseMock: ResponsesMock {
    var address: String
    
    init(address:String) {
        self.address = address
        
        super.init()
    }
    
    override func requestMock() -> RequestMock {
        let handler: MockHandler = { [weak self] mock, request in
            guard let self = self else { return "" }
            if mock.variables["id"] == "1234" {
                mock.statusCode = 404
                return "Transaction not found"
            }
            mock.statusCode = 200
            switch mock.variables["id"] {
            case "fee-breakdown":
                return self.feeBreakdown
            case "fee-details-key":
                return self.feeDetailsKey
            case "fee-breakdown-null-details":
                return self.feeBreakdownNullWithDetails
            case "fee-no-breakdown":
                return self.feeNoBreakdown
            case "fee-both-keys":
                return self.feeBothKeys
            case "fee-legacy":
                return self.feeLegacy
            default:
                return self.success
            }
        }
        
        return RequestMock(host: address,
                           path: "/transaction",
                           httpMethod: "GET",
                           mockHandler: handler)
    }

    /// Builds a single-transaction JSON response wrapping the given transaction ID and extra fields.
    private func transactionJson(id: String, extraFields: String) -> String {
        """
        {
          "transaction": {
            "id": "\(id)",
            "kind": "deposit",
            "status": "completed",
            "amount_in": "100.00",
            "amount_out": "91.60",
            "started_at": "2025-01-14T14:22:06Z",
            \(extraFields)
          }
        }
        """
    }

    private var feeBreakdown: String {
        transactionJson(id: "fee-breakdown", extraFields: """
            "fee_details": {
              "total": "8.40",
              "asset": "iso4217:USD",
              "breakdown": [
                {
                  "name": "Service fee",
                  "description": "Anchor processing fee",
                  "amount": "5.00"
                },
                {
                  "name": "Network fee",
                  "amount": "3.40"
                }
              ]
            }
        """)
    }

    private var feeDetailsKey: String {
        transactionJson(id: "fee-details-key", extraFields: """
            "fee_details": {
              "total": "3.50",
              "asset": "stellar:USDC:GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN",
              "details": [
                {
                  "name": "ACH fee",
                  "description": "Bank transfer fee",
                  "amount": "3.50"
                }
              ]
            }
        """)
    }

    private var feeBreakdownNullWithDetails: String {
        transactionJson(id: "fee-breakdown-null-details", extraFields: """
            "fee_details": {
              "total": "2.00",
              "asset": "iso4217:EUR",
              "breakdown": null,
              "details": [
                {
                  "name": "SEPA fee",
                  "amount": "2.00"
                }
              ]
            }
        """)
    }

    private var feeNoBreakdown: String {
        transactionJson(id: "fee-no-breakdown", extraFields: """
            "fee_details": {
              "total": "1.25",
              "asset": "iso4217:USD"
            }
        """)
    }

    private var feeBothKeys: String {
        transactionJson(id: "fee-both-keys", extraFields: """
            "fee_details": {
              "total": "4.00",
              "asset": "iso4217:USD",
              "breakdown": [
                {
                  "name": "Breakdown fee",
                  "description": "From breakdown",
                  "amount": "4.00"
                }
              ],
              "details": [
                {
                  "name": "Details fee",
                  "description": "From details",
                  "amount": "9.99"
                }
              ]
            }
        """)
    }

    private var feeLegacy: String {
        transactionJson(id: "fee-legacy", extraFields: """
            "amount_fee": "5.00",
            "amount_fee_asset": "iso4217:USD"
        """)
    }
    
    let success = """
    { 
        "transaction":
        {
          "id": "82fhs729f63dh0v4",
          "kind": "withdrawal",
          "status": "completed",
          "amount_in": "510",
          "amount_out": "490",
          "amount_fee": "5",
          "started_at": "2025-01-14T14:22:06.391779Z",
          "completed_at": "2025-01-14T14:22:08.491Z",
          "updated_at": "2025-01-14T14:22:07Z",
          "more_info_url": "https://youranchor.com/tx/242523523",
          "stellar_transaction_id": "17a670bc424ff5ce3b386dbfaae9990b66a2a37b4fbe51547e8794962a3f9e6a",
          "external_transaction_id": "1941491",
          "withdraw_anchor_account": "GBANAGOAXH5ONSBI2I6I5LHP2TCRHWMZIAMGUQH2TNKQNCOGJ7GC3ZOL",
          "withdraw_memo": "186384",
          "withdraw_memo_type": "id",
          "refunds": {
            "amount_refunded": "10",
            "amount_fee": "5",
            "payments": [
              {
                "id": "b9d0b2292c4e09e8eb22d036171491e87b8d2086bf8b265874c8d182cb9c9020",
                "id_type": "stellar",
                "amount": "10",
                "fee": "5"
              }
            ]
          }
        }
    }
    """
}
