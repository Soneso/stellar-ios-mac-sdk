# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- `PutCustomerInfoRequest.organizationFinancialAccountFields`, and `kycOrganizationFinancialAccountFields` of `Sep24DepositRequest` and `Sep24WithdrawRequest`, send the bank account of an organization under the names of SEP-9, such as `organization.bank_name`.
- The page of trades from `getLiquidityPoolTrades` has `getNextPage()`, `getPreviousPage()`, `hasNextPage()` and `hasPreviousPage()`, like the other lists of Horizon.
- `Sep24Transaction` has `feeDetails` with the total fee, its asset and the single fees, for anchors that send `fee_details`. SEP-24 deprecates `amount_fee` in favor of this field. `amountFee` and `amountFeeAsset` stay as they are.
- `fundingMethod` in `DepositRequest`, `DepositExchangeRequest`, `WithdrawRequest` and `WithdrawExchangeRequest` names the method of a SEP-6 deposit or withdrawal, such as SEPA or SWIFT. In SEP-6, this parameter replaces `type`. The methods of an anchor are in `fundingMethods` of each asset in the `/info` response. Requests that do not set it stay the same.

### Changed
- Breaking: `AnchorTransactionStatus` (SEP-6) has the new case `onHold` for a transaction that the anchor holds for additional checks. A `switch` over the status without `default` must handle it. In 3.19.0, `getTransaction` and `getTransactions` failed with `.parsingResponseFailed` when the anchor sent this status.
- The message of `HorizonRequestError.requestFailed` and `SorobanRpcRequestError.requestFailed` names the HTTP status when the answer of the server is not JSON, for example when a proxy answers with 502 and an HTML page. The text of the server follows if it sent one. In 3.19.0, the message was that text alone, and empty if the server sent none.

