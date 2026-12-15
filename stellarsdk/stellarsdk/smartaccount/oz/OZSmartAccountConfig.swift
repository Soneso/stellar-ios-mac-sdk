//
//  OZSmartAccountConfig.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

// ============================================================================
// Configuration
// ============================================================================

/// The Horizon server the kit reads a wallet's creation transaction from when the RPC no
/// longer holds it.
public enum OZHorizonUrl: Sendable, Hashable {

    /// SDF Horizon on testnet and mainnet (`StellarSDK.testNetUrl`, `StellarSDK.publicNetUrl`);
    /// no Horizon on other networks.
    case networkDefault

    /// No Horizon reads.
    case disabled

    /// The Horizon server at this URL: HTTPS, or `http://localhost` for development.
    case custom(String)
}

/// Configuration for OpenZeppelin Smart Account operations.
///
/// Defines all parameters required to interact with OpenZeppelin smart accounts on
/// Stellar/Soroban: network connectivity, contract addresses, and operational defaults.
///
/// Example:
/// ```swift
/// let config = try OZSmartAccountConfig(
///     rpcUrl: "https://soroban-testnet.stellar.org",
///     networkPassphrase: "Test SDF Network ; September 2015",
///     accountWasmHash: "abc123...",
///     webauthnVerifierAddress: "CBCD1234..."
/// )
///
/// let custom = try OZSmartAccountConfig.builder(
///     rpcUrl: "https://soroban-testnet.stellar.org",
///     networkPassphrase: "Test SDF Network ; September 2015",
///     accountWasmHash: "abc123...",
///     webauthnVerifierAddress: "CBCD1234..."
/// )
///     .sessionExpiryMs(86_400_000)
///     .relayerUrl("https://relayer.example.com")
///     .storage(myPersistentStorage)
///     .externalWallet(freighterAdapter)
///     .build()
/// ```
///
/// Throws `SmartAccountConfigurationException` if required parameters are blank or invalid (for
/// example, `accountWasmHash` or an `authDigestSchemes` key is not a 64-character hex string,
/// two `authDigestSchemes` keys that differ only in case map to different schemes, or
/// `webauthnVerifierAddress` is not a valid C-address).
///
/// Public async throwing calls end with `CancellationError` when the caller's task is cancelled.
public struct OZSmartAccountConfig: @unchecked Sendable {

    // MARK: - Required Configuration

    /// The Soroban RPC endpoint URL.
    ///
    /// Example: `https://soroban-testnet.stellar.org`.
    public let rpcUrl: String

    /// The Stellar network passphrase.
    ///
    /// Examples:
    /// - Testnet: `"Test SDF Network ; September 2015"`
    /// - Mainnet: `"Public Global Stellar Network ; September 2015"`
    public let networkPassphrase: String

    /// The WASM hash of the smart account contract (64-character hex string).
    ///
    /// SHA-256 of the smart account contract WASM code, used for deploying new smart
    /// account instances.
    public let accountWasmHash: String

    /// The contract address of the WebAuthn signature verifier (`C…` strkey).
    ///
    /// Validates secp256r1 signatures from WebAuthn / passkeys.
    public let webauthnVerifierAddress: String

    // MARK: - Optional Configuration

    /// The keypair used for deploying smart account contracts.
    ///
    /// When both `deployerKeypair` and `deployerSigner` are nil, the deterministic default
    /// deployer is used, derived from `SHA-256("openzeppelin-smart-account-kit")`. Production apps typically supply a
    /// custom deployer for attribution and traceability. A custom deployer sources and
    /// pays every transaction submitted through the RPC or as a signed envelope. The
    /// shared default never sources or pays a transaction, because its signing key is
    /// public, so deployments and transactions with it need a relayer. Neither controls
    /// user wallets.
    public let deployerKeypair: KeyPair?

    /// Signs the deployment authorization entry of the app's own deployer account, whose
    /// secret key stays outside the app. Deployments and transactions then need a relayer.
    /// Excludes ``deployerKeypair``.
    public let deployerSigner: OZDeployerSigner?

    /// Session expiry time in milliseconds.
    ///
    /// Sessions enable silent reconnection without re-authentication.
    public let sessionExpiryMs: Int64

    /// Signature expiration in ledgers for auth entries.
    ///
    /// Auth entries expire after this many ledgers to prevent replay attacks. Default
    /// approximates one hour at five seconds per ledger. Must be `>= 1`. There is no
    /// client-side upper bound; the network's `maxEntryTTL` (CAP-0046-11) governs the
    /// maximum and is enforced by the host at submission.
    public let signatureExpirationLedgers: Int

    /// Transaction validity window in seconds.
    ///
    /// Sets each transaction's `TimeBounds` `max_time` to `now + timeoutInSeconds`,
    /// bounding how long a signed transaction stays valid for submission. A value of
    /// `0` means no expiry (infinite): `max_time` is set to `0`, the Stellar sentinel
    /// for "no upper bound". Must be `>= 0`. Default is `30`.
    public let timeoutInSeconds: Int

    /// Optional relayer endpoint URL for fee sponsoring.
    ///
    /// When set, the relayer pays the fees, so users with empty wallets can transact. The URL
    /// must use HTTPS, or `http://localhost` for development.
    public let relayerUrl: String?

    /// Optional indexer endpoint URL for the creation claims of wallets.
    ///
    /// A passkey connect and a credential sync read the indexer only for the creation claim of
    /// a wallet that this device has not confirmed. Such a wallet has neither this device's
    /// approval nor an addition marker, and its record holds no confirmed creation transaction.
    /// Without an indexer, its connect fails with
    /// ``SmartAccountWalletException/ProvenanceUnverified``. `nil` uses the default indexer of
    /// testnet and mainnet
    /// (see ``effectiveIndexerUrl()``). The URL must use HTTPS, or `http://localhost` for
    /// development.
    public let indexerUrl: String?

    /// Optional WebAuthn provider for passkey authentication.
    ///
    /// Platform-specific implementation that handles WebAuthn registration and
    /// authentication. Required for signing transactions with passkeys.
    public let webauthnProvider: WebAuthnProvider?

    /// Storage adapter for persisting credentials and session data.
    ///
    /// Defaults to `OZInMemoryStorageAdapter` (non-persistent, suitable for testing).
    public let storage: OZStorageAdapter

    /// When set, delegates transaction signing to this adapter instead of using WebAuthn credentials.
    public let externalWallet: OZExternalWalletAdapter?

