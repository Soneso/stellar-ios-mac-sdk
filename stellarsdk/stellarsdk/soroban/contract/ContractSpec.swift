//
//  ContractSpec.swift
//  stellarsdk
//
//  Created by Christian Rogobete.
//  Copyright © 2025 Soneso. All rights reserved.
//

import Foundation

/// Parser and utility for Soroban contract specifications.
///
/// ContractSpec provides tools for working with contract interface definitions, including:
/// - Parsing contract spec entries (functions, events, types)
/// - Converting between native Swift types and Soroban contract values (SCVal)
/// - Validating function arguments against contract specifications
/// - Extracting contract metadata and type definitions
///
/// Contract specifications are embedded in the WebAssembly contract code and describe:
/// - Available contract functions with parameters and return types
/// - Custom data types (structs, enums, unions)
/// - Events that the contract can emit
/// - Error types the contract may return
///
/// Use this class to:
/// - Introspect contract interfaces
/// - Build type-safe contract invocations
/// - Parse and validate contract arguments
/// - Convert contract return values to Swift types
///
/// Example usage:
/// ```swift
/// // Get contract spec from deployed contract
/// let client = try await SorobanClient.forClientOptions(options: clientOptions)
/// let spec = client.getContractSpec()
///
/// // List all available functions
/// let functions = spec.funcs()
/// for function in functions {
///     print("Function: \(function.name)")
///     print("Parameters: \(function.inputs.count)")
/// }
///
/// // Get specific function details
/// if let transferFunc = spec.getFunc(name: "transfer") {
///     print("Transfer function inputs: \(transferFunc.inputs)")
///     print("Transfer function outputs: \(transferFunc.outputs)")
/// }
/// ```
///
/// See also:
/// - [SorobanClient] for high-level contract interaction
/// - [Stellar developer docs](https://developers.stellar.org)
public final class ContractSpec: Sendable {
    
    /// The spec entries of the contract
    public let entries: [SCSpecEntryXDR]
    
    /// Initialize ContractSpec with spec entries
    /// - Parameter entries: Array of SCSpecEntryXDR objects
    public init(entries: [SCSpecEntryXDR]) {
        self.entries = entries
    }
    
    /// Gets the XDR functions from the spec.
    /// - Returns: Array of SCSpecFunctionV0XDR objects
    public func funcs() -> [SCSpecFunctionV0XDR] {
        var result: [SCSpecFunctionV0XDR] = []
        
        for entry in entries {
            switch entry {
            case .functionV0(let functionV0):
                result.append(functionV0)
            default:
                break
            }
        }
        
        return result
    }
    
    /// Gets the XDR function spec for the given function name if available.
    /// - Parameter name: Name of the function
    /// - Returns: The function spec or nil if not found
    public func getFunc(name: String) -> SCSpecFunctionV0XDR? {
        for entry in entries {
            switch entry {
            case .functionV0(let functionV0):
                if functionV0.name == name {
                    return functionV0
                }
            default:
                break
            }
        }
        return nil
    }

    /// Gets the XDR events from the spec.
    /// - Returns: Array of SCSpecEventV0XDR objects
    public func events() -> [SCSpecEventV0XDR] {
        var result: [SCSpecEventV0XDR] = []

        for entry in entries {
            switch entry {
            case .eventV0(let eventV0):
                result.append(eventV0)
            default:
                break
            }
        }

        return result
    }

    /// Gets the XDR event spec for the given event name if available.
    /// - Parameter name: Name of the event
    /// - Returns: The event spec or nil if not found
    public func getEvent(name: String) -> SCSpecEventV0XDR? {
        for entry in entries {
            switch entry {
            case .eventV0(let eventV0):
                if eventV0.name == name {
                    return eventV0
                }
            default:
                break
            }
        }
        return nil
    }

    /// Gets all UDT struct specifications from the contract spec.
    /// - Returns: Array of SCSpecUDTStructV0XDR objects representing all struct definitions
    public func udtStructs() -> [SCSpecUDTStructV0XDR] {
        var result: [SCSpecUDTStructV0XDR] = []

        for entry in entries {
            switch entry {
            case .structV0(let structV0):
                result.append(structV0)
            default:
                break
            }
        }

        return result
    }

    /// Gets all UDT union specifications from the contract spec.
    /// - Returns: Array of SCSpecUDTUnionV0XDR objects representing all union definitions
    public func udtUnions() -> [SCSpecUDTUnionV0XDR] {
        var result: [SCSpecUDTUnionV0XDR] = []

        for entry in entries {
            switch entry {
            case .unionV0(let unionV0):
                result.append(unionV0)
            default:
                break
            }
        }

        return result
    }