### Fixed
- A SEP-45 login with `WebAuthForContracts.jwtToken` says so when it has no RPC URL to read the latest ledger from. The error is `.parsingError`, and its message names `sorobanRpcUrl` and `signatureExpirationLedger`. Only testnet has a default URL. In 3.19.0, the default for every other network was `https://soroban.stellar.org`, a website, and the login failed without naming the cause.
- `SorobanServer.getLedgers` returns the next page when you pass the cursor of the previous response. `startLedger` can be left out then, and it is not sent together with a cursor. In 3.19.0, every request with a cursor failed, because the SDK sent both and the RPC server refuses that.
- `createTestAccount` and `createFutureNetTestAccount` return `.failure` with Friendbot's reason when Friendbot refuses to fund the account. This includes an account that still holds its starting balance, which gives `.badRequest`. In 3.19.0, a refusal returned `.success` with Friendbot's error document.
- If you call `simulate()` on a contract call that the SDK has already simulated, the fee is the one from `MethodOptions` plus the resource fee of the new simulation. In 3.19.0, the new resource fee was added to the previous one, so the transaction offered a higher fee than it needed.
- The transaction that restores archived state, with `restore: true` or `restoreFootprint`, offers the fee from `MethodOptions` plus its resource fee. In 3.19.0, it offered a second resource fee in place of the fee from `MethodOptions`.
- A SEP-45 login that the server refuses with HTTP 400 gives the server's error text: `.challengeRequestError` when it refuses the challenge request, `.submitChallengeError` when it refuses the signed challenge. In 3.19.0, the first was a `.requestError`, and the second held the raw JSON of the answer.
- `WebAuthForContracts.jwtToken` with `signers: []`, the login of a contract account that needs no signature, sets the expiration ledger itself when the server leaves it at 0. Outside testnet, set `sorobanRpcUrl` or pass `signatureExpirationLedger` for this case. In 3.19.0, the login failed at the server when that ledger was 0 and you did not pass `signatureExpirationLedger`.
- SEP-6 transactions without `started_at` can be read, and `startedAt` is nil then. In 3.19.0, `getTransaction` and `getTransactions` failed with `.parsingResponseFailed`.
- `TransferServerService.patchTransaction`, the SEP-6 update for anchors that still use the deprecated `fields` of `/info`, sends its request to `/transactions/:id`, with the content type you pass. In 3.19.0, it used `/transaction/:id`, which SEP-6 does not define, and left out the content type.
- `URIScheme.getPayOperationURI` also takes the memo type as SEP-7 names it: `"MEMO_TEXT"`, `"MEMO_ID"`, `"MEMO_HASH"` or `"MEMO_RETURN"`. The source comment of 3.19.0 listed these names, but a link created with one of them, or with `nil`, had no memo. Links created with `MemoTypeAsString.TEXT` or `.ID`, or without `memoType`, had it.
- `URIScheme.getPayOperationURI` takes a hash for `MemoTypeAsString.HASH` and `.RETURN` as base64 text, for example `hash.base64EncodedString()`. In 3.19.0, the SDK encoded this text a second time, and a wallet got 44 bytes instead of the 32 bytes of the hash.
- `URIScheme.getPayOperationURI` and `getSignTransactionURI` take a `message` of up to 300 characters. In 3.19.0, a link with a message of exactly 300 characters did not carry it.
- `WebAuthenticator.jwtToken` logs in at the domain you passed to `from(domain:network:)`, also when the server serves several domains. In 3.19.0, the request named this domain only if you passed it a second time, as `homeDomain`. Without it, such a server could answer for another domain, and the login failed with the validation error `.invalidHomeDomain`.
- `WebAuthenticator.jwtToken` fails with `.signingError` when one of the `signers` has no private key, and `signTransaction` returns `nil` for such a key pair. In 3.19.0, both added an invalid signature for it, and the server refused the login.
- `WebAuthenticator.from(domain:network:)` gives `.invalidDomain` for an unusable domain name and `.invalidToml` for a `stellar.toml` that it cannot load or parse, also when the domain is unreachable. In 3.19.0, the two errors were swapped.
- Horizon streams report each failed connection with one `.error` and then reconnect. An error status gives its `HorizonRequestError` case, such as `.rateLimitExceeded` or `.notFound`. A server that cannot be reached, a broken connection, and an error with which Horizon stops an open stream give `.errorOnStreamReceive` with the reason. In 3.19.0, a status such as 429 or 503 arrived as `.open`, 404 as `.errorOnStreamReceive`, and the other failures were not reported.
- `EventSource` calls `onError` for each failed connection and `onOpen` only for an accepted one, and `eventStream()` ends whenever the `EventSource` is closed. In 3.19.0, an error status called `onOpen`, a broken connection called nothing, and `eventStream()` did not end when `close()` was called between two connections.
- A Horizon stream closes its connection when your app releases the stream item without `closeStream()`, and `closeStream()` closes every connection when `onReceive` was called more than once. In 3.19.0, these connections stayed open until the app ended.
- `KYCNaturalPersonFieldsEnum.birthDate` sends the date only, such as `1990-05-15`, as SEP-9 defines it. It is the day of the value in UTC. In 3.19.0, the SDK sent the time too, such as `1990-05-15T00:00:00Z`.
- `getNextPage()` loads further pages of claimable balances, liquidity pools and trade aggregations, and `getPreviousPage()` loads the previous page of claimable balances and liquidity pools. In 3.19.0, both methods failed for these lists with `.notImplemented`. Trade aggregations in ascending order need an `endTime`: without it, Horizon's link to the next page goes back to the first record of the market.
- `getLiquidityPoolTrades` takes the address of a pool (`L...`) as well as its hex ID. In 3.19.0, Horizon refused the request with the address.
- `StellarToml` reads files with emojis, empty lists, a comma after the last entry of a list, or Windows line endings in a list or text of several lines. In 3.19.0, one such place could be enough to refuse the whole file with `.invalidToml`. A SEP-10 login that starts from such a file failed too.
- `StellarToml` reads an inline table inside another one, returns `.invalidToml` for a whole number outside the 64-bit range, and can read several files at the same time. In 3.19.0, each of these could end the app.
- `StellarToml.from(domain:)`, `StellarToml.currencyFrom(url:)` and the services that load a `stellar.toml` always ask the server for it. In 3.19.0, the cache of the device could answer, for a month if the file was ten months old. The app went on with an old signing key or service address in that time.
- `TransferServerService.deposit` and `depositExchange` return `.success` when the anchor leaves out `how`, which SEP-6 deprecates in favor of `instructions`. `how` is an empty text then. In 3.19.0, both failed with `.parsingResponseFailed`, and the app did not get the `id` of the deposit.

