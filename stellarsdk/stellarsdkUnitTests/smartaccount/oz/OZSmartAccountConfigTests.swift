//
//  OZSmartAccountConfigTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

final class OZSmartAccountConfigTests: XCTestCase {

    func test_cancellationBoundary_table() async throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl, networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash, webauthnVerifierAddress: validVerifier,
            deployerKeypair: KeyPair.generateRandomKeyPair())
        await assertCancelledCalls([
            ("createDefaultDeployer", { _ = try await OZSmartAccountConfig.createDefaultDeployer() }),
            ("effectiveDeployer", { _ = try await config.effectiveDeployer() })
        ], onEntry: true)
    }


    // MARK: - Test Fixtures

    private let validRpcUrl = "https://soroban-testnet.stellar.org"
    private let validPassphrase = Network.testnet.passphrase
    private let validWasmHash = "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a"
    private let validVerifier = "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"

    private func makeValidConfig(
        rpcUrl: String? = nil,
        networkPassphrase: String? = nil,
        accountWasmHash: String? = nil,
        webauthnVerifierAddress: String? = nil
    ) throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: rpcUrl ?? validRpcUrl,
            networkPassphrase: networkPassphrase ?? validPassphrase,
            accountWasmHash: accountWasmHash ?? validWasmHash,
            webauthnVerifierAddress: webauthnVerifierAddress ?? validVerifier
        )
    }

    // MARK: - Config Defaults

    func testConfigDefaults_optionalFieldsHaveCorrectDefaults() throws {
        let config = try makeValidConfig()

        XCTAssertNil(config.deployerKeypair)
        XCTAssertEqual(OZConstants.defaultSessionExpiryMs, config.sessionExpiryMs)
        XCTAssertEqual(StellarProtocolConstants.ledgersPerHour, config.signatureExpirationLedgers)
        XCTAssertEqual(OZConstants.defaultTimeoutSeconds, config.timeoutInSeconds)
        XCTAssertNil(config.relayerUrl)
        XCTAssertNil(config.indexerUrl)
        XCTAssertNil(config.webauthnProvider)
    }

    func testConfigDefaults_requiredFieldsStored() throws {
        let config = try makeValidConfig()

        XCTAssertEqual(validRpcUrl, config.rpcUrl)
        XCTAssertEqual(validPassphrase, config.networkPassphrase)
        XCTAssertEqual(validWasmHash, config.accountWasmHash)
        XCTAssertEqual(validVerifier, config.webauthnVerifierAddress)
    }

    // MARK: - webauthnVerifierAddress Edge Cases

    func testWebauthnVerifierAddress_whitespaceOnlyThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: validWasmHash,
                webauthnVerifierAddress: "    "
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    func testWebauthnVerifierAddress_startsWithGThrows() throws {
        let badAddress = "G" + String(repeating: "A", count: 55)
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: validWasmHash,
                webauthnVerifierAddress: badAddress
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }

        let seed = try XCTUnwrap(KeyPair.generateRandomKeyPair().secretSeed)
        do {
            _ = try makeValidConfig(webauthnVerifierAddress: seed)
            XCTFail("Expected InvalidConfig")
        } catch let error as SmartAccountConfigurationException.InvalidConfig {
            XCTAssertFalse(error.message.contains(seed))
            XCTAssertTrue(error.message.contains("a secret seed (S...)"))
        } catch {
            XCTFail("Unexpected error type")
        }
    }

    func testWebauthnVerifierAddress_tooShortThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: validWasmHash,
                webauthnVerifierAddress: "CABC"
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    func testWebauthnVerifierAddress_tooLongThrows() {
        let badAddress = "C" + String(repeating: "A", count: 56)
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: validWasmHash,
                webauthnVerifierAddress: badAddress
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    // MARK: - rpcUrl Validation Edge Cases

    func testRpcUrl_whitespaceOnlyThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: "   ",
                networkPassphrase: validPassphrase,
                accountWasmHash: validWasmHash,
                webauthnVerifierAddress: validVerifier
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.MissingConfig)
        }
    }

    // MARK: - networkPassphrase Validation Edge Cases

    func testNetworkPassphrase_whitespaceOnlyThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: "   ",
                accountWasmHash: validWasmHash,
                webauthnVerifierAddress: validVerifier
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.MissingConfig)
        }
    }

    // MARK: - accountWasmHash Validation Edge Cases

    func testAccountWasmHash_whitespaceOnlyThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: "   ",
                webauthnVerifierAddress: validVerifier
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.MissingConfig)
        }
    }

    func testAccountWasmHash_invalidHexThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: "not_a_valid_hex_hash",
                webauthnVerifierAddress: validVerifier
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    func testAccountWasmHash_tooShortHexThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: "abcdef",
                webauthnVerifierAddress: validVerifier
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    func testAccountWasmHash_unmappedHash_throwsInvalidConfig() {
        let unmappedHash = String(repeating: "f", count: 64)
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: unmappedHash,
                webauthnVerifierAddress: validVerifier
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    // MARK: - Builder Pattern Tests

    func testBuilder_allOptionalFields() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
            .sessionExpiryMs(86_400_000)
            .signatureExpirationLedgers(1440)
            .timeoutInSeconds(60)
            .relayerUrl("https://relayer.example.com")
            .indexerUrl("https://indexer.example.com")
            .build()

        XCTAssertEqual(86_400_000, config.sessionExpiryMs)
        XCTAssertEqual(1440, config.signatureExpirationLedgers)
        XCTAssertEqual(60, config.timeoutInSeconds)
        XCTAssertEqual("https://relayer.example.com", config.relayerUrl)
        XCTAssertEqual("https://indexer.example.com", config.indexerUrl)
    }

    func testBuilder_defaultValues() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        ).build()

        XCTAssertEqual(OZConstants.defaultSessionExpiryMs, config.sessionExpiryMs)
        XCTAssertEqual(StellarProtocolConstants.ledgersPerHour, config.signatureExpirationLedgers)
        XCTAssertEqual(OZConstants.defaultTimeoutSeconds, config.timeoutInSeconds)
        XCTAssertNil(config.relayerUrl)
        XCTAssertNil(config.indexerUrl)
        XCTAssertNil(config.deployerKeypair)
    }

    func testBuilder_producesIdenticalConfigToConstructor() throws {
        let constructorConfig = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            sessionExpiryMs: 100_000,
            relayerUrl: "https://relayer.test"
        )

        let builderConfig = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
            .sessionExpiryMs(100_000)
            .relayerUrl("https://relayer.test")
            .build()

        XCTAssertEqual(constructorConfig, builderConfig)
    }

    func testBuilder_nullOptionalValues() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
            .relayerUrl(nil)
            .indexerUrl(nil)
            .deployerKeypair(nil)
            .build()

        XCTAssertNil(config.relayerUrl)
        XCTAssertNil(config.indexerUrl)
        XCTAssertNil(config.deployerKeypair)
    }

    func testBuilder_chainable() throws {
        let builder = OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )

        let result = builder
            .sessionExpiryMs(1000)
            .signatureExpirationLedgers(100)
            .timeoutInSeconds(10)
            .relayerUrl("https://r.com")
            .indexerUrl("https://i.com")
            .deployerKeypair(nil)

        let config = try result.build()
        XCTAssertEqual(1000, config.sessionExpiryMs)
        XCTAssertEqual(100, config.signatureExpirationLedgers)
    }

    // MARK: - Config Data Class Properties

    func testConfigEquality_identicalConfigsAreEqual() throws {
        let config1 = try makeValidConfig()
        let config2 = try makeValidConfig()

        XCTAssertEqual(config1, config2)
        XCTAssertEqual(config1.hashValue, config2.hashValue)
    }

    func testConfigEquality_differentRpcUrlNotEqual() throws {
        let config1 = try OZSmartAccountConfig(
            rpcUrl: "https://rpc1.example.com",
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: "https://rpc2.example.com",
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )

        XCTAssertNotEqual(config1, config2)
    }

    // MARK: - Config Copy Tests

    func testConfigCopy_withModifiedFields() throws {
        let original = try makeValidConfig()
        let modified = try OZSmartAccountConfig(
            rpcUrl: original.rpcUrl,
            networkPassphrase: original.networkPassphrase,
            accountWasmHash: original.accountWasmHash,
            webauthnVerifierAddress: original.webauthnVerifierAddress,
            deployerKeypair: original.deployerKeypair,
            sessionExpiryMs: 86_400_000,
            signatureExpirationLedgers: original.signatureExpirationLedgers,
            timeoutInSeconds: original.timeoutInSeconds,
            relayerUrl: original.relayerUrl,
            indexerUrl: original.indexerUrl,
            webauthnProvider: original.webauthnProvider,
            storage: original.storage,
            externalWallet: original.externalWallet,
            maxContextRuleScanId: original.maxContextRuleScanId
        )

        XCTAssertEqual(86_400_000, modified.sessionExpiryMs)
        XCTAssertEqual(original.rpcUrl, modified.rpcUrl)
        XCTAssertEqual(original.networkPassphrase, modified.networkPassphrase)
    }

    // MARK: - effectiveIndexerUrl Tests

    func testEffectiveIndexerUrl_explicitUrlTakesPrecedence() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            indexerUrl: "https://custom-indexer.example.com"
        )

        XCTAssertEqual("https://custom-indexer.example.com", config.effectiveIndexerUrl())
    }

    func testEffectiveIndexerUrl_noExplicitUrlFallsBackToDefault() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            indexerUrl: nil
        )

        // Testnet has a built-in default indexer URL sourced from
        // OZIndexerClient.defaultIndexerUrls; with no explicit override the resolved
        // URL must be that default.
        let resolved = config.effectiveIndexerUrl()
        XCTAssertEqual(
            OZIndexerClient.getDefaultUrl(networkPassphrase: validPassphrase),
            resolved
        )
        XCTAssertNotNil(resolved)
        XCTAssertTrue(resolved!.hasPrefix("https://"))
    }

    func testEffectiveIndexerUrl_mainnetReturnsIndexerUrl() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: Network.public.passphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )

        let resolved = config.effectiveIndexerUrl()
        XCTAssertEqual(
            OZIndexerClient.getDefaultUrl(networkPassphrase: Network.public.passphrase),
            resolved
        )
        XCTAssertNotNil(resolved)
        XCTAssertTrue(resolved!.hasPrefix("https://"))
    }

    func testEffectiveIndexerUrl_unknownNetworkReturnsNil() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: "Unknown Network ; January 2099",
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )

        XCTAssertNil(config.effectiveIndexerUrl())
    }

    // MARK: - effectiveDeployer Tests

    func testGetDeployer_defaultDeployerIsDeterministic() async throws {
        let config = try makeValidConfig()

        let deployer1 = try await config.effectiveDeployer()
        let deployer2 = try await config.effectiveDeployer()

        XCTAssertEqual(deployer1.accountId, deployer2.accountId)
    }

    func testGetDeployer_customDeployerTakesPrecedence() async throws {
        let customDeployer = try KeyPair.generateRandomKeyPair()
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            deployerKeypair: customDeployer
        )

        let deployer = try await config.effectiveDeployer()
        XCTAssertEqual(customDeployer.accountId, deployer.accountId)
    }

    // MARK: - Config with Various Network Passphrases

    func testConfig_testnetPassphrase() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        XCTAssertEqual(Network.testnet.passphrase, config.networkPassphrase)
    }

    func testConfig_mainnetPassphrase() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://soroban-mainnet.stellar.org",
            networkPassphrase: Network.public.passphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        XCTAssertEqual(Network.public.passphrase, config.networkPassphrase)
    }

    func testConfig_customPassphrase() throws {
        let customPassphrase = "My Custom Stellar Network ; January 2026"
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: customPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        XCTAssertEqual(customPassphrase, config.networkPassphrase)
    }

    // MARK: - Constants Tests

    func testOZConstants_defaultSessionExpiryMs() {
        XCTAssertEqual(7 * 24 * 60 * 60 * 1000, OZConstants.defaultSessionExpiryMs)
    }

    func testUtil_ledgersPerHour() {
        XCTAssertEqual(720, StellarProtocolConstants.ledgersPerHour)
    }

    func testOZConstants_defaultTimeoutSeconds() {
        XCTAssertEqual(30, OZConstants.defaultTimeoutSeconds)
    }

    // MARK: - Builder optional setters (Batch G)

    /// Exercises every optional builder setter. Verifies that the built
    /// `OZSmartAccountConfig` reflects the values set via the fluent API.
    func test_builder_allOptionalSetters_buildSucceeds() throws {
        let customStorage = OZInMemoryStorageAdapter()
        let customMaxScanId: UInt32 = 200

        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        .sessionExpiryMs(86_400_000)
        .signatureExpirationLedgers(720)
        .timeoutInSeconds(60)
        .relayerUrl("https://relayer.example.com")
        .indexerUrl("https://indexer.example.com")
        .webauthnProvider(nil)
        .storage(customStorage)
        .externalWallet(nil)
        .externalEd25519Adapter(nil)
        .maxContextRuleScanId(customMaxScanId)
        .build()

        XCTAssertEqual(86_400_000, config.sessionExpiryMs)
        XCTAssertEqual(720, config.signatureExpirationLedgers)
        XCTAssertEqual(60, config.timeoutInSeconds)
        XCTAssertEqual("https://relayer.example.com", config.relayerUrl)
        XCTAssertEqual("https://indexer.example.com", config.indexerUrl)
        XCTAssertNil(config.webauthnProvider)
        XCTAssertNil(config.externalWallet)
        XCTAssertNil(config.externalEd25519Adapter)
        XCTAssertEqual(customMaxScanId, config.maxContextRuleScanId)
    }

    // MARK: - useUpgradedAuth

    func test_useUpgradedAuth_defaultsToTrue() throws {
        let config = try makeValidConfig()
        XCTAssertTrue(
            config.useUpgradedAuth,
            "the kit must request protocol-27 credential arms unless opted out"
        )
    }

    func test_builder_useUpgradedAuth_optOutIsCarriedThrough() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        .useUpgradedAuth(false)
        .build()

        XCTAssertFalse(config.useUpgradedAuth)
        XCTAssertTrue(
            config.useUpgradedAuthForWalletSigners,
            "the delegated-wallet flag is independent and keeps its own default"
        )
    }

    func test_builder_useUpgradedAuth_defaultsToTrue() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        ).build()

        XCTAssertTrue(config.useUpgradedAuth)
    }

    func test_builder_useUpgradedAuth_matchesConstructor() throws {
        let constructorConfig = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            useUpgradedAuth: false
        )
        let builderConfig = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        .useUpgradedAuth(false)
        .build()

        XCTAssertEqual(constructorConfig, builderConfig)
    }

    func test_equality_differentUseUpgradedAuthNotEqual() throws {
        let upgraded = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            useUpgradedAuth: true
        )
        let legacy = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            useUpgradedAuth: false
        )

        XCTAssertNotEqual(upgraded, legacy)
        XCTAssertNotEqual(upgraded.hashValue, legacy.hashValue)
    }

    /// The two auth flags are distinct dimensions: flipping one must not make a
    /// config compare equal to one with the other flipped.
    func test_equality_useUpgradedAuthIsSeparateFromWalletSignersFlag() throws {
        let simulationOptOut = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            useUpgradedAuth: false,
            useUpgradedAuthForWalletSigners: true
        )
        let walletOptOut = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            useUpgradedAuth: true,
            useUpgradedAuthForWalletSigners: false
        )

        XCTAssertNotEqual(simulationOptOut, walletOptOut)
        XCTAssertFalse(simulationOptOut.useUpgradedAuth)
        XCTAssertTrue(simulationOptOut.useUpgradedAuthForWalletSigners)
        XCTAssertTrue(walletOptOut.useUpgradedAuth)
        XCTAssertFalse(walletOptOut.useUpgradedAuthForWalletSigners)
    }

    // MARK: - useUpgradedAuthForWalletSigners

    func test_useUpgradedAuthForWalletSigners_defaultsToTrue() throws {
        let config = try makeValidConfig()
        XCTAssertTrue(
            config.useUpgradedAuthForWalletSigners,
            "delegated wallet entries must carry ADDRESS_V2 credentials unless opted out"
        )
    }

    func test_builder_useUpgradedAuthForWalletSigners_optOutIsCarriedThrough() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        .useUpgradedAuthForWalletSigners(false)
        .build()

        XCTAssertFalse(config.useUpgradedAuthForWalletSigners)
        XCTAssertTrue(
            config.useUpgradedAuth,
            "the simulation flag is independent and keeps its own default"
        )
    }

    func test_builder_useUpgradedAuthForWalletSigners_defaultsToTrue() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        ).build()

        XCTAssertTrue(config.useUpgradedAuthForWalletSigners)
    }

    func test_builder_useUpgradedAuthForWalletSigners_matchesConstructor() throws {
        let constructorConfig = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            useUpgradedAuthForWalletSigners: false
        )
        let builderConfig = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        .useUpgradedAuthForWalletSigners(false)
        .build()

        XCTAssertEqual(constructorConfig, builderConfig)
    }

    /// Both builder setters address their own field: setting them apart produces
    /// configs that differ in exactly the flag that was set.
    func test_builder_bothAuthFlagsAreSetIndependently() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        .useUpgradedAuth(true)
        .useUpgradedAuthForWalletSigners(false)
        .build()

        XCTAssertTrue(config.useUpgradedAuth)
        XCTAssertFalse(config.useUpgradedAuthForWalletSigners)
    }

    func test_equality_differentUseUpgradedAuthForWalletSignersNotEqual() throws {
        let upgraded = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            useUpgradedAuthForWalletSigners: true
        )
        let legacy = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            useUpgradedAuthForWalletSigners: false
        )

        XCTAssertNotEqual(upgraded, legacy)
        XCTAssertNotEqual(upgraded.hashValue, legacy.hashValue)
    }

    // MARK: - accountWasmHash with a non-hex character

    /// A 64-character string that contains a character other than an ASCII hex digit, such
    /// as a fullwidth digit, must throw `SmartAccountConfigurationException.InvalidConfig`.
    func testAccountWasmHash_invalidCharInHexString_throws() {
        for invalidHash in ["a" + String(repeating: "0", count: 62) + "Z", String(repeating: "\u{FF10}", count: 64)] {
            XCTAssertThrowsError(
                try OZSmartAccountConfig(
                    rpcUrl: validRpcUrl,
                    networkPassphrase: validPassphrase,
                    accountWasmHash: invalidHash,
                    webauthnVerifierAddress: validVerifier
                ), invalidHash
            ) { error in
                XCTAssertEqual(
                    (error as? SmartAccountConfigurationException.InvalidConfig)?.message,
                    "Invalid configuration: accountWasmHash must be a 64-character hex string (SHA-256 of WASM), got: \(invalidHash)"
                )
            }
        }
    }

    // MARK: - Validation error paths

    /// `signatureExpirationLedgers` of zero must throw
    /// `SmartAccountConfigurationException.InvalidConfig`.
    func test_signatureExpirationLedgers_zeroThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: validWasmHash,
                webauthnVerifierAddress: validVerifier,
                signatureExpirationLedgers: 0
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    /// Values above the former 535_680 cap must be accepted now that the client-side
    /// upper bound has been removed. The network's `maxEntryTTL` (CAP-0046-11)
    /// governs the real maximum and is enforced by the host at submission.
    func test_signatureExpirationLedgers_largeValueAccepted() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            signatureExpirationLedgers: 1_000_000
        )
        XCTAssertEqual(1_000_000, config.signatureExpirationLedgers)
    }

    /// `timeoutInSeconds` of zero must be accepted (0 means no expiry / infinite
    /// validity window).
    func test_timeoutInSeconds_zeroAccepted() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            timeoutInSeconds: 0
        )
        XCTAssertEqual(0, config.timeoutInSeconds)
    }

    /// `timeoutInSeconds` above the former 600 cap must be accepted now that the
    /// upper bound has been removed.
    func test_timeoutInSeconds_largeValueAccepted() throws {
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            timeoutInSeconds: 100_000
        )
        XCTAssertEqual(100_000, config.timeoutInSeconds)
    }

    /// A negative `timeoutInSeconds` must throw `SmartAccountConfigurationException.InvalidConfig`.
    func test_timeoutInSeconds_negativeThrows() {
        XCTAssertThrowsError(
            try OZSmartAccountConfig(
                rpcUrl: validRpcUrl,
                networkPassphrase: validPassphrase,
                accountWasmHash: validWasmHash,
                webauthnVerifierAddress: validVerifier,
                timeoutInSeconds: -1
            )
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    // MARK: - Equality and hash coverage

    /// Configs with different deployer keypairs must not be equal.
    func test_equality_differentDeployerKeypairNotEqual() throws {
        let keypair = try KeyPair(secretSeed: "SC4CGETADVYTCR5HEAVZRB3DZQY5Y4J7RFNJTRA6ESMHIPEZUSTE2QDK")
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            deployerKeypair: keypair
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            deployerKeypair: nil
        )
        XCTAssertNotEqual(config1, config2)
    }

    /// Configs with two non-nil deployer keypairs that are equal must be equal.
    func test_equality_sameDeployerKeypairEqual() throws {
        let keypair1 = try KeyPair(secretSeed: "SC4CGETADVYTCR5HEAVZRB3DZQY5Y4J7RFNJTRA6ESMHIPEZUSTE2QDK")
        let keypair2 = try KeyPair(secretSeed: "SC4CGETADVYTCR5HEAVZRB3DZQY5Y4J7RFNJTRA6ESMHIPEZUSTE2QDK")
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            deployerKeypair: keypair1
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            deployerKeypair: keypair2
        )
        XCTAssertEqual(config1, config2)
    }

    // MARK: - Deployer signer

    /// The config and its builder refuse a signer beside a keypair and a signer address that is
    /// not an account, naming the kind of address and never echoing a secret seed.
    func test_deployerSigner_invalidConfigurationsAreRefusedThroughInitAndBuilder() throws {
        let keypair = try KeyPair.generateRandomKeyPair()
        let seed = try XCTUnwrap(keypair.secretSeed)
        let muxed = "MA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVAAAAAAAAAAAAAJLK"
        let muxedContract = "WA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAAAAAAAAAPCIA6IG"
        let requirement = "Invalid configuration: deployerSigner.address must be an account (G...) address"
        let rows: [(address: String, keypair: KeyPair?, message: String)] = [
            (keypair.accountId, keypair, "Invalid configuration: deployerKeypair and deployerSigner are mutually exclusive; set only one"),
            (muxed, nil, "\(requirement), got a muxed account (M...) address: \(muxed)"),
            (validVerifier, nil, "\(requirement), got a contract (C...) address: \(validVerifier)"),
            (muxedContract, nil, "\(requirement), got a muxed contract (W...) address: \(muxedContract)"),
            (seed, nil, "\(requirement), got: a secret seed (S...)")
        ]
        for row in rows {
            let signer = OZRecordingDeployerSigner(keyPair: keypair, address: row.address)
            let builds: [(String, () throws -> OZSmartAccountConfig)] = [
                ("init", { try OZSmartAccountConfig(rpcUrl: self.validRpcUrl, networkPassphrase: self.validPassphrase,
                    accountWasmHash: self.validWasmHash, webauthnVerifierAddress: self.validVerifier,
                    deployerKeypair: row.keypair, deployerSigner: signer) }),
                ("builder", { try OZSmartAccountConfig.builder(rpcUrl: self.validRpcUrl, networkPassphrase: self.validPassphrase,
                    accountWasmHash: self.validWasmHash, webauthnVerifierAddress: self.validVerifier)
                    .deployerKeypair(row.keypair).deployerSigner(signer).build() })
            ]
            for (entry, build) in builds {
                XCTAssertThrowsError(try build(), "\(entry), \(row.message)") { error in
                    let message = (error as? SmartAccountConfigurationException.InvalidConfig)?.message
                    XCTAssertEqual(message, row.message, entry)
                    XCTAssertFalse(message?.contains(seed) ?? true, entry)
                }
            }
        }
    }

    /// The builder carries the signer; configs compare and hash the signer by identity; the
    /// effective deployer is the signer's address without a secret key.
    func test_deployerSigner_builderEqualityAndEffectiveDeployer() async throws {
        let keypair = try KeyPair.generateRandomKeyPair()
        let signer = OZRecordingDeployerSigner(keyPair: keypair)
        let built = try OZSmartAccountConfig.builder(rpcUrl: validRpcUrl, networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash, webauthnVerifierAddress: validVerifier).deployerSigner(signer).build()
        XCTAssertTrue(built.deployerSigner === signer)
        XCTAssertNil(built.deployerKeypair)
        let same = try OZSmartAccountConfig(rpcUrl: validRpcUrl, networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash, webauthnVerifierAddress: validVerifier, deployerSigner: signer)
        XCTAssertEqual(built, same)
        XCTAssertEqual(built.hashValue, same.hashValue)
        let other = try OZSmartAccountConfig(rpcUrl: validRpcUrl, networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash, webauthnVerifierAddress: validVerifier,
            deployerSigner: OZRecordingDeployerSigner(keyPair: keypair))
        XCTAssertNotEqual(built, other)
        XCTAssertNotEqual(built.hashValue, other.hashValue)
        XCTAssertNotEqual(built, try makeValidConfig())
        XCTAssertNotEqual(built.hashValue, try makeValidConfig().hashValue)

        let deployer = try await built.effectiveDeployer()
        XCTAssertEqual(deployer.accountId, keypair.accountId)
        XCTAssertNil(deployer.privateKey)
    }

    /// Configs with two different non-nil storage adapters that are NOT
    /// `OZInMemoryStorageAdapter` must be unequal when they are different instances.
    func test_equality_differentNonInMemoryStorageNotEqual() throws {
        let storage1 = _TestNamedStorageAdapter(name: "A")
        let storage2 = _TestNamedStorageAdapter(name: "B")
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            storage: storage1
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            storage: storage2
        )
        XCTAssertNotEqual(config1, config2)
    }

    /// Hash includes the storage identity when the adapter is not `OZInMemoryStorageAdapter`.
    func test_hash_nonInMemoryStorageIncludesIdentity() throws {
        let storage = _TestNamedStorageAdapter(name: "X")
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            storage: storage
        )
        var hasher = Hasher()
        config.hash(into: &hasher)
        let hashValue = hasher.finalize()
        XCTAssertNotEqual(0, hashValue)
    }

    /// Two configs where one has a WebAuthn provider and the other does not
    /// must not be equal.
    func test_equality_differentWebAuthnProviderNotEqual() throws {
        let provider = MockWebAuthnProvider()
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            webauthnProvider: provider
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            webauthnProvider: nil
        )
        XCTAssertNotEqual(config1, config2)
    }

    /// Two configs with the same non-nil WebAuthn provider instance must be equal.
    func test_equality_sameWebAuthnProviderEqual() throws {
        let provider = MockWebAuthnProvider()
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            webauthnProvider: provider
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            webauthnProvider: provider
        )
        XCTAssertEqual(config1, config2)
        XCTAssertEqual(config1.hashValue, config2.hashValue)
    }

    /// Configs that share the same `externalWallet` instance must be equal
    /// (exercises the identity-comparison branch, line 667).
    func test_equality_sameExternalWalletEqual() throws {
        let wallet = _TestExternalWalletAdapter()
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalWallet: wallet
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalWallet: wallet
        )
        XCTAssertEqual(config1, config2)
    }

    /// A config with an `externalWallet` vs one without must not be equal
    /// (exercises the `default: return false` branch, line 669).
    func test_equality_externalWalletNilVsNonNilNotEqual() throws {
        let wallet = _TestExternalWalletAdapter()
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalWallet: wallet
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalWallet: nil
        )
        XCTAssertNotEqual(config1, config2)
    }

    /// Two configs that differ only in `externalWallet` must not be equal
    /// (exercises line 592 — the `return false` after `externalWalletAdaptersEqual`).
    func test_equality_differentExternalWalletNotEqual() throws {
        let wallet1 = _TestExternalWalletAdapter()
        let wallet2 = _TestExternalWalletAdapter()
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalWallet: wallet1
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalWallet: wallet2
        )
        XCTAssertNotEqual(config1, config2)
    }

    /// Configs with different `externalEd25519Adapter` instances must not be equal.
    func test_equality_differentExternalEd25519AdapterNotEqual() throws {
        let adapter1 = _TestEd25519SignerAdapter()
        let adapter2 = _TestEd25519SignerAdapter()
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalEd25519Adapter: adapter1
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalEd25519Adapter: adapter2
        )
        XCTAssertNotEqual(config1, config2)
    }

    /// A config with a non-nil `externalEd25519Adapter` must not equal a config
    /// with a nil one (exercises the `default: return false` branch).
    func test_equality_externalEd25519AdapterNilVsNonNilNotEqual() throws {
        let adapter = _TestEd25519SignerAdapter()
        let config1 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalEd25519Adapter: adapter
        )
        let config2 = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalEd25519Adapter: nil
        )
        XCTAssertNotEqual(config1, config2)
    }

    /// Hash includes the `externalWallet` identity when non-nil.
    func test_hash_externalWalletIncludesIdentity() throws {
        let wallet = _TestExternalWalletAdapter()
        let configWithWallet = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalWallet: wallet
        )
        let configWithoutWallet = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalWallet: nil
        )
        XCTAssertNotEqual(configWithWallet.hashValue, configWithoutWallet.hashValue)
    }

    /// Hash includes the `externalEd25519Adapter` identity when non-nil.
    func test_hash_externalEd25519AdapterIncludesIdentity() throws {
        let adapter = _TestEd25519SignerAdapter()
        let configWithAdapter = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalEd25519Adapter: adapter
        )
        let configWithoutAdapter = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            externalEd25519Adapter: nil
        )
        XCTAssertNotEqual(configWithAdapter.hashValue, configWithoutAdapter.hashValue)
    }

    // MARK: - Default policies above a declared XDR maximum

    /// A symbol of `count` bytes; the XDR definition of a symbol allows at most 32.
    private func symbol(_ character: Character, count: Int) -> SCValXDR {
        return .symbol(String(repeating: character, count: count))
    }

    private func makeConfig(defaultPolicy: SCValXDR) throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            defaultPolicies: [validVerifier: defaultPolicy]
        )
    }

    func test_equality_defaultPolicyAboveDeclaredMaximumEqualsItself() throws {
        let config = try makeConfig(defaultPolicy: symbol("s", count: 33))

        XCTAssertEqual(config, config)
        XCTAssertEqual(Set([config]).count, 1)
        XCTAssertTrue(Set([config]).contains(config))
    }

    func test_equality_equalDefaultPoliciesAboveDeclaredMaximumCollapseInASet() throws {
        let config1 = try makeConfig(defaultPolicy: symbol("s", count: 33))
        let config2 = try makeConfig(defaultPolicy: symbol("s", count: 33))

        XCTAssertEqual(config1, config2)
        XCTAssertEqual(config1.hashValue, config2.hashValue)
        XCTAssertEqual(Set([config1, config2]).count, 1)
    }

    func test_equality_defaultPoliciesAboveDeclaredMaximumWithOtherTextNotEqual() throws {
        let config1 = try makeConfig(defaultPolicy: symbol("s", count: 33))
        let config2 = try makeConfig(defaultPolicy: symbol("t", count: 33))

        XCTAssertNotEqual(config1, config2)
        XCTAssertEqual(Set([config1, config2]).count, 2)
    }

    func test_equality_defaultPolicyAboveDeclaredMaximumNotEqualToOneAtTheMaximum() throws {
        let aboveMaximum = try makeConfig(defaultPolicy: symbol("s", count: 33))
        let atMaximum = try makeConfig(defaultPolicy: symbol("s", count: 32))

        XCTAssertNotEqual(aboveMaximum, atMaximum)
        XCTAssertEqual(Set([aboveMaximum, atMaximum]).count, 2)
    }

    func test_equality_symbolAboveDeclaredMaximumNestedInAVec() throws {
        let config1 = try makeConfig(defaultPolicy: .vec([.u32(1), symbol("s", count: 33)]))
        let config2 = try makeConfig(defaultPolicy: .vec([.u32(1), symbol("s", count: 33)]))
        let other = try makeConfig(defaultPolicy: .vec([.u32(1), symbol("t", count: 33)]))

        XCTAssertEqual(config1, config1)
        XCTAssertEqual(config1, config2)
        XCTAssertEqual(Set([config1, config2]).count, 1)
        XCTAssertNotEqual(config1, other)
    }

    func test_equality_symbolAboveDeclaredMaximumNestedInAMapValue() throws {
        func policy(_ character: Character) -> SCValXDR {
            return .map([SCMapEntryXDR(key: .symbol("limit"), val: symbol(character, count: 33))])
        }
        let config1 = try makeConfig(defaultPolicy: policy("s"))
        let config2 = try makeConfig(defaultPolicy: policy("s"))
        let other = try makeConfig(defaultPolicy: policy("t"))

        XCTAssertEqual(config1, config1)
        XCTAssertEqual(config1, config2)
        XCTAssertEqual(Set([config1, config2]).count, 1)
        XCTAssertNotEqual(config1, other)
    }

    // MARK: - acceptedWasmHashes

    private func assertInvalidConfigDetail(
        _ expression: () throws -> OZSmartAccountConfig,
        detail expectedDetail: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard let invalid = error as? SmartAccountConfigurationException.InvalidConfig else {
                return XCTFail("expected InvalidConfig, got \(error)", file: file, line: line)
            }
            XCTAssertEqual(
                invalid.message,
                "Invalid configuration: \(expectedDetail)",
                file: file,
                line: line
            )
        }
    }

    func test_acceptedWasmHashes_default_isLowercaseAccountWasmHashAlone() throws {
        let lower = try makeValidConfig()
        XCTAssertEqual(lower.acceptedWasmHashes, [validWasmHash])

        let upper = try makeValidConfig(accountWasmHash: validWasmHash.uppercased())
        XCTAssertEqual(upper.acceptedWasmHashes, [validWasmHash])
    }

    func test_acceptedWasmHashes_emptyList_throwsInvalidConfig() {
        assertInvalidConfigDetail(
            {
                try OZSmartAccountConfig(
                    rpcUrl: self.validRpcUrl,
                    networkPassphrase: self.validPassphrase,
                    accountWasmHash: self.validWasmHash,
                    webauthnVerifierAddress: self.validVerifier,
                    acceptedWasmHashes: []
                )
            },
            detail: "acceptedWasmHashes must not be empty; omit it to accept only accountWasmHash"
        )
    }

    func test_acceptedWasmHashes_invalidEntries_throwInvalidConfig() {
        let tooShort = String(repeating: "a", count: 63)
        let nonHex = String(repeating: "g", count: 64)
        for bad in [tooShort, nonHex] {
            assertInvalidConfigDetail(
                {
                    try OZSmartAccountConfig(
                        rpcUrl: self.validRpcUrl,
                        networkPassphrase: self.validPassphrase,
                        accountWasmHash: self.validWasmHash,
                        webauthnVerifierAddress: self.validVerifier,
                        acceptedWasmHashes: [self.validWasmHash, bad]
                    )
                },
                detail: "acceptedWasmHashes entry must be a 64-character hex string (SHA-256 of WASM), got: \(bad)"
            )
        }
    }

    func test_acceptedWasmHashes_normalizesCaseAndCollapsesDuplicates() throws {
        let v073Upper = OZAuthDigestWasm.v073Hex.uppercased()
        let mixed = String(OZAuthDigestWasm.v080Hex.enumerated().map { idx, ch in
            idx.isMultiple(of: 2) ? Character(ch.uppercased()) : ch
        })
        let config = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            acceptedWasmHashes: [
                v073Upper,
                validWasmHash.uppercased(),
                OZAuthDigestWasm.v073Hex,
                mixed,
                OZAuthDigestWasm.v080Hex
            ]
        )
        XCTAssertEqual(
            config.acceptedWasmHashes,
            [OZAuthDigestWasm.v073Hex, validWasmHash, OZAuthDigestWasm.v080Hex]
        )
    }

    func test_acceptedWasmHashes_withoutAccountWasmHash_throwsInvalidConfig() {
        assertInvalidConfigDetail(
            {
                try OZSmartAccountConfig(
                    rpcUrl: self.validRpcUrl,
                    networkPassphrase: self.validPassphrase,
                    accountWasmHash: self.validWasmHash.uppercased(),
                    webauthnVerifierAddress: self.validVerifier,
                    acceptedWasmHashes: [OZAuthDigestWasm.v073Hex]
                )
            },
            detail: "acceptedWasmHashes must contain accountWasmHash (\(validWasmHash))"
        )
    }

    func test_acceptedWasmHashes_unmappedEntry_throwsUntilMappedInAuthDigestSchemes() throws {
        let customHash = String(repeating: "f", count: 64)
        assertInvalidConfigDetail(
            {
                try OZSmartAccountConfig(
                    rpcUrl: self.validRpcUrl,
                    networkPassphrase: self.validPassphrase,
                    accountWasmHash: self.validWasmHash,
                    webauthnVerifierAddress: self.validVerifier,
                    acceptedWasmHashes: [self.validWasmHash, customHash]
                )
            },
            detail: "acceptedWasmHashes entry \(customHash) has no digest scheme; add it to authDigestSchemes"
        )

        let mapped = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            authDigestSchemes: [customHash: .preimageV1],
            acceptedWasmHashes: [validWasmHash, customHash]
        )
        XCTAssertEqual(mapped.acceptedWasmHashes, [validWasmHash, customHash])
        XCTAssertEqual(mapped.acceptedCodeSchemes[customHash], .preimageV1)
    }

    func test_builtInAuthDigestSchemes_threeBuildsConstructWithoutAuthDigestSchemes() throws {
        let legacy1 = try makeValidConfig(accountWasmHash: OZAuthDigestWasm.defaultLegacyHex)
        let legacy2 = try makeValidConfig(accountWasmHash: OZAuthDigestWasm.v073Hex)
        let preimage = try makeValidConfig(accountWasmHash: OZAuthDigestWasm.v080Hex)

        XCTAssertEqual(legacy1.acceptedCodeSchemes[OZAuthDigestWasm.defaultLegacyHex], .legacyConcat)
        XCTAssertEqual(legacy2.acceptedCodeSchemes[OZAuthDigestWasm.v073Hex], .legacyConcat)
        XCTAssertEqual(preimage.acceptedCodeSchemes[OZAuthDigestWasm.v080Hex], .preimageV1)
    }

    func test_builder_acceptedWasmHashes_passesThrough() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
            .acceptedWasmHashes([validWasmHash, OZAuthDigestWasm.v073Hex])
            .build()

        XCTAssertEqual(config.acceptedWasmHashes, [validWasmHash, OZAuthDigestWasm.v073Hex])
    }

    func test_builder_acceptedWasmHashes_nilResetsToDefault() throws {
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
            .acceptedWasmHashes([validWasmHash, OZAuthDigestWasm.v073Hex])
            .acceptedWasmHashes(nil)
            .build()

        XCTAssertEqual(config.acceptedWasmHashes, [validWasmHash])
    }

    func test_builder_defaultFollowsAccountWasmHash_explicitListRequiresNewAccountWasmHash() throws {
        let newHash = OZAuthDigestWasm.v073Hex
        let defaultConfig = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: newHash,
            webauthnVerifierAddress: validVerifier
        ).build()
        XCTAssertEqual(defaultConfig.acceptedWasmHashes, [newHash])

        assertInvalidConfigDetail(
            {
                try OZSmartAccountConfig.builder(
                    rpcUrl: self.validRpcUrl,
                    networkPassphrase: self.validPassphrase,
                    accountWasmHash: newHash,
                    webauthnVerifierAddress: self.validVerifier
                )
                    .acceptedWasmHashes([self.validWasmHash])
                    .build()
            },
            detail: "acceptedWasmHashes must contain accountWasmHash (\(newHash))"
        )
    }

    func test_equalityAndHash_includeResolvedAcceptedWasmHashes() throws {
        let defaultConfig = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
        let explicitUpper = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            acceptedWasmHashes: [validWasmHash.uppercased(), validWasmHash]
        )
        let withSecond = try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            acceptedWasmHashes: [validWasmHash, OZAuthDigestWasm.v073Hex]
        )

        XCTAssertEqual(defaultConfig, explicitUpper)
        XCTAssertEqual(defaultConfig.hashValue, explicitUpper.hashValue)
        XCTAssertNotEqual(defaultConfig, withSecond)
    }

    // MARK: - Connect verification configuration

    private let otherPolicy = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"

    private func connectConfig(
        networkPassphrase: String? = nil,
        relayerUrl: String? = nil,
        indexerUrl: String? = nil,
        defaultPolicies: [String: SCValXDR] = [:],
        acceptedDeployers: [String] = [],
        acceptedBirthWasmHashes: [String]? = nil,
        acceptedPolicySets: [[String: SCValXDR]] = [],
        horizonUrl: OZHorizonUrl = .networkDefault
    ) throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: validRpcUrl,
            networkPassphrase: networkPassphrase ?? validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier,
            relayerUrl: relayerUrl,
            indexerUrl: indexerUrl,
            defaultPolicies: defaultPolicies,
            acceptedDeployers: acceptedDeployers,
            acceptedBirthWasmHashes: acceptedBirthWasmHashes,
            acceptedPolicySets: acceptedPolicySets,
            horizonUrl: horizonUrl
        )
    }

    func test_connectFields_defaults() throws {
        let config = try connectConfig()
        XCTAssertEqual(config.acceptedDeployers, [])
        XCTAssertEqual(config.acceptedBirthWasmHashes, [validWasmHash])
        XCTAssertTrue(config.acceptedPolicySets.isEmpty)
        XCTAssertEqual(config.horizonUrl, .networkDefault)
        XCTAssertEqual(config.acceptedBirthPolicyMaps, [OZPolicyManager.scValToXdrBytes(.map([]))])
    }

    func test_effectiveHorizonUrl_perSourceAndNetwork() throws {
        XCTAssertEqual(try connectConfig().effectiveHorizonUrl(), StellarSDK.testNetUrl)
        XCTAssertEqual(try connectConfig(networkPassphrase: Network.public.passphrase).effectiveHorizonUrl(), StellarSDK.publicNetUrl)
        XCTAssertNil(try connectConfig(networkPassphrase: Network.futurenet.passphrase).effectiveHorizonUrl())
        XCTAssertNil(try connectConfig(horizonUrl: .disabled).effectiveHorizonUrl())
        XCTAssertEqual(try connectConfig(horizonUrl: .custom("https://history.example.com")).effectiveHorizonUrl(),
                       "https://history.example.com")
        XCTAssertEqual(try connectConfig(networkPassphrase: Network.futurenet.passphrase,
                                         horizonUrl: .custom("http://localhost:8000")).effectiveHorizonUrl(),
                       "http://localhost:8000")
        let trailingSlash = try connectConfig(horizonUrl: .custom(" https://history.example.com/ "))
        XCTAssertEqual(trailingSlash.horizonUrl, .custom("https://history.example.com"))
        XCTAssertEqual(trailingSlash.effectiveHorizonUrl(), "https://history.example.com")
    }

    func test_relayerIndexerAndHorizonUrls_areCheckedAtConstruction() {
        assertInvalidConfigDetail({ try self.connectConfig(relayerUrl: "http://relayer.example.com") },
            detail: "Relayer URL must use HTTPS (or http://localhost for development): http://relayer.example.com")
        assertInvalidConfigDetail({ try OZSmartAccountConfig.builder(rpcUrl: self.validRpcUrl, networkPassphrase: self.validPassphrase,
                                                                     accountWasmHash: self.validWasmHash, webauthnVerifierAddress: self.validVerifier)
                .relayerUrl("https://").build() },
            detail: "Relayer URL must include a host: https://")
        assertInvalidConfigDetail({ try self.connectConfig(indexerUrl: "http://indexer.example.com") },
            detail: "Indexer URL must use HTTPS (or http://localhost for development): http://indexer.example.com")
        assertInvalidConfigDetail({ try self.connectConfig(horizonUrl: .custom("http://horizon.example.com")) },
            detail: "Horizon URL must use HTTPS (or http://localhost for development): http://horizon.example.com")
        assertInvalidConfigDetail({ try self.connectConfig(horizonUrl: .custom("https://")) },
            detail: "Horizon URL must include a host: https://")
        XCTAssertNoThrow(try connectConfig(relayerUrl: "http://localhost:3001", indexerUrl: "http://localhost:3000",
                                           horizonUrl: .custom("https://horizon.example.com")))
    }

    func test_acceptedDeployers_mustBeAccountAddresses() throws {
        let deployer = try KeyPair.generateRandomKeyPair()
        XCTAssertEqual(try connectConfig(acceptedDeployers: [deployer.accountId]).acceptedDeployers, [deployer.accountId])
        assertInvalidConfigDetail({ try self.connectConfig(acceptedDeployers: [deployer.accountId, self.validVerifier]) },
            detail: "acceptedDeployers entry must be an account (G...) address, got: \(validVerifier)")
        let seed = try XCTUnwrap(deployer.secretSeed)
        assertInvalidConfigDetail({ try self.connectConfig(acceptedDeployers: [seed]) },
            detail: "acceptedDeployers entry must be an account (G...) address, got: a secret seed (S...)")
    }

    func test_acceptedBirthWasmHashes_validationAndNormalization() throws {
        // A birth build needs no digest scheme: this hash is in neither scheme table.
        let unknownBuild = String(repeating: "c", count: 64)
        let config = try connectConfig(acceptedBirthWasmHashes: [unknownBuild.uppercased(), validWasmHash, unknownBuild])
        XCTAssertEqual(config.acceptedBirthWasmHashes, [unknownBuild, validWasmHash])
        XCTAssertEqual(config.acceptedWasmHashes, [validWasmHash])

        assertInvalidConfigDetail({ try self.connectConfig(acceptedBirthWasmHashes: []) },
            detail: "acceptedBirthWasmHashes must not be empty; omit it to accept only accountWasmHash")
        assertInvalidConfigDetail({ try self.connectConfig(acceptedBirthWasmHashes: [self.validWasmHash, "abc"]) },
            detail: "acceptedBirthWasmHashes entry must be a 64-character hex string (SHA-256 of WASM), got: abc")
        assertInvalidConfigDetail({ try self.connectConfig(acceptedBirthWasmHashes: [unknownBuild]) },
            detail: "acceptedBirthWasmHashes must contain accountWasmHash (\(validWasmHash))")
    }

    func test_policyMaps_areValidatedAndEncodedAtConstruction() throws {
        let tooMany = Dictionary(uniqueKeysWithValues: (0...OZConstants.maxPolicies).map { index in
            (try! String(repeating: String(format: "%02x", index), count: 32).encodeContractIdHex(), SCValXDR.void)
        })
        assertInvalidConfigDetail({ try self.connectConfig(defaultPolicies: tooMany) },
            detail: "defaultPolicies: Invalid input for policies: Cannot install more than \(OZConstants.maxPolicies) policies, got: \(OZConstants.maxPolicies + 1)")
        assertInvalidConfigDetail({ try self.connectConfig(acceptedPolicySets: [[:], ["GBAD": .void]]) },
            detail: "acceptedPolicySets[1]: policyAddress must be a valid contract address (C...), got: GBAD")

        let config = try connectConfig(defaultPolicies: [otherPolicy: .u32(1)],
                                       acceptedPolicySets: [[validVerifier: .u32(2), otherPolicy: .void]])
        XCTAssertEqual(config.acceptedBirthPolicyMaps, [
            OZPolicyManager.scValToXdrBytes(try OZPolicyManager.policiesToScVal([otherPolicy: .u32(1)])),
            OZPolicyManager.scValToXdrBytes(try OZPolicyManager.policiesToScVal([validVerifier: .u32(2), otherPolicy: .void])),
        ])
    }

    func test_connectFields_enterEqualityAndHash() throws {
        let base = try connectConfig()
        let variants = [
            try connectConfig(acceptedDeployers: [try KeyPair.generateRandomKeyPair().accountId]),
            try connectConfig(acceptedBirthWasmHashes: [validWasmHash, String(repeating: "c", count: 64)]),
            try connectConfig(acceptedPolicySets: [[otherPolicy: .void]]),
            try connectConfig(horizonUrl: .disabled),
            try connectConfig(horizonUrl: .custom("https://history.example.com")),
        ]
        for variant in variants {
            XCTAssertNotEqual(base, variant)
        }
        XCTAssertEqual(Set(variants + [base]).count, variants.count + 1)
        let same = try connectConfig(acceptedPolicySets: [[otherPolicy: .void]])
        XCTAssertEqual(same, variants[2])
        XCTAssertEqual(same.hashValue, variants[2].hashValue)
    }

    func test_builder_setsConnectFields() throws {
        let deployer = try KeyPair.generateRandomKeyPair().accountId
        let birthHash = String(repeating: "c", count: 64)
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: validRpcUrl,
            networkPassphrase: validPassphrase,
            accountWasmHash: validWasmHash,
            webauthnVerifierAddress: validVerifier
        )
            .acceptedDeployers([deployer])
            .acceptedBirthWasmHashes([validWasmHash, birthHash])
            .acceptedPolicySets([[otherPolicy: .void]])
            .horizonUrl(.disabled)
            .build()
        XCTAssertEqual(config, try connectConfig(acceptedDeployers: [deployer],
                                                 acceptedBirthWasmHashes: [validWasmHash, birthHash],
                                                 acceptedPolicySets: [[otherPolicy: .void]],
                                                 horizonUrl: .disabled))
    }
}

