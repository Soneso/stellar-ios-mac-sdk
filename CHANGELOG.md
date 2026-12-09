# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- A security policy (`SECURITY.md`): vulnerabilities are reported through GitHub's private vulnerability reporting, and only the latest stable release receives security fixes.
- `TransactionResponse.successful`, also on `SubmitTransactionResponse`, tells whether the transaction succeeded.
- `SubmitTransactionAsyncResponse.errorResultXdr` holds the transaction result XDR that Horizon sends with the `ERROR` status.
- `ManageOfferOperationResponse.priceR` and `CreatePassiveOfferOperationResponse.priceR` hold the offer price as numerator and denominator (`OfferPriceResponse`).
- `TradeAggregationResponse.highPriceR`, `lowPriceR`, `openPriceR`, and `closePriceR` hold the high, low, open, and close prices as fractions (`TradePrice`).
- `ClaimableBalanceResponse.flags` holds the balance's `clawbackEnabled` flag, and `ClaimableBalanceLinksResponse` has the `transactions` and `operations` links.
- `ClaimableBalanceSponsorshipCreatedEffectResponse`, `ClaimableBalanceSponsorshipUpdatedEffectResponse`, and `ClaimableBalanceSponsorshipRemovedEffectResponse` hold the `balanceId` of the sponsored claimable balance.
- `ReserveResponse.claimableBalanceId` holds the ID of the claimable balance that a liquidity pool revocation created for the reserve.
- `AssetResponse.contractId` holds the asset's Stellar Asset Contract ID when Horizon sends one.
- `OperationResponse.sponsor` holds the sponsoring account of an operation that establishes sponsorship of a ledger entry or signer. The member moves there from `CreateClaimableBalanceOperationResponse`, which inherits it.
- `RevokeSponsorshipOperationResponse.trustlineLiquidityPoolId` holds the liquidity pool ID when the operation revokes the sponsorship of a pool share trustline.
- `ErrorResultCodes.innerTransaction` holds the result code of the inner transaction when a fee bump transaction fails.
- `ErrorResponseExtras` has `invalidField` and `reason` for a rejected request parameter, `diagnosticEvents` for a failed submission with Soroban diagnostics, and `error`, a string or an object, for a failed async submission.
- `LiquidityPoolTradesLinksResponse.next` and `prev` hold the links to the next and previous page of a pool's trades.
- `OZTransactionOperations.transfer` and the methods of `OZSignerManager`, `OZPolicyManager` and `OZContextRuleManager` that submit a transaction take the optional `resolveContextRuleIds` callback that `contractCall` takes. The callback supplies the context rule IDs for each auth entry and replaces the automatic resolution.
- `OZSmartAccountConfig.acceptedWasmHashes` lists the account builds a kit connects to, as WASM hashes. The default is `accountWasmHash` alone. A list that is empty or lacks `accountWasmHash` throws `SmartAccountConfigurationException.InvalidConfig`. The built-in digest scheme table also maps the builds `1b5f4534...` (stellar-contracts 1e513890) and `203e2970...` (stellar-accounts 0.7.3) to the legacy digest.
- `OZTransactionOperations.adminContractCall` and `OZMultiSignerManager.multiSignerAdminContractCall` sign a wallet-changing call: a call to `execute`, `upgrade` or a function that adds or removes a signer or policy or adds, removes or updates a context rule on the connected smart account. Apart from that they work as `contractCall` and `multiSignerContractCall` do. An `upgrade` call needs a target hash from `acceptedWasmHashes` and the smart account as operator.
- `OZSmartAccountConfig.deployerSigner` (`OZDeployerSigner`) deploys wallets from the app's own deployer account while its secret key stays outside the app. The SDK builds the deployment as for the shared default deployer, asks the signer, for example the app's backend, to sign only the deployer's authorization entry, and sends the deployment through the relayer. `getDeployer()` then returns a keypair without a secret key. Setting it together with `deployerKeypair` throws `SmartAccountConfigurationException.InvalidConfig`.

