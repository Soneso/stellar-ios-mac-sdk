//
//  OZValidation.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

// MARK: - Address validation helpers

/// Validates that the supplied string is a valid Stellar contract address (`C…`).
///
/// Uses full StrKey validation including the CRC16 checksum. Throws when the
/// supplied value is not a syntactically valid contract address.
///
/// - Parameters:
///   - address: The address string to validate.
///   - fieldName: The field name embedded in the error message so callers can
///     identify which input failed validation.
/// - Throws: ``SmartAccountValidationException/InvalidAddress`` when `address` is not a
///   valid contract address.
internal func requireContractAddress(_ address: String, fieldName: String) throws {
    if !address.isValidContractId() {
        throw SmartAccountValidationException.InvalidAddress(
            message: "\(fieldName) must be a valid contract address (C...), got: \(SecretSeedRedaction.keyPositionText(address))"
        )
    }
}

/// Validates that the supplied string is a valid Stellar address (`G…` account
/// or `C…` contract).
///
/// Uses full StrKey validation including the CRC16 checksum. Muxed `M…`
/// addresses are deliberately rejected; only standard ed25519 accounts and
/// contract addresses are accepted.
///
/// - Parameters:
///   - address: The address string to validate.
///   - fieldName: The field name embedded in the error message so callers can
///     identify which input failed validation.
/// - Throws: ``SmartAccountValidationException/InvalidAddress`` when `address` is not a
///   valid Stellar account or contract address.
internal func requireStellarAddress(_ address: String, fieldName: String) throws {
    if !address.isValidEd25519PublicKey() && !address.isValidContractId() {
        throw SmartAccountValidationException.InvalidAddress(
            message: "\(fieldName) must be a valid Stellar address (G... or C...), got: \(SecretSeedRedaction.keyPositionText(address))"
        )
    }
}

/// Returns `true` when the supplied URL is a localhost URL safe for development.
///
/// Parses the URL via `URLComponents` and requires the resolved host to match
/// `localhost`, `127.0.0.1`, or `[::1]` exactly. URLs that smuggle a different
/// host through userinfo (for example `http://localhost:8080@evil.com/`, where
/// RFC 3986 parses `localhost:8080` as userinfo and `evil.com` as the host) are
/// rejected, as are any URLs that carry userinfo at all.
///
/// - Parameter url: The URL string to check.
/// - Returns: `true` when the URL refers to localhost over HTTP, otherwise `false`.
internal func isLocalhostUrl(_ url: String) -> Bool {
    guard let components = URLComponents(string: url),
          components.scheme?.lowercased() == "http" else {
        return false
    }
    guard let host = components.host?.lowercased() else {
        return false
    }
    if host != "localhost" && host != "127.0.0.1" && host != "[::1]" {
        return false
    }
    // why: even with a localhost host, the presence of userinfo signals an
    // attempted host-confusion attack — reject it outright rather than risk
    // a parser disagreement between this check and `URLSession`.
    if components.user != nil || components.password != nil {
        return false
    }
    return true
}

// MARK: - Hashes

/// Whether `candidate` spells a 32-byte hash as exactly 64 ASCII hex digits (`0-9`, `a-f`,
/// `A-F`). `Character.isHexDigit` alone also takes fullwidth digits and letters.
internal func isHex32ByteHash(_ candidate: String) -> Bool {
    return candidate.count == 64 && candidate.allSatisfy { $0.isASCII && $0.isHexDigit }
}

// MARK: - Credential IDs

/// The canonical spelling of WebAuthn credential IDs: unpadded base64url, the form the kit
/// stores records under and compares.
internal enum OZCredentialId {

    /// Decodes `credentialId` and re-encodes it as unpadded base64url, so the padded,
    /// unpadded and standard-alphabet spellings of one credential map to one ID.
    ///
    /// - Throws: ``SmartAccountValidationException/InvalidInput`` when `credentialId` is
    ///   empty or not base64url.
    static func canonical(_ credentialId: String) throws -> String {
        // Pure padding names no bytes, though Foundation decodes "====" to one byte.
        if credentialId.allSatisfy({ $0 == "=" }) {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "Credential ID cannot be empty"
            )
        }
        do {
            return try Data(base64URLEncoded: credentialId).base64URLEncodedString()
        } catch {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "Credential ID must be base64url, got: \(credentialId)",
                cause: error
            )
        }
    }

    /// The `=`-padded spelling of a canonical ID; equal to `canonical` when its length is a
    /// multiple of four. A record an app saved with a padded ID can sit under this key.
    static func paddedSpelling(of canonical: String) -> String {
        let padding = (4 - canonical.count % 4) % 4
        return canonical + String(repeating: "=", count: padding)
    }
}

