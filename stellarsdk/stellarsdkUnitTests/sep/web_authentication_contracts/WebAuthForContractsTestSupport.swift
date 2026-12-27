//
//  WebAuthForContractsTestSupport.swift
//  stellarsdkUnitTests
//

import Foundation
import stellarsdk

/// Gives a test class the builders for the authorization entries of a SEP-45 challenge.
protocol ContractChallengeBuilding {}

extension ContractChallengeBuilding {

    /// The argument map of `web_auth_verify`.
    func buildArgsMap(
        account: String,
        homeDomain: String,
        webAuthDomain: String,
        webAuthDomainAccount: String,
        nonce: String,
        clientDomain: String? = nil,
        clientDomainAccount: String? = nil
    ) -> SCValXDR {
        var mapEntries: [SCMapEntryXDR] = []

        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("account"),
            val: SCValXDR.string(account)
        ))
        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("home_domain"),
            val: SCValXDR.string(homeDomain)
        ))
        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("web_auth_domain"),
            val: SCValXDR.string(webAuthDomain)
        ))
        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("web_auth_domain_account"),
            val: SCValXDR.string(webAuthDomainAccount)
        ))
        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("nonce"),
            val: SCValXDR.string(nonce)
        ))

        if let cd = clientDomain {
            mapEntries.append(SCMapEntryXDR(
                key: SCValXDR.symbol("client_domain"),
                val: SCValXDR.string(cd)
            ))
        }

        if let cda = clientDomainAccount {
            mapEntries.append(SCMapEntryXDR(
                key: SCValXDR.symbol("client_domain_account"),
                val: SCValXDR.string(cda)
            ))
        }

        return SCValXDR.map(mapEntries)
    }

    /// The invocation of `functionName` on the contract with `argsMap` as its only argument.
    func buildInvocation(
        contractId: String,
        functionName: String,
        argsMap: SCValXDR,
        subInvocations: [SorobanAuthorizedInvocationXDR] = []
    ) throws -> SorobanAuthorizedInvocationXDR {
        let contractFn = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: contractId),
            functionName: functionName,
            args: [argsMap]
        )

        let function = SorobanAuthorizedFunctionXDR.contractFn(contractFn)
        return SorobanAuthorizedInvocationXDR(
            function: function,
            subInvocations: subInvocations
        )
    }

    /// An authorization entry for the G... or C... address `credentialsAddress`, signed when
    /// `signWith` is given.
    func buildAuthEntry(
        credentialsAddress: String,
        contractId: String,
        functionName: String,
        argsMap: SCValXDR,
        nonce: Int64,
        expirationLedger: UInt32,
        signWith: KeyPair? = nil,
        network: Network = .testnet,
        subInvocations: [SorobanAuthorizedInvocationXDR] = []
    ) throws -> SorobanAuthorizationEntryXDR {
        let address = credentialsAddress.hasPrefix("C")
            ? try SCAddressXDR(contractId: credentialsAddress)
            : try SCAddressXDR(accountId: credentialsAddress)
        let credentials = SorobanCredentialsXDR.address(
            SorobanAddressCredentialsXDR(
                address: address,
                nonce: nonce,
                signatureExpirationLedger: expirationLedger,
                signature: SCValXDR.vec([])
            )
        )

        let invocation = try buildInvocation(
            contractId: contractId,
            functionName: functionName,
            argsMap: argsMap,
            subInvocations: subInvocations
        )

        var entry = SorobanAuthorizationEntryXDR(
            credentials: credentials,
            rootInvocation: invocation
        )

        if let signer = signWith {
            try entry.sign(signer: signer, network: network)
        }

        return entry
    }

    /// The base64 XDR array in which server and client exchange `entries`.
    func encodeAuthEntries(_ entries: [SorobanAuthorizationEntryXDR]) throws -> String {
        Data(try XDREncoder.encode(entries)).base64EncodedString()
    }
}
