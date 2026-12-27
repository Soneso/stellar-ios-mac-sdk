//
//  SorobanClient.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 06.05.25.
//  Copyright © 2025 Soneso. All rights reserved.
//

import Foundation

/// High-level client for interacting with deployed Soroban smart contracts.
///
/// SorobanClient provides a simplified interface for common contract operations:
/// - Installing contract WebAssembly code
/// - Deploying contracts with constructor arguments
/// - Invoking contract methods (both read-only and write operations)
/// - Automatic transaction construction, simulation, and submission
///
/// The client automatically handles:
/// - Transaction building with correct parameters
/// - Simulation to get resource requirements
/// - Distinguishing between read and write calls
/// - Return value extraction from transaction results
///
/// Use this class when you want a streamlined experience for contract interaction.
/// For more control over transaction construction, use AssembledTransaction directly.
///
/// Example usage:
/// ```swift
/// // Connect to an existing contract
/// let clientOptions = ClientOptions(
///     sourceAccountKeyPair: sourceKeyPair,
///     contractId: "CCONTRACT123...",
///     network: Network.testnet,
///     rpcUrl: "https://soroban-testnet.stellar.org"
/// )
/// let client = try await SorobanClient.forClientOptions(options: clientOptions)
///
/// // Invoke a read-only method
/// let balance = try await client.invokeMethod(
///     name: "balance",
///     args: [SCValXDR.address(userAddress)]
/// )
///
/// // Invoke a write method
/// let result = try await client.invokeMethod(
///     name: "transfer",
///     args: [fromAddr, toAddr, amount]
/// )
/// print("Transfer result: \(result)")
/// ```
///
/// See also:
/// - [AssembledTransaction] for lower-level transaction control
/// - [ContractSpec] for contract interface parsing
/// - [Stellar developer docs](https://developers.stellar.org)
public final class SorobanClient: Sendable {

    private static let constructorFunc = "__constructor"

    /// spec entries of the contract represented by this client.
    public let specEntries:[SCSpecEntryXDR]

    /// client options for interacting with soroban.
    private let clientOptions:ClientOptions

    /// method names of the represented contract.
    public let methodNames:[String]

    /// whether the transactions this client builds are built for reading only.
    private let readOnly:Bool

    /// Internal constructor. Use `SorobanClient.forClientOptions`, `SorobanClient.forSpecEntries` or `SorobanClient.deploy` to construct a SorobanClient.
    internal init(specEntries: [SCSpecEntryXDR] = [], clientOptions: ClientOptions, readOnly: Bool = false) {
        self.specEntries = specEntries
        self.clientOptions = clientOptions
        self.readOnly = readOnly

        var names:[String] = []
        for entry in specEntries {
            switch entry {
            case .functionV0(let function):
                if function.name != SorobanClient.constructorFunc {
                    names.append(function.name)
                }
            default:
                break
            }
        }
        self.methodNames = names
    }
    
    /// Loads the contract info for the contractId provided by the options, and the constructs a SorobanClient by using the loaded contract info.
    ///
    /// A Stellar Asset Contract has no wasm on chain to load a spec from. When the load fails
    /// and the contract's instance names the built-in token executable, the client opens with
    /// the embedded spec that ``SACClient/specEntries()`` decodes; every other failed load
    /// throws its own error.
    ///
    /// - Parameters:
    ///   - options: Client options; their contract id is a "C..." strkey or the 64 character hex
    ///     of the 32 byte id, and any other string throws `SorobanRpcRequestError.requestFailed`
    ///     before any request, naming the kind of address given.
    ///
    public static func forClientOptions(options:ClientOptions) async throws -> SorobanClient {
        let server = SorobanServer(endpoint: options.rpcUrl, urlSession: options.urlSession)
        server.enableLogging = options.enableServerLogging
        let infoEnum = await server.getContractInfoForContractId(contractId:options.contractId)
        switch infoEnum {
        case .success(let info):
            return SorobanClient(specEntries: info.specEntries, clientOptions: options)
        case .parsingFailure(let error):
            throw error
        case .rpcFailure(let error):
            // The load fails for a Stellar Asset Contract, which has no wasm on chain. Its
            // instance names the built-in token executable; every other failure is the load's.
            let instanceEnum = await server.getContractData(contractId: options.contractId,
                                                            key: SCValXDR.ledgerKeyContractInstance,
                                                            durability: .persistent)
            if case .success(let entry) = instanceEnum,
               let entryData = try? LedgerEntryDataXDR(fromBase64: entry.xdr),
               case .token? = entryData.contractData?.val.contractInstance?.executable {
                return SorobanClient(specEntries: try SACClient.specEntries(), clientOptions: options)
            }
            throw error
        }
    }
    