// MARK: - Function name validation

/// Validates that `targetFn` is non-blank after trimming whitespace and fits a contract
/// symbol, which holds at most ``SCSYMBOL_LIMIT`` UTF-8 bytes.
///
/// - Parameter targetFn: The function name to validate.
/// - Throws: `SmartAccountValidationException.invalidInput` when `targetFn` is empty or
///   whitespace-only, or longer than ``SCSYMBOL_LIMIT`` UTF-8 bytes.
internal func requireNonBlankFunctionNameWithinSymbolLimit(_ targetFn: String) throws {
    if targetFn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw SmartAccountValidationException.invalidInput(
            field: "targetFn",
            reason: "Function name cannot be empty"
        )
    }
    let byteLength = targetFn.utf8.count
    if byteLength > Int(SCSYMBOL_LIMIT) {
        throw SmartAccountValidationException.invalidInput(
            field: "targetFn",
            reason: "Function name cannot exceed \(SCSYMBOL_LIMIT) UTF-8 bytes, got: \(byteLength)"
        )
    }
}

// MARK: - Contract limit validation

/// Validates a context rule name: non-empty and within the OpenZeppelin contract's
/// ``OZConstants/maxNameSize``-byte (UTF-8) limit. Rejecting oversized names
/// client-side turns an opaque on-chain failure into a clear error before submission.
///
/// - Parameter name: The context rule name to validate.
/// - Throws: ``SmartAccountValidationException/InvalidInput`` when the name is empty
///   or exceeds the byte limit.
internal func requireValidContextRuleName(_ name: String) throws {
    if name.isEmpty {
        throw SmartAccountValidationException.invalidInput(
            field: "name",
            reason: "Context rule name cannot be empty"
        )
    }
    let byteLength = name.utf8.count
    if byteLength > OZConstants.maxNameSize {
        throw SmartAccountValidationException.invalidInput(
            field: "name",
            reason: "Context rule name cannot exceed \(OZConstants.maxNameSize) bytes, got: \(byteLength)"
        )
    }
}

/// Validates signers that are about to be added to the smart account `walletContractId`.
///
/// A Delegated signer must be a Stellar account (`G…`) other than the shared default
/// deployer (``OZSmartAccountConfig/createDefaultDeployer()``). A contract delegate can let
/// anyone authorize the account without a key (GHSA-jpg9-m7w4-c7wc), the wallet itself
/// included, and the default deployer's secret derives from a public string. An External
/// signer's key data must not exceed the OpenZeppelin contract's
/// ``OZConstants/maxExternalKeySize``-byte limit.
///
/// Signers already on a wallet are not checked here; reading them never fails on these
/// rules.
///
/// - Parameters:
///   - signers: The signers to validate.
///   - walletContractId: The smart account the signers are added to (`C…`).
/// - Throws: ``SmartAccountValidationException/InvalidInput`` when a Delegated signer is the
///   default deployer or the wallet itself, or when an External signer's key data is too
///   large; ``SmartAccountValidationException/InvalidAddress`` when a Delegated signer is not
///   a `G…` address; ``SmartAccountConfigurationException/InvalidConfig`` when the default
///   deployer cannot be derived.
internal func requireValidSigners(
    _ signers: [any OZSmartAccountSigner],
    walletContractId: String
) async throws {
    var rules = OZAddedSignerRules(walletContractId: walletContractId)
    for signer in signers {
        if let delegated = signer as? OZDelegatedSigner {
            try await rules.requireValidDelegate(delegated.address)
        } else if let external = signer as? OZExternalSigner {
            try requireExternalKeySize(external.keyData)
        }
    }
}

/// The signing intent for a smart-account submission.
internal enum OZMutationIntent: Sendable {
    case generic
    case admin
}

/// Exact, case-sensitive names of the smart-account contract functions that change the wallet.
private let walletMutationFunctionNames: Set<Data> = Set([
    "execute",
    "upgrade",
    "add_policy",
    "remove_policy",
    "add_signer",
    "remove_signer",
    "add_context_rule",
    "remove_context_rule",
    "batch_add_signer",
    "update_context_rule_name",
    "update_context_rule_valid_until"
].map { Data($0.utf8) })