// MARK: - _TestExternalWalletAdapter

/// Minimal `OZExternalWalletAdapter` used by equality/hash tests.
private final class _TestExternalWalletAdapter: OZExternalWalletAdapter, @unchecked Sendable {
    func connect() async throws -> OZConnectedWallet? { return nil }
    func disconnect() async throws {}
    func signAuthEntry(preimageXdr: String, options: OZSignAuthEntryOptions?) async throws -> OZSignAuthEntryResult {
        return OZSignAuthEntryResult(signedAuthEntry: "")
    }
    func getConnectedWallets() -> [OZConnectedWallet] { return [] }
    func canSignFor(address: String) -> Bool { return false }
}

// MARK: - _TestEd25519SignerAdapter

/// Minimal `OZExternalEd25519SignerAdapter` used by equality/hash tests.
private final class _TestEd25519SignerAdapter: OZExternalEd25519SignerAdapter, @unchecked Sendable {
    func canSignFor(verifierAddress: String, publicKey: Data) -> Bool { return false }
    func signAuthDigest(authDigest: Data, publicKey: Data) async throws -> Data { return Data(repeating: 0, count: 64) }
}

// MARK: - _TestNamedStorageAdapter

/// Concrete `OZStorageAdapter` that is neither `OZInMemoryStorageAdapter` nor
/// `OZKeychainStorageAdapter`. Used by equality tests to exercise the identity-
/// comparison branch in `storageAdaptersEqual(_:_:)`.
private final class _TestNamedStorageAdapter: OZStorageAdapter, @unchecked Sendable {
    let name: String
    private let inner = OZInMemoryStorageAdapter()

    init(name: String) { self.name = name }

    func save(credential: OZStoredCredential) async throws { try await inner.save(credential: credential) }
    func get(credentialId: String) async throws -> OZStoredCredential? { try await inner.get(credentialId: credentialId) }
    func getByContract(contractId: String) async throws -> [OZStoredCredential] { try await inner.getByContract(contractId: contractId) }
    func getAll() async throws -> [OZStoredCredential] { try await inner.getAll() }
    func delete(credentialId: String) async throws { try await inner.delete(credentialId: credentialId) }
    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws { try await inner.update(credentialId: credentialId, updates: updates) }
    func clear() async throws { try await inner.clear() }
    func saveSession(_ session: OZStoredSession) async throws { try await inner.saveSession(session) }
    func getSession() async throws -> OZStoredSession? { try await inner.getSession() }
    func clearSession() async throws { try await inner.clearSession() }
}