    /// Constructs a SorobanClient from spec entries the caller already holds, without an RPC
    /// request.
    ///
    /// Use it for a contract whose spec is known up front, such as the Stellar Asset
    /// Contract, whose spec ``SACClient/specEntries()`` returns. The entries are kept as
    /// given, and they are not compared with the contract on chain.
    ///
    /// With `readOnly`, every transaction the client builds carries
    /// ``AssembledTransactionOptions/readOnly``: it simulates without loading the source
    /// account, allows authorization entry signing, and refuses to sign its envelope, to
    /// submit, and to restore archived entries.
    ///
    /// - Parameters:
    ///   - specEntries: The spec entries of the contract.
    ///   - options: Client options; their contract id is a "C..." strkey or the 64 character
    ///     hex of the 32 byte id.
    ///   - readOnly: Whether the client's transactions are built for reading only. Default false.
    /// - Returns: The client for the contract.
    /// - Throws: `StellarSDKError.invalidArgument` naming the kind of address given when the
    ///   contract id of the options is any other string.
    public static func forSpecEntries(specEntries: [SCSpecEntryXDR], options: ClientOptions, readOnly: Bool = false) throws -> SorobanClient {
        if let refusal = ContractAddressGuard.contractIdRefusal(options.contractId, subject: "The contract to invoke") {
            throw StellarSDKError.invalidArgument(message: refusal)
        }
        return SorobanClient(specEntries: specEntries, clientOptions: options, readOnly: readOnly)
    }

