# Smart Account Kit

The Smart Account Kit lets your iOS or macOS app create and use Stellar smart accounts that users control with passkeys. A user approves transactions with Face ID, Touch ID, or a security key instead of a secret key. A smart account is an OpenZeppelin contract on Soroban; the kit creates it, signs for it, and manages its signers and policies.

New to smart accounts? Start with the [onboarding guide](onboarding.md): it explains accounts, passkeys, signers, context rules, and policies.

With the kit, your app can:

- [create a wallet](guide.md#create-a-wallet-and-send-a-transfer) that the user opens with a passkey
- send transfers and contract calls through a relayer that pays the fees, so that the user needs no XLM for fees
- [bring the user back](guide.md#reconnect-at-app-start) at the next launch without a prompt
- [add more signers](guide.md#add-signers): passkeys, Stellar accounts, and Ed25519 keys
- [limit a signer](guide.md#limit-what-a-signer-can-do), for example to 100 XLM a day
- [sign with several signers](guide.md#sign-with-several-signers)

## What the code looks like

Creating a wallet and sending a transfer takes two calls. The user confirms each with the passkey prompt of the device.

```swift
let xlm = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"  // native XLM token contract on testnet

func firstSteps(_ kit: OZSmartAccountKit, recipient: String) async throws {
    // Creates the passkey, deploys the wallet, and funds it on testnet.
    let wallet = try await kit.walletOperations.createWallet(
        userName: "Alice",
        autoSubmit: true,
        autoFund: true,
        nativeTokenContract: xlm
    )
    guard wallet.fundResult?.success == true else { return }

    // Signs with the passkey. A relayer pays the fee.
    let result = try await kit.transactionOperations.transfer(
        tokenContract: xlm,
        recipient: recipient,  // an existing account or a contract
        amount: "10"
    )
    print("Wallet \(wallet.contractId), transfer confirmed: \(result.success)")
}
```

The [demo app](https://github.com/Soneso/ios-oz-smartaccount-demo) is a runnable iOS and macOS reference implementation.

> [!CAUTION]
> This SDK's smart-account support, its smart-account demo app, and the relayer proxy that the demo app uses have not received an independent third-party security audit.
> Defects can cause unauthorized transactions, loss of access, or permanent asset loss.
> The OpenZeppelin Stellar contracts behind the smart accounts have a [separate audit](https://www.openzeppelin.com/news/stellar-contracts-rc-v0.7.0-audit) with a different scope, of an earlier source revision than the builds in current use.
> Do not store or control assets you cannot afford to lose. [Before mainnet](trust-and-deployment.md#before-you-ship) lists how to limit the risk.
> You use this software and related services at your own risk.
> It comes without warranty under the [Apache License 2.0](../../LICENSE). See also [SECURITY.md](../../SECURITY.md).

## Get started

You need iOS 16 or macOS 13, an Apple Developer team, and a domain you control. [WebAuthn on iOS and macOS](webauthn-apple.md) sets up passkeys and storage and builds the kit. Then go on with the [guide](guide.md).

## The other pages

| Page | Read it when |
|---|---|
| [Guide](guide.md) | you build your app: wallets, transfers, reconnecting, more signers, more devices, limits |
| [Onboarding](onboarding.md) | you are new to smart accounts, passkeys, or Soroban and want the concepts first |
| [Before mainnet](trust-and-deployment.md) | you prepare a release: relayer, deployer, and the settings that keep released wallets reachable |
| [API reference](api-reference.md) | you look up a call, a configuration field, a network value, or an error |