### Changed
- Breaking: `createWallet` and `deployPendingCredential` with `autoSubmit: true` send the deployment through a relayer when they use the shared default deployer. The kit uses it when both `deployerKeypair` and `deployerSigner` are nil, or when `deployerKeypair` holds that same keypair. Anyone can derive its secret key, so it only signs the authorization of the wallet creation, and the relayer submits and pays. Without a configured `relayerUrl`, or with `forceMethod: .rpc`, both methods throw `SmartAccountTransactionException.SubmissionFailed` (code 5003): `createWallet` before the passkey prompt, `deployPendingCredential` before it builds the transaction and without changing the stored credential. Such code must configure `relayerUrl`, or set its own funded `deployerKeypair`. With an own deployer, new wallets get other contract addresses, because a wallet's address derives from the deployer and the passkey credential. A deployment with `deployerSigner` takes the same route and gets the same refusal. In 3.17.0, without a relayer both methods sent the deployment through the RPC with the shared deployer as source account and fee payer.
- Breaking: with the shared default deployer, `transfer`, `contractCall`, `adminContractCall`, `executeAndSubmit`, `submit`, their multi-signer forms in `OZMultiSignerManager` and the submitting methods of `OZSignerManager`, `OZPolicyManager` and `OZContextRuleManager` send their transactions only through a relayer. Without a configured `relayerUrl`, whatever `forceMethod` says, or with `forceMethod: .rpc`, they throw `SmartAccountTransactionException.SubmissionFailed` (code 5003) after their local input checks, before any passkey or external signer is asked and before any request. The same holds with `deployerSigner` and with a `deployerKeypair` without a secret key. Such code must configure `relayerUrl`, or set its own funded `deployerKeypair`. In 3.17.0, the RPC route sent these transactions with the shared deployer, whose secret key anyone can derive, as source account and fee payer.
- Breaking: `OZCreateWalletResult.signedTransactionXdr` and `OZDeployPendingResult.signedTransactionXdr` are optional, and both results have the new `relayerPayload` (`OZRelayerDeploymentPayload`). With the shared default deployer or a `deployerSigner`, `signedTransactionXdr` is nil. `relayerPayload` then holds, as base64 XDR in `func` and `auth`, the host function and the signed authorization entry that the relayer's `send` call takes. With a non-shared `deployerKeypair` with a secret, `signedTransactionXdr` holds the signed transaction and `relayerPayload` is nil. Code that reads `signedTransactionXdr` must unwrap it, and code that submits the deployment itself after `autoSubmit: false` must send `relayerPayload` to a relayer for the shared deployer or a `deployerSigner`. In 3.17.0, `signedTransactionXdr` always held the transaction signed by the deployer.
- Breaking: when `createWallet` or `deployPendingCredential` throws `SmartAccountTransactionException.Timeout` (code 5004) after the network received the wallet creation, the call marks the stored credential `.pending`, because the network may still create the wallet. The credential holds the transaction hash in the new `OZStoredCredential.deploymentTransactionHash`; a wallet creation that fails on chain marks it `.failed` with the hash. Code that handles only `.failed` credentials after a deployment error must handle these `.pending` ones too. `connectWallet` with the credential ID connects when the wallet exists on chain; otherwise `deployPendingCredential` retries the deployment. In 3.17.0, a timeout marked the credential `.failed` and stored no hash.
- Breaking: `createWallet` and `deployPendingCredential` with `autoFund: true` return the created wallet also when its funding fails, including when the new wallet does not become visible to the RPC in time. `OZCreateWalletResult.fundResult` and `OZDeployPendingResult.fundResult` (`OZFundWalletResult`) hold `success`, the funded `amount`, the funding `transactionHash` when the submission returned one, and the `error`. The kit stays connected to the new wallet. The call deletes the stored credential, the record of the pending deployment that every successful deployment deletes. A cancellation and `SmartAccountWalletException.CodeNotAccepted` end the call with an error. Code that catches a funding error from these methods must check `fundResult.success` and can fund again with `fundWallet`. In 3.17.0, both methods threw the funding error after they created and connected the wallet, and kept the stored credential.
- Breaking: a passkey prompt that the user dismisses throws `WebAuthnException.Cancelled` (4004) also in the passkey signing of `OZMultiSignerManager`. Code that caught `WebAuthnException.AuthenticationFailed` there for a dismissed prompt must catch `WebAuthnException.Cancelled`.
- Breaking: some Horizon response members are non-optional because Horizon always sends their values: assets: `AssetResponse.assetCode`, `assetIssuer`, `numContracts`, and `contractsAmount`; effects: `SignerEffectResponse.key`, `TrustlineSponsorshipCreatedEffectResponse.assetType`, `TrustlineSponsorshipUpdatedEffectResponse.assetType`, and `TrustlineSponsorshipRemovedEffectResponse.assetType`; errors: `ErrorResultCodes.transaction`; operations: `AllowTrustOperationResponse.assetCode`, `assetIssuer`, and `authorizeToMaintainLiabilities`, `ChangeTrustOperationResponse.limit`, `ClawbackOperationResponse.assetCode` and `assetIssuer`, `PathPaymentOperationResponse.sourceAssetType` and `path`, `PathPaymentStrictReceiveOperationResponse.sourceMax`, `PathPaymentStrictSendOperationResponse.destinationMin`, and `SetTrustLineFlagsOperationResponse.assetCode` and `assetIssuer`; pages: `PagingLinksResponse.next` and `prev`; transactions: `PreconditionsTimeBoundsResponse.minTime` and `TransactionResponse.maxFee`, `feeCharged`, `feeMeta`, and `memo`. They were optional in 3.17.0. `if let`, `guard let`, `?.`, and `!` on these members fail to compile; remove them. Code that decodes JSON itself, such as a test with a hand-written fixture, gets a `DecodingError` when the JSON lacks a value Horizon always sends, for example `successful`. `TransactionResponse.memo` is `Memo.none` for a transaction without a memo, as in 3.17.0, because Horizon always sends `memo_type`.
- Breaking: code that reads `TrustlineEffectResponse.limit` gets an optional value, nil for trustline authorization effects, which carry no limit. In 3.17.0, such an effect did not decode.
- Breaking: code that reads `PreconditionsLedgerBoundsResponse.maxLedger` gets an optional value, nil when the ledger bounds have no maximum. In 3.17.0, a transaction with such ledger bounds did not decode.
- Breaking: code that reads `EndSponsoringFutureReservesOperationResponse.beginSponsor` gets an optional value, nil when Horizon omits it for a failed transaction. In 3.17.0, such an operation did not decode.
- Breaking: code that reads `ReserveResponse.asset` gets an optional value, nil when Horizon omits it for a failed deposit or withdrawal. In 3.17.0, such a deposit or withdrawal did not decode.
- Breaking: code that reads `ErrorResponse.detail` gets an optional value, nil when Horizon omits it, as for HTTP 406. For such a problem, the `horizonErrorResponse` of the `HorizonRequestError` case holds the decoded response, as in `.notAcceptable`. In 3.17.0, such a problem did not decode, and `horizonErrorResponse` was nil.
- Breaking: code that reads `LedgerResponse.failedTransactionCount` or `txSetOperationCount` gets an optional value, nil when Horizon has no stored count for the ledger. In 3.17.0, such a ledger did not decode.
- Breaking: code that reads `AccountFlagsUpdatedEffectResponse.authRequired`, `authRevocable`, or `authImmutable` gets an optional value, nil when Horizon omits the flag, as for a flag the operation leaves unchanged. With Horizon 30, `authRevocable` is nil, because Horizon 30 does not send `auth_revokable_flag`. In 3.17.0, a flag read as false when the response lacked its key `auth_required`, `auth_revocable`, or `auth_immutable`.
- `PageResponse.hasNextPage()` returns false for a page without records. The next link stays usable, so code that waits for new records calls `getNextPage()` without this check. `hasPreviousPage()` returns false when Horizon sends an empty previous link, as on trade aggregation pages. In 3.17.0, both methods returned true for every page Horizon sends.
- `TransactionResponse` decoding throws `HorizonRequestError.parsingResponseFailed` for a non-null `max_fee` or `fee_charged` that is neither a string nor an integer. It throws the same error for a `memo` string that the SDK cannot read as an `id`, `hash`, or `return` memo, such as an `id` memo that is not a number. In 3.17.0, `maxFee` or `feeCharged` was nil for such a fee, and `memo` was nil for an `id` memo that is not a number or a `hash` or `return` memo that is not base64.
- The JSON value type of the smart account clients is named `StellarJSONValue` and also holds the object form of `ErrorResponseExtras.error`. `OZJSONValue` remains as its alias, so code that uses it compiles unchanged.
- Breaking: among several context rules for one context, automatic resolution no longer picks a rule because it holds every selected signer. A sole rule for the context is selected whatever its signers. With several rules for the context, two tiers decide: first a rule whose signers are exactly the selected signers, then a rule without policies whose signers are all selected. When neither tier leaves exactly one rule, the call throws `SmartAccountValidationException.InvalidInput` with "Unable to resolve a unique context rule" and the IDs of the rules for the context. An account with a threshold rule that is signed by some of its signers, beside another rule for the same context, can be affected on `transfer`, `contractCall`, `executeAndSubmit`, `submit`, the multi-signer methods and the signer, policy and context rule methods. Pass the rule IDs through `resolveContextRuleIds`.
- Unit tests run in CI on Xcode 16.0, 26.6, and 27.2.
- `OZContextRuleType` conforms to `CustomStringConvertible` and prints as `Default`, `CallContract:<contract address>`, `CreateContract:<WASM hash in lowercase hex>` and `CreateContractExternalRef:<owner>:<tag>`. The context rule resolution errors name the context in this form.
- Breaking: a kit connects only to a smart account whose code is listed in `acceptedWasmHashes`. Every connect to an existing wallet reads the WASM hash the account runs, and so does every signing operation with an authorization entry of the smart account. The kit throws `SmartAccountWalletException.CodeNotAccepted` (code 2005) for a hash that is not listed and for an account without WASM code. A refused connect also removes the stored session of that wallet. A session restore does not throw in that case: it clears the stored session and continues as for a wallet that is not on-chain. An app whose wallets run other builds lists their hashes. `SmartAccountErrorCode` is an enum: an exhaustive `switch` over it needs the new case.
- Breaking: signing does not fall back to the legacy digest. A smart account whose instance entry the RPC does not return fails with `SmartAccountTransactionException.SigningFailed` before a signer is asked.
- Breaking: `OZSmartAccountConfig` requires a digest scheme for every hash in `acceptedWasmHashes`, `accountWasmHash` included, and throws `SmartAccountConfigurationException.InvalidConfig` that names a hash without one. Map an own build in `authDigestSchemes`.
- Breaking, only for callers who send a wallet-changing call through the low-level call methods `contractCall`, `submit` or their multi-signer forms: these methods, `transfer`, `multiSignerTransfer` and `fundWallet` refuse an authorization entry of the smart account that holds such a call, even nested, with `SmartAccountValidationException.InvalidInput` (code 7003) before a signer is asked. The refusal applies to entries with `address` or `addressV2` credentials. Send the call directly with `adminContractCall` or `multiSignerAdminContractCall`. Code that uses `OZSignerManager`, `OZPolicyManager`, `OZContextRuleManager`, `executeAndSubmit` or `multiSignerExecuteAndSubmit` is not affected by this refusal.
- `executeAndSubmit`, `multiSignerExecuteAndSubmit` and the submitting methods of `OZSignerManager`, `OZPolicyManager` and `OZContextRuleManager` check the simulated authorization entry of the smart account before signing. They refuse an entry that nests or repeats a wallet-changing call, or whose root wallet-changing call differs from the submitted call, with error code 7003.
- Breaking: the submitting methods of the smart account and `fundWallet` refuse an authorization entry with `address` or `addressV2` credentials whose credential address is neither an account nor a contract address, with `SmartAccountValidationException.InvalidInput` (code 7003). An entry of the smart account whose contract call targets such an address is refused too. The network accepts no other address type in these positions.
- Breaking: `createWallet` and `deployPendingCredential` called with `autoSubmit: false`, the default of `createWallet`, return the signed transaction, or the relayer payload for the shared default deployer or a `deployerSigner`, without connecting the kit to the new wallet. The kit keeps its previous connection and session. This affects code that submits the deployment itself and then calls `fundWallet` or `connectWallet()` without options, or waits for the `walletConnected` event. Once the network confirms the transaction, that code must call `connectWallet(options: OZConnectWalletOptions(credentialId: credentialId))` with the new wallet's credential ID. In 3.17.0, both methods connected the kit to the new wallet, emitted `walletConnected`, and saved its session before they built the transaction.
- Breaking: `credentialManager.getForConnectedWallet()` called after `createWallet` or `deployPendingCredential` with `autoSubmit: false` returns the stored credentials of the wallet the kit stays connected to, if any. Code that reads the new wallet's credential this way must call `credentialManager.getCredential(credentialId: credentialId)` instead. It must read the credential before it connects to the new wallet, because a successful connect removes the credential from storage. In 3.17.0, `getForConnectedWallet()` returned the new wallet's credential after these calls.
- `createWallet` and `deployPendingCredential` called with `autoSubmit: true`, the default of `deployPendingCredential`, connect the kit to the new wallet once the network confirms its creation. Only then do they emit `walletConnected` and save the session. When the call fails or is canceled before the confirmation, the kit keeps its previous connection and session. In 3.17.0, both methods connected the kit, emitted `walletConnected`, and saved the session before they built the transaction.
- Breaking: before they connect, `createWallet` and `deployPendingCredential` check the transaction that the network confirmed under the hash the relayer or the RPC returned. That transaction must contain the wallet creation the call built, exactly once. Otherwise the call marks the credential `.pending` with the hash in `deploymentTransactionHash` and throws `SmartAccountTransactionException.SubmissionFailed` (code 5003). This affects apps with their own relayer that returns the hash of the inner transaction for a fee bump. Such a relayer must return the hash of the fee bump transaction it submits. In 3.17.0, a successful transaction under the returned hash counted as the confirmation.
- `connectWallet` connects to the wallet of a stored credential whose deployment failed when that wallet exists on chain. As for a pending credential, the connect requires wallet code whose hash is in `acceptedWasmHashes`, or matches `accountWasmHash` when that list is omitted, and removes the stored credential. An app that retries a failed deployment with `deployPendingCredential(autoSubmit: false)` and submits the transaction itself connects this way after the confirmation. A connect through the passkey prompt or with a credential ID alone throws `SmartAccountWalletException.NotFound` when the wallet is not on chain. Its message suggests retrying the deployment or deleting the credential. In 3.17.0, these connects threw this exception for every failed credential.
- `createWallet` and `deployPendingCredential` throw `SmartAccountTransactionException.SubmissionFailed` (code 5003) when the deployer has no secret key and no `deployerSigner` is set, with either `autoSubmit` value: `createWallet` before the passkey prompt, `deployPendingCredential` before it builds the transaction and without changing the stored credential.
- Operations that need a connected wallet throw `SmartAccountWalletException.NotConnected` with the message "No wallet connected. Call connectWallet() first." In 3.17.0, the message read "No wallet connected. Call createWallet() or connectWallet() first."
- Breaking: `OZCredentialDeploymentStatus` has the cases `.deployed`, for a credential whose wallet this device verified, and `.occupied`, for a credential whose derived address holds a wallet that contradicts the accepted birth profile. `credentialManager.getPendingCredentials()` returns `.occupied` credentials with the `.pending` and `.failed` ones, and `saveCredential` throws `SmartAccountCredentialException.AlreadyExists` (code 3002) instead of replacing a `.deployed` record. An exhaustive `switch` over the enum needs the new cases. In 3.17.0, the enum had `.pending` and `.failed` only.
- Breaking: `SmartAccountErrorCode` has the cases `walletProvenanceUnverified` (2006), `walletOwnershipUnverified` (2007) and `walletIndexerBehind` (2008), raised as the new `SmartAccountWalletException.ProvenanceUnverified`, `OwnershipUnverified` and `IndexerBehind`. `ProvenanceUnverified.reason` (`SmartAccountWalletProvenanceReason`) names why a wallet's creation could not be verified. An exhaustive `switch` over `SmartAccountErrorCode` needs the new cases. In 3.17.0, these codes did not exist.
- Breaking: `getSession()` of `OZInMemoryStorageAdapter`, `OZKeychainStorageAdapter` and `OZUserDefaultsStorageAdapter` returns a stored session also when it has expired. A session restore through `connectWallet()` then clears it and emits `sessionExpired`. Code that calls `getSession()` itself must check `isExpired`. In 3.17.0, these adapters removed an expired session on read and returned nil, so `sessionExpired` was never emitted.
- Breaking: a custom `OZStorageAdapter` must persist every field of `OZStoredCredential`, the new `contextRuleId` and `birthWasmHash` included, and every `OZCredentialDeploymentStatus` value. An adapter that stores the record field by field must add the two fields. A downgrade to 3.17.0 cannot read a record with status `.deployed` or `.occupied`: its Keychain and UserDefaults adapters throw on reading that record and on every list read. In 3.17.0, the record had neither field.
- `OZSmartAccountConfig` throws `SmartAccountConfigurationException.InvalidConfig` at construction for `defaultPolicies` with more than five policies or a key that is not a contract (C...) address. In 3.17.0, `createWallet` and `deployPendingCredential` refused such policies when called.
- `OZSmartAccountConfig` throws `SmartAccountConfigurationException.InvalidConfig` at construction for an `indexerUrl` that does not use HTTPS, or `http://localhost` for development, or has no host. In 3.17.0, `OZSmartAccountKit.create` dropped such a URL and the kit ran without an indexer.
- `SmartAccountUtils.extractPublicKeyFromRegistration` accepts in `publicKey` a 65-byte uncompressed point or a P-256 SubjectPublicKeyInfo and refuses any other value. Without `publicKey`, it reads the COSE key of the attested credential data in `authenticatorData` or in the attestation object's `authData`, entry by entry. `saveCredential` and `createPendingCredential` refuse a public key that is not a 65-byte uncompressed point on the P-256 curve with `SmartAccountValidationException.InvalidInput` (code 7003). In 3.17.0, the function took the last 65 bytes of a longer key and searched the attestation object for a byte pattern, and the two methods checked only the key length.
- `SmartAccountUtils.normalizeSignature` and the passkey signing paths refuse a DER signature whose length uses the long form or whose `r` or `s` is negative or has a leading zero byte it does not need, with `SmartAccountValidationException.InvalidInput` (code 7003). In 3.17.0, leading zero bytes were removed without a check.
- `OZKeychainStorageAdapter` and `OZUserDefaultsStorageAdapter` throw `SmartAccountStorageException.ReadFailed` for a stored value they cannot read, in single and list reads: a Keychain item that is not UTF-8 data, a UserDefaults value that is not a string. In 3.17.0, such a value read as no record or no session.
- `clear()` of `OZKeychainStorageAdapter` and `OZUserDefaultsStorageAdapter` removes the stored credentials, the index and the session without reading them, so it also works on data the adapter cannot decode. `OZInMemoryStorageAdapter.clear()` also removes the stored session. In 3.17.0, the two persistent adapters failed to clear when the credential index could not be read, and the in-memory adapter kept the session.
- The methods of `OZCredentialManager` store and find a credential under the unpadded base64url form of its ID, so padded and standard-alphabet spellings name the same credential. A record stored under a padded ID is found and moves to the unpadded ID at its next write; when records exist under both, the `.deployed` one counts, otherwise the unpadded one. A credential ID that is not base64url throws `SmartAccountValidationException.InvalidInput` (code 7003). In 3.17.0, these methods used the ID as given.