    /// Deploys a smart contract to the Stellar network.
    ///
    /// Contract deployment involves:
    /// 1. Installing the contract WASM code (use install method first)
    /// 2. Creating a contract instance with a unique contract ID
    /// 3. Optionally invoking the contract's constructor function
    ///
    /// The contract must be installed before deployment. Use SorobanClient.install to
    /// upload the contract code and obtain a wasm hash, then use that hash in the deploy request.
    ///
    /// Code that the parser rejects, including code without a `contractspecv0` section, cannot be
    /// deployed with this function when the code entry can be read: the parser's error is then
    /// thrown before anything is submitted. An operation built with
    /// `InvokeHostFunctionOperation.forCreatingContractWithConstructor` and submitted directly
    /// deploys it.
    ///
    /// - Parameter deployRequest: Deployment parameters including wasm hash, constructor arguments, and network settings
    /// - Returns: SorobanClient instance connected to the newly deployed contract
    /// - Throws: `SorobanContractParserError` when the code under the wasm hash does not parse:
    ///   before anything is submitted when the code entry can be read, and after the deployment
    ///   when the contract is loaded by its id instead; SorobanClientError if deployment fails
    ///
    /// Example:
    /// ```swift
    /// // First install the contract
    /// let installRequest = InstallRequest(
    ///     rpcUrl: "https://soroban-testnet.stellar.org",
    ///     network: Network.testnet,
    ///     sourceAccountKeyPair: keyPair,
    ///     wasmBytes: contractWasmBytes,
    ///     enableServerLogging: false
    /// )
    /// let wasmHash = try await SorobanClient.install(installRequest: installRequest)
    ///
    /// // Then deploy it
    /// let deployRequest = DeployRequest(
    ///     rpcUrl: "https://soroban-testnet.stellar.org",
    ///     network: Network.testnet,
    ///     sourceAccountKeyPair: keyPair,
    ///     wasmHash: wasmHash,
    ///     constructorArgs: [arg1, arg2],  // Constructor arguments if needed
    ///     enableServerLogging: false
    /// )
    /// let client = try await SorobanClient.deploy(deployRequest: deployRequest)
    /// print("Contract deployed at: \(client.contractId)")
    /// ```
    ///
    /// See also:
    /// - install(installRequest:force:) for uploading contract code
    /// - [Stellar developer docs](https://developers.stellar.org)
    public static func deploy(deployRequest:DeployRequest) async throws -> SorobanClient {
        // Load the spec from the wasm code entry before deploying: the code
        // entry was settled by the install transaction, while reading the
        // contract instance right after deployment races the RPC's
        // ledger-entry ingestion, so a successful deployment could surface
        // as a load failure. The code under a wasm hash never changes, so a
        // parsing failure is thrown here, before anything is submitted.
        // Loading by contract id below remains the fallback when the code
        // entry cannot be read up front.
        let server = SorobanServer(endpoint: deployRequest.rpcUrl, urlSession: deployRequest.urlSession)
        server.enableLogging = deployRequest.enableServerLogging
        var contractInfo:SorobanContractInfo? = nil
        let infoEnum = await server.getContractInfoForWasmId(wasmId: deployRequest.wasmHash)
        switch infoEnum {
        case .success(let info):
            contractInfo = info
        case .parsingFailure(let error):
            throw error
        case .rpcFailure:
            contractInfo = nil
        }

        let sourceAddress = try SCAddressXDR(accountId: deployRequest.sourceAccountKeyPair.accountId)
        let createContractOp = try InvokeHostFunctionOperation.forCreatingContractWithConstructor(wasmId: deployRequest.wasmHash, address: sourceAddress, constructorArguments: deployRequest.constructorArgs ?? [], salt: deployRequest.salt)
        let clientOptions = ClientOptions(sourceAccountKeyPair: deployRequest.sourceAccountKeyPair,
                                          contractId: "ignored",
                                          network: deployRequest.network,
                                          rpcUrl: deployRequest.rpcUrl,
                                          enableServerLogging: deployRequest.enableServerLogging,
                                          urlSession: deployRequest.urlSession)
        let options = AssembledTransactionOptions(clientOptions: clientOptions,
                                                  methodOptions: deployRequest.methodOptions,
                                                  method: self.constructorFunc,
                                                  enableServerLogging: deployRequest.enableServerLogging)
        let tx = try await AssembledTransaction.buildWithOp(operation: createContractOp, options: options)
        let response = try await tx.signAndSend()
        guard let contractId = response.createdContractId else {
            throw SorobanClientError.deployFailed(message: "Could not get contract id for deployed contract.")
        }
        let finalOptions = ClientOptions(sourceAccountKeyPair: deployRequest.sourceAccountKeyPair,
                                          contractId: try contractId.encodeContractIdHex(),
                                          network: deployRequest.network,
                                          rpcUrl: deployRequest.rpcUrl,
                                          enableServerLogging: deployRequest.enableServerLogging,
                                          urlSession: deployRequest.urlSession)
        if let contractInfo = contractInfo {
            return SorobanClient(specEntries: contractInfo.specEntries, clientOptions: finalOptions)
        }
        return try await SorobanClient.forClientOptions(options: finalOptions)

    }
    