private let upgradeFunctionNameBytes = Data("upgrade".utf8)

/// Returns the strkey of an account or contract address and refuses every other `SCAddressXDR` arm.
internal func requireAccountOrContractAddress(
    _ address: SCAddressXDR,
    field: String
) throws -> String {
    switch address {
    case .account, .contract:
        return try address.toStrKey()
    case .muxedAccount:
        throw SmartAccountValidationException.InvalidInput(
            message: "\(field) has an unsupported address type: scAddressTypeMuxedAccount"
        )
    case .claimableBalanceId:
        throw SmartAccountValidationException.InvalidInput(
            message: "\(field) has an unsupported address type: scAddressTypeClaimableBalance"
        )
    case .liquidityPoolId:
        throw SmartAccountValidationException.InvalidInput(
            message: "\(field) has an unsupported address type: scAddressTypeLiquidityPool"
        )
    case .muxedContract:
        throw SmartAccountValidationException.InvalidInput(
            message: "\(field) has an unsupported address type: scAddressTypeMuxedContract"
        )
    }
}

/// Validates that any wallet-mutating call in `entry` matches the caller's signing intent.
///
/// A wallet mutation is a call of a wallet mutation function on `walletContractId`, at any
/// depth of the invocation tree. An entry without one passes on both paths. A `nil`
/// `adminHostFunction` is the generic path, which refuses every wallet mutation. On the admin
/// path the entry passes only with exactly one mutation, at the root, and an `invokeContract`
/// host function whose `InvokeContractArgs` equal the root call byte for byte; a root `upgrade`
/// also needs a 32-byte target hash from `acceptedWasmHashes` and the smart account as operator.
/// Every contract call in the tree must target an account or contract address.
///
/// - Parameters:
///   - entry: The smart account authorization entry whose invocation tree is checked.
///   - walletContractId: The smart account (`C…`).
///   - adminHostFunction: The submitted host function on the admin path, or `nil` on the
///     generic path.
///   - acceptedWasmHashes: The lowercase accepted WASM hashes of the config.
/// - Throws: ``SmartAccountValidationException/InvalidInput`` (code 7003) when a call targets
///   another address type or a wallet mutation is refused.
internal func requireWalletMutationIntent(
    entry: SorobanAuthorizationEntryXDR,
    walletContractId: String,
    adminHostFunction: HostFunctionXDR?,
    acceptedWasmHashes: [String]
) throws {
    var mutations: [(args: InvokeContractArgsXDR, depth: Int)] = []
    try collectWalletMutations(
        invocation: entry.rootInvocation,
        depth: 0,
        walletContractId: walletContractId,
        mutations: &mutations
    )

    if mutations.isEmpty {
        return
    }

    guard let adminHostFunction = adminHostFunction else {
        throw SmartAccountValidationException.InvalidInput(
            message: "Refusing a smart-account mutation on a generic signing path. Use the dedicated admin signing method."
        )
    }

    guard mutations.count == 1, mutations[0].depth == 0 else {
        throw SmartAccountValidationException.InvalidInput(
            message: "Refusing nested or multiple smart-account mutations in one authorization tree."
        )
    }

    guard case .invokeContract(let hostInvokeArgs) = adminHostFunction else {
        throw SmartAccountValidationException.InvalidInput(
            message: "The admin authorization root does not match an invokeContract transaction."
        )
    }

    let rootMutation = mutations[0].args
    // Compare contract address, function name, and all arguments byte-for-byte.
    let rootBytes = try XDREncoder.encode(rootMutation)
    let hostBytes = try XDREncoder.encode(hostInvokeArgs)
    if rootBytes != hostBytes {
        throw SmartAccountValidationException.InvalidInput(
            message: "The admin authorization root does not match the transaction host function."
        )
    }

    if rootMutation.functionName == upgradeFunctionNameBytes {
        try requireValidUpgradeTarget(
            args: rootMutation.args,
            walletContractId: walletContractId,
            acceptedWasmHashes: acceptedWasmHashes
        )
    }
}