    /// Gets all UDT enum specifications from the contract spec.
    /// - Returns: Array of SCSpecUDTEnumV0XDR objects representing all enum definitions
    public func udtEnums() -> [SCSpecUDTEnumV0XDR] {
        var result: [SCSpecUDTEnumV0XDR] = []

        for entry in entries {
            switch entry {
            case .enumV0(let enumV0):
                result.append(enumV0)
            default:
                break
            }
        }

        return result
    }

    /// Gets all UDT error enum specifications from the contract spec.
    /// - Returns: Array of SCSpecUDTErrorEnumV0XDR objects representing all error enum definitions
    public func udtErrorEnums() -> [SCSpecUDTErrorEnumV0XDR] {
        var result: [SCSpecUDTErrorEnumV0XDR] = []

        for entry in entries {
            switch entry {
            case .errorEnumV0(let errorEnumV0):
                result.append(errorEnumV0)
            default:
                break
            }
        }

        return result
    }

    /// Finds the first XDR spec entry with the given name, in spec order, whatever its kind:
    /// function, struct, union, enum, error enum or event.
    /// - Parameter name: The name to find
    /// - Returns: The entry or nil if not found
    public func findEntry(name: String) -> SCSpecEntryXDR? {
        for entry in entries {
            switch entry {
            case .functionV0(let functionV0):
                if functionV0.name == name {
                    return entry
                }
            case .structV0(let structV0):
                if structV0.name == name {
                    return entry
                }
            case .unionV0(let unionV0):
                if unionV0.name == name {
                    return entry
                }
            case .enumV0(let enumV0):
                if enumV0.name == name {
                    return entry
                }
            case .errorEnumV0(let errorEnumV0):
                if errorEnumV0.name == name {
                    return entry
                }
            case .eventV0(let eventV0):
                if eventV0.name == name {
                    return entry
                }
            }
        }
        return nil
    }
    
    /// Converts native arguments to SCValXDR values for calling a contract function.
    /// - Parameters:
    ///   - name: Name of the function
    ///   - args: Dictionary of argument names to values
    /// - Returns: Array of SCValXDR objects ordered by position
    /// - Throws: ContractSpecError if function not found or arguments are invalid
    public func funcArgsToXdrSCValues(name: String, args: [String: Any]) throws -> [SCValXDR] {
        guard let function = getFunc(name: name) else {
            throw ContractSpecError.functionNotFound(name: SecretSeedRedaction.redactingSecretSeeds(in: name))
        }
        
        var result: [SCValXDR] = []
        
        for input in function.inputs {
            guard let nativeArg = args[input.name] else {
                throw ContractSpecError.argumentNotFound(name: input.name)
            }
            
            let scVal = try nativeToXdrSCVal(val: nativeArg, ty: input.type)
            result.append(scVal)
        }
        
        return result
    }
    