    /// Optional adapter for out-of-process Ed25519 signing in multi-signer ceremonies.
    ///
    /// When non-`nil`, the adapter is injected into the kit's ``OZExternalSignerManager`` at
    /// construction time and consulted (with adapter-first precedence) before the in-memory
    /// Ed25519 keypair registry for every
    /// ``OZSelectedSigner/ed25519(verifierAddress:publicKey:)`` entry. In-memory keypairs can
    /// still be registered at runtime via ``OZSmartAccountKit/externalSigners``
    /// ``OZExternalSignerManager/addEd25519FromRawKey(secretKeyBytes:verifierAddress:)``.
    public let externalEd25519Adapter: OZExternalEd25519SignerAdapter?

    /// Maximum rule ID to scan when iterating context rules.
    ///
    /// The contract assigns monotonically increasing IDs to context rules. When rules
    /// are removed, their IDs leave gaps. Iterating from ID `0` up to this value finds
    /// the stored rules below it. Increase if the account has had many add / remove cycles.
    public let maxContextRuleScanId: UInt32

    /// Policies installed on the new wallet's default context rule at deploy time,
    /// keyed by policy contract address (`C…` strkey) with the policy's install
    /// parameters as the value (see ``OZPolicyInstallParams/toScVal()``). Applied
    /// through the account constructor by `createWallet` and
    /// `deployPendingCredential`; a per-call `policies` argument overrides this
    /// default. Defaults to no policies.
    public let defaultPolicies: [String: SCValXDR]

    /// Governs the credential arm of the kit's internal simulations and of the
    /// `fundWallet` source-account conversion.
    ///
    /// When `true` (the default), the kit requests `ADDRESS_V2` entries from
    /// simulation and the `fundWallet` conversion replaces source-account
    /// credentials with the `ADDRESS_V2` arm, signing the address-bound
    /// `ENVELOPE_TYPE_SOROBAN_AUTHORIZATION_WITH_ADDRESS` preimage. When `false`,
    /// simulation is asked for legacy entries and the conversion emits the legacy
    /// `ADDRESS` arm over the `ENVELOPE_TYPE_SOROBAN_AUTHORIZATION` preimage, for
    /// relayer services that parse submitted auth XDR with pre-protocol-27 schemas
    /// and reject the V2 credential discriminant.
    ///
    /// Separate from ``useUpgradedAuthForWalletSigners``, which governs only the
    /// delegated external-wallet entries the kit hands to wallet software to sign.
    public let useUpgradedAuth: Bool

    /// Governs the credential arm of delegated external-wallet auth entries.
    ///
    /// When `true`, delegated entries built for ``OZSelectedSigner/wallet(accountId:)``
    /// signers carry upgraded `ADDRESS_V2` credentials, whose signed preimage
    /// (`ENVELOPE_TYPE_SOROBAN_AUTHORIZATION_WITH_ADDRESS`: `networkID`, `nonce`,
    /// `signatureExpirationLedger`, `address`, `invocation`) carries the wallet address.
    /// When `false`, they carry the legacy `ADDRESS` arm with its non-address-bound
    /// preimage, for wallet software that cannot sign the address-bound preimage type.
    public let useUpgradedAuthForWalletSigners: Bool

    /// Maps account WASM hashes (64-character hex, any case) to the digest their
    /// `__check_auth` checks.
    ///
    /// Before it asks the first signer of an operation, the kit reads the WASM hash the
    /// wallet runs with one `getLedgerEntries` request, whose latest ledger also sets the
    /// signature expiration, and signs the digest this map gives for it. The built-in table
    /// maps the builds `1b5f4534...` (stellar-contracts 1e513890) and `203e2970...`
    /// (stellar-accounts 0.7.3) to the legacy digest and the stellar-accounts 0.8.0 build
    /// `c514d35e...` to the preimage digest. An entry here takes precedence over it. A hash
    /// in ``acceptedWasmHashes`` without an entry in either table is a configuration error.
    ///
    /// Map each own build to the digest it implements and list its hash in
    /// ``acceptedWasmHashes``. With an entry that names the wrong scheme, the contract rejects
    /// the authorization after the signers have signed, the passkey prompt included, and
    /// nothing executes.
    public let authDigestSchemes: [String: OZAuthDigestScheme]

    /// The account builds this kit connects to, as WASM hashes (64-character hex, any case).
    /// The default is ``accountWasmHash`` alone. Every connect, a session restore included, and
    /// every signing operation with an authorization entry of the smart account read the WASM
    /// hash the smart account runs and refuse an account whose hash is not listed. The list must
    /// contain ``accountWasmHash``, and every listed hash needs a digest scheme, from the
    /// built-in table or from ``authDigestSchemes``. List the hash of each build the wallets of
    /// the app run, an upgraded build included.
    public let acceptedWasmHashes: [String]

    /// The digest scheme of each accepted WASM hash, keyed by the lowercase hash.
    internal let acceptedCodeSchemes: [String: OZAuthDigestScheme]

    /// Account (`G…`) addresses of deployers whose wallets the kit accepts besides the
    /// configured deployer (``effectiveDeployer()``), for example a deployer the app used
    /// before. Defaults to none.
    public let acceptedDeployers: [String]

    /// The account builds a wallet may have been created with, as WASM hashes in lowercase
    /// hex. The default is ``accountWasmHash`` alone. Independent of ``acceptedWasmHashes``,
    /// which lists the builds a wallet may run now, and without a digest scheme. The list
    /// must contain ``accountWasmHash``.
    public let acceptedBirthWasmHashes: [String]

    /// Policy maps a wallet may have been created with besides ``defaultPolicies``, each
    /// keyed by policy contract address (`C…` strkey) with the policy's install parameters as
    /// the value. Defaults to none.
    public let acceptedPolicySets: [[String: SCValXDR]]

    /// The canonical XDR of each policy map a wallet's constructor may hold:
    /// ``defaultPolicies`` first, then ``acceptedPolicySets`` in order.
    internal let acceptedBirthPolicyMaps: [[UInt8]]

    /// Where the kit reads a wallet's creation transaction when the RPC no longer holds it.
    /// Defaults to ``OZHorizonUrl/networkDefault``.
    public let horizonUrl: OZHorizonUrl

    /// SDF Horizon by network passphrase, used by ``OZHorizonUrl/networkDefault``.
    private static let defaultHorizonUrls: [String: String] = [
        Network.testnet.passphrase: StellarSDK.testNetUrl,
        Network.public.passphrase: StellarSDK.publicNetUrl,
    ]

