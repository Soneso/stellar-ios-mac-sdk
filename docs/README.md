# Stellar iOS/macOS SDK Documentation

Welcome to the documentation for the Stellar SDK for iOS and macOS. Whether you're building a wallet, integrating with anchors, or deploying smart contracts, you'll find what you need here.

## Documentation Structure

### Getting Started
- **[Quick Start Guide](quick-start.md)** - Your first transaction in 15 minutes
- **[Getting Started Guide](getting-started.md)** - Installation, keys, and account basics

### Core Usage
- **[SDK Usage](sdk-usage.md)** - Transactions, operations, queries, and common patterns
- **[Error Handling](error-handling.md)** - Error types, result codes, and debugging
- **[Soroban Guide](soroban.md)** - Smart contract interaction

### Smart Accounts
- **[Smart Accounts Overview](smart-accounts/README.md)** - OpenZeppelin smart account support (passkeys, multi-signer, policies, context rules)
- **[Developer Onboarding](smart-accounts/onboarding.md)** - Concepts: signers, context rules, policies, deployer, relayer, verifier, indexer
- **[Trust and Deployment](smart-accounts/trust-and-deployment.md)** - Production: device approval, accepted account code, deployers, relayers
- **[API Reference](smart-accounts/api-reference.md)** - Every public symbol under `smartaccount/`
- **[WebAuthn on iOS and macOS](smart-accounts/webauthn-apple.md)** - Associated Domains, AASA file, provider, and storage setup

### Standards
- **[SEP Implementations](sep/README.md)** - Stellar Ecosystem Proposal support

### Migration guides
- **[Migrating to 3.19.0](migration/3.19.0.md)** - Observable changes between 3.18.0 and 3.19.0
- **[Migrating to 3.18.0](migration/3.18.0.md)** - Observable changes between 3.17.0 and 3.18.0
- **[Migrating to 3.17.0](migration/3.17.0.md)** - Observable changes between 3.16.0 and 3.17.0
- **[Migrating to 3.16.0](migration/3.16.0.md)** - Observable changes between 3.15.0 and 3.16.0
- **[Migrating to 3.13.0](migration/3.13.0.md)** - Observable changes between 3.12.0 and 3.13.0
- **[Migrating to 3.12.0](migration/3.12.0.md)** - Observable changes between 3.11.0 and 3.12.0
- **[Migrating to 3.10.0](migration/3.10.0.md)** - Observable changes between 3.9.0 and 3.10.0

## Tested Examples

All code examples in this documentation are tested. Runnable test files can be found in [`stellarsdk/stellarsdkIntegrationTests/docs/`](../stellarsdk/stellarsdkIntegrationTests/docs/).

## Getting Help

- **[GitHub Issues](https://github.com/Soneso/stellar-ios-mac-sdk/issues)** - Bug reports and feature requests
- **[Stellar Discord](https://discord.gg/stellardev)** - Community support

## Additional Resources

- **[Stellar Documentation](https://developers.stellar.org/)** - Official Stellar docs
- **[Horizon API Reference](https://developers.stellar.org/docs/data/apis/horizon/)** - Horizon endpoints
- **[Soroban Documentation](https://developers.stellar.org/docs/build/smart-contracts/)** - Smart contract guides

---

**Navigation**: [Quick Start →](quick-start.md)