### Fixed
- Smart account reads (token decimals, context rules) and relayer submissions that send `func` and `auth` run without the deployer account. They work where it does not exist, for example the shared default deployer on mainnet. A transaction sent through the RPC or as a signed envelope still needs a funded own `deployerKeypair`. In 3.17.0, each of these calls fetched the deployer account first and failed when it was missing.
- A transaction sent through the RPC or as a signed envelope with a `deployerKeypair` whose account does not exist throws `SmartAccountTransactionException.SubmissionFailed` (code 5003) after signing, with "Transaction submission failed: The fee-paying source account G... must exist on-chain to submit this transaction", followed by the remedy, and the underlying error as cause. In 3.17.0, it threw the same error before the passkey prompt, with "Failed to fetch account G...: could not find account".
- Smart account methods that sign with the connected passkey alone throw `SmartAccountValidationException.InvalidInput` (code 7003) with "The authorization entry is not for the connected smart account" when the simulation returns an authorization entry for another address. These are `transfer`, `contractCall`, `adminContractCall`, `executeAndSubmit`, `submit` and the submitting methods of `OZSignerManager`, `OZPolicyManager` and `OZContextRuleManager` without selected signers. They throw before the passkey signs and before the SDK submits the transaction. An entry with delegates for another address keeps its signing error (code 5002). In 3.17.0, these methods signed only the smart account's entry and left the other entry unsigned.
- Smart account error messages show `a secret seed (S...)` in place of a secret seed that was passed where an address, an account id, a contract id or a verifier address is expected. A value that starts with S or s and is no valid seed, such as a mistyped seed, is replaced as well. Every other value appears in the message as before.
- `connectWallet` keeps the stored session when the wallet lookup fails for network or HTTP reasons, for example when the app starts offline. It throws `SmartAccountTransactionException.SubmissionFailed` ("Contract lookup failed for …"), as `connectToContract` does, and the app can retry later. In 3.17.0, both methods threw `SmartAccountWalletException.NotFound` for such a lookup, and a session restore deleted the stored session. `NotFound` remains for a missing contract instance and, in `connectWallet`, for an invalid contract address; `connectToContract` reports an invalid address as `InvalidAddress`. The message for an invalid contract address no longer repeats a secret seed passed by mistake.
- Automatic context rule resolution prefers a rule for the invoked contract or the deployed code over a Default rule when both match the selected signers in the same tier, so the policies of the specific rule, such as a spending limit, are checked. The preference holds within a tier: when several specific rules tie in the first tier, the second tier can still select a Default rule.
- Automatic context rule resolution leaves out a context rule whose `validUntil` lies before the latest ledger, so a signature does not name a rule that has already expired. `listContextRules` returns expired rules as before. When every rule for a context is left out this way, the error names their IDs.
- `createWallet` and `deployPendingCredential` mark the credential failed and throw `SmartAccountTransactionException.SubmissionFailed` at once when the relayer or the RPC returns an empty transaction hash for the submission. In 3.17.0, the call polled the empty hash until it threw `SmartAccountTransactionException.Timeout`.
- `fundWallet`, and `createWallet` and `deployPendingCredential` with `autoFund: true`, send the funding transfer through the RPC also with a configured relayer, and the temporary account that Friendbot funds pays the fee. A relayer that sponsors only calls from smart account wallets refuses this transfer. `forceMethod: .relayer` still sends it through the relayer. In 3.17.0, funding went through a configured relayer, and such a relayer refused it, for example with "Token transfer source must be a contract".
- `fundWallet` throws `SmartAccountTransactionException.SubmissionFailed` (code 5003) with "Transaction submission failed: fundWallet only works on testnet" before any request when the kit's network is not testnet, futurenet included. `createWallet` and `deployPendingCredential` with `autoFund: true` return the created wallet with this error in `fundResult`. In 3.17.0, the call funded a temporary account through the testnet Friendbot on every network. It then threw `SmartAccountTransactionException.Timeout` after waiting 45 seconds for that account, which never appears on another network.
- A smart account call stops when the app cancels the Swift task that runs it. The async throwing methods of `OZSmartAccountKit`, its operations and managers, and `OZIndexerClient` throw `CancellationError` in place of a result. They check for cancellation before a passkey prompt, before they connect the kit, before they write or remove the session, and before they mark or delete a stored credential. A transaction that was already submitted stays submitted. In 3.17.0 a cancelled call could continue with these steps or return its result.
- `AccountFlagsUpdatedEffectResponse.authRequired` and `authRevocable` read Horizon's `auth_required_flag` and `auth_revokable_flag`. When the response lacks one of them, they read `auth_required` or `auth_revocable`, the keys that 3.17.0 read.
- `TransactionResponse.sourceAccountMuxed` and `sourceAccountMuxedId` read Horizon's `account_muxed` and `account_muxed_id`. When the response lacks one of them, they read `source_account_muxed` or `source_account_muxed_id`, the keys that 3.17.0 read.
- `AssetResponse.contractsAmount` reads Horizon's `contracts_amount`. When the response lacks it, it reads `contract_amount`, the key that 3.17.0 read.
- `LiquidityPoolDepostOperationResponse.reservesMax` reads Horizon's `reserves_max`. When the response lacks it, it reads `reserves_deposited`, the key that 3.17.0 read.

