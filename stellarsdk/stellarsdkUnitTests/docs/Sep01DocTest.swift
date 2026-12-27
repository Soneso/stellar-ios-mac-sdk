//
//  Sep01DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-01.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep01DocTest: XCTestCase {

    private let host = "anchor.example.com"
    private let usdIssuer = "GCZJM35NKGVK47BB4SPBDV25477PZYIYPVVG453LPYFNXLS3FGHDXOCM"

    private var tomlMock: EndpointMock!
    private var currencyMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-01.md, "Quick example" and "From a domain"
    func testLoadFromDomain() async throws {
        mockStellarToml("""
        TRANSFER_SERVER_SEP0024="https://anchor.example.com/sep24"
        WEB_AUTH_ENDPOINT="https://anchor.example.com/auth"

        [DOCUMENTATION]
        ORG_NAME="Example Anchor"
        ORG_SUPPORT_EMAIL="support@example.com"
        """)

        let stellarToml = try await loadStellarToml()

        XCTAssertEqual(stellarToml.accountInformation.transferServerSep24, "https://anchor.example.com/sep24")
        XCTAssertEqual(stellarToml.accountInformation.webAuthEndpoint, "https://anchor.example.com/auth")
        XCTAssertEqual(stellarToml.issuerDocumentation.orgName, "Example Anchor")
        XCTAssertEqual(stellarToml.issuerDocumentation.orgSupportEmail, "support@example.com")
        XCTAssertEqual(try tomlMock.singleRequest().url?.absoluteString,
                       "https://anchor.example.com/.well-known/stellar.toml")
    }

    /// docs/sep/sep-01.md, "From a string"
    func testParseString() throws {
        let tomlContent = """
        VERSION="2.0.0"
        NETWORK_PASSPHRASE="Test SDF Network ; September 2015"
        FEDERATION_SERVER="https://example.com/federation"
        TRANSFER_SERVER_SEP0024="https://example.com/sep24"
        WEB_AUTH_ENDPOINT="https://example.com/auth"
        SIGNING_KEY="GBBHQ7H4V6RRORKYLHTCAWP6MOHNORRFJSDPXDFYDGJB2LPZUFPXUEW3"

        [DOCUMENTATION]
        ORG_NAME="Example Anchor"
        ORG_URL="https://example.com"
        """

        let stellarToml = try StellarToml(fromString: tomlContent)

        XCTAssertEqual(stellarToml.accountInformation.version, "2.0.0")
    }

    /// docs/sep/sep-01.md, "General information"
    func testReadGeneralInformation() async throws {
        mockStellarToml("""
        VERSION="2.0.0"
        NETWORK_PASSPHRASE="Test SDF Network ; September 2015"
        FEDERATION_SERVER="https://example.com/federation"
        AUTH_SERVER="https://example.com/compliance"
        TRANSFER_SERVER="https://example.com/sep6"
        TRANSFER_SERVER_SEP0024="https://example.com/sep24"
        KYC_SERVER="https://example.com/kyc"
        WEB_AUTH_ENDPOINT="https://example.com/auth"
        WEB_AUTH_FOR_CONTRACTS_ENDPOINT="https://example.com/contract-auth"
        WEB_AUTH_CONTRACT_ID="CA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAXE"
        SIGNING_KEY="GBBHQ7H4V6RRORKYLHTCAWP6MOHNORRFJSDPXDFYDGJB2LPZUFPXUEW3"
        URI_REQUEST_SIGNING_KEY="GDGUF4SCNINRDCRUIVOMDYGIMXOWVP3ZLMTL2OGQIWMFDDSECZSFQMQV"
        HORIZON_URL="https://horizon.example.com"
        DIRECT_PAYMENT_SERVER="https://example.com/sep31"
        ANCHOR_QUOTE_SERVER="https://example.com/sep38"
        ACCOUNTS=[
        "GD5DJQDDBKGAYNEAXU562HYGOOSYAEOO6AS53PZXBOZGCP5M2OPGMZV3",
        "GAENZLGHJGJRCMX5VCHOLHQXU3EMCU5XWDNU4BGGJFNLI2EL354IVBK7"
        ]
        """)

        let info = try await loadStellarToml().accountInformation

        XCTAssertEqual(info.version, "2.0.0")
        XCTAssertEqual(info.federationServer, "https://example.com/federation")
        XCTAssertEqual(info.transferServer, "https://example.com/sep6")
        XCTAssertEqual(info.transferServerSep24, "https://example.com/sep24")
        XCTAssertEqual(info.kycServer, "https://example.com/kyc")
        XCTAssertEqual(info.webAuthEndpoint, "https://example.com/auth")
        XCTAssertEqual(info.directPaymentServer, "https://example.com/sep31")
        XCTAssertEqual(info.anchorQuoteServer, "https://example.com/sep38")
        XCTAssertEqual(info.webAuthForContractsEndpoint, "https://example.com/contract-auth")
        XCTAssertEqual(info.webAuthContractId, "CA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAXE")
        XCTAssertEqual(info.signingKey, "GBBHQ7H4V6RRORKYLHTCAWP6MOHNORRFJSDPXDFYDGJB2LPZUFPXUEW3")
        XCTAssertEqual(info.uriRequestSigningKey, "GDGUF4SCNINRDCRUIVOMDYGIMXOWVP3ZLMTL2OGQIWMFDDSECZSFQMQV")
        XCTAssertEqual(info.authServer, "https://example.com/compliance")
        XCTAssertEqual(info.networkPassphrase, Network.testnet.passphrase)
        XCTAssertEqual(info.horizonUrl, "https://horizon.example.com")
        XCTAssertEqual(info.accounts, [
            "GD5DJQDDBKGAYNEAXU562HYGOOSYAEOO6AS53PZXBOZGCP5M2OPGMZV3",
            "GAENZLGHJGJRCMX5VCHOLHQXU3EMCU5XWDNU4BGGJFNLI2EL354IVBK7",
        ])
    }

    /// docs/sep/sep-01.md, "Organization documentation"
    func testReadOrganizationDocumentation() async throws {
        mockStellarToml("""
        [DOCUMENTATION]
        ORG_NAME="Example Anchor"
        ORG_DBA="Example DBA"
        ORG_URL="https://example.com"
        ORG_LOGO="https://example.com/logo.png"
        ORG_DESCRIPTION="An example anchor"
        ORG_PHYSICAL_ADDRESS="123 Example Street"
        ORG_PHYSICAL_ADDRESS_ATTESTATION="https://example.com/address_proof.jpg"
        ORG_PHONE_NUMBER="+14155551234"
        ORG_PHONE_NUMBER_ATTESTATION="https://example.com/phone_proof.jpg"
        ORG_KEYBASE="example_keybase"
        ORG_TWITTER="example_twitter"
        ORG_GITHUB="example_github"
        ORG_OFFICIAL_EMAIL="official@example.com"
        ORG_SUPPORT_EMAIL="support@example.com"
        ORG_LICENSING_AUTHORITY="Example Authority"
        ORG_LICENSE_TYPE="Money Transmitter"
        ORG_LICENSE_NUMBER="MT-12345"
        """)

        let docs = try await loadStellarToml().issuerDocumentation

        XCTAssertEqual(docs.orgName, "Example Anchor")
        XCTAssertEqual(docs.orgDBA, "Example DBA")
        XCTAssertEqual(docs.orgURL, "https://example.com")
        XCTAssertEqual(docs.orgLogo, "https://example.com/logo.png")
        XCTAssertEqual(docs.orgDescription, "An example anchor")
        XCTAssertEqual(docs.orgPhysicalAddress, "123 Example Street")
        XCTAssertEqual(docs.orgPhysicalAddressAttestation, "https://example.com/address_proof.jpg")
        XCTAssertEqual(docs.orgPhoneNumber, "+14155551234")
        XCTAssertEqual(docs.orgPhoneNumberAttestation, "https://example.com/phone_proof.jpg")
        XCTAssertEqual(docs.orgOfficialEmail, "official@example.com")
        XCTAssertEqual(docs.orgSupportEmail, "support@example.com")
        XCTAssertEqual(docs.orgKeybase, "example_keybase")
        XCTAssertEqual(docs.orgTwitter, "example_twitter")
        XCTAssertEqual(docs.orgGithub, "example_github")
        XCTAssertEqual(docs.orgLicensingAuthority, "Example Authority")
        XCTAssertEqual(docs.orgLicenseType, "Money Transmitter")
        XCTAssertEqual(docs.orgLicenseNumber, "MT-12345")
    }

    /// docs/sep/sep-01.md, "Principals (points of contact)"
    func testReadPrincipals() async throws {
        mockStellarToml("""
        [[PRINCIPALS]]
        name="Jane Doe"
        email="jane@example.com"
        keybase="jane_keybase"
        telegram="jane_telegram"
        twitter="jane_twitter"
        github="jane_github"
        id_photo_hash="be688838ca8686e5c90689bf2ab585cef1137c999b48c70b92f67a5c34dc1569"
        verification_photo_hash="016ba8c4cfde65af99cb5fa8b8a37e2eb73f481b3ae34991666df2e04feb6c03"
        """)

        let principals = try await loadStellarToml().pointsOfContact

        XCTAssertEqual(principals.count, 1)
        let principal = try XCTUnwrap(principals.first)
        XCTAssertEqual(principal.name, "Jane Doe")
        XCTAssertEqual(principal.email, "jane@example.com")
        XCTAssertEqual(principal.keybase, "jane_keybase")
        XCTAssertEqual(principal.telegram, "jane_telegram")
        XCTAssertEqual(principal.twitter, "jane_twitter")
        XCTAssertEqual(principal.github, "jane_github")
        XCTAssertEqual(principal.idPhotoHash, "be688838ca8686e5c90689bf2ab585cef1137c999b48c70b92f67a5c34dc1569")
        XCTAssertEqual(principal.verificationPhotoHash,
                       "016ba8c4cfde65af99cb5fa8b8a37e2eb73f481b3ae34991666df2e04feb6c03")
    }

    /// docs/sep/sep-01.md, "Currencies (assets)"
    func testReadCurrencies() async throws {
        mockStellarToml("""
        [[CURRENCIES]]
        code="USD"
        issuer="\(usdIssuer)"
        status="live"
        display_decimals=2
        name="US Dollar"
        desc="A USD stablecoin"
        conditions="Redeemable 1:1 for USD"
        image="https://example.com/usd.png"
        fixed_number=10000
        is_asset_anchored=true
        anchor_asset_type="fiat"
        anchor_asset="USD"
        attestation_of_reserve="https://example.com/audit"
        redemption_instructions="Redeem via SEP-24"
        regulated=true
        approval_server="https://example.com/approve"
        approval_criteria="KYC required"

        [[CURRENCIES]]
        code_template="BTC????????"
        contract="CA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAXE"
        max_number=21000000
        is_unlimited=false
        collateral_addresses=["2C1mCx3ukix1KfegAY5zgQJV7sanAciZpv"]
        collateral_address_messages=["Reserve of BTC"]
        collateral_address_signatures=["304502206e21798a42fae0e854281abd38bacd1aeed3ee37"]
        """)

        let currencies = try await loadStellarToml().currenciesDocumentation

        XCTAssertEqual(currencies.map(\.code), ["USD", nil])
        XCTAssertEqual(currencies.map(\.codeTemplate), [nil, "BTC????????"])
        XCTAssertEqual(currencies.map(\.issuer), [usdIssuer, nil])
        XCTAssertEqual(currencies.map(\.contract), [nil, "CA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAXE"])
        XCTAssertEqual(currencies.map(\.name), ["US Dollar", nil])
        XCTAssertEqual(currencies.map(\.desc), ["A USD stablecoin", nil])
        XCTAssertEqual(currencies.map(\.conditions), ["Redeemable 1:1 for USD", nil])
        XCTAssertEqual(currencies.map(\.status), ["live", nil])
        XCTAssertEqual(currencies.map(\.displayDecimals), [2, nil])
        XCTAssertEqual(currencies.map(\.image), ["https://example.com/usd.png", nil])
        XCTAssertEqual(currencies.map(\.fixedNumber), [10_000, nil])
        XCTAssertEqual(currencies.map(\.maxNumber), [nil, 21_000_000])
        XCTAssertEqual(currencies.map(\.isUnlimited), [nil, false])
        XCTAssertEqual(currencies.map(\.isAssetAnchored), [true, nil])
        XCTAssertEqual(currencies.map(\.anchorAssetType), ["fiat", nil])
        XCTAssertEqual(currencies.map(\.anchorAsset), ["USD", nil])
        XCTAssertEqual(currencies.map(\.attestationOfReserve), ["https://example.com/audit", nil])
        XCTAssertEqual(currencies.map(\.redemptionInstructions), ["Redeem via SEP-24", nil])
        XCTAssertEqual(currencies.map(\.collateralAddresses), [[], ["2C1mCx3ukix1KfegAY5zgQJV7sanAciZpv"]])
        XCTAssertEqual(currencies.map(\.collateralAddressMessages), [[], ["Reserve of BTC"]])
        XCTAssertEqual(currencies.map(\.collateralAddressSignatures),
                       [[], ["304502206e21798a42fae0e854281abd38bacd1aeed3ee37"]])
        XCTAssertEqual(currencies.map(\.regulated), [true, nil])
        XCTAssertEqual(currencies.map(\.approvalServer), ["https://example.com/approve", nil])
        XCTAssertEqual(currencies.map(\.approvalCriteria), ["KYC required", nil])
    }

    /// docs/sep/sep-01.md, "Linked currencies"
    func testLoadLinkedCurrency() async throws {
        mockStellarToml("""
        [[CURRENCIES]]
        code="EUR"

        [[CURRENCIES]]
        toml="https://\(host)/.well-known/USD.toml"
        """)
        currencyMock = EndpointMock(host: host, path: "/.well-known/USD.toml", body: """
        code="USD"
        issuer="\(usdIssuer)"
        name="US Dollar"
        """)

        let currencies = try await loadStellarToml().currenciesDocumentation

        XCTAssertEqual(currencies.map(\.code), ["EUR", nil])
        XCTAssertEqual(currencies.map(\.toml), [nil, "https://anchor.example.com/.well-known/USD.toml"])
        let currencyResult = await StellarToml.currencyFrom(url: try XCTUnwrap(currencies.last?.toml))
        guard case .success(let linkedCurrency) = currencyResult else { return XCTFail("\(currencyResult)") }
        XCTAssertEqual(linkedCurrency.code, "USD")
        XCTAssertEqual(linkedCurrency.issuer, usdIssuer)
        XCTAssertEqual(linkedCurrency.name, "US Dollar")
        XCTAssertEqual(currencyMock.requests.count, 1)
    }

    /// docs/sep/sep-01.md, "Validators"
    func testReadValidators() async throws {
        mockStellarToml("""
        [[VALIDATORS]]
        ALIAS="sdf-1"
        DISPLAY_NAME="SDF 1"
        HOST="core-live-a.example.com:11625"
        PUBLIC_KEY="GD5DJQDDBKGAYNEAXU562HYGOOSYAEOO6AS53PZXBOZGCP5M2OPGMZV3"
        HISTORY="https://history.example.com/core_live_001"

        [[VALIDATORS]]
        ALIAS="sdf-2"
        """)

        let validators = try await loadStellarToml().validatorsInformation

        XCTAssertEqual(validators.map(\.alias), ["sdf-1", "sdf-2"])
        XCTAssertEqual(validators.map(\.displayName), ["SDF 1", nil])
        XCTAssertEqual(validators.map(\.publicKey), ["GD5DJQDDBKGAYNEAXU562HYGOOSYAEOO6AS53PZXBOZGCP5M2OPGMZV3", nil])
        XCTAssertEqual(validators.map(\.host), ["core-live-a.example.com:11625", nil])
        XCTAssertEqual(validators.map(\.history), ["https://history.example.com/core_live_001", nil])
    }

    /// docs/sep/sep-01.md, "Error handling"
    func testHandleLoadAndParseErrors() async {
        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml", statusCode: 404, body: "")

        let malformedDomain = await StellarToml.from(domain: "\(host):port")
        guard case .failure(.invalidDomain) = malformedDomain else { return XCTFail("\(malformedDomain)") }
        XCTAssertEqual(tomlMock.requests.count, 0)

        let result = await StellarToml.from(domain: host)

        guard case .failure(.invalidToml) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(tomlMock.requests.count, 1)

        XCTAssertThrowsError(try StellarToml(fromString: "this is not valid TOML [[[")) { error in
            XCTAssertEqual(error as? TomlFileError, .invalidToml)
        }
    }

    /// docs/sep/sep-01.md, "Error handling"
    func testMissingDataIsNil() async throws {
        mockStellarToml("VERSION=\"2.0.0\"")

        let stellarToml = try await loadStellarToml()

        XCTAssertNil(stellarToml.accountInformation.webAuthEndpoint)
        XCTAssertNil(stellarToml.accountInformation.transferServerSep24)
        XCTAssertNil(stellarToml.accountInformation.kycServer)
        XCTAssertNil(stellarToml.issuerDocumentation.orgName)
    }

    // MARK: - Helpers

    private func mockStellarToml(_ content: String) {
        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml", body: content)
    }

    private func loadStellarToml(file: StaticString = #filePath, line: UInt = #line) async throws -> StellarToml {
        let result = await StellarToml.from(domain: host)
        XCTAssertEqual(tomlMock.requests.count, 1, file: file, line: line)
        guard case .success(let stellarToml) = result else {
            XCTFail("\(result)", file: file, line: line)
            throw StellarSDKError.invalidArgument(message: "Could not load stellar.toml")
        }
        return stellarToml
    }
}