    /// Account WASM hashes (lowercase hex) whose digest scheme needs no configuration.
    /// Configured ``authDigestSchemes`` entries take precedence.
    private static let knownAuthDigestSchemes: [String: OZAuthDigestScheme] = [
        // stellar-contracts 1e513890 (Stellar CLI 27.0.0)
        "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a": .legacyConcat,
        // stellar-accounts 0.7.3 (Stellar CLI 27.0.0)
        "203e2970d9fed24fb5fca2e0aeebb3c1e4648b76dd6601567178e6474c9fec6f": .legacyConcat,
        // stellar-accounts 0.8.0 (Stellar CLI 28.1.0)
        "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1": .preimageV1
    ]

    // MARK: - Initialization

    /// Initializes a new `OZSmartAccountConfig`.
    ///
    /// - Throws: `SmartAccountConfigurationException.MissingConfig` for blank required strings;
    ///           `SmartAccountConfigurationException.InvalidConfig` for malformed `accountWasmHash`
    ///           or `webauthnVerifierAddress`, for an `authDigestSchemes` key that is not a
    ///           64-character hex string, for two `authDigestSchemes` keys that differ only in
    ///           case and map to different schemes, and for an `acceptedWasmHashes` list that is
    ///           empty, holds an entry that is not a 64-character hex string, lacks
    ///           `accountWasmHash`, or holds a hash without a digest scheme; for a
    ///           `deployerSigner` together with a `deployerKeypair` or with an address that is
    ///           not an account (G...) address; for a `relayerUrl`, an `indexerUrl` or a
    ///           custom `horizonUrl` that does not use HTTPS (or `http://localhost`) or has no
    ///           host; for an
    ///           `acceptedDeployers` entry that is not an account (G...) address; for an
    ///           `acceptedBirthWasmHashes` list that is empty, holds an entry that is not a
    ///           64-character hex string, or lacks `accountWasmHash`; and for
    ///           `defaultPolicies` or an `acceptedPolicySets` entry with more than the
    ///           allowed number of policies or a key that is not a contract (C...) address.
    public init(
        rpcUrl: String,
        networkPassphrase: String,
        accountWasmHash: String,
        webauthnVerifierAddress: String,
        deployerKeypair: KeyPair? = nil,
        deployerSigner: OZDeployerSigner? = nil,
        sessionExpiryMs: Int64 = OZConstants.defaultSessionExpiryMs,
        signatureExpirationLedgers: Int = StellarProtocolConstants.ledgersPerHour,
        timeoutInSeconds: Int = OZConstants.defaultTimeoutSeconds,
        relayerUrl: String? = nil,
        indexerUrl: String? = nil,
        webauthnProvider: WebAuthnProvider? = nil,
        storage: OZStorageAdapter = OZInMemoryStorageAdapter(),
        externalWallet: OZExternalWalletAdapter? = nil,
        externalEd25519Adapter: OZExternalEd25519SignerAdapter? = nil,
        maxContextRuleScanId: UInt32 = 50,
        defaultPolicies: [String: SCValXDR] = [:],
        useUpgradedAuth: Bool = true,
        useUpgradedAuthForWalletSigners: Bool = true,
        authDigestSchemes: [String: OZAuthDigestScheme] = [:],
        acceptedWasmHashes: [String]? = nil,
        acceptedDeployers: [String] = [],
        acceptedBirthWasmHashes: [String]? = nil,
        acceptedPolicySets: [[String: SCValXDR]] = [],
        horizonUrl: OZHorizonUrl = .networkDefault
    ) throws {
        if rpcUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SmartAccountConfigurationException.missingConfig(param: "rpcUrl")
        }
        if networkPassphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SmartAccountConfigurationException.missingConfig(param: "networkPassphrase")
        }
        if accountWasmHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SmartAccountConfigurationException.missingConfig(param: "accountWasmHash")
        }
        if !OZSmartAccountConfig.isValidWasmHashHex(accountWasmHash) {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "accountWasmHash must be a 64-character hex string (SHA-256 of WASM), got: \(accountWasmHash)"
            )
        }
        if !webauthnVerifierAddress.isValidContractId() {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "webauthnVerifierAddress must be a valid contract address (C...), got: \(SecretSeedRedaction.keyPositionText(webauthnVerifierAddress))"
            )
        }
        if let deployerSigner {
            try OZSmartAccountConfig.requireValidDeployerSigner(deployerSigner, deployerKeypair: deployerKeypair)
        }

        // why: reject zero and negative values — an expiration ledger of zero or
        // below would produce an immediately-expired auth entry. No upper bound is
        // enforced client-side: the true maximum is currentLedger + maxEntryTTL - 1,
        // where maxEntryTTL is a network-configurable setting (CAP-0046-11). The host
        // validates this at submission and reports an out-of-range ledger; a hardcoded
        // client cap cannot track the network's value and would reject valid inputs.
        if signatureExpirationLedgers < 1 {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "signatureExpirationLedgers must be >= 1, got: \(signatureExpirationLedgers)"
            )
        }

        // why: reject only negative values. Zero is a valid Stellar
        // time-bound (`max_time = 0` means no upper bound, i.e. the
        // transaction never expires by time); any positive value sets
        // `max_time = now + timeoutInSeconds`.
        if timeoutInSeconds < 0 {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "timeoutInSeconds must be >= 0 (0 means no expiry), got: \(timeoutInSeconds)"
            )
        }

        if let relayerUrl {
            _ = try ozValidateAndNormalizeEndpoint(relayerUrl, label: "Relayer")
        }
        if let indexerUrl {
            _ = try ozValidateAndNormalizeEndpoint(indexerUrl, label: "Indexer")
        }
        // The Horizon client appends paths to the URL as given, so the config keeps the
        // normalized form; the indexer client normalizes its URL itself.
        var normalizedHorizonUrl = horizonUrl
        if case .custom(let url) = horizonUrl {
            normalizedHorizonUrl = .custom(try ozValidateAndNormalizeEndpoint(url, label: "Horizon"))
        }
        for deployer in acceptedDeployers where !deployer.isValidEd25519PublicKey() {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "acceptedDeployers entry must be an account (G...) address, got: \(SecretSeedRedaction.keyPositionText(deployer))"
            )
        }

        let authDigestSchemeTable = try OZSmartAccountConfig.mergeAuthDigestSchemes(authDigestSchemes)
        let accepted = try OZSmartAccountConfig.resolveAcceptedWasmHashes(
            acceptedWasmHashes,
            accountWasmHash: accountWasmHash,
            schemeTable: authDigestSchemeTable
        )
        let birthPolicyMaps = try [OZSmartAccountConfig.encodePolicyMap(defaultPolicies, field: "defaultPolicies")]
            + acceptedPolicySets.enumerated().map { index, policies in
                try OZSmartAccountConfig.encodePolicyMap(policies, field: "acceptedPolicySets[\(index)]")
            }

        self.rpcUrl = rpcUrl
        self.networkPassphrase = networkPassphrase
        self.accountWasmHash = accountWasmHash
        self.webauthnVerifierAddress = webauthnVerifierAddress
        self.deployerKeypair = deployerKeypair
        self.deployerSigner = deployerSigner
        self.sessionExpiryMs = sessionExpiryMs
        self.signatureExpirationLedgers = signatureExpirationLedgers
        self.timeoutInSeconds = timeoutInSeconds
        self.relayerUrl = relayerUrl
        self.indexerUrl = indexerUrl
        self.webauthnProvider = webauthnProvider
        self.storage = storage
        self.externalWallet = externalWallet
        self.externalEd25519Adapter = externalEd25519Adapter
        self.maxContextRuleScanId = maxContextRuleScanId
        self.defaultPolicies = defaultPolicies
        self.useUpgradedAuth = useUpgradedAuth
        self.useUpgradedAuthForWalletSigners = useUpgradedAuthForWalletSigners
        self.authDigestSchemes = authDigestSchemes
        self.acceptedWasmHashes = accepted.hashes
        self.acceptedCodeSchemes = accepted.schemes
        self.acceptedDeployers = acceptedDeployers
        self.acceptedBirthWasmHashes = try OZSmartAccountConfig.normalizedHashList(
            acceptedBirthWasmHashes,
            field: "acceptedBirthWasmHashes",
            accountWasmHash: accountWasmHash
        )
        self.acceptedPolicySets = acceptedPolicySets
        self.acceptedBirthPolicyMaps = birthPolicyMaps
        self.horizonUrl = normalizedHorizonUrl
    }

    // MARK: - Static factories

    /// Creates a deterministic deployer keypair for smart account deployment.
    ///
    /// Derives a keypair from `SHA-256("openzeppelin-smart-account-kit")`. The derivation
    /// is deterministic, so the same deployer is produced on every invocation.
    /// This keypair signs only the deployment authorization entry and never sources or
    /// pays a transaction, so deployments and transactions with it need a relayer. It
    /// does not control user wallets.
    /// Production apps typically supply a custom deployer for attribution and traceability.
    ///
    /// - Returns: A deterministic `KeyPair` for contract deployment.
    /// - Throws: `SmartAccountConfigurationException.InvalidConfig` if seed generation fails.
    public static func createDefaultDeployer() async throws -> KeyPair {
        return try await endingCancelledCallAsCancellation {
            try await performCreateDefaultDeployer()
        }
    }

    private static func performCreateDefaultDeployer() async throws -> KeyPair {
        // why: the seed must remain byte-stable: the default deployer's contract address
        // is derived from this exact UTF-8 sequence, and changing it would orphan every
        // wallet deployed via the default deployer path.
        let seedString = "openzeppelin-smart-account-kit"
        do {
            let seedBytes = Data(seedString.utf8).sha256Hash
            let seed = try Seed(bytes: [UInt8](seedBytes))
            return KeyPair(seed: seed)
        } catch {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "Failed to create default deployer keypair: \(error.localizedDescription)",
                cause: error
            )
        }
    }

    /// Identifies the shared deployer by account ID, including an explicitly supplied keypair.
    internal static func isSharedDeployer(_ deployer: KeyPair) async throws -> Bool {
        return deployer.accountId == (try await createDefaultDeployer()).accountId
    }

    /// Whether a submission sends an envelope that the deployer sources and pays: `method`
    /// `.rpc`, no relayer configured (a forced relayer then fails with a routing error), or
    /// a relayer submission of a signed envelope (`sourceAccountAuth`: an authorization
    /// entry with source-account credentials).
    internal static func isEnvelopeRoute(
        method: OZSubmissionMethod,
        relayerConfigured: Bool,
        sourceAccountAuth: Bool
    ) -> Bool {
        return method != .relayer || !relayerConfigured || sourceAccountAuth
    }

    /// How refusal texts name `deployer` when it signs authorization entries but never sources
    /// or pays a transaction, or `nil` when it may: the deployer of ``deployerSigner``, the
    /// shared default deployer, whose signing key is public, or a keypair without a secret key.
    internal func signOnlyDeployerName(_ deployer: KeyPair) async throws -> String? {
        if let deployerSigner, deployerSigner.address == deployer.accountId {
            return "the `deployerSigner` deployer \(deployer.accountId)"
        }
        if try await OZSmartAccountConfig.isSharedDeployer(deployer) {
            return "the shared default deployer \(deployer.accountId)"
        }
        return deployer.privateKey == nil ? "the deployer \(deployer.accountId) without a secret key" : nil
    }

    /// ``signOnlyDeployerName(_:)`` of `deployer` on the envelope route
    /// (``isEnvelopeRoute(method:relayerConfigured:sourceAccountAuth:)``), where it would
    /// source and pay a deployment or a transaction; `nil` on every other route.
    internal func signOnlyDeployerOnEnvelopeRoute(
        _ deployer: KeyPair,
        method: OZSubmissionMethod,
        relayerConfigured: Bool,
        sourceAccountAuth: Bool = false
    ) async throws -> String? {
        guard OZSmartAccountConfig.isEnvelopeRoute(method: method, relayerConfigured: relayerConfigured,
                                                   sourceAccountAuth: sourceAccountAuth) else {
            return nil
        }
        return try await signOnlyDeployerName(deployer)
    }

    /// Creates a builder for constructing `OZSmartAccountConfig` with a fluent API.
    ///
    /// - Parameters:
    ///   - rpcUrl: The Soroban RPC endpoint URL.
    ///   - networkPassphrase: The Stellar network passphrase.
    ///   - accountWasmHash: The smart account contract WASM hash (64-char hex).
    ///   - webauthnVerifierAddress: The WebAuthn verifier contract address (`C…` strkey).
    /// - Returns: A new `Builder` with the four required fields set and defaults
    ///            applied to every optional field.
    public static func builder(
        rpcUrl: String,
        networkPassphrase: String,
        accountWasmHash: String,
        webauthnVerifierAddress: String
    ) -> Builder {
        return Builder(
            rpcUrl: rpcUrl,
            networkPassphrase: networkPassphrase,
            accountWasmHash: accountWasmHash,
            webauthnVerifierAddress: webauthnVerifierAddress
        )
    }

    // MARK: - Instance methods

    /// Returns the deployer keypair, creating the default if needed.
    ///
    /// Async because creating the default deployer involves cryptographic operations
    /// (SHA-256 hashing and Ed25519 seed derivation).
    ///
    /// - Returns: The configured deployer, the keypair of ``deployerSigner``'s address, which
    ///   holds no secret key, or the default deterministic deployer.
    /// - Throws: `SmartAccountConfigurationException.InvalidConfig` if default deployer creation
    ///           fails.
    public func effectiveDeployer() async throws -> KeyPair {
        try Task.checkCancellation()
        if let configured = deployerKeypair {
            return configured
        }
        if let deployerSigner {
            return try KeyPair(accountId: deployerSigner.address)
        }
        return try await OZSmartAccountConfig.createDefaultDeployer()
    }

    /// Returns the indexer URL that will be used after applying fallback logic.
    ///
    /// If an indexer URL is explicitly configured, it is returned. Otherwise the
    /// built-in default for the configured network passphrase is returned, sourced
    /// from `OZIndexerClient.getDefaultUrl(networkPassphrase:)`. Returns `nil` when
    /// no URL is configured and no default exists for the network.
    ///
    /// - Returns: The resolved indexer URL, or `nil`.
    public func effectiveIndexerUrl() -> String? {
        if let explicit = indexerUrl {
            return explicit
        }
        return OZIndexerClient.getDefaultUrl(networkPassphrase: networkPassphrase)
    }

    /// Returns the Horizon URL that ``horizonUrl`` resolves to for the configured network.
    ///
    /// - Returns: SDF Horizon for ``OZHorizonUrl/networkDefault`` on testnet and mainnet, the
    ///   URL of ``OZHorizonUrl/custom(_:)``, or `nil` for ``OZHorizonUrl/disabled`` and for
    ///   the network default on other networks.
    public func effectiveHorizonUrl() -> String? {
        switch horizonUrl {
        case .networkDefault:
            return OZSmartAccountConfig.defaultHorizonUrls[networkPassphrase]
        case .disabled:
            return nil
        case .custom(let url):
            return url
        }
    }

    // MARK: - Private helpers

    /// Refuses `deployerSigner` together with `deployerKeypair`, and a signer address that is
    /// not an account (G...) address, naming its kind; a secret seed is never echoed.
    private static func requireValidDeployerSigner(
        _ deployerSigner: OZDeployerSigner,
        deployerKeypair: KeyPair?
    ) throws {
        if deployerKeypair != nil {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "deployerKeypair and deployerSigner are mutually exclusive; set only one"
            )
        }
        let address = deployerSigner.address
        if address.isValidEd25519PublicKey() {
            return
        }
        let requirement = "deployerSigner.address must be an account (G...) address"
        if let kind = ContractAddressGuard.kindName(ofStrKey: address) {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "\(requirement), got \(kind) address: \(address)"
            )
        }
        throw SmartAccountConfigurationException.invalidConfig(
            details: "\(requirement), got: \(SecretSeedRedaction.keyPositionText(address))"
        )
    }

    /// Merges `configured` with lowercase keys over the built-in table.
    ///
    /// - Throws: `SmartAccountConfigurationException.InvalidConfig` when a key is not a
    ///   64-character hex string, or when two keys that differ only in case map to different
    ///   schemes.
    private static func mergeAuthDigestSchemes(
        _ configured: [String: OZAuthDigestScheme]
    ) throws -> [String: OZAuthDigestScheme] {
        var table = knownAuthDigestSchemes
        var normalizedEntries: [String: OZAuthDigestScheme] = [:]
        // why: sorted keys make the conflict message name the same pair on every run.
        for (wasmHash, scheme) in configured.sorted(by: { $0.key < $1.key }) {
            if !isValidWasmHashHex(wasmHash) {
                throw SmartAccountConfigurationException.invalidConfig(
                    details: "authDigestSchemes key must be a 64-character hex string (SHA-256 of WASM), got: \(wasmHash)"
                )
            }
            let normalizedHash = wasmHash.lowercased()
            if let previous = normalizedEntries[normalizedHash], previous != scheme {
                throw SmartAccountConfigurationException.invalidConfig(
                    details: "authDigestSchemes maps \(normalizedHash) to both \(previous.rawValue) and \(scheme.rawValue)"
                )
            }
            normalizedEntries[normalizedHash] = scheme
            table[normalizedHash] = scheme
        }
        return table
    }

    /// Resolves the accepted list, lowercase and without duplicates, and the digest
    /// scheme of each listed hash. Without `configured` the list is `accountWasmHash`
    /// alone.
    ///
    /// - Throws: `SmartAccountConfigurationException.InvalidConfig` when `configured` is
    ///   empty or holds a hash that is not a 64-character hex string, when the list lacks
    ///   `accountWasmHash`, or when a listed hash has no digest scheme.
    private static func resolveAcceptedWasmHashes(
        _ configured: [String]?,
        accountWasmHash: String,
        schemeTable: [String: OZAuthDigestScheme]
    ) throws -> (hashes: [String], schemes: [String: OZAuthDigestScheme]) {
        let resolved = try normalizedHashList(configured, field: "acceptedWasmHashes", accountWasmHash: accountWasmHash)

        // A hash without a scheme would fail at the first signature, after the
        // passkey prompt; the config fails at construction.
        var schemes: [String: OZAuthDigestScheme] = [:]
        for hash in resolved {
            guard let scheme = schemeTable[hash] else {
                throw SmartAccountConfigurationException.invalidConfig(
                    details: "acceptedWasmHashes entry \(hash) has no digest scheme; add it to authDigestSchemes"
                )
            }
            schemes[hash] = scheme
        }
        return (hashes: resolved, schemes: schemes)
    }

    /// Resolves a list of WASM hashes, lowercase and without duplicates; without `configured`
    /// the list is `accountWasmHash` alone.
    ///
    /// - Throws: `SmartAccountConfigurationException.InvalidConfig` naming `field` when
    ///   `configured` is empty or holds a hash that is not a 64-character hex string, or when
    ///   the list lacks `accountWasmHash`.
    private static func normalizedHashList(
        _ configured: [String]?,
        field: String,
        accountWasmHash: String
    ) throws -> [String] {
        let normalizedAccountHash = accountWasmHash.lowercased()
        guard let configured = configured else {
            return [normalizedAccountHash]
        }
        if configured.isEmpty {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "\(field) must not be empty; omit it to accept only accountWasmHash"
            )
        }
        var unique: [String] = []
        for entry in configured {
            if !isValidWasmHashHex(entry) {
                throw SmartAccountConfigurationException.invalidConfig(
                    details: "\(field) entry must be a 64-character hex string (SHA-256 of WASM), got: \(entry)"
                )
            }
            let normalized = entry.lowercased()
            if !unique.contains(normalized) {
                unique.append(normalized)
            }
        }
        // createWallet deploys accountWasmHash, so a list without it would
        // refuse the wallets this kit creates.
        if !unique.contains(normalizedAccountHash) {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "\(field) must contain accountWasmHash (\(normalizedAccountHash))"
            )
        }
        return unique
    }

    /// Validates a policy map and returns the canonical XDR of its constructor value.
    ///
    /// - Throws: `SmartAccountConfigurationException.InvalidConfig` naming `field` when the map
    ///   holds more than the allowed number of policies or a key that is not a contract
    ///   address.
    private static func encodePolicyMap(_ policies: [String: SCValXDR], field: String) throws -> [UInt8] {
        do {
            try requireValidPolicies(policies)
            return OZPolicyManager.scValToXdrBytes(try OZPolicyManager.policiesToScVal(policies))
        } catch {
            throw SmartAccountConfigurationException.invalidConfig(
                details: "\(field): \(SmartAccountException.messageOf(error) ?? String(describing: error))",
                cause: error
            )
        }
    }

    /// Validates that the supplied string is exactly 64 ASCII hex characters.
    internal static func isValidWasmHashHex(_ candidate: String) -> Bool {
        if candidate.count != 64 {
            return false
        }
        for scalar in candidate.unicodeScalars {
            let value = scalar.value
            let isDigit = value >= 0x30 && value <= 0x39
            let isLowerHex = value >= 0x61 && value <= 0x66
            let isUpperHex = value >= 0x41 && value <= 0x46
            if !(isDigit || isLowerHex || isUpperHex) {
                return false
            }
        }
        return true
    }

    // MARK: - Builder

    /// Builder for creating `OZSmartAccountConfig` with a fluent API.
    ///
    /// Example:
    /// ```swift
    /// let config = try OZSmartAccountConfig.builder(
    ///     rpcUrl: "https://soroban-testnet.stellar.org",
    ///     networkPassphrase: "Test SDF Network ; September 2015",
    ///     accountWasmHash: "abc123...",
    ///     webauthnVerifierAddress: "CBCD1234..."
    /// )
    ///     .sessionExpiryMs(86_400_000)
    ///     .relayerUrl("https://relayer.example.com")
    ///     .storage(myPersistentStorage)
    ///     .externalWallet(freighterAdapter)
    ///     .build()
    /// ```
    public final class Builder: @unchecked Sendable {

        private let rpcUrl: String
        private let networkPassphrase: String
        private let accountWasmHash: String
        private let webauthnVerifierAddress: String

        private var _deployerKeypair: KeyPair? = nil
        private var _deployerSigner: OZDeployerSigner? = nil
        private var _sessionExpiryMs: Int64 = OZConstants.defaultSessionExpiryMs
        private var _signatureExpirationLedgers: Int = StellarProtocolConstants.ledgersPerHour
        private var _timeoutInSeconds: Int = OZConstants.defaultTimeoutSeconds
        private var _relayerUrl: String? = nil
        private var _indexerUrl: String? = nil
        private var _webauthnProvider: WebAuthnProvider? = nil
        private var _storage: OZStorageAdapter = OZInMemoryStorageAdapter()
        private var _externalWallet: OZExternalWalletAdapter? = nil
        private var _externalEd25519Adapter: OZExternalEd25519SignerAdapter? = nil
        private var _maxContextRuleScanId: UInt32 = 50
        private var _defaultPolicies: [String: SCValXDR] = [:]
        private var _useUpgradedAuth: Bool = true
        private var _useUpgradedAuthForWalletSigners: Bool = true
        private var _authDigestSchemes: [String: OZAuthDigestScheme] = [:]
        private var _acceptedWasmHashes: [String]? = nil
        private var _acceptedDeployers: [String] = []
        private var _acceptedBirthWasmHashes: [String]? = nil
        private var _acceptedPolicySets: [[String: SCValXDR]] = []
        private var _horizonUrl: OZHorizonUrl = .networkDefault

        /// Initializes a new `Builder` with the four required configuration fields.
        ///
        /// - Parameters:
        ///   - rpcUrl: Soroban RPC endpoint URL.
        ///   - networkPassphrase: Stellar network passphrase.
        ///   - accountWasmHash: 64-character hex SHA-256 of the smart account contract WASM.
        ///   - webauthnVerifierAddress: WebAuthn verifier contract address (`C…` strkey).
        public init(
            rpcUrl: String,
            networkPassphrase: String,
            accountWasmHash: String,
            webauthnVerifierAddress: String
        ) {
            self.rpcUrl = rpcUrl
            self.networkPassphrase = networkPassphrase
            self.accountWasmHash = accountWasmHash
            self.webauthnVerifierAddress = webauthnVerifierAddress
        }

        /// Sets the deployer keypair.
        ///
        /// - Parameter value: The deployer keypair (`nil` without a `deployerSigner` uses the default).
        /// - Returns: `self` for chaining.
        @discardableResult
        public func deployerKeypair(_ value: KeyPair?) -> Builder {
            _deployerKeypair = value
            return self
        }

        /// Sets the signer of the app's own deployer account. See
        /// ``OZSmartAccountConfig/deployerSigner``.
        ///
        /// - Parameter value: The deployer signer (`nil` to deploy without one).
        /// - Returns: `self` for chaining.
        @discardableResult
        public func deployerSigner(_ value: OZDeployerSigner?) -> Builder {
            _deployerSigner = value
            return self
        }

        /// Sets the session expiry in milliseconds.
        ///
        /// - Parameter value: The session expiry duration in milliseconds.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func sessionExpiryMs(_ value: Int64) -> Builder {
            _sessionExpiryMs = value
            return self
        }

        /// Sets the signature expiration in ledgers.
        ///
        /// - Parameter value: The signature expiration in ledgers.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func signatureExpirationLedgers(_ value: Int) -> Builder {
            _signatureExpirationLedgers = value
            return self
        }

        /// Sets the operation timeout in seconds.
        ///
        /// - Parameter value: The timeout in seconds.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func timeoutInSeconds(_ value: Int) -> Builder {
            _timeoutInSeconds = value
            return self
        }

        /// Sets the relayer URL.
        ///
        /// - Parameter value: The relayer endpoint URL (`nil` to disable).
        /// - Returns: `self` for chaining.
        @discardableResult
        public func relayerUrl(_ value: String?) -> Builder {
            _relayerUrl = value
            return self
        }

        /// Sets the indexer URL.
        ///
        /// - Parameter value: The indexer endpoint URL (`nil` for the network default).
        /// - Returns: `self` for chaining.
        @discardableResult
        public func indexerUrl(_ value: String?) -> Builder {
            _indexerUrl = value
            return self
        }

        /// Sets the WebAuthn provider.
        ///
        /// - Parameter webauthnProvider: The WebAuthn provider (`nil` to disable
        ///                                passkey support).
        /// - Returns: `self` for chaining.
        @discardableResult
        public func webauthnProvider(_ webauthnProvider: WebAuthnProvider?) -> Builder {
            _webauthnProvider = webauthnProvider
            return self
        }

        /// Sets the storage adapter.
        ///
        /// - Parameter storage: The storage adapter for persisting credentials and
        ///                      sessions.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func storage(_ storage: OZStorageAdapter) -> Builder {
            _storage = storage
            return self
        }

        /// Sets the external wallet adapter.
        ///
        /// - Parameter externalWallet: The external wallet adapter (`nil` to disable
        ///                             external signing).
        /// - Returns: `self` for chaining.
        @discardableResult
        public func externalWallet(_ externalWallet: OZExternalWalletAdapter?) -> Builder {
            _externalWallet = externalWallet
            return self
        }

        /// Sets the Ed25519 adapter for out-of-process Ed25519 signing.
        ///
        /// When set, the adapter is injected into the kit's external-signer manager at
        /// construction time and consulted before the in-memory Ed25519 keypair registry.
        ///
        /// - Parameter adapter: The Ed25519 adapter (`nil` to disable adapter-based Ed25519 signing).
        /// - Returns: `self` for chaining.
        @discardableResult
        public func externalEd25519Adapter(_ adapter: OZExternalEd25519SignerAdapter?) -> Builder {
            _externalEd25519Adapter = adapter
            return self
        }

        /// Sets the maximum context-rule ID to scan when iterating rules.
        ///
        /// - Parameter value: The maximum scan ID.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func maxContextRuleScanId(_ value: UInt32) -> Builder {
            _maxContextRuleScanId = value
            return self
        }

        /// Sets the policies installed on the new wallet's default context rule at
        /// deploy time.
        ///
        /// - Parameter value: Policy install params keyed by policy contract address
        ///   (`C…` strkey); a per-call `policies` argument to `createWallet` /
        ///   `deployPendingCredential` overrides this default.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func defaultPolicies(_ value: [String: SCValXDR]) -> Builder {
            _defaultPolicies = value
            return self
        }

        /// Sets the credential arm used by the kit's internal simulations and by the
        /// `fundWallet` source-account conversion.
        ///
        /// - Parameter value: `true` (the default) requests `ADDRESS_V2` entries from
        ///   simulation and converts source-account credentials to the `ADDRESS_V2` arm;
        ///   `false` requests legacy entries and emits the legacy `ADDRESS` arm, for
        ///   relayer services that parse submitted auth XDR with pre-protocol-27 schemas.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func useUpgradedAuth(_ value: Bool) -> Builder {
            _useUpgradedAuth = value
            return self
        }

        /// Sets the credential arm used for delegated external-wallet auth entries.
        ///
        /// - Parameter value: `true` (the default) builds `ADDRESS_V2` credentials, whose
        ///   signed preimage carries the wallet address; `false` builds the legacy
        ///   `ADDRESS` arm for wallet software that cannot sign the address-bound
        ///   preimage type.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func useUpgradedAuthForWalletSigners(_ value: Bool) -> Builder {
            _useUpgradedAuthForWalletSigners = value
            return self
        }

        /// Sets the digest scheme of account builds by WASM hash.
        ///
        /// - Parameter value: Account WASM hashes (64-character hex, any case) mapped to the
        ///   digest their `__check_auth` checks; see ``OZSmartAccountConfig/authDigestSchemes``.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func authDigestSchemes(_ value: [String: OZAuthDigestScheme]) -> Builder {
            _authDigestSchemes = value
            return self
        }

        /// Sets the account builds the kit connects to. See
        /// ``OZSmartAccountConfig/acceptedWasmHashes``. Pass `nil` to accept only
        /// `accountWasmHash`.
        ///
        /// - Parameter value: Account WASM hashes (64-character hex, any case), or `nil` to
        ///   accept only `accountWasmHash`.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func acceptedWasmHashes(_ value: [String]?) -> Builder {
            _acceptedWasmHashes = value
            return self
        }

        /// Sets the deployers whose wallets the kit accepts besides the configured deployer.
        /// See ``OZSmartAccountConfig/acceptedDeployers``.
        ///
        /// - Parameter value: Account (`G…`) addresses.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func acceptedDeployers(_ value: [String]) -> Builder {
            _acceptedDeployers = value
            return self
        }

        /// Sets the account builds a wallet may have been created with. See
        /// ``OZSmartAccountConfig/acceptedBirthWasmHashes``.
        ///
        /// - Parameter value: Account WASM hashes (64-character hex, any case), or `nil` to
        ///   accept only `accountWasmHash`.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func acceptedBirthWasmHashes(_ value: [String]?) -> Builder {
            _acceptedBirthWasmHashes = value
            return self
        }

        /// Sets the policy maps a wallet may have been created with besides the default
        /// policies. See ``OZSmartAccountConfig/acceptedPolicySets``.
        ///
        /// - Parameter value: Policy maps keyed by policy contract address (`C…` strkey).
        /// - Returns: `self` for chaining.
        @discardableResult
        public func acceptedPolicySets(_ value: [[String: SCValXDR]]) -> Builder {
            _acceptedPolicySets = value
            return self
        }

        /// Sets where the kit reads a wallet's creation transaction when the RPC no longer
        /// holds it. See ``OZSmartAccountConfig/horizonUrl``.
        ///
        /// - Parameter value: The Horizon source.
        /// - Returns: `self` for chaining.
        @discardableResult
        public func horizonUrl(_ value: OZHorizonUrl) -> Builder {
            _horizonUrl = value
            return self
        }

        /// Builds the `OZSmartAccountConfig`.
        ///
        /// - Returns: A new `OZSmartAccountConfig` instance.
        /// - Throws: `SmartAccountConfigurationException` if validation fails.
        public func build() throws -> OZSmartAccountConfig {
            return try OZSmartAccountConfig(
                rpcUrl: rpcUrl,
                networkPassphrase: networkPassphrase,
                accountWasmHash: accountWasmHash,
                webauthnVerifierAddress: webauthnVerifierAddress,
                deployerKeypair: _deployerKeypair,
                deployerSigner: _deployerSigner,
                sessionExpiryMs: _sessionExpiryMs,
                signatureExpirationLedgers: _signatureExpirationLedgers,
                timeoutInSeconds: _timeoutInSeconds,
                relayerUrl: _relayerUrl,
                indexerUrl: _indexerUrl,
                webauthnProvider: _webauthnProvider,
                storage: _storage,
                externalWallet: _externalWallet,
                externalEd25519Adapter: _externalEd25519Adapter,
                maxContextRuleScanId: _maxContextRuleScanId,
                defaultPolicies: _defaultPolicies,
                useUpgradedAuth: _useUpgradedAuth,
                useUpgradedAuthForWalletSigners: _useUpgradedAuthForWalletSigners,
                authDigestSchemes: _authDigestSchemes,
                acceptedWasmHashes: _acceptedWasmHashes,
                acceptedDeployers: _acceptedDeployers,
                acceptedBirthWasmHashes: _acceptedBirthWasmHashes,
                acceptedPolicySets: _acceptedPolicySets,
                horizonUrl: _horizonUrl
            )
        }
    }
}