    /// Converts a native Swift value to an SCValXDR based on the given type.
    /// - Parameters:
    ///   - val: Native Swift value
    ///   - ty: The expected type
    ///
    /// A u32, i32, u64, i64, timepoint or duration parameter takes an `Int`, `UInt`, `Int64`,
    /// `UInt64`, `Int32` or `UInt32` that the type holds, or a decimal `String` that the
    /// type's `init?(_:radix:)` reads.
    ///
    /// A user-defined type converts with the first struct, union or enum entry of its name
    /// and skips any function, event or error enum of that name.
    /// - Returns: The converted SCValXDR; maps and structs carry their entries in the
    ///   Soroban host's key order (see `SCValXDR.sortedMap(_:)`).
    /// - Throws: ContractSpecError if conversion fails; `StellarSDKError.invalidArgument`
    ///   when two map keys convert to equal values.
    public func nativeToXdrSCVal(val: Any?, ty: SCSpecTypeDefXDR) throws -> SCValXDR {
        // Handle UDT (User Defined Types)
        switch ty {
        case .udt(let udt):
            return try nativeToUdt(val: val, name: udt.name)
        case .option(let option):
            if val == nil || val is NSNull {
                return SCValXDR.void
            }
            return try nativeToXdrSCVal(val: val, ty: option.valueType)
        case .void:
            if val == nil || val is NSNull {
                return SCValXDR.void
            }
            throw ContractSpecError.invalidType(message: "Type was void but val was not nil")
        default:
            break
        }
        
        // Handle nil for non-void types
        if val == nil || val is NSNull {
            throw ContractSpecError.invalidType(message: "Value was nil but type was not void or option")
        }
        
        // If already SCValXDR, return as is
        if let scVal = val as? SCValXDR {
            return scVal
        }
        
        if let value = val {
            switch ty {
            case .address:
                return try handleAddressConversion(value: value, muxed: false)
            case .muxedAddress:
                return try handleAddressConversion(value: value, muxed: true)
            default:
                break
            }
        }

        // Handle arrays
        if let array = val as? [Any] {
            return try handleArrayConversion(array: array, ty: ty)
        }
        
        // Handle dictionaries (for maps and structs)
        if let dict = val as? [AnyHashable: Any] {
            return try handleDictionaryConversion(dict: dict, ty: ty)
        }
        
        // Handle numbers
        if let value = val, let scVal = try handleFixedWidthIntConversion(value: value, ty: ty) {
            return scVal
        }
        if let intVal = val as? Int {
            return try handleIntConversion(intVal: intVal, ty: ty)
        }
        
        // Handle strings
        if let stringVal = val as? String {
            return try handleStringConversion(stringVal: stringVal, ty: ty)
        }
        
        // Handle Data (for big numbers)
        if let dataVal = val as? Data {
            return try handleDataConversion(dataVal: dataVal, ty: ty)
        }
        
        // Handle booleans
        if let boolVal = val as? Bool {
            switch ty {
            case .bool:
                return SCValXDR.bool(boolVal)
            default:
                throw ContractSpecError.invalidType(message: "Invalid type for boolean value")
            }
        }
        
        throw ContractSpecError.conversionFailed(message: "Failed to convert val of type \(type(of: val))")
    }
    
    // MARK: - Private helper methods
    
    /// The first struct, union or enum entry named `name`. Without one, the entry
    /// `findEntry(name:)` finds, so the caller reports a name of another kind.
    private func findUdtEntry(name: String) -> SCSpecEntryXDR? {
        for entry in entries {
            switch entry {
            case .structV0(let structV0) where structV0.name == name:
                return entry
            case .unionV0(let unionV0) where unionV0.name == name:
                return entry
            case .enumV0(let enumV0) where enumV0.name == name:
                return entry
            default:
                continue
            }
        }
        return findEntry(name: name)
    }

    private func nativeToUdt(val: Any?, name: String) throws -> SCValXDR {
        guard let entry = findUdtEntry(name: name) else {
            throw ContractSpecError.entryNotFound(name: SecretSeedRedaction.redactingSecretSeeds(in: name))
        }
        
        switch entry {
        case .enumV0(let enumV0):
            guard let intVal = val as? Int else {
                throw ContractSpecError.invalidType(message: "Expected Int for enum \(name), but got \(type(of: val))")
            }
            return try nativeToEnum(val: intVal, enumDef: enumV0)
            
        case .structV0(let structV0):
            return try nativeToStruct(val: val, structDef: structV0)
            
        case .unionV0(let unionV0):
            guard let unionVal = val as? NativeUnionVal else {
                throw ContractSpecError.invalidType(message: "For union \(name), val must be of type NativeUnionVal, got \(type(of: val))")
            }
            return try nativeToUnion(val: unionVal, unionDef: unionV0)
            
        default:
            throw ContractSpecError.invalidType(message: "Failed to parse udt \(name)")
        }
    }
    
    private func nativeToEnum(val: Int, enumDef: SCSpecUDTEnumV0XDR) throws -> SCValXDR {
        guard let value = UInt32(exactly: val) else {
            throw ContractSpecError.invalidType(message: "Integer value \(val) does not fit u32 for enum \(enumDef.name)")
        }
        for enumCase in enumDef.cases {
            if enumCase.value == value {
                return SCValXDR.u32(value)
            }
        }
        throw ContractSpecError.invalidEnumValue(message: "No such enum entry: \(val) in \(enumDef.name)")
    }
    