/// Walks an invocation tree depth first (node before children, children in list order),
/// validating every contract call's target address and recording every wallet mutation.
private func collectWalletMutations(
    invocation: SorobanAuthorizedInvocationXDR,
    depth: Int,
    walletContractId: String,
    mutations: inout [(args: InvokeContractArgsXDR, depth: Int)]
) throws {
    // Create-contract nodes are never wallet mutations, but their sub-invocations can be.
    if case .contractFn(let call) = invocation.function {
        let target = try requireAccountOrContractAddress(
            call.contractAddress,
            field: "Authorized invocation target"
        )
        if target == walletContractId && walletMutationFunctionNames.contains(call.functionName) {
            mutations.append((args: call, depth: depth))
        }
    }
    for subInvocation in invocation.subInvocations {
        try collectWalletMutations(
            invocation: subInvocation,
            depth: depth + 1,
            walletContractId: walletContractId,
            mutations: &mutations
        )
    }
}

/// Validates the target WASM hash and operator of a root `upgrade` invocation.
private func requireValidUpgradeTarget(
    args: [SCValXDR],
    walletContractId: String,
    acceptedWasmHashes: [String]
) throws {
    guard args.count >= 1, case .bytes(let hashBytes) = args[0] else {
        throw SmartAccountValidationException.InvalidInput(
            message: "The upgrade target must be a 32-byte WASM hash."
        )
    }
    guard hashBytes.count == 32 else {
        throw SmartAccountValidationException.InvalidInput(
            message: "newWasmHash must be a 32-byte hash (got \(hashBytes.count) bytes)"
        )
    }
    let newWasmHashHex = hashBytes.base16EncodedString().lowercased()
    // Every accepted hash has a digest scheme; the config requires it.
    if !acceptedWasmHashes.contains(newWasmHashHex) {
        throw SmartAccountValidationException.InvalidInput(
            message: "newWasmHash \(newWasmHashHex) is not in `acceptedWasmHashes`, so the SDK would refuse to connect to the wallet after the upgrade"
        )
    }
    guard args.count >= 2, case .address(let operatorAddress) = args[1] else {
        throw SmartAccountValidationException.InvalidInput(
            message: "The upgrade operator must be the wallet itself."
        )
    }
    let operatorStrKey = try requireAccountOrContractAddress(
        operatorAddress,
        field: "Upgrade operator"
    )
    if operatorStrKey != walletContractId {
        throw SmartAccountValidationException.InvalidInput(
            message: "The upgrade operator must be the wallet itself."
        )
    }
}

/// Validates, with the rules of ``requireValidSigners(_:walletContractId:)``, every signer
/// that an `add_signer`, `batch_add_signer` or `add_context_rule` call on the smart account
/// `walletContractId` adds, as the root call of `entry`.
///
/// The mutation guard runs first, so a signer-adding call on the smart account is the root.
/// The signing pipelines run this over each smart account entry before they ask any signer,
/// so a transaction built from raw contract calls cannot add a Delegated signer that
/// `OZSignerManager.addDelegated` or `OZContextRuleManager.addContextRule` refuses. The rules
/// apply to the fields of each signer value as the contract stores them, without the checks
/// of ``OZDelegatedSigner`` and ``OZExternalSigner``: an External signer with empty key data
/// or with a verifier that is no contract passes, as the contract accepts it (the
/// smart-account-kit accepts an account or a contract as verifier and refuses the other
/// address types), while a muxed contract address (`W…`) as a Delegated address or an External
/// verifier fails, as the kit refuses it. A call without the signer argument is left to the
/// contract, which rejects it.
///
/// - Parameters:
///   - entry: The smart account authorization entry whose root invocation is checked.
///   - walletContractId: The smart account (`C…`) whose signer-adding calls are checked.
/// - Throws: ``SmartAccountValidationException`` when an added signer fails the rules, or
///   when the signer list argument of `batch_add_signer` or `add_context_rule` is not a
///   `Vec`; `SmartAccountTransactionException.SigningFailed` when an added signer is not a
///   signer value.
internal func requireValidAddedSigners(
    entry: SorobanAuthorizationEntryXDR,
    walletContractId: String
) async throws {
    guard case .contractFn(let call) = entry.rootInvocation.function,
          let functionName = call.functionNameString,
          let position = signerArgumentPosition(functionName: functionName),
          OZAddressStrKey.fromXdr(call.contractAddress) == walletContractId,
          call.args.count > position.index else {
        return
    }

    let argument = call.args[position.index]
    let signerValues: [SCValXDR]
    if !position.isList {
        signerValues = [argument]
    } else if case .vec(let values) = argument {
        signerValues = values ?? []
    } else {
        let argumentType = SCValType(rawValue: argument.type())?.enumName() ?? String(argument.type())
        throw SmartAccountValidationException.invalidInput(
            field: "signers",
            reason: "\(functionName) on \(walletContractId) carries \(argumentType) at argument \(position.index), where a Vec of signers is expected"
        )
    }
    var rules = OZAddedSignerRules(walletContractId: walletContractId)
    for value in signerValues {
        try await requireValidAddedSignerValue(value, rules: &rules)
    }
}