### Deprecated
- `AccountFlagsUpdatedEffectResponse.authImmutable`, because Horizon's account flags effect response does not expose the flag.

## [3.17.0] - 2026-11-26

Migration guide: [docs/migration/3.17.0.md](docs/migration/3.17.0.md)

### Added
- `FeeBumpTransaction(envelopeXdr:)` reads a fee bump envelope as a fee bump transaction. It keeps the decoded bytes and the outer signatures, so the hash and `encodedEnvelope()` match the input. A V0 or V1 envelope throws `StellarSDKError.invalidArgument`.
- `Transaction(sourceAccount:operations:memoXDR:preconditions:maxOperationFee:sorobanTransactionData:)` and `Transaction.setMemo(memoXDR:)` write a `MemoXDR` as it is. A memo taken from `transactionXDR.memo` of another transaction keeps bytes that are not valid UTF-8. `Transaction.memo` and `Memo(memoXDR:)` give display text, with U+FFFD replacement characters for such bytes.
- `TransactionResponse.memoBytes` holds the bytes of a text memo from Horizon's `memo_bytes`.
- `TxRepHelper.decodeMemoTextBytes(_:)` reads a TxRep memo text as bytes.
- `SACClient` opens a Stellar Asset Contract from an `Asset` or a contract id without an RPC request. It has typed `balance`, `transfer`, `transferAndSend`, `decimals`, `name`, and `symbol`, `toBaseUnits(_:)` for decimal amounts, and a read-only mode without a keypair.
- `Asset.contractId(network:)` derives the id of the asset's Stellar Asset Contract.
- `SACSpec` embeds the Stellar Asset Contract spec at upstream commit 4f08d14.
- `SorobanClient.forSpecEntries` builds a client from spec entries without an RPC request. With `readOnly: true`, carried in `AssembledTransactionOptions.readOnly`, its transactions simulate without loading the source account, allow authorization signing, and refuse envelope signing, submission, and restoration.

### Changed
- Breaking: `SorobanContractParserError` has the cases `malformedModule(offset:message:)` and `invalidSectionEntry(section:offset:message:)`, so a `switch` over it without `default` needs both.
- Breaking: `MemoXDR.text` carries `Data`, the bytes of the memo as the XDR holds them, so `case .text(let text)` binds `Data`. Read the text with `MemoXDR.textString`, which gives nil for bytes that are not valid UTF-8. `MemoXDR.text(_:)` with a `String` argument compiles unchanged and stores the UTF-8 bytes of the text.
- Breaking: `SCValXDR.string` carries `Data`, the bytes of the string as the XDR holds them, so `case .string(let value)` binds `Data`. Read the text with the `string` property, which gives nil for another arm and for bytes that are not valid UTF-8; `toNative()` gives the value itself for such bytes. `SCValXDR.string(_:)` with a `String` argument compiles unchanged and stores the UTF-8 bytes of the text.
- Breaking: `InvokeContractArgsXDR.functionName` carries `Data`, the bytes of the name as the XDR holds them. Read the name with `functionNameString`, which gives nil for bytes that are not valid UTF-8. `InvokeContractArgsXDR(contractAddress:functionName:args:)` with a `String` name compiles unchanged and stores the UTF-8 bytes of the name.
- Breaking: `TxRepHelper.formatAsset(_:)` throws, so callers add `try`. It fails with `TxRepError.invalidValue` for an asset code whose byte count is not the width of its type.
- `SorobanClient.forClientOptions` opens Stellar Asset Contracts with the embedded spec.
- The documentation and agent skill 1.13.0 cover the Stellar Asset Contract client and describe memo text, contract strings, and function names as the bytes the XDR holds. The skill's API reference lists the public API of 3.17.0.