// MARK: - Equatable

extension OZSmartAccountConfig: Equatable {

    /// Two configurations are equal when every field compares equal.
    ///
    /// `KeyPair` and the protocol-typed `storage`, `webauthnProvider`, `externalWallet`, and
    /// `deployerSigner` fields use reference / instance equality where applicable.
    /// `OZInMemoryStorageAdapter` overrides equality so all instances of that class
    /// compare equal, which lets two default-constructed configs round-trip through
    /// equality without surprises. `defaultPolicies` and `acceptedPolicySets` compare by
    /// their canonical XDR encoding; `authDigestSchemes` compares as passed.
    public static func == (lhs: OZSmartAccountConfig, rhs: OZSmartAccountConfig) -> Bool {
        guard lhs.rpcUrl == rhs.rpcUrl,
              lhs.networkPassphrase == rhs.networkPassphrase,
              lhs.accountWasmHash == rhs.accountWasmHash,
              lhs.webauthnVerifierAddress == rhs.webauthnVerifierAddress,
              lhs.sessionExpiryMs == rhs.sessionExpiryMs,
              lhs.signatureExpirationLedgers == rhs.signatureExpirationLedgers,
              lhs.timeoutInSeconds == rhs.timeoutInSeconds,
              lhs.relayerUrl == rhs.relayerUrl,
              lhs.indexerUrl == rhs.indexerUrl,
              lhs.maxContextRuleScanId == rhs.maxContextRuleScanId,
              lhs.useUpgradedAuth == rhs.useUpgradedAuth,
              lhs.useUpgradedAuthForWalletSigners == rhs.useUpgradedAuthForWalletSigners,
              lhs.authDigestSchemes == rhs.authDigestSchemes,
              lhs.acceptedWasmHashes == rhs.acceptedWasmHashes,
              lhs.acceptedDeployers == rhs.acceptedDeployers,
              lhs.acceptedBirthWasmHashes == rhs.acceptedBirthWasmHashes,
              lhs.acceptedBirthPolicyMaps == rhs.acceptedBirthPolicyMaps,
              lhs.horizonUrl == rhs.horizonUrl
        else {
            return false
        }
        if !keyPairsEqual(lhs.deployerKeypair, rhs.deployerKeypair) {
            return false
        }
        if !storageAdaptersEqual(lhs.storage, rhs.storage) {
            return false
        }
        if !webAuthnProvidersEqual(lhs.webauthnProvider, rhs.webauthnProvider) {
            return false
        }
        if !externalWalletAdaptersEqual(lhs.externalWallet, rhs.externalWallet) {
            return false
        }
        if !externalEd25519AdaptersEqual(lhs.externalEd25519Adapter, rhs.externalEd25519Adapter) {
            return false
        }
        if lhs.deployerSigner.map(ObjectIdentifier.init) != rhs.deployerSigner.map(ObjectIdentifier.init) {
            return false
        }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(rpcUrl)
        hasher.combine(networkPassphrase)
        hasher.combine(accountWasmHash)
        hasher.combine(webauthnVerifierAddress)
        hasher.combine(sessionExpiryMs)
        hasher.combine(signatureExpirationLedgers)
        hasher.combine(timeoutInSeconds)
        hasher.combine(relayerUrl)
        hasher.combine(indexerUrl)
        hasher.combine(maxContextRuleScanId)
        hasher.combine(useUpgradedAuth)
        hasher.combine(useUpgradedAuthForWalletSigners)
        hasher.combine(authDigestSchemes)
        hasher.combine(acceptedWasmHashes)
        hasher.combine(acceptedDeployers)
        hasher.combine(acceptedBirthWasmHashes)
        hasher.combine(acceptedBirthPolicyMaps)
        hasher.combine(horizonUrl)
        hasher.combine(deployerKeypair?.accountId)
        if storage is OZInMemoryStorageAdapter {
            hasher.combine(OZInMemoryStorageAdapter.sharedTypeHashTag)
        } else {
            hasher.combine(ObjectIdentifier(storage as AnyObject))
        }
        if let provider = webauthnProvider {
            hasher.combine(ObjectIdentifier(provider as AnyObject))
        }
        if let wallet = externalWallet {
            hasher.combine(ObjectIdentifier(wallet as AnyObject))
        }
        if let adapter = externalEd25519Adapter {
            hasher.combine(ObjectIdentifier(adapter as AnyObject))
        }
        if let deployerSigner {
            hasher.combine(ObjectIdentifier(deployerSigner))
        }
    }