    private func nativeToStruct(val: Any?, structDef: SCSpecUDTStructV0XDR) throws -> SCValXDR {
        let fields = structDef.fields
        var hasNumeric = false
        var allNumeric = true
        
        // Check if all field names are numeric
        for field in fields {
            if Int(field.name) != nil {
                hasNumeric = true
            } else {
                allNumeric = false
            }
        }
        
        if hasNumeric && !allNumeric {
            throw ContractSpecError.invalidType(message: "Mixed numeric and non-numeric field names are not allowed")
        }
        
        // If all fields are numeric, expect an array
        if allNumeric {
            guard let array = val as? [Any] else {
                throw ContractSpecError.invalidType(message: "Value must be an array for struct \(structDef.name)")
            }
            
            guard array.count == fields.count else {
                throw ContractSpecError.invalidType(message: "Value contains invalid number of entries for struct \(structDef.name)")
            }
            
            var scValues: [SCValXDR] = []
            for (index, field) in fields.enumerated() {
                let scVal = try nativeToXdrSCVal(val: array[index], ty: field.type)
                scValues.append(scVal)
            }
            return SCValXDR.vec(scValues)
        }
        
        // Otherwise, expect a dictionary
        guard let dict = val as? [AnyHashable: Any] else {
            throw ContractSpecError.invalidType(message: "Value must be a dictionary for struct \(structDef.name)")
        }
        
        var mapEntries: [SCMapEntryXDR] = []
        for field in fields {
            let entryKey = try nativeToXdrSCVal(val: field.name, ty: SCSpecTypeDefXDR.symbol)
            guard let fieldValue = dict[field.name] else {
                throw ContractSpecError.argumentNotFound(name: field.name)
            }
            let entryVal = try nativeToXdrSCVal(val: fieldValue, ty: field.type)
            mapEntries.append(SCMapEntryXDR(key: entryKey, val: entryVal))
        }
        
        return try SCValXDR.sortedMap(mapEntries)
    }
    
    private func nativeToUnion(val: NativeUnionVal, unionDef: SCSpecUDTUnionV0XDR) throws -> SCValXDR {
        let entryName = val.tag
        var caseFound: SCSpecUDTUnionCaseV0XDR?
        
        for unionCase in unionDef.cases {
            switch unionCase {
            case .voidV0(let voidCase):
                if voidCase.name == entryName {
                    caseFound = unionCase
                    break
                }
            case .tupleV0(let tupleCase):
                if tupleCase.name == entryName {
                    caseFound = unionCase
                    break
                }
            }
        }
        
        guard let foundCase = caseFound else {
            throw ContractSpecError.invalidEnumValue(
                message: "No such union entry: \(SecretSeedRedaction.redactingSecretSeeds(in: entryName)) in \(unionDef.name)")
        }
        
        let key = SCValXDR.symbol(entryName)
        
        switch foundCase {
        case .voidV0(_):
            return SCValXDR.vec([key])
            
        case .tupleV0(let tupleCase):
            let types = tupleCase.type
            guard let values = val.values, values.count == types.count else {
                throw ContractSpecError.invalidType(
                    message: "Union \(unionDef.name) expects \(types.count) values, but got \(val.values?.count ?? 0)"
                )
            }
            
            var scValues: [SCValXDR] = [key]
            for (index, value) in values.enumerated() {
                let scVal = try nativeToXdrSCVal(val: value, ty: types[index])
                scValues.append(scVal)
            }
            return SCValXDR.vec(scValues)
        }
    }
    
    private func handleArrayConversion(array: [Any], ty: SCSpecTypeDefXDR) throws -> SCValXDR {
        switch ty {
        case .vec(let vec):
            var scValues: [SCValXDR] = []
            for element in array {
                let scVal = try nativeToXdrSCVal(val: element, ty: vec.elementType)
                scValues.append(scVal)
            }
            return SCValXDR.vec(scValues)
            
        case .tuple(let tuple):
            guard array.count == tuple.valueTypes.count else {
                throw ContractSpecError.invalidType(
                    message: "Tuple expects \(tuple.valueTypes.count) values, but \(array.count) were provided"
                )
            }
            var scValues: [SCValXDR] = []
            for (index, element) in array.enumerated() {
                let scVal = try nativeToXdrSCVal(val: element, ty: tuple.valueTypes[index])
                scValues.append(scVal)
            }
            return SCValXDR.vec(scValues)
            
        default:
            throw ContractSpecError.invalidType(message: "Type was not vec or tuple but val was array")
        }
    }
    
    private func handleDictionaryConversion(dict: [AnyHashable: Any], ty: SCSpecTypeDefXDR) throws -> SCValXDR {
        switch ty {
        case .map(let map):
            var mapEntries: [SCMapEntryXDR] = []
            for (key, value) in dict {
                let mapEntryKey = try nativeToXdrSCVal(val: key, ty: map.keyType)
                let mapEntryValue = try nativeToXdrSCVal(val: value, ty: map.valueType)
                mapEntries.append(SCMapEntryXDR(key: mapEntryKey, val: mapEntryValue))
            }
            return try SCValXDR.sortedMap(mapEntries)
        default:
            throw ContractSpecError.invalidType(message: "Type was not map but val was dictionary")
        }
    }
    