### Fixed
- A transaction read from a V0 envelope with `Transaction(envelopeXdr:)` writes a V0 envelope from `encodedEnvelope()`. An unchanged transaction gives the bytes of the input. It writes a V1 envelope while it holds Soroban data or a `PRECOND_V2` precondition. The hash, `transactionXDR` and the inner transaction of a fee bump keep the V1 form. Before this change, such a transaction was written as a V1 envelope.
- Binary encoding fails with `StellarSDKError.invalidArgument` for a fixed-length value whose byte count differs from its XDR width, such as a 33-byte hash. This covers hashes, keys, signature hints, asset codes, and the ed25519 key of `MuxedAccountXDR`, `MuxedAccountMed25519XDR`, and `TransactionV0XDR`. The `xdrEncoded` property gives nil for such a value. The TxRep writers fail with `TxRepError.invalidValue` for the same values. Before this change, binary encoding wrote such a value, and its binary form decoded as different fields. TxRep wrote most of these values, for example a hash or an asset code, as text that its reader refused or read as another asset type. `WrappedData32(_:)` and the other fixed-width initializers still pad a shorter input.
- Binary XDR decoding throws `StellarSDKError.xdrDecodingError` and binary encoding throws `StellarSDKError.xdrEncodingError` for an array, string, or opaque field longer than its declared maximum, such as a transaction with 101 operations or a 29-byte `Memo.text`. The `xdrEncoded` property returns nil for such a value, and reading TxRep and XDR-JSON throws `TxRepError.invalidValue` and `XdrJsonError.invalidValue` respectively. Before this change, binary XDR decoding and encoding accepted such a value, and reading TxRep and XDR-JSON checked only some of the maxima.
- `TxRepHelper.parseTrustlineAsset` reads a pool share from 64 hex digits only. Before this change, it read `0x` followed by 62 hex digits as 31 bytes and padded them with a zero byte.
- `URIScheme.signAndSubmitTransaction` signs a fee bump envelope as a fee bump and submits it with its inner signatures. The confirmation closure receives the inner transaction. Before this change, it signed and submitted the inner transaction alone.
- `URIScheme.signAndSubmitTransaction` posts to a URL-encoded `callback`, the form `getSignTransactionURI` writes. Before this change, it sent such a request to Horizon.
- `URIScheme.signAndSubmitTransaction` submits to the Horizon of `network` when the URI has no callback, and fails for a custom network. Before this change, it always submitted to testnet.
- `URIScheme.signAndSubmitTransaction` finds `xdr` at any position in the query. Before this change, it failed unless `xdr` was the first parameter.
- `URIScheme.signAndSubmitTransaction` fails for a `callback` that is not a `url:` callback. Before this change, it submitted the transaction to Horizon.
- `URIScheme.signAndSubmitTransaction` fails when signing fails, for example with a `KeyPair` without a private key. Before this change, it submitted the transaction with a signature of 64 zero bytes.
- XDR decoding and encoding keep every byte of a text memo, so the transaction keeps its hash. This includes bytes that are not valid UTF-8 and a leading byte order mark. XDR-JSON and TxRep write and read these bytes as well. Before this change, decoding such a memo threw `XDRDecoder.Error.invalidUTF8`, and the decoder dropped a leading byte order mark, which changed the hash.
- The other XDR strings keep a leading byte order mark in XDR, and in XDR-JSON and TxRep as the escape `\xef\xbb\xbf`. Examples are an `SCVal` symbol, a contract spec doc, and a meta value. `executableTagString`, `tagString`, and the deprecated `executableTag` keep it as well. XDR-JSON input refuses a raw U+FEFF in a string, a key, or a number, as it refuses every raw character outside printable ASCII. Before this change, the SDK dropped a leading byte order mark from these strings, so a value or a transaction that held one got a different hash. The XDR-JSON parser also dropped a raw U+FEFF, so the value got other bytes.
- XDR decoding and encoding keep every byte of an `SCVal` string and of an invoked function name, so the transaction keeps its hash. This includes bytes that are not valid UTF-8 and a leading byte order mark. XDR-JSON and TxRep write and read these bytes as well. A transaction, a Horizon page, a getTransaction or getEvents result, and a ledger entry with such a value decode without an error. Before this change, decoding such a value threw `XDRDecoder.Error.invalidUTF8`: the Horizon page and `Transaction(envelopeXdr:)` failed, `getEvents` returned no events, and `GetTransactionResponse.transactionEnvelope` and `LedgerEntry.valueXdr` were nil. The decoder also dropped a leading byte order mark from both.
- SEP-7 `signAndSubmitTransaction(forURL:signerKeyPair:network:transactionConfirmation:)` reads a transaction whose text memo is not valid UTF-8, and a SEP-10 challenge with such a memo fails with `invalidMemoType`. `TransactionResponse` reads a text memo from `memo_bytes`. Before this change, these calls failed to decode the transaction, the challenge, or the Horizon response. A Horizon response also failed when the replacement characters made `memo` longer than 28 bytes.
- `Transaction(envelopeXdr:)` and `Transaction(xdr:)` keep the decoded transaction, so the hash, new signatures, `transactionXDR`, and `encodedEnvelope()` match the input. A V0 envelope is written back as V0 and keeps the V1 form in `transactionXDR` and in the hash, and a fee bump gives its inner transaction. A fee that is not a multiple of the operation count, such as 301 for two operations, and a `SetOptions` signer weight greater than 255 keep their values. Before this change, the import divided the fee by the operation count and multiplied it again. It also wrote the signer weight as its low byte, so the hash and new signatures changed.
- `Transaction(envelopeXdr:)` keeps a `PRECOND_V2` precondition as V2 when its fields other than the time bounds have their default values, also for the inner transaction of a fee bump. Before this change, it wrote such a precondition back as `PRECOND_TIME` or `PRECOND_NONE`, so the transaction had a different hash.
- Reading a transaction from XDR keeps its Soroban data, both with `Transaction(xdr:)` and for the inner transaction of a fee bump with `Transaction(envelopeXdr:)`; `TransactionEnvelopeXDR.sorobanTransactionData` returns the inner transaction's data for a fee bump. Before this change, the Soroban data was lost, so the transaction had a different hash and its signatures did not match.
- Hashing and signing a V0 transaction envelope from XDR use its fee as written, in `TransactionV0XDR.hash(network:)`, `TransactionEnvelopeXDR.txHash(network:)` and the SEP-10 challenge check. Before this change, the hash multiplied the fee by the number of operations, so a V0 envelope with more than one operation got a wrong hash and an invalid signature. A fee times operation count beyond the `UInt32` range stopped the app.
- Parsing contract byte code reads the spec, environment meta and meta sections by their wasm section bounds. `SorobanContractParser.parseContractByteCode(byteCode:)` throws `SorobanContractParserError` with the byte offset for an entry that does not decode, an unknown entry kind or a malformed section. Entries from every `contractmetav0` section are read, in module order. Before this change, parsing stopped at the first entry it could not decode and returned the entries before it without an error.
- Deploying a contract whose code cannot be parsed fails before the transaction is submitted, with the `SorobanContractParserError`: `SorobanClient.deploy(deployRequest:)` and `SorobanClient.deployFromExternalRef(deployRequest:)`. This applies when the RPC returns the code entry before the deployment. When it does not, the contract is deployed, and the error is thrown when the contract is loaded by its id. Before this change, the contract was deployed and the call then threw.
- Reading a transaction from TxRep with `TxRep.fromTxRep(txRep:)` keeps its fee as written for every operation count. This covers V1 and V0 envelopes and the inner transaction of a fee bump. Before this change, the import rounded the fee down to a multiple of the operation count and set it to 0 for a transaction without operations, so the envelope bytes and the hash changed.
- Reading XDR throws `StellarSDKError.xdrDecodingError` for a string or variable-length opaque value whose padding bytes are not zero. The message names the byte and its offset. This covers every XDR type with such a field, such as the text memo of a transaction. Before this change, such a value decoded, so two different byte strings decoded to the same value, and encoding it again wrote zero padding.
- Reading XDR throws `XDRDecoder.Error.boolOutOfRange` for an optional value whose presence flag is not 0 or 1, and input with flags of 0 or 1 decodes as before. Before this change, such a value could decode, and encoding it again wrote the flag as 1, so the encoded bytes differed from the input.
- `Transaction(envelopeXdr:)`, `Transaction(xdr:)`, and `FeeBumpTransaction(envelopeXdr:)` read an inflation operation as the new `InflationOperation`, which writes it back as read. Before this change, `Operation.fromXDR(operationXDR:)` threw `StellarSDKError.invalidArgument` for the operation, so a transaction that held one could not be read into a `Transaction` object.