### Security
- `KeyPair(publicKey:privateKey:)` checks that the two keys belong together. With bytes, it throws `Ed25519Error.invalidPrivateKey` if they do not; with a `PublicKey` and a `PrivateKey`, it returns a pair without private key, whose `sign` gives 64 zero bytes. In 3.19.0, it accepted any two keys of the right length. If your 64 bytes are a seed followed by the public key, as many Ed25519 libraries store them, create the pair from the first 32 bytes: `try KeyPair(seed: Seed(bytes: Array(storedBytes.prefix(32))))`. Pairs from a secret seed or a `Seed` work as before.

## [3.19.0] - 2026-12-23

Version 3.19.0 affects only apps that use smart accounts, the types around `OZSmartAccountKit`. The [migration guide](docs/migration/3.19.0.md) has the steps for the breaking changes.

### Added
- `OZSmartAccountConfig.deployerSigner` (`OZDeployerSigner`) creates wallets with a deployer account whose secret key stays outside the app, for example on your backend. It replaces `deployerKeypair` and needs a relayer; see [You have a deployer account of your own](docs/migration/3.19.0.md#you-have-a-deployer-account-of-your-own).
- `OZSmartAccountConfig` takes `acceptedWasmHashes`, `acceptedBirthWasmHashes`, `acceptedDeployers`, `acceptedPolicySets` and `horizonUrl`, which describe the wallets the app connects to. The built-in digest table also covers the account builds `1b5f4534...` and `203e2970...`.
- `OZTransactionOperations.adminContractCall` and `OZMultiSignerManager.multiSignerAdminContractCall` sign a call that changes the connected wallet, such as `add_signer` or `upgrade`. An `upgrade` needs its target build in `acceptedWasmHashes`.
- `OZSignerManager.confirmPasskeySigner` lets a passkey that was added to the wallet on another device or with 3.18.0 connect on this device. It prompts for that passkey and sends no transaction.
- `OZTransactionOperations.transfer` and the methods of `OZSignerManager`, `OZPolicyManager` and `OZContextRuleManager` that send a transaction take the optional `resolveContextRuleIds` callback, as `contractCall` does.
- `SmartAccountUtils.extractPublicKeyFromRegistration(_:)` returns the public key of a `WebAuthnRegistrationResult`.

### Changed

#### Fees and wallet creation
- Breaking: with the shared default deployer, `createWallet` and `deployPendingCredential` with `autoSubmit: true` and all transactions the wallet signs, such as `transfer` and `contractCall`, need a relayer; see [You use the shared deployer](docs/migration/3.19.0.md#you-use-the-shared-deployer). They throw `SmartAccountTransactionException.SubmissionFailed` before signing without `relayerUrl`, with `forceMethod: .rpc`, or when a call needs the deployer's source-account authorization, which takes a `deployerKeypair` of your own. In 3.18.0, the shared deployer, whose secret key is public, could pay these transactions.
- Breaking: with the shared default deployer, the relayer at `relayerUrl` receives a wallet creation in the fields `func` and `auth`; 3.18.0 sent a signed transaction in the field `xdr`. Your proxy accepts both forms while older versions of your app are installed; see [You already use a relayer](docs/migration/3.19.0.md#you-already-use-a-relayer).
- Breaking: `signedTransactionXdr` of `OZCreateWalletResult` and `OZDeployPendingResult` is optional. With the shared default deployer or a `deployerSigner` it is nil, and code that submits the creation itself sends the new `relayerPayload` to its relayer. In 3.18.0, it always held a transaction signed by the deployer.
- Breaking: `createWallet` and `deployPendingCredential` with `autoSubmit: false`, the default of `createWallet`, return without connecting the kit. After the network has confirmed the creation, call `connectWallet(options: OZConnectWalletOptions(credentialId: ...))`; read the record of the new passkey with `credentialManager.getCredential` in place of `getForConnectedWallet`. In 3.18.0, both methods connected the kit, saved the session and emitted `walletConnected` before they built the transaction.
- Breaking: `createWallet` and `deployPendingCredential` with `autoSubmit: true` connect the kit after the network has confirmed the creation, and return the wallet also when `autoFund` fails or the session save throws `SmartAccountStorageException.WriteFailed`. Code that catches these errors reads `fundResult` and `sessionSaveError` of the result. In 3.18.0, both methods connected before they sent the creation, and threw these errors.
- Breaking: when `createWallet` or `deployPendingCredential` throws `SmartAccountTransactionException.Timeout`, the credential is `.pending` with the new `deploymentTransactionHash`, because the network can still create the wallet. Code that handles only `.failed` credentials handles these too, as [After a call that throws](docs/smart-accounts/api-reference.md#after-a-call-that-throws) shows. In 3.18.0, the credential was marked `.failed`.
- Breaking: `createWallet` and `deployPendingCredential` throw `SmartAccountValidationException.InvalidInput` for `policies` that equal neither `defaultPolicies` nor an entry of `acceptedPolicySets`. List each map you pass, or install per-user policies after the creation. In 3.18.0, both methods installed any valid policy map.

#### Connecting
- Breaking: `connectWallet` verifies a wallet the first time a passkey connects to it on a device after the update, and prompts for the passkey then, also with explicit IDs. Until then `connectWallet()` returns nil and keeps the session, and a connect with a prompt or explicit IDs throws a `SmartAccountWalletException` for a refused wallet; [B. First start on a device](docs/migration/3.19.0.md#b-first-start-on-a-device) shows what a released app does. In 3.18.0, `connectWallet` checked only that a contract exists at the address.
- Breaking: `connectWallet` refuses a wallet created with an earlier `accountWasmHash`, deployer or policy map that the config does not name. List them in `acceptedBirthWasmHashes`, `acceptedDeployers` and `acceptedPolicySets` before you release the update; see [A. Before the release](docs/migration/3.19.0.md#a-before-the-release). In 3.18.0, these wallets connected.
- Breaking: at the first connect on a device, `connectWallet` asks the indexer how the wallet was created and reads the creation from the RPC or Horizon. Set `indexerUrl` on a network other than testnet and mainnet, and `horizonUrl` to a server with the full history when wallets can be older than about a year.
- Breaking: the kit connects to and signs for a wallet only when `acceptedWasmHashes` lists the build it runs, and throws `SmartAccountWalletException.CodeNotAccepted` otherwise, also from `connectToContract`; `connectWallet()` returns nil. The default is `accountWasmHash` alone, so an app whose wallets run other builds lists them. In 3.18.0, the kit accepted any build.
- Breaking: `connectWallet` with a `credentialId` and a `contractId` takes the `contractId` only as a `C...` address and throws `SmartAccountValidationException.InvalidAddress` for the hexadecimal form. In 3.18.0, it accepted both.
- Breaking: `connectWallet` no longer finds the wallet of a passkey that was added later, except on the device that added it with `addNewPasskeySigner` of 3.19.0. Confirm the passkey with `confirmPasskeySigner`, or open the wallet with `connectToContract`; see [C. Passkeys added later](docs/migration/3.19.0.md#c-passkeys-added-later). In 3.18.0, the indexer supplied the wallet of such a passkey.

#### Signing
- Breaking: `contractCall`, `submit`, `transfer` and their multi-signer forms throw `SmartAccountValidationException.InvalidInput` for a call to a function that changes the wallet, such as `add_signer` or `upgrade`, or to its `execute`, also when another call contains it. Send it with `adminContractCall`, `multiSignerAdminContractCall` or a manager method, one change per call. In 3.18.0, these methods signed such calls.
- Breaking: methods that sign with the connected passkey alone, such as `transfer`, `contractCall` and `submit`, throw `SmartAccountValidationException.InvalidInput` when the transaction also needs an authorization entry for another address, including one you signed yourself. Assemble and submit such a transaction yourself. In 3.18.0, these methods passed the other entry on unchanged.
- Breaking: for a wallet with several context rules, the SDK skips expired rules, and prefers a rule for the called contract over a Default rule when both have exactly the selected signers. When the SDK cannot decide between rules, the call throws `SmartAccountValidationException.InvalidInput`; name the rule with `resolveContextRuleIds`, see [Wallets with several context rules](docs/migration/3.19.0.md#wallets-with-several-context-rules). In 3.18.0, a call could use another rule.
- Breaking: `OZSignerManager.addNewPasskeySigner` needs a connection made with a passkey, such as from `connectWallet`, and throws `SmartAccountValidationException.InvalidInput` after `connectToContract`. There, call `addPasskey` with the passkey's public key, its credential ID and `selectedSigners`. In 3.18.0, `addNewPasskeySigner` also worked there with `selectedSigners`.

#### Errors
- Breaking: `SmartAccountErrorCode` has the cases `walletCodeNotAccepted`, `walletProvenanceUnverified`, `walletOwnershipUnverified` and `walletIndexerBehind`, and `OZCredentialDeploymentStatus` the cases `.deployed` and `.occupied`. An exhaustive `switch` needs the new cases; [D. Errors and their remedies](docs/migration/3.19.0.md#d-errors-and-their-remedies) explains the errors.
- Breaking: a passkey prompt dismissed while signing in a method of `OZMultiSignerManager`, or in a manager method called with `selectedSigners`, throws `WebAuthnException.Cancelled`. Catch it where you detect a dismissal; 3.18.0 threw `WebAuthnException.AuthenticationFailed`.

#### Storage and credentials
- Breaking: a custom `OZStorageAdapter` stores and returns the new `OZStoredCredential` fields `contextRuleId`, `birthWasmHash` and `deploymentTransactionHash`, the last also in `update`, and every status. Without them, the user confirms the passkey at every connect, and a passkey added later cannot connect.
- Breaking: `getSession()` of the built-in storage adapters returns an expired session. Code that calls it checks `isExpired`. In 3.18.0, the adapters removed an expired session and returned nil.
- Breaking: the credential record stays after a confirmed wallet creation and a connect, where 3.18.0 deleted it. A record, also one from `getPendingCredentials()`, no longer means an unfinished creation. 3.18.0 cannot read records with the status `.deployed` or `.occupied`.
- Breaking: `credentialManager.sync` keeps the record and throws when a request fails or the creation cannot be checked; `syncAll` returns these errors in `OZSyncResult.errors`. In 3.18.0, `sync` deleted the record of an existing wallet and returned false after an error.
- Breaking: `credentialManager.deleteCredential` throws when its wallet check fails for network reasons, and `saveCredential` throws `SmartAccountCredentialException.AlreadyExists` for the record of a verified wallet. `clearAll` also disconnects the kit. In 3.18.0, `deleteCredential` deleted after a failed check, `saveCredential` replaced any record, and `clearAll` left the kit connected.
- Breaking: `OZCredentialManager`, `lookupByCredentialId`, `authenticatePasskey` and `signerMatchesCredentialId` accept a credential ID in base64url or standard base64, padded or unpadded. The manager does not find a record that 3.18.0 stored under an ID with `+` or `/`; move it to the base64url ID through `save` and `delete` of your `OZStorageAdapter`.

#### Configuration and signatures
- Breaking: `OZSmartAccountConfig` throws `SmartAccountConfigurationException.InvalidConfig` for a build in `accountWasmHash` or `acceptedWasmHashes` without a digest scheme. Map a build of your own in `authDigestSchemes`; `OZAuthDigestScheme.legacyConcat` keeps the behavior of 3.18.0, which used it for every unknown build.
- Breaking: `OZSmartAccountConfig` throws `SmartAccountConfigurationException.InvalidConfig` for a `relayerUrl` or `indexerUrl` that has no host, or that uses neither HTTPS nor HTTP on `localhost`, `127.0.0.1` or `[::1]`. In 3.18.0, the kit ignored such a URL and ran without a relayer or an indexer.
- Breaking: an indexer of your own must answer `OZIndexerClient.lookupByCredentialId` in schema 2, otherwise the method throws `SmartAccountIndexerException.RequestFailed`. Code that constructs `OZCredentialLookupResponse` passes the new `schema`, `complete` and `indexedThroughLedger`. In 3.18.0, the method accepted answers without these fields.
- Breaking: a custom `WebAuthnProvider` returns in `WebAuthnRegistrationResult.publicKey` the 65-byte uncompressed P-256 key or its SubjectPublicKeyInfo, or leaves it empty and sets `attestationObject`. For other bytes, `createWallet` throws `SmartAccountValidationException.InvalidInput`. In 3.18.0, it could then read the key from `attestationObject`.

#### Other changes
- `fundWallet` and `autoFund` send the testnet funding through the RPC also with a configured relayer, unless `forceMethod: .relayer` is set. In 3.18.0, the relayer received it, and one that sponsors only smart account calls refused it.
- `getAllContextRules`, `listContextRules` and the automatic context rule resolution throw `SmartAccountTransactionException.SimulationFailed` when the simulation of a rule read fails, and skip only IDs without a rule. In 3.18.0, they skipped every rule whose simulation failed.
- The built-in storage adapters, `connectWallet` and `authenticatePasskey` throw `SmartAccountStorageException.ReadFailed` for stored data that cannot be read, and `clear()` removes such data. In 3.18.0, some of these reads returned nothing, and `clear()` could fail.
- A `deployerKeypair` without a secret key makes wallet creation throw `SmartAccountTransactionException.SubmissionFailed` before the passkey prompt; use `deployerSigner` instead. In 3.18.0, the creation failed after the passkey was registered.
- `OZSmartAccountConfig` throws `SmartAccountConfigurationException.InvalidConfig` for `defaultPolicies` with more than five policies or a key that is not a contract address. In 3.18.0, wallet creation failed.
- A `targetFn` over 32 UTF-8 bytes throws `SmartAccountValidationException.InvalidInput`. In 3.18.0, it threw `SmartAccountTransactionException.SimulationFailed`.
- Signing with a passkey accepts only a strict DER signature from a custom `WebAuthnProvider`. In 3.18.0, some malformed signatures passed.

### Fixed
- Simulated reads, such as token decimals, and wallet calls relayed with `func` and `auth` work without a deployer account, as with the shared deployer on mainnet. In 3.18.0, they threw `SmartAccountTransactionException.SubmissionFailed`.
- `createWallet` and `deployPendingCredential` connect only when the confirmed transaction holds their creation. In 3.18.0, any successful transaction under the returned hash counted.
- `deployPendingCredential` deploys a stored credential that names no contract. In 3.18.0, it threw `SmartAccountCredentialException.Invalid`.
- `connectWallet` with a prompt or only a `credentialId` connects the wallet of a creation marked `.failed` when the wallet exists. In 3.18.0, it threw `SmartAccountWalletException.NotFound`.
- `connectWallet` keeps the session and throws `SmartAccountTransactionException.SubmissionFailed` when the wallet lookup fails for network or HTTP reasons, for example when the app starts offline; `connectToContract` throws it too. In 3.18.0, both threw `SmartAccountWalletException.NotFound`, and a restore deleted the session.
- When `connectWallet` cannot save the session, it throws the storage error and the kit keeps its previous connection. In 3.18.0, the kit was already connected and had emitted `walletConnected`.
- When `connectWallet()` returns nil for an expired or unverified session, a kit connected to that wallet with that passkey disconnects and emits `walletDisconnected`. In 3.18.0, the kit stayed connected after an expired session and, with the built-in adapters, never emitted `sessionExpired`.
- A canceled Swift task ends a smart account call with `CancellationError` before the next prompt or submission; a passkey already registered is still stored. In 3.18.0, the call could continue.
- The testnet funding of `fundWallet` and `autoFund` leaves its estimated fee, besides 5 XLM, in the temporary account, and the wallet receives that much less. In 3.18.0, the transfer could fail when 5 XLM did not cover the fee.
- `fundWallet` throws `SmartAccountTransactionException.SubmissionFailed` at once on a network other than testnet. In 3.18.0, it threw `SmartAccountTransactionException.Timeout` after 45 seconds.
- `addNewPasskeySigner` accepts the same public key forms from a custom `WebAuthnProvider` as `createWallet`. In 3.18.0, it accepted only the 65-byte key.
- `AppleWebAuthnProvider` closes the passkey sheet when its timeout expires or the task is canceled, on iOS 16 and macOS 13 or later. In 3.18.0, the sheet stayed open.
- `OZSmartAccountEventEmitter.once` runs its listener for one event only. In 3.18.0, it could run the listener twice.
- `OZExternalSignerManager.signEd25519AuthDigest` throws `SmartAccountValidationException.InvalidInput` for a digest that is not 32 bytes, and `SmartAccountTransactionException.SigningFailed` for an adapter signature that is not 64 bytes. In 3.18.0, it passed both on.
- `OZBuilders.createCreateContractContextType(wasmHashHex:)` throws `SmartAccountValidationException.InvalidInput` for a hash with a character that is not hexadecimal. In 3.18.0, a plus or minus sign was accepted and the rule named another hash.
- The messages for an invalid address or contract ID show `a secret seed (S...)` in place of a secret seed passed by mistake. In 3.18.0, some repeated the seed.

## [3.18.0] - 2026-12-10

Migration guide: [docs/migration/3.18.0.md](docs/migration/3.18.0.md)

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

### Changed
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
- Unit tests run in CI on Xcode 16.0, 26.6, and 27.2.
- The documentation and agent skill 1.14.0 show the Horizon response members with their optionality in 3.18.0. The skill's API reference lists the public API of 3.18.0.

### Deprecated
- `AccountFlagsUpdatedEffectResponse.authImmutable`, because Horizon's account flags effect response does not expose the flag.

### Fixed
- `AccountFlagsUpdatedEffectResponse.authRequired` and `authRevocable` read Horizon's `auth_required_flag` and `auth_revokable_flag`. When the response lacks one of them, they read `auth_required` or `auth_revocable`, the keys that 3.17.0 read.
- `TransactionResponse.sourceAccountMuxed` and `sourceAccountMuxedId` read Horizon's `account_muxed` and `account_muxed_id`. When the response lacks one of them, they read `source_account_muxed` or `source_account_muxed_id`, the keys that 3.17.0 read.
- `AssetResponse.contractsAmount` reads Horizon's `contracts_amount`. When the response lacks it, it reads `contract_amount`, the key that 3.17.0 read.
- `LiquidityPoolDepostOperationResponse.reservesMax` reads Horizon's `reserves_max`. When the response lacks it, it reads `reserves_deposited`, the key that 3.17.0 read.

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