    /// Converts an integer or a decimal string for a u32, i32, u64, i64, timepoint or duration
    /// parameter; nil for any other parameter type and for a value that is neither.
    ///
    /// An `Int`, `UInt`, `Int64`, `UInt64`, `Int32` or `UInt32` converts when the parameter type
    /// holds it exactly, a `String` when the parameter type's `init?(_:radix:)` reads it.
    private func handleFixedWidthIntConversion(value: Any, ty: SCSpecTypeDefXDR) throws -> SCValXDR? {
        var integer: (any BinaryInteger)? = nil
        var text: String? = nil
        switch value {
        case let value as Int: integer = value
        case let value as UInt: integer = value
        case let value as Int64: integer = value
        case let value as UInt64: integer = value
        case let value as Int32: integer = value
        case let value as UInt32: integer = value
        case let value as String: text = value
        default: return nil
        }
        func convert<T: FixedWidthInteger>(_ name: String, _ scVal: (T) -> SCValXDR) throws -> SCValXDR {
            if let integer = integer {
                guard let converted = T(exactly: integer) else {
                    throw ContractSpecError.invalidType(message: "Integer value \(integer) does not fit \(name)")
                }
                return scVal(converted)
            }
            let text = text ?? ""
            guard let converted = T(text) else {
                // A secret seed given by mistake is never echoed.
                let shown = XdrJson.preview(SecretSeedRedaction.redactingSecretSeeds(in: text))
                throw ContractSpecError.invalidType(message: "String value \"\(shown)\" is not a decimal integer that fits \(name)")
            }
            return scVal(converted)
        }
        switch ty {
        case .u32: return try convert("u32", SCValXDR.u32)
        case .i32: return try convert("i32", SCValXDR.i32)
        case .u64: return try convert("u64", SCValXDR.u64)
        case .i64: return try convert("i64", SCValXDR.i64)
        case .timepoint: return try convert("timepoint", SCValXDR.timepoint)
        case .duration: return try convert("duration", SCValXDR.duration)
        default: return nil
        }
    }

    private func handleIntConversion(intVal: Int, ty: SCSpecTypeDefXDR) throws -> SCValXDR {
        switch ty {
        case .u128:
            guard intVal >= 0 else {
                throw ContractSpecError.invalidType(message: "Negative integer value provided for u128")
            }
            return try SCValXDR.u128(stringValue: String(intVal))
            
        case .i128:
            return try SCValXDR.i128(stringValue: String(intVal))
            
        case .u256:
            guard intVal >= 0 else {
                throw ContractSpecError.invalidType(message: "Negative integer value provided for u256")
            }
            return try SCValXDR.u256(stringValue: String(intVal))
            
        case .i256:
            return try SCValXDR.i256(stringValue: String(intVal))
            
        default:
            throw ContractSpecError.invalidType(message: "Invalid type for val of type int")
        }
    }
    
    private func handleStringConversion(stringVal: String, ty: SCSpecTypeDefXDR) throws -> SCValXDR {
        switch ty {
        case .bytes, .bytesN(_):
            guard let data = stringVal.data(using: .utf8) else {
                throw ContractSpecError.conversionFailed(message: "Failed to convert string to bytes")
            }
            if case .bytesN(let bytesN) = ty, data.count != Int(bytesN.n) {
                throw ContractSpecError.invalidType(message: "Expected bytesN length \(bytesN.n), got \(data.count)")
            }
            return SCValXDR.bytes(data)
            
        case .string:
            return SCValXDR.string(stringVal)
            
        case .symbol:
            return SCValXDR.symbol(stringVal)
            
        case .u128:
            return try SCValXDR.u128(stringValue: stringVal)
            
        case .i128:
            return try SCValXDR.i128(stringValue: stringVal)
            
        case .u256:
            return try SCValXDR.u256(stringValue: stringVal)
            
        case .i256:
            return try SCValXDR.i256(stringValue: stringVal)
            
        default:
            throw ContractSpecError.invalidType(message: "Invalid type for val of type string")
        }
    }
    