## [3.16.0] - 2026-11-16

Migration guide: [docs/migration/3.16.0.md](docs/migration/3.16.0.md)

### Added
- Smart accounts on OpenZeppelin stellar-accounts 0.8. Before it asks the first signer of an operation, the kit reads the WASM hash the wallet runs, with one `getLedgerEntries` request that also sets the signature expiration in place of `getLatestLedger`. It signs the 0.8 digest, `sha256` of the `AuthDigestPreimage` XDR that binds the account address, for the 0.8.0 build `c514d35e...` and for every hash that `OZSmartAccountConfig.authDigestSchemes` maps to `OZAuthDigestScheme.preimageV1`; the map can also map `c514d35e...` to `OZAuthDigestScheme.legacyConcat`. Every other wallet signs the 0.7 digest as before. On 0.8 wallets a Delegated signer authorizes the preimage. Map each own build that implements `preimageV1`: without the entry the contract rejects the authorization after the signers have signed, and nothing executes.
- `OZSmartAccountAuth.computeEntryAuthDigest` returns the signature payload, the digest and the delegated `__check_auth` arguments of an auth entry for an `OZAuthDigestScheme`, as `OZEntryAuthDigest`.
- `OZBuilders.createCreateContractExternalRefContextType(owner:tag:)` builds a rule for contracts deployed from an executable reference (CAP-0085).
- Automatic context rule resolution matches a contract deploy from an executable reference to a `CreateContractExternalRef` rule with the same owner and tag, or to a Default rule. A Stellar Asset Contract deploy still throws `SmartAccountValidationException.InvalidInput`.
- `OZContractErrorCodes` decodes 3017 `DelegatedSignerIsContextContract` and 3018 `SelfDelegatedSigner`.

### Changed
- Breaking: `OZContextRuleType` has the case `createContractExternalRef(owner:tag:)`. `listContextRules` returns such rules, where it threw "Unknown context_type discriminant", and the kit signs for wallets that hold one. A `switch` over `OZContextRuleType` without a `default` needs a case for it.
- Breaking: `OZSignerManager.addDelegated` and `OZContextRuleManager.addContextRule` refuse a Delegated signer with a contract (`C...`) address, the wallet included, because a contract delegate can let anyone authorize the account (GHSA-jpg9-m7w4-c7wc). `OZTransactionOperations.submit` and `OZMultiSignerManager.submitWithMultipleSigners` refuse the same signers, and a muxed contract address (`W...`) as a Delegated address or an External verifier, in `add_signer`, `batch_add_signer` and `add_context_rule` calls on the wallet before they ask any signer. Contract delegates already on a wallet are read as before; to close the gap, remove such a signer, or upgrade the wallet and every smart account it delegates to.
- The SEP-51 compatibility matrix targets SEP-51 2.1.0, which adds the `W` strkey of muxed contract addresses.
- The documentation and agent skill 1.12.0 cover stellar-accounts 0.8 and correct the smart account examples. The skill's API reference lists the public API of 3.16.0.

### Deprecated
- `OZSmartAccountAuth.buildAuthDigest` computes the 0.7 digest only; use `computeEntryAuthDigest` with the wallet's scheme.

### Security
- `addDelegated`, `addContextRule` and the signing pipelines refuse the shared default deployer as a Delegated signer. Its secret derives from a public string, so anyone could authorize the account through it.

## [3.15.0] - 2026-11-14

### Added
- `LedgerEntry.ledgerKeyXdr` returns the entry key of a `getLedgerEntries` response decoded as a `LedgerKeyXDR`.
- `ReportedContractError` and `SimulateTransactionResponse.reportedContractError()` return the contract error code a failed simulation reports. The code comes from the host error `Error(Contract, #N)`, or from the earliest diagnostic error event of a failed call, with the emitting contract, when the host error masks it as `Error(Context, ...)` or `Error(Auth, ...)`.
- `AssembledTransactionError.reportedContractError` reads that code back from a `.simulationFailed` message.
- `SmartAccountTransactionException.SimulationFailed.diagnosticEventsXdr` and `reportedContractError` hold the base64 diagnostic events and the reported contract error of a failed simulation response, with a matching initializer and `simulationFailed(reason:diagnosticEventsXdr:reportedContractError:cause:)` factory.
- `OZContractErrorCodes.decodeFromSimulationFailure(_:)` decodes the reported contract error of a smart account simulation failure.

### Changed
- The documentation and agent skill 1.11.0 describe the contract error a failed simulation reports: the typed value on `AssembledTransactionError` and the smart account `SimulationFailed`, the message suffix of a masked host error, and `decodeFromSimulationFailure(_:)`. The skill also names every integer input of `ContractSpec` for u32, i32, u64, i64, timepoint, and duration. Its API reference lists the public API of 3.15.0.

### Deprecated
- `LedgerEntry.keyXdrValue`, which decodes the ledger key as an `SCValXDR`; use `ledgerKeyXdr`.

### Fixed
- A failed simulation whose host error masks the contract error as `Error(Context, InvalidAction)` (a failing constructor) or `Error(Auth, InvalidAction)` (a failing `__check_auth`), the form stellar-rpc 30.0.1 returns, names the code: the `AssembledTransactionError.simulationFailed` and smart account `SimulationFailed` messages end with " (contract error in diagnostic events: Error(Contract, #N), contract C...)" when a diagnostic event reports it, so `OZContractErrorCodes.decodeFromMessage` finds the code.
- `AssembledTransaction.send` and `signAndSend` end status polling when `timeoutInSeconds` has elapsed, including the time of each status request, and cancel a status request that outlasts the remaining time; a last status request at the deadline can take three seconds. They retry failed status requests and RPC error responses and name the last one in `AssembledTransactionError.pollInterrupted`.
- `ContractSpec.nativeToXdrSCVal` converts timepoint and duration arguments and takes an `Int`, `UInt`, `Int64`, `UInt64`, `Int32`, `UInt32` or decimal `String` for u32, i32, u64, i64, timepoint and duration, so the values the `SCValXDR` helpers return convert back; a value outside the type throws `ContractSpecError.invalidType` naming the value and the type.
- `ContractSpec.nativeToXdrSCVal` and `funcArgsToXdrSCValues` convert a struct, union or enum value when an earlier function, event or error enum has the same name, instead of throwing `ContractSpecError.invalidType` "Failed to parse udt <name>".
- A successful automatic restore no longer ends with `AssembledTransactionError.automaticRestoreFailed`: `simulate` rebuilds the transaction on the current sequence number of its source account, keeps its operations, preconditions and inclusion fee in every restore, simulates it again and leaves it ready to sign and send.
- `TransactionsService.postTransaction` and `postTransactionAsync` run the SEP-29 memo-required check on an envelope string with line breaks (`\r`, `\n`) and post the string as passed.

### Security
- The Horizon request and stream methods refuse an account id, signer, sponsor, issuer, liquidity pool id or transaction hash argument that starts with `S` or `s`, as a secret seed does, before the request is built, with a `HorizonRequestError.badRequest` that names the kind of value, never the value.
- Error messages for an invalid address, id, number, union case or `TxRepHelper` parser input, an unknown contract method or type and a duplicate map key name an input that may be a secret seed by its kind and never show it; `TxRepError.invalidValue(key:)`, `ContractSpecError.functionNotFound(name:)` and `ContractSpecError.entryNotFound(name:)` hold the kind instead of the seed.

## [3.14.0] - 2026-10-25

### Added
- `ContractCreditedEffectResponse` carries `contractMuxed` and `contractMuxedId` when Horizon reports a transfer or mint to a muxed contract address.