    /// Deploys a new contract instance from a CAP-85 external reference (protocol >= 28)
    /// and creates a SorobanClient for it.
    ///
    /// The executable of the new instance names an owner contract and a tag; the owner's
    /// persistent entry under that tag holds the hash of the wasm the instance runs.
    /// The tag is matched byte for byte as the request carries it.
    /// Nothing is installed as part of the deployment.
    ///
    /// The create operation uses the CREATE_CONTRACT_V2 host function form with the given
    /// constructor arguments (an empty vector when none are given), as `deploy` does. For
    /// the plain CREATE_CONTRACT form, build the operation directly with
    /// `InvokeHostFunctionOperation.forCreatingContractFromExternalRef`.
    ///
    /// The reference is resolved before the transaction is built, so an unresolvable
    /// reference fails here with a `SorobanClientError.deployFailed` naming the owner
    /// and the tag and carrying the resolver's message.
    ///
    /// The returned client's spec comes from the wasm the tag names at deployment
    /// time. Re-pointing the tag later changes the code the instance runs, not the
    /// spec this client loaded.
    ///
    /// Code that the parser rejects, including code without a `contractspecv0` section, cannot be
    /// deployed with this function when the code entry can be read: the parser's error is then
    /// thrown before anything is submitted. An operation built with
    /// `InvokeHostFunctionOperation.forCreatingContractFromExternalRefWithConstructor` and
    /// submitted directly deploys it.
    ///
    /// - Parameter deployRequest: Deployment parameters including the executable owner, the tag, constructor args, and salt
    /// - Returns: The client for the newly deployed contract
    /// - Throws: `SorobanContractParserError` when the code the tag names does not parse: before
    ///   anything is submitted when the code entry can be read, and after the deployment when the
    ///   contract is loaded by its id instead; SorobanClientError if the reference does not
    ///   resolve or deployment fails
    public static func deployFromExternalRef(deployRequest:DeployFromExternalRefRequest) async throws -> SorobanClient {
        let server = SorobanServer(endpoint: deployRequest.rpcUrl, urlSession: deployRequest.urlSession)
        server.enableLogging = deployRequest.enableServerLogging

        let ownerAddress = try SCAddressXDR(contractId: deployRequest.executableOwner)
        // Spell the owner as its "C..." strkey in the failure message.
        let owner = (try? ownerAddress.toStrKey()) ?? deployRequest.executableOwner
        let ref = ContractExecutableExternalRefXDR(executableOwner: ownerAddress, tag: deployRequest.tag)
        let hashResponse = await server.getExternalRefWasmHash(ref: ref)
        let wasmHash: Data
        switch hashResponse {
        case .success(let hash):
            wasmHash = hash
        case .failure(let error):
            let reason: String
            switch error {
            case .requestFailed(let message):
                reason = message
            case .errorResponse(let errorData):
                reason = errorData.message ?? "rpc error code \(errorData.code)"
            case .parsingResponseFailed(let message, _):
                reason = message
            }
            throw SorobanClientError.deployFailed(message: "external reference of owner contract \(owner) with tag \(TxRepHelper.escapeBytes(deployRequest.tag)) does not resolve: \(reason)")
        }

        // Load the spec from the resolved wasm code entry before deploying: the
        // code entry is already settled, while reading the contract instance
        // right after deployment races the RPC's ledger-entry ingestion, so a
        // successful deployment could surface as a load failure. The code
        // under a wasm hash never changes, so a parsing failure is thrown
        // here, before anything is submitted. Loading by contract id below
        // remains the fallback when the code entry cannot be read up front.
        var contractInfo:SorobanContractInfo? = nil
        let infoEnum = await server.getContractInfoForWasmId(wasmId: wasmHash.base16EncodedString())
        switch infoEnum {
        case .success(let info):
            contractInfo = info
        case .parsingFailure(let error):
            throw error
        case .rpcFailure:
            contractInfo = nil
        }

        let sourceAddress = try SCAddressXDR(accountId: deployRequest.sourceAccountKeyPair.accountId)
        let createContractOp = try InvokeHostFunctionOperation.forCreatingContractFromExternalRefWithConstructor(executableOwner: ownerAddress, tag: deployRequest.tag, address: sourceAddress, constructorArguments: deployRequest.constructorArgs ?? [], salt: deployRequest.salt)
        let clientOptions = ClientOptions(sourceAccountKeyPair: deployRequest.sourceAccountKeyPair,
                                          contractId: "ignored",
                                          network: deployRequest.network,
                                          rpcUrl: deployRequest.rpcUrl,
                                          enableServerLogging: deployRequest.enableServerLogging,
                                          urlSession: deployRequest.urlSession)
        let options = AssembledTransactionOptions(clientOptions: clientOptions,
                                                  methodOptions: deployRequest.methodOptions,
                                                  method: self.constructorFunc,
                                                  enableServerLogging: deployRequest.enableServerLogging)
        let tx = try await AssembledTransaction.buildWithOp(operation: createContractOp, options: options)
        let response = try await tx.signAndSend()
        guard let contractId = response.createdContractId else {
            throw SorobanClientError.deployFailed(message: "Could not get contract id for deployed contract.")
        }
        let finalOptions = ClientOptions(sourceAccountKeyPair: deployRequest.sourceAccountKeyPair,
                                          contractId: try contractId.encodeContractIdHex(),
                                          network: deployRequest.network,
                                          rpcUrl: deployRequest.rpcUrl,
                                          enableServerLogging: deployRequest.enableServerLogging,
                                          urlSession: deployRequest.urlSession)
        if let contractInfo = contractInfo {
            return SorobanClient(specEntries: contractInfo.specEntries, clientOptions: finalOptions)
        }
        return try await SorobanClient.forClientOptions(options: finalOptions)
    }