    private static func keyPairsEqual(_ lhs: KeyPair?, _ rhs: KeyPair?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (l?, r?):
            return l.accountId == r.accountId
        default:
            return false
        }
    }

    private static func storageAdaptersEqual(_ lhs: OZStorageAdapter, _ rhs: OZStorageAdapter) -> Bool {
        if let l = lhs as? OZInMemoryStorageAdapter, let r = rhs as? OZInMemoryStorageAdapter {
            return l == r
        }
        return (lhs as AnyObject) === (rhs as AnyObject)
    }

    private static func webAuthnProvidersEqual(_ lhs: WebAuthnProvider?, _ rhs: WebAuthnProvider?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (l?, r?):
            return (l as AnyObject) === (r as AnyObject)
        default:
            return false
        }
    }

    private static func externalWalletAdaptersEqual(
        _ lhs: OZExternalWalletAdapter?,
        _ rhs: OZExternalWalletAdapter?
    ) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (l?, r?):
            return (l as AnyObject) === (r as AnyObject)
        default:
            return false
        }
    }

    private static func externalEd25519AdaptersEqual(
        _ lhs: OZExternalEd25519SignerAdapter?,
        _ rhs: OZExternalEd25519SignerAdapter?
    ) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (l?, r?):
            return (l as AnyObject) === (r as AnyObject)
        default:
            return false
        }
    }
}

extension OZSmartAccountConfig: Hashable {}