### Changed
- The deprecation message of `EventInfo.inSuccessfulContractCall` names the Stellar RPC 30 omission and the fallback to older servers.
- `InvokeHostFunctionOperation.forInvokingContract`, and with it `AssembledTransaction.build` and `SorobanClient.buildInvokeMethodTx`, rejects a contract id that is neither a `C...` strkey nor the 64 character hex id before any decoding, throwing `StellarSDKError.invalidArgument` with "The contract to invoke must be a contract (C...) address, got a muxed contract (W...) address: <address>; use its base contract (C...) address" for a `W...` and a text naming the kind given for any other address; a mistyped `C...` strkey throws `StellarSDKError.invalidArgument` instead of `KeyUtilsError`; `AssembledTransaction.buildWithOp` refuses an operation whose invoke target is not a contract with the same text before the source account is fetched.
- `SorobanServer.getContractCodeForContractId`, `SorobanServer.getContractInfoForContractId` and `SorobanClient.forClientOptions` fail before any request for such a contract id, with `SorobanRpcRequestError.requestFailed` and the same text opening with "The contract to load".
- `SorobanServer.getContractData` fails before the request with "The contract data owner must be a contract (C...) address" and the kind given for such an owner, and with "Contract data keys cannot contain muxed account (M...) or muxed contract (W...) addresses" for a key that is or holds a muxed address in a vector or map at any depth.
- The documentation and agent skill 1.10.0 describe where the SDK refuses a muxed contract address (`W...`), the exact byte count of a `bytesN` contract value, the SEP-5 account index range, and the stellar.toml load limits. The skill also states the `ContractSpec` integer ranges, the Horizon stream reconnect delays, and the TxRep number and array limits. Its RPC field lists name the `getEvents` indexes and the ledger entry extension, and its API reference lists the public API of 3.14.0.
- The Horizon compatibility matrix targets Horizon v30.0.0 and the Soroban RPC compatibility matrix targets stellar-rpc v30.0.0, both at unchanged coverage; the 23 compatibility matrices are regenerated for 3.14.0.

### Fixed
- `ContractSpec` throws `ContractSpecError.invalidType` with the value and target type for integers outside the u32, i32 or enum range.
- `ContractSpec` throws `ContractSpecError.invalidType` for a `bytesN` value whose byte count (UTF-8 for a `String`, or `Data`) differs from the declared length, naming both lengths.
- `Transaction(xdr:)` and `Transaction(envelopeXdr:)` throw `StellarSDKError.xdrDecodingError` when the decoded transaction holds a payment, path payment, offer, clawback or set trustline flags operation whose asset code is empty, too short for its type or not UTF-8; SEP-7 signing of such an envelope returns a failure, and `postTransaction` and `postTransactionAsync` submit it without the SEP-29 memo check.
- `Transaction(xdr:)` and `Transaction(envelopeXdr:)` throw `StellarSDKError.invalidArgument` for the sequence number `Int64.min`.
- `WalletUtils.createKeyPair` throws `StellarSDKError.invalidArgument` for an index outside 0 to 2147483647, the hardened BIP-32 range.
- `StellarToml.from(domain:secure:)`, `StellarToml.currencyFrom(url:)` and the `forDomain` functions of `KycService`, `InteractiveService`, `TransferServerService` and `RegulatedAssetsService` load stellar.toml asynchronously and return `.invalidToml` after 30 seconds, for an HTTP status outside 200 to 299, for a file larger than 100 KB (102,400 bytes, the SEP-1 limit) and for a file that is not UTF-8.
- `Federation` lookups fail with `FederationError.horizonError` for a response larger than 100 KB (102,400 bytes) and cancel the transfer at the first byte beyond that limit.
- `EventSource` delivers a streamed record whose data contains the text `retry:` or that holds a comment line; it reads the stream line by line as the SSE specification says, so only a `retry` field line sets the reconnect delay, and a record cut off by the end of a connection is discarded, its `id` included.
- `EventSource` treats a record without an `event` field, with an empty one and with `event: message` alike, as the SSE specification says: each reaches `onMessage` and a listener registered for `message`.
- A closed `EventSource` stays closed when `close()` is called while a reconnect is scheduled.
- `EventSource` applies the reconnect delay that Horizon sends with its `open` and `close` events. A stream reconnects 10 milliseconds after Horizon ends a page of records and waits at least 1 second after a failed connection, whatever `retry` value the server sent last. Both delays were 3 seconds.
- `EventInfo` decodes `operationIndex` and `transactionIndex` from `getEvents` responses, so `opIndex` and `txIndex` carry the indexes the server sends.
- `TxRep.fromTxRep(txRep:)` throws `TxRepError.invalidValue` for an array length that is negative or exceeds the XDR maximum, a UInt32 value above 4294967295, an Int32 hexadecimal value out of range and a doubled minus sign. An array of integers whose length exceeds the number of distinct keys in the TxRep gets the same error. `TxRepHelper.parseInt` throws it for the hexadecimal and the sign case, `TxRepHelper.parseInt64` for a doubled minus sign.
- `LedgerEntry.ext` decodes the base64 entry extension from the RPC response's `extXdr` key.

## [3.13.0] - 2026-10-16

Migration guide: [docs/migration/3.13.0.md](docs/migration/3.13.0.md)

### Added
- Muxed contract addresses (`W...`, CAP-0084).
  `Data.encodeMuxedContractId()` encodes the SEP-0023 payload: the 32-byte contract id followed by
  the 8-byte big-endian id. `String.decodeMuxedContractId()` and `String.isValidMuxedContractId()`
  decode and validate it. `SCAddressXDR` gains `init(muxedContractId:)` and `init(contractId:id:)`;
  `toStrKey()` and `SCValXDR.toNative()` render the new arm as `W...`. `MuxedContractXDR` gains
  `init(muxedContractId:)` and `toStrKey()`. `MuxedContract` exposes `contractId`, optional `UInt64`
  `id`, and `address`, which is `W...` with an id and `C...` without. Its `init(contractId:id:)`
  takes a `C...` strkey and an id; `init(address:)`, `init(scAddress:)`, and `toSCAddress()` convert
  between strkeys and XDR. TxRep represents `MuxedContractXDR` as one `W...` line.
  `StellarProtocolConstants` gains `STRKEY_ENCODED_LENGTH_MUXED_CONTRACT` (69),
  `STRKEY_DECODED_SIZE_MUXED_CONTRACT` (40), and `STRKEY_PREFIX_MUXED_CONTRACT` ("W").
- The [SEP-23 compatibility matrix](compatibility/sep/SEP-0023_COMPATIBILITY_MATRIX.md) documents
  strkey format support and specification test vectors.
- The [SEP-29 compatibility matrix](compatibility/sep/SEP-0029_COMPATIBILITY_MATRIX.md) documents
  account memo requirement support.

### Changed
- Breaking: `AssetCode12XDRJsonCodec` rejects an XDR-JSON string that unescapes to fewer than five
  bytes, as the reference implementation does since 30.0.0, and so do the asset types that carry a
  twelve-byte code (`Alpha12XDR` inside `AssetXDR`, `ChangeTrustAssetXDR` and `TrustlineAssetXDR`);
  a short code is written with escaped NUL bytes, `"ABC\\0\\0"` for a three-character code. Before
  this change, `"ABC"` was accepted and produced an asset code that the network rejects as invalid.
- Breaking: `ContractSpec.nativeToXdrSCVal(val:ty:)` and `funcArgsToXdrSCValues(name:args:)` accept
  `G...` or `C...` strkeys or account or contract `SCAddressXDR` values for an `Address` parameter.
  A `MuxedAddress` parameter also accepts `M...` and `W...` strkeys or the corresponding
  `SCAddressXDR` values. Callers passing a muxed address to an `Address` parameter must use its
  underlying account or contract address, or a contract function with a `MuxedAddress` parameter.
  Claimable balance and liquidity pool addresses, malformed strings, addresses that cannot encode,
  and other value types throw `ContractSpecError.invalidType` naming the parameter type and the
  value or its type. Prebuilt `SCValXDR` values pass through; `nil` is accepted only for void or
  optional types. Before this change, an `Address` parameter also accepted an `M...` strkey and a
  64-character hex id beginning with uppercase `C`, and a `MuxedAddress` parameter threw for every
  string. A malformed string for an `Address` parameter threw `StellarSDKError`, `KeyUtilsError`,
  or `Ed25519Error`, depending on its prefix.