    /// Installs (uploads) contract WebAssembly code to the Stellar network.
    ///
    /// Installing a contract is the first step in contract deployment. This operation uploads
    /// the compiled WebAssembly bytecode to the network and returns a unique hash identifier.
    /// The same WASM code can be used to deploy multiple contract instances.
    ///
    /// The installation process:
    /// 1. Uploads the WASM bytecode to the network
    /// 2. Returns a hash that uniquely identifies this code
    /// 3. This hash is then used when deploying contract instances
    ///
    /// Note: If the code is already installed, this operation will detect it during simulation
    /// and can return the existing hash without submitting a transaction (unless force is true).
    ///
    /// - Parameter installRequest: Installation parameters including WASM bytes, source account, and network settings
    /// - Parameter force: If true, always submit transaction even if code is already installed. Default is false.
    /// - Returns: Hex-encoded hash of the installed WASM code
    /// - Throws: SorobanClientError if installation fails
    ///
    /// Example:
    /// ```swift
    /// // Load contract WASM file
    /// let wasmBytes = try Data(contentsOf: contractWasmUrl)
    ///
    /// // Install the contract
    /// let installRequest = InstallRequest(
    ///     rpcUrl: "https://soroban-testnet.stellar.org",
    ///     network: Network.testnet,
    ///     sourceAccountKeyPair: keyPair,
    ///     wasmBytes: wasmBytes,
    ///     enableServerLogging: false
    /// )
    /// let wasmHash = try await SorobanClient.install(installRequest: installRequest)
    /// print("Contract code installed with hash: \(wasmHash)")
    ///
    /// // Use this hash to deploy contract instances
    /// ```
    ///
    /// See also:
    /// - deploy(deployRequest:) for creating contract instances
    /// - [Stellar developer docs](https://developers.stellar.org)
    public static func install(installRequest:InstallRequest, force:Bool = false) async throws -> String {
        let uploadContractOp = try InvokeHostFunctionOperation.forUploadingContractWasm(contractCode: installRequest.wasmBytes)
        let clientOptions = ClientOptions(sourceAccountKeyPair: installRequest.sourceAccountKeyPair,
                                          contractId: "ignored",
                                          network: installRequest.network,
                                          rpcUrl: installRequest.rpcUrl,
                                          enableServerLogging: installRequest.enableServerLogging,
                                          urlSession: installRequest.urlSession)
        let options = AssembledTransactionOptions(clientOptions: clientOptions,
                                                  methodOptions: MethodOptions(),
                                                  method: "ignored",
                                                  enableServerLogging: installRequest.enableServerLogging)
        let tx = try await AssembledTransaction.buildWithOp(operation: uploadContractOp, options: options)
        
        let isReadCall = try tx.isReadCall()
        if !force && isReadCall {
            let simulationData = try tx.getSimulationData()
            let returnedValue = simulationData.returnedValue
            guard let bytes = returnedValue.bytes else {
                throw SorobanClientError.installFailed(message: "Could not extract wasm hash from simulation result.")
            }
            return bytes.base16EncodedString()
        }
        let response = try await tx.signAndSend(force: force)
        if let wasmHash = response.wasmId {
            return wasmHash
        }
        throw SorobanClientError.installFailed(message: "Could not get wasm hash for installed contract.")
        
    }
    
