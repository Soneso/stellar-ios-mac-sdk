//
//  Sep12DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-12.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep12DocTest: XCTestCase {

    private let host = "api.anchor.com"
    private let homeDomain = "https://testanchor.stellar.org"
    private let kycService = KycService(kycServiceAddress: "https://api.anchor.com/kyc")
    private let jwtToken = "sep10-token"
    private let customerId = "391fb415-c223-4608-b2f5-dd1e91e3a986"
    private let accountId = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"

    private var tomlMock: EndpointMock!
    private var getCustomerMock: EndpointMock!
    private var putCustomerMock: EndpointMock!
    private var verificationMock: EndpointMock!
    private var postFileMock: EndpointMock!
    private var getFilesMock: EndpointMock!
    private var callbackMock: EndpointMock!
    private var deleteMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
        getCustomerMock = EndpointMock(host: host, path: "/kyc/customer", body: #"{"status": "ACCEPTED"}"#)
        putCustomerMock = EndpointMock(method: "PUT", host: host, path: "/kyc/customer",
                                       body: #"{"id": "\#(customerId)"}"#)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-12.md, "Quick example"
    func testCheckAndSubmitCustomerInformation() async throws {
        answerStellarToml(#"KYC_SERVER="https://api.anchor.com/kyc""#)

        let serviceResult = await KycService.forDomain(domain: homeDomain)
        guard case .success(let kycService) = serviceResult else { return XCTFail("\(serviceResult)") }
        let getResult = await kycService.getCustomerInfo(request: GetCustomerInfoRequest(jwt: jwtToken))
        var putRequest = PutCustomerInfoRequest(jwt: jwtToken)
        putRequest.fields = [
            .firstName("Jane"),
            .lastName("Doe"),
            .emailAddress("jane@example.com"),
        ]
        let putResult = await kycService.putCustomerInfo(request: putRequest)

        guard case .success(let response) = getResult else { return XCTFail("\(getResult)") }
        XCTAssertEqual(response.status, "ACCEPTED")
        guard case .success(let putResponse) = putResult else { return XCTFail("\(putResult)") }
        XCTAssertEqual(putResponse.id, customerId)
        XCTAssertEqual(tomlMock.requests.count, 1)
        try assertRequestedCustomer([:])
        try assertSubmittedCustomer([
            "first_name": "Jane",
            "last_name": "Doe",
            "email_address": "jane@example.com",
        ])
    }

    /// docs/sep/sep-12.md, "From Domain (Recommended)"
    func testCreateServiceFromStellarToml() async {
        let cases = [
            (homeDomain, "KYC_SERVER=\"https://kyc.anchor.com\"\nTRANSFER_SERVER=\"https://api.anchor.com\"",
             "KYC endpoint: https://kyc.anchor.com", 1),
            (homeDomain, "TRANSFER_SERVER=\"https://api.anchor.com\"", "KYC endpoint: https://api.anchor.com", 1),
            (homeDomain, "VERSION=\"2.0.0\"", "stellar.toml has no KYC_SERVER or TRANSFER_SERVER", 1),
            (homeDomain, "no toml", "Could not fetch or parse stellar.toml", 1),
            ("https://testanchor.stellar.org:port", "", "Domain URL is malformed", 0),
        ]
        for (domain, toml, expectedText, expectedRequests) in cases {
            answerStellarToml(toml)

            let result = await KycService.forDomain(domain: domain)

            XCTAssertEqual(text(result), expectedText)
            XCTAssertEqual(tomlMock.requests.count, expectedRequests, expectedText)
        }
    }

    /// docs/sep/sep-12.md, "Checking customer status"
    func testCheckCustomerStatus() async throws {
        getCustomerMock = EndpointMock(host: host, path: "/kyc/customer", body: customerJson)

        var request = GetCustomerInfoRequest(jwt: jwtToken)
        request.id = customerId
        request.type = "sep6-deposit"
        request.lang = "de"
        let result = await kycService.getCustomerInfo(request: request)

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(response.status, "NEEDS_INFO")
        XCTAssertEqual(response.id, customerId)
        XCTAssertEqual(response.message, "More information is needed")

        let fields = try XCTUnwrap(response.fields)
        XCTAssertEqual(Set(fields.keys), ["id_type", "tax_id"])
        XCTAssertEqual(fields["id_type"]?.type, "string")
        XCTAssertEqual(fields["id_type"]?.description, "Kind of document")
        XCTAssertEqual(fields["id_type"]?.choices, ["passport", "id_card"])
        XCTAssertNil(fields["id_type"]?.optional)
        XCTAssertEqual(fields["tax_id"]?.optional, true)
        XCTAssertNil(fields["tax_id"]?.choices)

        let providedFields = try XCTUnwrap(response.providedFields)
        XCTAssertEqual(providedFields.mapValues(\.status), ["first_name": "ACCEPTED", "photo_id_front": "REJECTED"])
        XCTAssertEqual(providedFields["photo_id_front"]?.error, "Image is blurry")

        try assertRequestedCustomer(["id": customerId, "type": "sep6-deposit", "lang": "de"])
    }

    /// docs/sep/sep-12.md, "Personal information" and "Complete natural person fields"
    func testSubmitPersonalInformation() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.type = "sep6-deposit"
        request.fields = [
            .firstName("Jane"),
            .lastName("Doe"),
            .additionalName("Marie"),
            .address("123 Main St, Apt 4B"),
            .city("San Francisco"),
            .stateOrProvince("CA"),
            .postalCode("94102"),
            .addressCountryCode("USA"),
            .mobileNumber("+14155551234"),
            .mobileNumberFormat("E.164"),
            .emailAddress("jane@example.com"),
            .languageCode("en"),
            .birthDate(DateFormatter.iso8601.date(from: "1990-05-15T00:00:00Z")!),
            .birthPlace("New York, NY, USA"),
            .birthCountryCode("USA"),
            .taxId("123-45-6789"),
            .taxIdName("SSN"),
            .occupation(2512),
            .employerName("Acme Corp"),
            .employerAddress("456 Business Ave, New York, NY 10001"),
            .idType("passport"),
            .idNumber("AB123456"),
            .idCountryCode("USA"),
            .idIssueDate("2020-01-15"),
            .idExpirationDate("2030-01-15"),
            .sex("female"),
            .ipAddress("192.168.1.1"),
            .referralId("REF123"),
        ]
        let result = await kycService.putCustomerInfo(request: request)

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(response.id, customerId)
        var fields = try authorizedRequest(to: putCustomerMock).multipartFields()
        XCTAssertNotNil(fields.removeValue(forKey: "birth_date"))
        XCTAssertEqual(fields, [
            "type": "sep6-deposit",
            "first_name": "Jane",
            "last_name": "Doe",
            "additional_name": "Marie",
            "address": "123 Main St, Apt 4B",
            "city": "San Francisco",
            "state_or_province": "CA",
            "postal_code": "94102",
            "address_country_code": "USA",
            "mobile_number": "+14155551234",
            "mobile_number_format": "E.164",
            "email_address": "jane@example.com",
            "language_code": "en",
            "birth_place": "New York, NY, USA",
            "birth_country_code": "USA",
            "tax_id": "123-45-6789",
            "tax_id_name": "SSN",
            "occupation": "2512",
            "employer_name": "Acme Corp",
            "employer_address": "456 Business Ave, New York, NY 10001",
            "id_type": "passport",
            "id_number": "AB123456",
            "id_country_code": "USA",
            "id_issue_date": "2020-01-15",
            "id_expiration_date": "2030-01-15",
            "sex": "female",
            "ip_address": "192.168.1.1",
            "referral_id": "REF123",
        ])
    }

    /// docs/sep/sep-12.md, "Financial account information"
    func testSubmitFinancialAccount() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.fields = [.firstName("Jane"), .lastName("Doe")]
        request.financialAccountFields = [
            .bankName("First National Bank"),
            .bankAccountType("checking"),
            .bankAccountNumber("1234567890"),
            .bankNumber("021000021"),
            .bankBranchNumber("001"),
            .bankPhoneNumber("+18005551234"),
            .externalTransferMemo("WIRE-REF-12345"),
            .clabeNumber("032180000118359719"),
            .cbuNumber("0110000000001234567890"),
            .cbuAlias("mi.cuenta.arg"),
            .mobileMoneyNumber("+254712345678"),
            .mobileMoneyProvider("M-Pesa"),
            .cryptoAddress("0x742d35Cc6634C0532925a3b844Bc9e7595f0AB12"),
        ]
        let result = await kycService.putCustomerInfo(request: request)

        guard case .success = result else { return XCTFail("\(result)") }
        try assertSubmittedCustomer([
            "first_name": "Jane",
            "last_name": "Doe",
            "bank_name": "First National Bank",
            "bank_account_type": "checking",
            "bank_account_number": "1234567890",
            "bank_number": "021000021",
            "bank_branch_number": "001",
            "bank_phone_number": "+18005551234",
            "external_transfer_memo": "WIRE-REF-12345",
            "clabe_number": "032180000118359719",
            "cbu_number": "0110000000001234567890",
            "cbu_alias": "mi.cuenta.arg",
            "mobile_money_number": "+254712345678",
            "mobile_money_provider": "M-Pesa",
            "crypto_address": "0x742d35Cc6634C0532925a3b844Bc9e7595f0AB12",
        ])
    }

    /// docs/sep/sep-12.md, "Uploading ID documents"
    func testSubmitIdDocuments() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.id = customerId
        request.fields = [
            .idType("passport"),
            .idNumber("AB123456"),
            .idCountryCode("USA"),
            .idIssueDate("2020-01-15"),
            .idExpirationDate("2030-01-15"),
            .photoIdFront(Data("front".utf8)),
            .photoIdBack(Data("back".utf8)),
            .photoProofResidence(Data("bill".utf8)),
            .proofOfIncome(Data("statement".utf8)),
            .proofOfLiveness(Data("selfie".utf8)),
        ]
        let result = await kycService.putCustomerInfo(request: request)

        guard case .success = result else { return XCTFail("\(result)") }
        try assertSubmittedCustomer([
            "id": customerId,
            "id_type": "passport",
            "id_number": "AB123456",
            "id_country_code": "USA",
            "id_issue_date": "2020-01-15",
            "id_expiration_date": "2030-01-15",
            "photo_id_front": "front",
            "photo_id_back": "back",
            "photo_proof_residence": "bill",
            "proof_of_income": "statement",
            "proof_of_liveness": "selfie",
        ])
    }

    /// docs/sep/sep-12.md, "Organization KYC"
    func testSubmitOrganization() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.organizationFields = [
            .name("Acme Corporation"),
            .VATNumber("DE123456789"),
            .registrationNumber("HRB 12345"),
            .registrationDate("2010-06-15"),
            .registeredAddress("456 Business Ave, Suite 100"),
            .city("New York"),
            .stateOrProvince("NY"),
            .postalCode("10001"),
            .addressCountryCode("USA"),
            .numberOfShareholders(3),
            .shareholderName("John Smith"),
            .directorName("Jane Doe"),
            .website("https://acme-corp.example.com"),
            .email("contact@acme-corp.example.com"),
            .phone("+12125551234"),
        ]
        let result = await kycService.putCustomerInfo(request: request)

        guard case .success = result else { return XCTFail("\(result)") }
        try assertSubmittedCustomer([
            "organization.name": "Acme Corporation",
            "organization.VAT_number": "DE123456789",
            "organization.registration_number": "HRB 12345",
            "organization.registration_date": "2010-06-15",
            "organization.registered_address": "456 Business Ave, Suite 100",
            "organization.city": "New York",
            "organization.state_or_province": "NY",
            "organization.postal_code": "10001",
            "organization.address_country_code": "USA",
            "organization.number_of_shareholders": "3",
            "organization.shareholder_name": "John Smith",
            "organization.director_name": "Jane Doe",
            "organization.website": "https://acme-corp.example.com",
            "organization.email": "contact@acme-corp.example.com",
            "organization.phone": "+12125551234",
        ])
    }

    /// docs/sep/sep-12.md, "Using custom fields"
    func testSubmitCustomFields() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.id = customerId
        request.extraFields = [
            "custom_field_1": "custom value",
            "anchor_specific_id": "ABC123",
        ]
        request.extraFiles = ["additional_document": Data("document".utf8)]
        let result = await kycService.putCustomerInfo(request: request)

        guard case .success = result else { return XCTFail("\(result)") }
        try assertSubmittedCustomer([
            "id": customerId,
            "custom_field_1": "custom value",
            "anchor_specific_id": "ABC123",
            "additional_document": "document",
        ])
    }

    /// docs/sep/sep-12.md, "Verifying contact information"
    func testVerifyMobileNumber() async throws {
        getCustomerMock = EndpointMock(host: host, path: "/kyc/customer", body: """
            {
                "id": "\(customerId)",
                "status": "NEEDS_INFO",
                "provided_fields": {
                    "mobile_number": {"type": "string", "description": "Phone", "status": "VERIFICATION_REQUIRED"}
                }
            }
            """)

        var getRequest = GetCustomerInfoRequest(jwt: jwtToken)
        getRequest.id = customerId
        let getResult = await kycService.getCustomerInfo(request: getRequest)
        var putRequest = PutCustomerInfoRequest(jwt: jwtToken)
        putRequest.id = customerId
        putRequest.extraFields = ["mobile_number_verification": "123456"]
        let putResult = await kycService.putCustomerInfo(request: putRequest)

        guard case .success(let response) = getResult else { return XCTFail("\(getResult)") }
        XCTAssertEqual(response.providedFields?.mapValues(\.status), ["mobile_number": "VERIFICATION_REQUIRED"])
        guard case .success(let verifyResponse) = putResult else { return XCTFail("\(putResult)") }
        XCTAssertEqual(verifyResponse.id, customerId)
        try assertRequestedCustomer(["id": customerId])
        try assertSubmittedCustomer(["id": customerId, "mobile_number_verification": "123456"])
    }

    /// docs/sep/sep-12.md, "Deprecated verification endpoint"
    func testVerifyWithDeprecatedEndpoint() async throws {
        verificationMock = EndpointMock(method: "PUT", host: host, path: "/kyc/customer/verification",
                                        body: #"{"status": "ACCEPTED"}"#)

        let request = PutCustomerVerificationRequest(
            id: customerId,
            fields: [
                "mobile_number_verification": "123456",
                "email_address_verification": "ABC123",
            ],
            jwt: jwtToken
        )
        let result = await kycService.putCustomerVerification(request: request)

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(response.status, "ACCEPTED")
        try assertMultipart(verificationMock, [
            "id": customerId,
            "mobile_number_verification": "123456",
            "email_address_verification": "ABC123",
        ])
    }

    /// docs/sep/sep-12.md, "Upload a file"
    func testUploadFileAndReferToIt() async throws {
        postFileMock = EndpointMock(method: "POST", host: host, path: "/kyc/customer/files", body: """
            {
                "file_id": "file_abc123",
                "content_type": "image/jpeg",
                "size": 12345,
                "expires_at": "2030-01-01T00:00:00Z"
            }
            """)

        let uploadResult = await kycService.postCustomerFile(file: Data("passport".utf8), jwtToken: jwtToken)

        guard case .success(let fileResponse) = uploadResult else { return XCTFail("\(uploadResult)") }
        XCTAssertEqual(fileResponse.fileId, "file_abc123")
        XCTAssertEqual(fileResponse.contentType, "image/jpeg")
        XCTAssertEqual(fileResponse.size, 12345)
        XCTAssertEqual(fileResponse.expiresAt, DateFormatter.iso8601.date(from: "2030-01-01T00:00:00Z"))
        try assertMultipart(postFileMock, ["file": "passport"])

        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.id = customerId
        request.extraFields = ["photo_id_front_file_id": fileResponse.fileId]
        let putResult = await kycService.putCustomerInfo(request: request)

        guard case .success = putResult else { return XCTFail("\(putResult)") }
        try assertSubmittedCustomer(["id": customerId, "photo_id_front_file_id": "file_abc123"])
    }

    /// docs/sep/sep-12.md, "Upload a file"
    func testReportTooLargeFile() async throws {
        postFileMock = EndpointMock(method: "POST", host: host, path: "/kyc/customer/files", statusCode: 413,
                                    body: #"{"error": "Max. size allowed: 3MB"}"#)

        let result = await kycService.postCustomerFile(file: Data("passport".utf8), jwtToken: jwtToken)

        guard case .failure(.payloadTooLarge(let message)) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(message, "Max. size allowed: 3MB")
        try assertMultipart(postFileMock, ["file": "passport"])
    }

    /// docs/sep/sep-12.md, "Retrieve file information"
    func testGetFileInformation() async throws {
        getFilesMock = EndpointMock(host: host, path: "/kyc/customer/files", body: """
            {
                "files": [{
                    "file_id": "file_abc123",
                    "content_type": "image/jpeg",
                    "size": 12345,
                    "customer_id": "\(customerId)"
                }]
            }
            """)

        let results = [
            await kycService.getCustomerFiles(fileId: "file_abc123", jwtToken: jwtToken),
            await kycService.getCustomerFiles(customerId: customerId, jwtToken: jwtToken),
        ]

        for result in results {
            guard case .success(let response) = result else { return XCTFail("\(result)") }
            XCTAssertEqual(response.files.count, 1)
            let file = try XCTUnwrap(response.files.first)
            XCTAssertEqual(file.fileId, "file_abc123")
            XCTAssertEqual(file.contentType, "image/jpeg")
            XCTAssertEqual(file.size, 12345)
            XCTAssertEqual(file.customerId, customerId)
        }
        XCTAssertEqual(try getFilesMock.requests.map { try $0.queryFields() },
                       [["file_id": "file_abc123"], ["customer_id": customerId]])
        XCTAssertEqual(getFilesMock.requests.map(\.authorization), ["Bearer \(jwtToken)", "Bearer \(jwtToken)"])
    }

    /// docs/sep/sep-12.md, "Callback notifications"
    func testRegisterCallback() async throws {
        callbackMock = EndpointMock(method: "PUT", host: host, path: "/kyc/customer/callback", body: "{}")

        var request = PutCustomerCallbackRequest(url: "https://myapp.com/kyc-callback", jwt: jwtToken)
        request.id = customerId
        let result = await kycService.putCustomerCallback(request: request)

        guard case .success = result else { return XCTFail("\(result)") }
        try assertMultipart(callbackMock, ["id": customerId, "url": "https://myapp.com/kyc-callback"])
    }

    /// docs/sep/sep-12.md, "Deleting customer data"
    func testDeleteCustomerData() async throws {
        let answers = [
            (200, "", "Customer data deleted successfully"),
            (404, #"{"error": "unknown customer"}"#, "Customer not found: unknown customer"),
            (401, "expired token", "Unauthorized: expired token"),
        ]
        for (statusCode, body, expectedText) in answers {
            deleteMock = EndpointMock(method: "DELETE", host: host, path: "/kyc/customer/\(accountId)",
                                      statusCode: statusCode, body: body)

            let result = await kycService.deleteCustomerInfo(account: accountId, jwt: jwtToken)

            XCTAssertEqual(text(result), expectedText)
            _ = try authorizedRequest(to: deleteMock)
        }
    }

    /// docs/sep/sep-12.md, "Shared/omnibus accounts"
    func testIdentifyCustomerOfSharedAccountByMemo() async throws {
        var getRequest = GetCustomerInfoRequest(jwt: jwtToken)
        getRequest.account = accountId
        getRequest.memo = "12345"
        getRequest.memoType = "id"
        let getResult = await kycService.getCustomerInfo(request: getRequest)
        var putRequest = PutCustomerInfoRequest(jwt: jwtToken)
        putRequest.fields = [.firstName("Jane"), .lastName("Doe")]
        putRequest.memo = "12345"
        putRequest.memoType = "id"
        let putResult = await kycService.putCustomerInfo(request: putRequest)

        guard case .success = getResult else { return XCTFail("\(getResult)") }
        guard case .success = putResult else { return XCTFail("\(putResult)") }
        try assertRequestedCustomer(["account": accountId, "memo": "12345", "memo_type": "id"])
        try assertSubmittedCustomer(["first_name": "Jane", "last_name": "Doe", "memo": "12345", "memo_type": "id"])
    }

    /// docs/sep/sep-12.md, "Contract accounts (C... addresses)"
    func testIdentifyCustomerByContractAccount() async throws {
        let contractAccount = "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV"

        var getRequest = GetCustomerInfoRequest(jwt: jwtToken)
        getRequest.account = contractAccount
        let getResult = await kycService.getCustomerInfo(request: getRequest)
        var putRequest = PutCustomerInfoRequest(jwt: jwtToken)
        putRequest.account = contractAccount
        putRequest.fields = [.firstName("Jane"), .lastName("Doe"), .emailAddress("jane@example.com")]
        let putResult = await kycService.putCustomerInfo(request: putRequest)

        guard case .success = getResult else { return XCTFail("\(getResult)") }
        guard case .success = putResult else { return XCTFail("\(putResult)") }
        try assertRequestedCustomer(["account": contractAccount])
        try assertSubmittedCustomer([
            "account": contractAccount,
            "first_name": "Jane",
            "last_name": "Doe",
            "email_address": "jane@example.com",
        ])
    }

    /// docs/sep/sep-12.md, "Transaction-based KYC"
    func testLinkCustomerInformationToTransaction() async throws {
        getCustomerMock = EndpointMock(host: host, path: "/kyc/customer", body: """
            {
                "status": "NEEDS_INFO",
                "fields": {"proof_of_income": {"type": "binary", "description": "Bank statement"}}
            }
            """)

        var getRequest = GetCustomerInfoRequest(jwt: jwtToken)
        getRequest.transactionId = "tx_abc123"
        getRequest.type = "sep6"
        let getResult = await kycService.getCustomerInfo(request: getRequest)
        var putRequest = PutCustomerInfoRequest(jwt: jwtToken)
        putRequest.fields = [.firstName("Jane"), .lastName("Doe")]
        putRequest.transactionId = "tx_abc123"
        putRequest.type = "sep6"
        let putResult = await kycService.putCustomerInfo(request: putRequest)

        guard case .success(let response) = getResult else { return XCTFail("\(getResult)") }
        XCTAssertEqual(response.fields?.keys.contains("proof_of_income"), true)
        guard case .success = putResult else { return XCTFail("\(putResult)") }
        try assertRequestedCustomer(["transaction_id": "tx_abc123", "type": "sep6"])
        try assertSubmittedCustomer([
            "first_name": "Jane",
            "last_name": "Doe",
            "transaction_id": "tx_abc123",
            "type": "sep6",
        ])
    }

    /// docs/sep/sep-12.md, "Error handling"
    func testReportErrorsOfAnchor() async throws {
        let answers = [
            (200, #"{"status": "REJECTED", "message": "wrong document"}"#, "KYC rejected: wrong document"),
            (400, #"{"error": "unknown type"}"#, "Bad request: unknown type"),
            (401, "expired token", "Authentication failed - JWT may be expired: expired token"),
            (404, #"{"error": "unknown customer"}"#, "Customer not found: unknown customer"),
            (413, #"{"error": "3MB at most"}"#, "File too large: 3MB at most"),
            (200, "no JSON", "Parse error"),
            (500, "", "Network error"),
        ]
        for (statusCode, body, expectedText) in answers {
            getCustomerMock = EndpointMock(host: host, path: "/kyc/customer", statusCode: statusCode, body: body)

            var request = GetCustomerInfoRequest(jwt: jwtToken)
            request.id = customerId
            let result = await kycService.getCustomerInfo(request: request)

            XCTAssertEqual(text(result), expectedText)
            try assertRequestedCustomer(["id": customerId])
        }
    }

    // MARK: - Helpers

    private func answerStellarToml(_ toml: String) {
        tomlMock = EndpointMock(host: "testanchor.stellar.org", path: "/.well-known/stellar.toml", body: toml)
    }

    private func assertRequestedCustomer(_ query: [String: String],
                                         file: StaticString = #filePath, line: UInt = #line) throws {
        let request = try authorizedRequest(to: getCustomerMock, file: file, line: line)
        XCTAssertEqual(try request.queryFields(file: file, line: line), query, file: file, line: line)
    }

    private func assertSubmittedCustomer(_ fields: [String: String],
                                         file: StaticString = #filePath, line: UInt = #line) throws {
        try assertMultipart(putCustomerMock, fields, file: file, line: line)
    }

    /// Checks that `mock` answered one authorized request with exactly these fields and files.
    private func assertMultipart(_ mock: EndpointMock, _ fields: [String: String],
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let request = try authorizedRequest(to: mock, file: file, line: line)
        XCTAssertEqual(try request.multipartFields(file: file, line: line), fields, file: file, line: line)
    }

    /// The only request to `mock`, which has to carry the token.
    private func authorizedRequest(to mock: EndpointMock,
                                   file: StaticString = #filePath, line: UInt = #line) throws -> URLRequest {
        let request = try mock.singleRequest(file: file, line: line)
        XCTAssertEqual(request.authorization, "Bearer \(jwtToken)", file: file, line: line)
        return request
    }

    /// The text the page's `switch` prints for the creation of the service.
    private func text(_ result: KycServiceForDomainEnum) -> String {
        switch result {
        case .success(let kycService):
            return "KYC endpoint: \(kycService.kycServiceAddress)"
        case .failure(.invalidDomain):
            return "Domain URL is malformed"
        case .failure(.invalidToml):
            return "Could not fetch or parse stellar.toml"
        case .failure(.noKycOrTransferServerSet):
            return "stellar.toml has no KYC_SERVER or TRANSFER_SERVER"
        default:
            return "\(result)"
        }
    }

    /// The text the page's `switch` prints for a deletion.
    private func text(_ result: DeleteCustomerResponseEnum) -> String {
        switch result {
        case .success:
            return "Customer data deleted successfully"
        case .failure(.notFound(let message)):
            return "Customer not found: \(message)"
        case .failure(.unauthorized(let message)):
            return "Unauthorized: \(message)"
        default:
            return "\(result)"
        }
    }

    /// The text the page's `switch` prints for a rejected customer or an error.
    private func text(_ result: GetCustomerInfoResponseEnum) -> String {
        switch result {
        case .success(let response) where response.status == "REJECTED":
            return "KYC rejected: \(response.message ?? "")"
        case .failure(.badRequest(let message)):
            return "Bad request: \(message)"
        case .failure(.unauthorized(let message)):
            return "Authentication failed - JWT may be expired: \(message)"
        case .failure(.notFound(let message)):
            return "Customer not found: \(message)"
        case .failure(.payloadTooLarge(let message)):
            return "File too large: \(message ?? "no details")"
        case .failure(.parsingResponseFailed):
            return "Parse error"
        case .failure(.horizonError):
            return "Network error"
        default:
            return "\(result)"
        }
    }

    // MARK: - Answers of the anchor

    private var customerJson: String {
        """
        {
            "id": "\(customerId)",
            "status": "NEEDS_INFO",
            "message": "More information is needed",
            "fields": {
                "id_type": {"type": "string", "description": "Kind of document", "choices": ["passport", "id_card"]},
                "tax_id": {"type": "string", "description": "Tax number", "optional": true}
            },
            "provided_fields": {
                "first_name": {"type": "string", "description": "First name", "status": "ACCEPTED"},
                "photo_id_front": {
                    "type": "binary",
                    "description": "Front of the document",
                    "status": "REJECTED",
                    "error": "Image is blurry"
                }
            }
        }
        """
    }
}