/// The argument of a wallet function that adds signers, and whether it is a `Vec` of
/// signers, by the stellar-accounts 0.8.0 signatures: `add_signer(context_rule_id, signer)`,
/// `batch_add_signer(context_rule_id, signers)` and
/// `add_context_rule(context_type, name, valid_until, signers, policies)`. `nil` for every
/// other function.
private func signerArgumentPosition(functionName: String) -> (index: Int, isList: Bool)? {
    switch functionName {
    case "add_signer":
        return (index: 1, isList: false)
    case "batch_add_signer":
        return (index: 1, isList: true)
    case "add_context_rule":
        return (index: 3, isList: true)
    default:
        return nil
    }
}

/// Applies the rules of ``requireValidSigners(_:walletContractId:)`` to one raw signer
/// `value`, read field by field as the contract stores it.
private func requireValidAddedSignerValue(
    _ value: SCValXDR,
    rules: inout OZAddedSignerRules
) async throws {
    guard case .vec(let vecElements) = value, let elements = vecElements, !elements.isEmpty else {
        throw SmartAccountTransactionException.signingFailed(
            reason: "Signer ScVal is not a non-empty Vec, got: \(value.messageText)"
        )
    }
    guard case .symbol(let tag) = elements[0] else {
        throw SmartAccountTransactionException.signingFailed(
            reason: "First element of signer Vec is not a Symbol, got: \(elements[0].messageText)"
        )
    }
    switch tag {
    case SignerDiscriminant.delegated:
        guard elements.count >= 2, case .address(let address) = elements[1] else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Delegated signer second element is not an Address, got: \(value.messageText)"
            )
        }
        try refuseMuxedContract(address, field: "Delegated signer address")
        let strKey = try address.toStrKey()
        try await rules.requireValidDelegate(strKey)
    case SignerDiscriminant.external:
        guard elements.count >= 3,
              case .address(let verifier) = elements[1],
              case .bytes(let keyData) = elements[2] else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "External signer Vec must hold an Address and Bytes, got: \(value.messageText)"
            )
        }
        try refuseMuxedContract(verifier, field: "External signer verifier address")
        try requireExternalKeySize(keyData)
    default:
        throw SmartAccountTransactionException.signingFailed(
            reason: "Unknown signer type tag: '\(tag)'"
        )
    }
}

/// Refuses a signer `address` of the muxed contract type (`W…`), which the
/// smart-account-kit cannot convert to a strkey and refuses; every other address type
/// passes.
private func refuseMuxedContract(_ address: SCAddressXDR, field: String) throws {
    if case .muxedContract = address {
        let strKey = try address.toStrKey()
        throw SmartAccountValidationException.invalidInput(
            field: "signer",
            reason: "\(field) has an unsupported address type: \(SCAddressType.muxedContract.enumName()), got: \(strKey)"
        )
    }
}

/// Refuses External signer key data above ``OZConstants/maxExternalKeySize`` bytes.
private func requireExternalKeySize(_ keyData: Data) throws {
    if keyData.count > OZConstants.maxExternalKeySize {
        throw SmartAccountValidationException.invalidInput(
            field: "keyData",
            reason: "External signer key data cannot exceed \(OZConstants.maxExternalKeySize) bytes, got: \(keyData.count)"
        )
    }
}

/// The Delegated signer rules for one validation pass over signers added to the smart
/// account `walletContractId`; the shared default deployer's address is derived once per
/// pass, at the first Delegated signer.
private struct OZAddedSignerRules {

    let walletContractId: String

    private var defaultDeployerAddress: String?

    init(walletContractId: String) {
        self.walletContractId = walletContractId
    }