    /// contract id of the contract represented by this client.
    public var contractId:String {
        return clientOptions.contractId
    }

    /// Invokes a contract method. It can be used for read only calls and for read/write calls. Returns the result of the invocation.
    /// If it is read only call it will return the result from the simulation.
    /// If you want to force signing and submission even if it is a read only call set `force`to true.
    /// The contract id must be a C... strkey or the 64 hexadecimal characters of the contract id.
    ///
    /// - Parameters:
    ///   - name: the name of the method to invoke. Will throw an exception if the method does not exist.
    ///   - args: the arguments to pass to the method call.
    ///   - force: force singing and sending the transaction even if it is a read call. Default false.
    ///   - methodOptions: method options for fine-tuning the call.
    ///
    public func invokeMethod(name:String, args:[SCValXDR]? = nil, force:Bool = false, methodOptions:MethodOptions? = nil) async throws -> SCValXDR {
        let tx = try await buildInvokeMethodTx(name: name, args: args, methodOptions: methodOptions)
        let isReadCall = try tx.isReadCall()
        if !force && isReadCall {
            return try tx.getSimulationData().returnedValue
        }
        let response = try await tx.signAndSend(force:force)
        if let err = response.error {
            throw SorobanClientError.invokeFailed(message: "Invoke \(name) failed with message: \(err.message) and code: \(err.code).")
        }
        
        if response.status != GetTransactionResponse.STATUS_SUCCESS {
            throw SorobanClientError.invokeFailed(message:"Invoke \(name) failed with result: \(response.resultXdr ?? "unknown").")
        }
        guard let result = response.resultValue else {
            throw SorobanClientError.invokeFailed(message:"Could not extract return value from \(name) invocation.")
        }
        return result
    }
    
    /// Creates an AssembledTransaction for invoking the given method.
    /// This is usefully if you need to manipulate the transaction before signing and sending.
    /// The contract id must be a C... strkey or the 64 hexadecimal characters of the contract id.
    ///
    /// - Parameters:
    ///   - name: the name of the method to invoke. Will throw an exception if the method does not exist.
    ///   - args: the arguments to pass to the method call.
    ///   - methodOptions: method options for fine-tuning the call.
    ///
    public func buildInvokeMethodTx(name:String, args:[SCValXDR]? = nil, methodOptions:MethodOptions? = nil, enableServerLogging:Bool? = nil) async throws -> AssembledTransaction {
        if !methodNames.contains(name) {
            throw SorobanClientError.methodNotFound(
                message: "Method '\(SecretSeedRedaction.redactingSecretSeeds(in: name))' does not exist.")
        }

        let options = AssembledTransactionOptions(clientOptions: clientOptions,
                                                  methodOptions: methodOptions ?? MethodOptions(),
                                                  method: name,
                                                  arguments: args,
                                                  enableServerLogging: enableServerLogging ?? clientOptions.enableServerLogging,
                                                  readOnly: readOnly)
        return try await AssembledTransaction.build(options: options)
    }
    
    /// Gets the spec entries of the contract represented by this client.
    /// - Returns: Array of SCSpecEntryXDR objects
    public func getSpecEntries() -> [SCSpecEntryXDR] {
        return specEntries
    }
    
    /// Creates a ContractSpec instance for this contract.
    /// - Returns: ContractSpec instance that can be used for type conversions
    public func getContractSpec() -> ContractSpec {
        return ContractSpec(entries: specEntries)
    }
    
}
