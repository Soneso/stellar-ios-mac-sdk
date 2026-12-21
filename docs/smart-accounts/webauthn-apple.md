# WebAuthn on iOS and macOS

This page sets up passkeys for the Smart Account Kit in an iOS or macOS app: the associated domain, the WebAuthn provider, storage, and the kit itself. A macOS app also needs the steps in [macOS](#macos).

## Requirements

- iOS 16 or macOS 13. `AppleWebAuthnProvider` is available from these versions; the rest of the SDK supports iOS 15 and macOS 12.
- Xcode 16 or later, with the SDK in your project; see [Installation](../../README.md#installation).
- An Apple Developer team with the Associated Domains capability for your app ID.
- A domain you control, served over HTTPS. This domain is your relying party ID (`rpId`), the identifier every passkey of your app belongs to.

## Associate your app with your domain

The system creates and uses passkeys for your app only when the app and the domain name each other. The app lists the domain in its Associated Domains entitlement, and the domain lists the app in its `apple-app-site-association` (AASA) file.

Choose the `rpId` for the lifetime of your wallets. A passkey is bound to the `rpId` it was created for, and there is no way to move it to another one. After you change the `rpId`, your app cannot use the passkeys created under the old one, so their wallets need another signer to stay usable.

### Add the entitlement

1. In Xcode, select your app target.
2. Open the **Signing & Capabilities** tab.
3. Click **+ Capability** and add **Associated Domains**.
4. Add the entry `webcredentials:wallet.example.com`, with your domain in place of `wallet.example.com`.

During development, add `?mode=developer` to the entry. The system then fetches the AASA file directly from your domain instead of Apple's content delivery network (CDN). The CDN caches the file and can take several minutes to pick up a new one. On an iPhone or iPad, the entry needs **Associated Domains Development** turned on in the device's Developer settings; on a Mac, it needs [developer mode](#turn-on-developer-mode). The entitlement then reads:

```xml
<key>com.apple.developer.associated-domains</key>
<array>
    <string>webcredentials:wallet.example.com?mode=developer</string>
</array>
```

Remove `?mode=developer` for release builds. If you sign manually, regenerate the provisioning profile after you add the capability; with a profile that lacks it, the app fails to install or launch.

### Host the AASA file

Serve this file at `https://wallet.example.com/.well-known/apple-app-site-association`:

```json
{
  "webcredentials": {
    "apps": [
      "TEAM_ID.com.example.yourapp"
    ]
  }
}
```

Replace `TEAM_ID` with your app ID prefix, which is your Team ID for most apps, and `com.example.yourapp` with your app's bundle identifier. List every app that uses the passkeys in the same `apps` array, for example an iOS and a macOS app of the same wallet, or an App Store and a TestFlight build. Xcode shows the Team ID under **Signing & Capabilities**; the Apple Developer portal shows it under **Membership details**.

The server must meet these requirements:

- HTTPS with a valid TLS certificate.
- `Content-Type: application/json`.
- No `.json` extension in the URL.

## Configure the provider and the kit

`AppleWebAuthnProvider` shows the system passkey prompt for registration and signing. Pass it to the kit as `webauthnProvider`, together with persistent storage:

```swift
import stellarsdk

let provider = try AppleWebAuthnProvider(
    rpId: "wallet.example.com",
    rpName: "Example Wallet"
)
// On macOS, also set provider.presentationContextProvider (see macOS).

let config = try OZSmartAccountConfig(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY",
    relayerUrl: "https://smart-account-relayer-proxy-next.soneso.workers.dev",
    webauthnProvider: provider,
    storage: OZKeychainStorageAdapter()
)
let kit = OZSmartAccountKit.create(config: config)
```

`relayerUrl` names the server that submits the wallet's transactions and pays their fees; the URL above is our testnet proxy in front of OpenZeppelin's relayer. [Network values](api-reference.md#network-values) lists the other testnet and mainnet values. The `rpId` and `rpName` belong to the provider, not to `OZSmartAccountConfig`. The provider keeps `rpName` but does not pass it to the system prompt.

The initializer throws `SmartAccountConfigurationException.InvalidConfig` for a blank `rpId` or `rpName` and for a `timeout` that is not positive. The `timeout` is in milliseconds and defaults to 60,000. When it runs out, the provider closes the prompt and the call throws `WebAuthnException.RegistrationFailed` or `WebAuthnException.AuthenticationFailed`. The provider runs the system requests on the main queue itself, so you can call the kit from any task.

The provider requires user verification when it signs: Face ID, Touch ID, or the device passcode. The WebAuthn verifier contract accepts only signatures with user verification.

## Choose storage

The storage adapter keeps the records of the app's passkeys and the current session. A record holds the passkey's public key, its credential ID, the wallet address, the deployment status, and whether this device approved the wallet. It holds no private key: the system keeps the passkey's private key, and the app never sees it. The kit relies on the approvals it reads from storage, as [Device approval](guide.md#device-approval) explains, so use storage that only your app can write.

| Adapter | Storage | Use it for |
|---|---|---|
| `OZKeychainStorageAdapter` | Keychain items on this device, readable after the first unlock following a restart | Production |
| `OZUserDefaultsStorageAdapter` | A `UserDefaults` suite, as a plain property list in the app container | Development, tests, and demos |
| `OZInMemoryStorageAdapter` | Memory only; lost when the process ends | Tests |

`OZKeychainStorageAdapter(serviceName:)` takes an optional Keychain service name. Its Keychain items carry no biometric access control, so reading them shows no Face ID or Touch ID prompt. On the iOS Simulator and in unsigned macOS test binaries, Keychain access needs the `keychain-access-groups` entitlement. `OZUserDefaultsStorageAdapter(suiteName:)` throws `SmartAccountStorageException.WriteFailed` when the system cannot create the suite.

## Passkeys on several devices

iCloud Keychain syncs passkeys between the devices that share an Apple Account, when Keychain sync is on. A passkey created on a Mac then also works on the user's iPhone, if both apps use the same `rpId`. The kit's records stay on the device where they were written. On a new device, the first connect with `prompt: true` and the passkey that created the wallet shows a passkey prompt and verifies the wallet, as [Device approval](guide.md#device-approval) describes. A passkey that was added to the wallet later needs `confirmPasskeySigner` there first; see [Connect an added passkey on another device](guide.md#connect-an-added-passkey-on-another-device). Without a network connection, a synced passkey may not have arrived on a new device yet.

## macOS

### Set a presentation anchor

On macOS, the system needs a window to show the passkey prompt in. Set `presentationContextProvider` before the first passkey call and leave it set. Without it, or with a hidden window, the request fails with `ASAuthorizationError` code 1004.

```swift
import AppKit
import AuthenticationServices
import stellarsdk

final class WindowPresentationProvider: NSObject,
    ASAuthorizationControllerPresentationContextProviding {

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        NSApplication.shared.keyWindow
            ?? NSApplication.shared.mainWindow
            ?? ASPresentationAnchor()
    }
}

let provider = try AppleWebAuthnProvider(rpId: "wallet.example.com", rpName: "Example Wallet")
provider.presentationContextProvider = WindowPresentationProvider()
```

The provider keeps a strong reference to the anchor provider. Do not change the property while a passkey prompt is open.

### Turn on developer mode

macOS fetches the AASA file of a `?mode=developer` entry only on a Mac in developer mode. Run this command once on each development Mac; the setting survives a restart:

```bash
sudo swcutil developer-mode -e true
```

Without developer mode, every passkey request fails with code 1004. Start the app from Xcode with the debugger attached: in tests with the demo app, a debug build started from Finder also failed with code 1004.

### Sign the app

Associated Domains needs a signed app whose provisioning profile includes the capability; an app shipped outside the Mac App Store needs Developer ID signing. An ad hoc signed app fails the entitlement check.

## Test on the Simulator

The iOS Simulator supports passkeys. To fetch the AASA file, it needs network access. Its passkeys stay on the simulated device; **Erase All Content and Settings** deletes them. The Simulator's authenticators produce no attestation statement; the SDK requests none, so registration works there.

## Custom WebAuthn provider

To use another authenticator, for example a test double or a bridge to a hardware security key, implement `WebAuthnProvider` and pass your type as `webauthnProvider`:

```swift
public protocol WebAuthnProvider: Sendable {
    func register(
        challenge: Data,
        userId: Data,
        userName: String
    ) async throws -> WebAuthnRegistrationResult

    func authenticate(
        challenge: Data,
        allowCredentials: [WebAuthnAllowCredential]?
    ) async throws -> WebAuthnAuthenticationResult
}
```

- `register` runs a WebAuthn create ceremony with `challenge` unchanged and creates a secp256r1 key pair. It returns the credential ID, the public key, and the raw attestation object. Return the public key as the raw 65-byte point or as a P-256 SubjectPublicKeyInfo, or leave it empty so the SDK reads the key from the attestation object. The SDK refuses a COSE key in `publicKey` and checks that the point is on the curve.
- `authenticate` runs a WebAuthn get ceremony with `challenge` unchanged. It returns the credential ID, the raw authenticator data, the raw client data JSON, and the DER-encoded ECDSA signature. Require user verification: the verifier contract refuses signatures without it. With `allowCredentials` set to `nil`, let the user pick the passkey; with a list, offer only the listed passkeys.

`presentationContextProvider` belongs to `AppleWebAuthnProvider`; a custom provider presents its own UI.

## Troubleshooting

`AppleWebAuthnProvider` throws these SDK errors with the `ASAuthorizationError` as their `cause`, except `Cancelled` (1001) and `NotSupported` (1003), which carry no cause.

| What you see | SDK error | What to check |
|---|---|---|
| `ASAuthorizationError` 1001 | `WebAuthnException.Cancelled` | The user closed the prompt. Show the action again. |
| `ASAuthorizationError` 1002 | `RegistrationFailed` or `AuthenticationFailed` | The authenticator returned an invalid response. Ask the user to try again. If the error stays, check that the device supports the requested credential parameters. |
| `ASAuthorizationError` 1003 | `WebAuthnException.NotSupported` | The system did not handle the passkey operation, usually on an OS version without passkeys or with a configuration that turns them off. |
| `ASAuthorizationError` 1004, or "Application is not associated with domain" | `RegistrationFailed` or `AuthenticationFailed` | On macOS, first the presentation anchor and developer mode. Then the entitlement in the built app, the AASA file and its content type, the `TEAM_ID.bundle.identifier` entry, the capability in the provisioning profile, and, for a new AASA file, the CDN delay. |

## Create your first wallet

With the kit built, go on with the [guide](guide.md#create-a-wallet-and-send-a-transfer): it creates a wallet on testnet and sends a transfer.