    /// Refuses the shared default deployer, the wallet itself and every address that is not
    /// a `G…` account, in that order.
    mutating func requireValidDelegate(_ address: String) async throws {
        let defaultDeployer: String
        if let derived = defaultDeployerAddress {
            defaultDeployer = derived
        } else {
            defaultDeployer = try await OZSmartAccountConfig.createDefaultDeployer().accountId
            defaultDeployerAddress = defaultDeployer
        }
        if address == defaultDeployer {
            throw SmartAccountValidationException.invalidInput(
                field: "signer",
                reason: "The shared default deployer \(address) cannot be a delegated signer: its secret derives from a public string, so anyone could authorize the account through it"
            )
        }
        if address == walletContractId {
            throw SmartAccountValidationException.invalidInput(
                field: "signer",
                reason: "The smart account \(walletContractId) cannot be its own delegated signer"
            )
        }
        if !address.isValidEd25519PublicKey() {
            throw SmartAccountValidationException.InvalidAddress(
                message: "A delegated signer must be a Stellar account (G-address), got: \(address). Delegating to a contract can let anyone authorize the account."
            )
        }
    }
}

/// Validates constructor / context-rule policies: at most ``OZConstants/maxPolicies``
/// entries, each keyed by a valid contract address (`C…`). The values are pre-encoded
/// install-param ScVals and are not inspected here.
///
/// - Parameter policies: Policy install params keyed by policy contract address.
/// - Throws: ``SmartAccountValidationException/InvalidInput`` when too many policies
///   are supplied; ``SmartAccountValidationException/InvalidAddress`` when a policy
///   key is not a valid contract address.
internal func requireValidPolicies(_ policies: [String: SCValXDR]) throws {
    if policies.count > OZConstants.maxPolicies {
        throw SmartAccountValidationException.invalidInput(
            field: "policies",
            reason: "Cannot install more than \(OZConstants.maxPolicies) policies, got: \(policies.count)"
        )
    }
    for (address, _) in policies {
        try requireContractAddress(address, fieldName: "policyAddress")
    }
}

// MARK: - Endpoint validation/normalization

/// Validates and normalises a service endpoint URL for use by the OZ clients.
///
/// Trims whitespace, rejects empty strings, requires `https://` or localhost,
/// strips trailing slashes, then re-parses to confirm a non-empty host is present.
/// The normalised URL (no trailing slashes) is returned on success.
///
/// - Parameters:
///   - url: The raw URL string supplied by the caller.
///   - label: Human-readable label used in error messages (e.g. `"Indexer"`, `"Relayer"`).
/// - Returns: Normalised URL string with no trailing slashes.
/// - Throws: `SmartAccountConfigurationException.invalidConfig` when the URL is empty, does not
///   satisfy the HTTPS / localhost constraint, or has no host component.
internal func ozValidateAndNormalizeEndpoint(_ url: String, label: String) throws -> String {
    let trimmedUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedUrl.isEmpty {
        throw SmartAccountConfigurationException.invalidConfig(details: "\(label) URL is required")
    }
    if !trimmedUrl.hasPrefix("https://") && !isLocalhostUrl(trimmedUrl) {
        throw SmartAccountConfigurationException.invalidConfig(
            details: "\(label) URL must use HTTPS (or http://localhost for development): \(trimmedUrl)"
        )
    }
    var stripped = trimmedUrl
    while stripped.hasSuffix("/") {
        stripped.removeLast()
    }
    // why: stripping trailing slashes can leave a scheme-only string (for
    // example "https://" → "https:") that the prefix check still treats as
    // valid; reject any result without a non-empty host so request-time
    // failures don't surface as opaque URL errors.
    guard let components = URLComponents(string: stripped),
          let host = components.host, !host.isEmpty else {
        throw SmartAccountConfigurationException.invalidConfig(
            details: "\(label) URL must include a host: \(trimmedUrl)"
        )
    }
    return stripped
}

// MARK: - Address conversion

/// Internal helpers for translating Soroban `SCAddressXDR` values into canonical
/// Stellar strkey strings.
///
/// The smart-account managers compare auth-entry addresses against user-supplied
/// wallet account addresses (`G…`) and contract addresses (`C…`). This helper unifies
/// both shapes into the canonical strkey form so downstream comparisons can use plain
/// string equality.
enum OZAddressStrKey {

    /// Returns the canonical strkey representation of `scAddress`: an account address
    /// (`G…`/`M…`) for account variants or a contract address (`C…`) for contract
    /// variants. Returns `nil` for unsupported variants, or if the strkey encoding fails
    /// (unreachable for a decoded address).
    static func fromXdr(_ scAddress: SCAddressXDR) -> String? {
        switch scAddress {
        case .account, .muxedAccount, .contract:
            return try? scAddress.toStrKey()
        case .claimableBalanceId, .liquidityPoolId, .muxedContract:
            return nil
        }
    }
}
