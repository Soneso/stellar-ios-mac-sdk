//
//  ChallengeServer.swift
//  stellarsdkUnitTests
//

import Foundation
import stellarsdk

/// The challenges of a SEP-10 server on testnet.
struct ChallengeServer {
    let keyPair: KeyPair
    let homeDomain: String
    let webAuthDomain: String

    /// The envelope of a challenge that is valid for five minutes, signed by the server only.
    func challenge(
        for accountId: String,
        memo: Memo = Memo.none,
        clientDomain: (name: String, accountId: String)? = nil,
        sequenceNumber: Int64 = 0,
        validFrom: Date = Date()
    ) throws -> String {
        var operations = [
            ManageDataOperation(sourceAccountId: accountId, name: "\(homeDomain) auth",
                                data: Data(repeating: 0x41, count: 64)),
            ManageDataOperation(sourceAccountId: keyPair.accountId, name: "web_auth_domain",
                                data: Data(webAuthDomain.utf8)),
        ]
        if let clientDomain {
            operations.append(ManageDataOperation(sourceAccountId: clientDomain.accountId, name: "client_domain",
                                                  data: Data(clientDomain.name.utf8)))
        }
        let minTime = UInt64(validFrom.timeIntervalSince1970)
        let transaction = try Transaction(
            // The transaction takes the sequence number after the one of its account.
            sourceAccount: Account(keyPair: keyPair, sequenceNumber: sequenceNumber - 1),
            operations: operations,
            memo: memo,
            preconditions: TransactionPreconditions(timeBounds: TimeBounds(minTime: minTime, maxTime: minTime + 300))
        )
        try transaction.sign(keyPair: keyPair, network: .testnet)
        return try transaction.encodedEnvelope()
    }
}
