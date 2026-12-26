//
//  Sep09DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-09.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep09DocTest: XCTestCase {

    private let jwtToken = "sep10-token"
    private let birthDate = DateFormatter.iso8601.date(from: "1990-05-15T00:00:00Z")!

    private var customerMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-09.md, "Quick Example"
    func testSendBasicFields() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.fields = [
            .firstName("John"),
            .lastName("Doe"),
            .emailAddress("john@example.com"),
            .birthDate(birthDate),
        ]

        var sent = try await sentFields(of: request)
        XCTAssertNotNil(sent.removeValue(forKey: "birth_date"))
        XCTAssertEqual(sent, ["first_name": "John", "last_name": "Doe", "email_address": "john@example.com"])
    }

    /// docs/sep/sep-09.md, "Natural Person Fields"
    func testSendNaturalPersonFields() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.fields = [
            .firstName("Maria"),
            .lastName("Garcia"),
            .additionalName("Elena"),
            .birthDate(birthDate),
            .birthPlace("Madrid, Spain"),
            .birthCountryCode("ESP"),
            .sex("female"),
            .emailAddress("maria@example.com"),
            .mobileNumber("+34612345678"),
            .mobileNumberFormat("E.164"),
            .addressCountryCode("ESP"),
            .stateOrProvince("Madrid"),
            .city("Madrid"),
            .postalCode("28001"),
            .address("Calle Mayor 10\n28001 Madrid\nSpain"),
            .occupation(2511),
            .employerName("Tech Corp"),
            .employerAddress("Paseo de la Castellana 50, Madrid"),
            .taxId("12345678Z"),
            .taxIdName("NIF"),
            .idType("passport"),
            .idNumber("AB1234567"),
            .idCountryCode("ESP"),
            .idIssueDate("2020-01-15"),
            .idExpirationDate("2030-01-14"),
            .languageCode("es"),
            .ipAddress("192.168.1.1"),
            .referralId("partner-12345"),
        ]

        var sent = try await sentFields(of: request)
        XCTAssertNotNil(sent.removeValue(forKey: "birth_date"))
        XCTAssertEqual(sent, [
            "first_name": "Maria", "last_name": "Garcia", "additional_name": "Elena",
            "birth_place": "Madrid, Spain", "birth_country_code": "ESP", "sex": "female",
            "email_address": "maria@example.com", "mobile_number": "+34612345678", "mobile_number_format": "E.164",
            "address_country_code": "ESP", "state_or_province": "Madrid", "city": "Madrid", "postal_code": "28001",
            "address": "Calle Mayor 10\n28001 Madrid\nSpain",
            "occupation": "2511", "employer_name": "Tech Corp",
            "employer_address": "Paseo de la Castellana 50, Madrid",
            "tax_id": "12345678Z", "tax_id_name": "NIF",
            "id_type": "passport", "id_number": "AB1234567", "id_country_code": "ESP",
            "id_issue_date": "2020-01-15", "id_expiration_date": "2030-01-14",
            "language_code": "es", "ip_address": "192.168.1.1", "referral_id": "partner-12345",
        ])
    }

    /// docs/sep/sep-09.md, "Document Uploads"
    func testUploadDocuments() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.fields = [
            .firstName("John"),
            .lastName("Doe"),
            .photoIdFront(Data("passport front".utf8)),
            .photoIdBack(Data("passport back".utf8)),
            .notaryApprovalOfPhotoId(Data("notary approval".utf8)),
            .photoProofResidence(Data("utility bill".utf8)),
            .proofOfIncome(Data("payslip".utf8)),
            .proofOfLiveness(Data("selfie video".utf8)),
        ]

        let sent = try await sentFields(of: request)
        XCTAssertEqual(sent, [
            "first_name": "John", "last_name": "Doe",
            "photo_id_front": "passport front", "photo_id_back": "passport back",
            "notary_approval_of_photo_id": "notary approval", "photo_proof_residence": "utility bill",
            "proof_of_income": "payslip", "proof_of_liveness": "selfie video",
        ])
    }

    /// docs/sep/sep-09.md, "Organization Fields"
    func testSendOrganizationFieldsAndDocuments() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.organizationFields = [
            .name("Acme Corporation S.L."),
            .VATNumber("ESB12345678"),
            .registrationNumber("B-12345678"),
            .registrationDate("2015-06-01"),
            .registeredAddress("Calle Gran Via 100, 28013 Madrid, Spain"),
            .numberOfShareholders(3),
            .shareholderName("John Smith"),
            .directorName("Jane Doe"),
            .addressCountryCode("ESP"),
            .stateOrProvince("Madrid"),
            .city("Madrid"),
            .postalCode("28013"),
            .website("https://acme-corp.example.com"),
            .email("compliance@acme-corp.example.com"),
            .phone("+34911234567"),
            .photoIncorporationDoc(Data("incorporation".utf8)),
            .photoProofAddress(Data("utility bill".utf8)),
        ]

        let sent = try await sentFields(of: request)
        XCTAssertEqual(sent, [
            "organization.name": "Acme Corporation S.L.", "organization.VAT_number": "ESB12345678",
            "organization.registration_number": "B-12345678", "organization.registration_date": "2015-06-01",
            "organization.registered_address": "Calle Gran Via 100, 28013 Madrid, Spain",
            "organization.number_of_shareholders": "3", "organization.shareholder_name": "John Smith",
            "organization.director_name": "Jane Doe", "organization.address_country_code": "ESP",
            "organization.state_or_province": "Madrid", "organization.city": "Madrid",
            "organization.postal_code": "28013", "organization.website": "https://acme-corp.example.com",
            "organization.email": "compliance@acme-corp.example.com", "organization.phone": "+34911234567",
            "organization.photo_incorporation_doc": "incorporation",
            "organization.photo_proof_address": "utility bill",
        ])
    }

    /// docs/sep/sep-09.md, "Financial Account Fields"
    func testSendFinancialAccountFields() async throws {
        let cryptoAddress = "GBH4TZYZ4IRCPO44CBOLFUHULU2WGALXTAVESQA6432MBJMABBB4GIYI"
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.fields = [
            .firstName("John"),
            .lastName("Doe"),
        ]
        request.financialAccountFields = [
            .bankName("First National Bank"),
            .bankAccountType("checking"),
            .bankAccountNumber("123456789012"),
            .bankNumber("021000021"),
            .bankBranchNumber("001"),
            .bankPhoneNumber("+12025551234"),
            .clabeNumber("012345678901234567"),
            .cbuNumber("0123456789012345678901"),
            .cbuAlias("john.doe.acme"),
            .mobileMoneyNumber("+254712345678"),
            .mobileMoneyProvider("M-Pesa"),
            .cryptoAddress(cryptoAddress),
            .externalTransferMemo("user-12345"),
        ]

        let sent = try await sentFields(of: request)
        XCTAssertEqual(sent, [
            "first_name": "John", "last_name": "Doe",
            "bank_name": "First National Bank", "bank_account_type": "checking",
            "bank_account_number": "123456789012", "bank_number": "021000021", "bank_branch_number": "001",
            "bank_phone_number": "+12025551234",
            "clabe_number": "012345678901234567", "cbu_number": "0123456789012345678901", "cbu_alias": "john.doe.acme",
            "mobile_money_number": "+254712345678", "mobile_money_provider": "M-Pesa",
            "crypto_address": cryptoAddress, "external_transfer_memo": "user-12345",
        ])
    }

    /// docs/sep/sep-09.md, "Card Fields"
    func testSendCardFields() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.fields = [
            .firstName("John"),
            .lastName("Doe"),
        ]
        request.cardFields = [
            .number("4111111111111111"),
            .expirationDate("29-11"),
            .cvc("123"),
            .holderName("JOHN DOE"),
            .network("Visa"),
            .address("123 Main St\nApt 4B"),
            .city("New York"),
            .stateOrProvince("NY"),
            .postalCode("10001"),
            .countryCode("US"),
            .token("tok_visa_4242"),
        ]

        let sent = try await sentFields(of: request)
        XCTAssertEqual(sent, [
            "first_name": "John", "last_name": "Doe",
            "card.number": "4111111111111111", "card.expiration_date": "29-11", "card.cvc": "123",
            "card.holder_name": "JOHN DOE", "card.network": "Visa", "card.address": "123 Main St\nApt 4B",
            "card.city": "New York", "card.state_or_province": "NY", "card.postal_code": "10001",
            "card.country_code": "US", "card.token": "tok_visa_4242",
        ])
    }

    /// docs/sep/sep-09.md, "Using Field Key Constants"
    func testReadFieldKeys() {
        let naturalPersonFields: [KYCNaturalPersonFieldsEnum] = [
            .firstName("x"), .lastName("x"), .emailAddress("x"), .birthDate(birthDate), .mobileNumberFormat("x"),
            .photoIdFront(Data()), .referralId("x"),
        ]
        XCTAssertEqual(naturalPersonFields.map(\.parameter.0), [
            "first_name", "last_name", "email_address", "birth_date", "mobile_number_format", "photo_id_front",
            "referral_id",
        ])

        let organizationFields: [KYCOrganizationFieldsEnum] = [.name("x"), .VATNumber("x"), .registrationNumber("x")]
        XCTAssertEqual(organizationFields.map(\.parameter.0),
                       ["organization.name", "organization.VAT_number", "organization.registration_number"])

        let financialAccountFields: [KYCFinancialAccountFieldsEnum] = [
            .bankName("x"), .bankAccountType("x"), .clabeNumber("x"), .cbuNumber("x"), .mobileMoneyNumber("x"),
            .externalTransferMemo("x"), .cryptoAddress("x"),
        ]
        XCTAssertEqual(financialAccountFields.map(\.parameter.0), [
            "bank_name", "bank_account_type", "clabe_number", "cbu_number", "mobile_money_number",
            "external_transfer_memo", "crypto_address",
        ])

        let cardFields: [KYCCardFieldsEnum] = [.number("x"), .expirationDate("x"), .token("x"), .holderName("x")]
        XCTAssertEqual(cardFields.map(\.parameter.0),
                       ["card.number", "card.expiration_date", "card.token", "card.holder_name"])
    }

    /// docs/sep/sep-09.md, "Integration with SEP-12" and "Error Handling"
    func testSubmitToAnchor() async throws {
        var request = PutCustomerInfoRequest(jwt: jwtToken)
        request.fields = [
            .firstName("John"),
            .lastName("Doe"),
            .emailAddress("john@example.com"),
        ]

        let expectedFields = ["first_name": "John", "last_name": "Doe", "email_address": "john@example.com"]

        let accepted = try await submit(request, statusCode: 202, answer: #"{"id": "391fb415"}"#)
        guard case .success(let info) = accepted else { return XCTFail("\(accepted)") }
        XCTAssertEqual(info.id, "391fb415")
        XCTAssertEqual(try customerMock.singleRequest().multipartFields(), expectedFields)

        let rejected = try await submit(request, statusCode: 400, answer: #"{"error": "'email_address' is invalid"}"#)
        guard case .failure(.badRequest(error: "'email_address' is invalid")) = rejected else {
            return XCTFail("\(rejected)")
        }
        XCTAssertEqual(try customerMock.singleRequest().multipartFields(), expectedFields)
    }

    // MARK: - Helpers

    /// The result of `request`, which has to reach the anchor once and with the token.
    private func submit(_ request: PutCustomerInfoRequest, statusCode: Int,
                        answer: String) async throws -> PutCustomerInfoResponseEnum {
        customerMock = EndpointMock(method: "PUT", host: "anchor.example.com", path: "/kyc/customer",
                                    statusCode: statusCode, body: answer)
        let kycService = KycService(kycServiceAddress: "https://anchor.example.com/kyc")
        let result = await kycService.putCustomerInfo(request: request)
        XCTAssertEqual(try customerMock.singleRequest().authorization, "Bearer \(jwtToken)")
        return result
    }

    /// The fields that arrive at the anchor when `request` is submitted.
    private func sentFields(of request: PutCustomerInfoRequest) async throws -> [String: String] {
        let result = try await submit(request, statusCode: 202, answer: #"{"id": "391fb415"}"#)
        if case .failure(let error) = result { throw error }
        return try customerMock.singleRequest().multipartFields()
    }
}