- Breaking: XDR definitions support CAP-0084 muxed contract addresses and CAP-0087 ML-DSA cost
  types. Add the new cases to exhaustive switches over `SCAddressType`, `SCAddressXDR`, and
  `ContractCostType`. `SCAddressType.muxedContract` has value 5; `SCAddressXDR.muxedContract`
  carries `MuxedContractXDR`, whose initializer takes `id`, then `contractId`. `ContractCostType`
  gains nine cases from `mlDsa44DecodeVerifyingKey` (86) through `verifyMlDsa87Sig` (94). XDR-JSON
  renders a muxed contract as its `W...` strkey and adds the enum names `muxed_contract` and
  `ml_dsa44_decode_verifying_key` through `verify_ml_dsa87_sig`. Before this change, decoding
  address type 5 or a cost type from 86 to 94 threw for an unknown value.
- Breaking: `SorobanAuthorizationEntryXDR.sign` rejects a muxed account (`M...`) or muxed contract
  (`W...`) credential address or `forAddress` target with `StellarSDKError.invalidArgument`;
  `withDelegates` also rejects such credentials and delegates. Use the underlying `G...` or `C...`
  address for authorization. `AssembledTransaction.signAuthEntries` and
  `WebAuthForContracts.signAuthorizationEntries` reject muxed credential addresses before writing
  any expiration or invoking a signing callback. Before this change, muxed targets and delegates
  failed with another message, entry-level `sign` and `withDelegates` accepted muxed account
  credentials, and the list signing APIs could leave unmatched entries unsigned.
- Breaking: OpenZeppelin smart-account signing rejects muxed account (`M...`) and muxed contract
  (`W...`) addresses. Pass the underlying `G...` or `C...` address to
  `OZExternalSignerManager.signAuthEntry` and
  `OZSmartAccountAuth.buildSourceAccountAuthPayloadHash`; `OZSmartAccountAuth.buildAuthPayloadHash`
  rejects an entry whose credential address is muxed. Rejection uses
  `SmartAccountTransactionException.SigningFailed`. `OZMultiSignerManager` rejects muxed wallet
  addresses in `selectedSigners` with `SmartAccountValidationException.InvalidInput` before checking
  signer availability. Before this change, the payload builders hashed muxed account credentials,
  while `OZExternalSignerManager.signAuthEntry` threw `SmartAccountSignerException.NotFound` unless
  a wallet adapter claimed the address.
- Breaking: XDR definitions support millisecond ledger close times (CAP-0088). Add cases for
  `StellarValueTypeXDR.signedMs` (3) and `emptyTxSetMs` (4), and for
  `StellarValueXDRExtXDR.signedMsValue` and `proposedMsValue`, to exhaustive switches over these
  enums. The arms carry `StellarValueXDRSignedMsValueXDR` and `StellarValueXDRProposedMsValueXDR`,
  respectively, with `closeTimeMs` as `UInt64`. `TimePointMsXDR` aliases `UInt64`. XDR-JSON uses
  `signed_ms`, `empty_tx_set_ms`, and `close_time_ms`; existing values and JSON keys retain their
  meaning. Before this change, decoding value type 3 or 4 or one of the new extension arms threw for
  an unknown discriminant.
- The Horizon compatibility matrix targets Horizon v29.0.0 and the Soroban RPC matrix targets
  stellar-rpc v29.0.1; both retain their reported coverage.
- The [SEP guide index](docs/sep/README.md) and [contract parser
  guide](docs/soroban.md#contract-parser) document SEP-46 metadata, SEP-47 interface discovery, and
  SEP-48 interface specifications. The parser example shows the declared SEP numbers in
  `SorobanContractInfo.supportedSeps`. The agent skill documents the same three SEPs.
- The documentation and agent skill 1.9.0 cover muxed contract addresses (`W...`), the
  `ContractSpec` address rules, and the refusal of muxed addresses in Soroban authorization. They
  state the unsigned placeholder rule, the expiration rule of `signAuthEntries`, the host key order
  of map arguments, the issuer order of liquidity pool assets, the five-byte floor of twelve-byte
  XDR-JSON asset codes, and the top-level `diagnosticEventsXdr` field. The [delegated
  authorization example](docs/soroban.md#delegated-authorization) runs as printed, and the
  [documentation index](docs/README.md) lists the migration guides.
- The repository documents its build, test, generation and contribution rules in `AGENTS.md` and
  `CONTRIBUTING.md`; CI checks the repository paths and globs that `AGENTS.md` names.

### Deprecated
- `TransactionEvents.diagnosticEventsXdr` is deprecated because stellar-rpc supplies diagnostic
  events at the transaction's top level. Read `GetTransactionResponse.diagnosticEventsXdr` for a
  single transaction or `TransactionInfo.diagnosticEventsXdr` for a transaction list. The deprecated
  property continues decoding the nested field in older response data.

### Fixed
- Breaking: `AssembledTransaction.signAuthEntries` and `SorobanAuthorizationEntryXDR.sign` keep
  `signatureExpirationLedger` when any top-level or delegate node already carries a signature, so
  earlier signatures stay valid when another signer signs the entry. Callers must omit an explicit
  expiration or pass the stored value; a conflicting `validUntilLedgerSeq` or
  `signatureExpirationLedger` throws `StellarSDKError.invalidArgument` naming both values.
  `signAuthEntries` fetches the latest ledger at most once, only for unsigned entries that need the
  default of the latest ledger plus 100. The transaction's auth entries are replaced only after
  every matching entry signs successfully, so a failure leaves them unchanged. Before this change,
  `signAuthEntries` passed a fresh expiration ledger on every call. A second signer whose call
  computed a later default or passed another explicit value therefore signed a different payload
  than the first, and the host rejected the entry. A signature value of void or an empty vector
  counts as unsigned; `SorobanAuthorizationEntryXDR.carriesSignature(_:)` exposes the check.
- Breaking: `ContractSpec` builds maps and map-encoded structs in the Soroban host's key order.
  Callers must supply distinct keys; keys equal in host order throw
  `StellarSDKError.invalidArgument` naming the duplicate key. The public `compareScValHostOrder`
  comparator covers every value type, including signed integer and nonce ordering, and
  `SCValXDR.sortedMap(_:)` sorts and validates caller-supplied entries. Decoding preserves the wire
  order. Before this change, `ContractSpec` emitted the entries in insertion order, and the host
  rejected an argument whose keys were out of order.
- Breaking: `ChangeTrustAsset` validates credit assets of the same type and code by the issuers' raw
  32-byte public keys, as stellar-core does. Strkey text orders some issuer pairs differently.
  Construction and `ChangeTrustAsset.fromXDR(assetXDR:)` accept the correct order and reject the
  reversed pair with `StellarSDKError.invalidArgument` naming both assets. Before this change, the
  SDK used that text order, so for such a pair it rejected the order stellar-core accepts and
  accepted the reversed one.
- Breaking: `AssembledTransaction.sign` stops on every unsigned account that
  `needsNonInvokerSigningBy` reports, at the top level of an entry and in its delegate nodes at any
  depth. It never stops on a contract address, because the contract's `__check_auth` decides which
  signatures it needs. Before this change, `sign` treated an unsigned account at the top level of a
  `SOROBAN_CREDENTIALS_ADDRESS_WITH_DELEGATES` entry as satisfied when every delegate node carried a
  signature. It skipped every other unsigned entry of that account as well, and the host rejected
  the envelope, because an account authenticates with its own signatures (CAP-71). It also stopped
  on every unsigned contract address.
- `GetTransactionResponse` decodes the top-level `diagnosticEventsXdr` list returned by
  `SorobanServer.getTransaction(transactionHash:)`. Before this change, events that stellar-rpc
  supplied outside the nested events object went unread. The documentation of
  `GetTransactionResponse.latestLedgerCloseTime` describes the latest ledger's close time.