    /// Converts an address for an `Address` or `MuxedAddress` parameter.
    ///
    /// An `Address` parameter takes an account (G...) or contract (C...) address; a
    /// `MuxedAddress` parameter also takes a muxed account (M...) or muxed contract (W...)
    /// address (CAP-0067, CAP-0084). Claimable balance (B...) and liquidity pool (L...)
    /// addresses are produced by the host and are never contract inputs. The value is a
    /// strkey `String`, whose kind the strkey codec decides, or an `SCAddressXDR`.
    private func handleAddressConversion(value: Any, muxed: Bool) throws -> SCValXDR {
        let expected = muxed
            ? "MuxedAddress takes an account (G...), muxed account (M...), contract (C...) or muxed contract (W...) address"
            : "Address takes an account (G...) or contract (C...) address"
        let address: SCAddressXDR
        let strKey: String
        if let scAddress = value as? SCAddressXDR {
            do {
                strKey = try scAddress.toStrKey()
            } catch {
                let reason = (error as? XdrJsonError)?.message ?? error.localizedDescription
                throw ContractSpecError.invalidType(message: "\(expected), got an address that does not encode: \(reason)")
            }
            address = scAddress
        } else if let text = value as? String {
            guard let parsed = try scAddress(strKey: text) else {
                throw ContractSpecError.invalidType(
                    message: "Invalid address format: \(SecretSeedRedaction.keyPositionText(text)); \(expected)")
            }
            address = parsed
            strKey = text
        } else {
            throw ContractSpecError.invalidType(message: "\(expected), got \(type(of: value))")
        }
        switch address {
        case .account, .contract:
            return .address(address)
        case .muxedAccount, .muxedContract:
            guard muxed else {
                throw ContractSpecError.invalidType(
                    message: "\(expected), got the muxed address \(strKey), which needs a MuxedAddress parameter")
            }
            return .address(address)
        case .claimableBalanceId:
            throw ContractSpecError.invalidType(
                message: "\(expected), got the claimable balance address \(strKey), which is produced by the host and is not a contract input")
        case .liquidityPoolId:
            throw ContractSpecError.invalidType(
                message: "\(expected), got the liquidity pool address \(strKey), which is produced by the host and is not a contract input")
        }
    }

    /// The address a strkey names, nil when the string is no address strkey.
    private func scAddress(strKey: String) throws -> SCAddressXDR? {
        if strKey.isValidEd25519PublicKey() || strKey.isValidMed25519PublicKey() {
            return try SCAddressXDR(accountId: strKey)
        }
        if strKey.isValidContractId() {
            return try SCAddressXDR(contractId: strKey)
        }
        if strKey.isValidMuxedContractId() {
            return try SCAddressXDR(muxedContractId: strKey)
        }
        if strKey.isValidClaimableBalanceId() {
            return try SCAddressXDR(claimableBalanceId: strKey)
        }
        if strKey.isValidLiquidityPoolId() {
            return try SCAddressXDR(liquidityPoolId: strKey)
        }
        return nil
    }

    private func handleDataConversion(dataVal: Data, ty: SCSpecTypeDefXDR) throws -> SCValXDR {
        switch ty {
        case .bytes:
            return SCValXDR.bytes(dataVal)

        case .bytesN(let bytesN):
            if dataVal.count != Int(bytesN.n) {
                throw ContractSpecError.invalidType(message: "Expected bytesN length \(bytesN.n), got \(dataVal.count)")
            }
            return SCValXDR.bytes(dataVal)
            
        case .u128:
            return try SCValXDR.u128(data: dataVal)
            
        case .i128:
            return try SCValXDR.i128(data: dataVal)
            
        case .u256:
            return try SCValXDR.u256(data: dataVal)
            
        case .i256:
            return try SCValXDR.i256(data: dataVal)
            
        default:
            throw ContractSpecError.invalidType(message: "Invalid type for val of type Data")
        }
    }
}

/// Errors that occur when parsing, validating, or converting Soroban contract specifications.
public enum ContractSpecError: Error, Sendable {
    /// Specified contract function name does not exist in the contract specification. `name`
    /// holds the given name with any secret seed in it replaced by "a secret seed (S...)".
    case functionNotFound(name: String)
    /// Required function argument is missing from the provided arguments.
    case argumentNotFound(name: String)
    /// Contract specification entry for the given name was not found. `name` holds the given
    /// name with any secret seed in it replaced by "a secret seed (S...)".
    case entryNotFound(name: String)
    /// Provided value type does not match the expected contract specification type.
    case invalidType(message: String)
    /// Failed to convert between native Swift types and Soroban contract values.
    case conversionFailed(message: String)
    /// Enum value provided does not match any defined cases in the contract specification.
    case invalidEnumValue(message: String)
}
