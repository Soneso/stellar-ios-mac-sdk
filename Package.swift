// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "stellarsdk",
    platforms: [
        .macOS(.v12),
        .iOS(.v15),
    ],
    products: [
        .library(
            name: "stellarsdk",
            targets: ["stellarsdk", "ed25519C"]
        )
    ],
    targets: [
        .target(
            name: "stellarsdk",
            dependencies: [
                .target(name: "ed25519C")
            ],
            path: "stellarsdk/stellarsdk",
            exclude: [
                "Info.plist",
                "stellarsdk.h",
                "libs/ed25519-C"
            ]
        ),
        .target(
            name: "ed25519C",
            path: "stellarsdk/stellarsdk/libs/ed25519-C",
            exclude: [
                "license.txt"
            ],
            publicHeadersPath: "include"
        ),
        .testTarget(
            name: "stellarsdkUnitTests",
            dependencies: ["stellarsdk"],
            path: "stellarsdk/stellarsdkUnitTests",
            resources: [
                .copy("soroban/soroban_token_contract.wasm"),
                .copy("soroban/simulation_failures"),
                .copy("sep/xdr_json/corpus.json"),
                .copy("smartaccount/oz/fixtures/auth_digest_cross_sdk_fixture.json"),
                .copy("smartaccount/oz/fixtures/ed25519_cross_sdk_fixture.json")
            ]
        ),
        .testTarget(
            name: "stellarsdkIntegrationTests",
            dependencies: ["stellarsdk"],
            path: "stellarsdk/stellarsdkIntegrationTests",
            resources: [
                .copy("soroban/soroban_hello_world_contract.wasm"),
                .copy("soroban/p28_owner_fixture.wasm"),
                .copy("soroban/soroban_token_contract.wasm"),
                .copy("soroban/soroban_auth_contract.wasm"),
                .copy("soroban/soroban_modular_account_contract.wasm"),
                .copy("soroban/soroban_atomic_swap_contract.wasm"),
                .copy("soroban/soroban_events_contract.wasm"),
                .copy("soroban/soroban_bindings_spec_test_contract.wasm"),
                .copy("soroban/soroban_bindings_option_shapes_contract.wasm"),
                .copy("web_authenticator_contracts/wasm/sep_45_account.wasm")
            ]
        ),
    ]
)
