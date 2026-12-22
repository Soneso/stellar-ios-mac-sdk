//
//  MockOZMultiSignerManager.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation
@testable import stellarsdk

/// Recording test double subclassing ``OZMultiSignerManager``.
///
/// Sibling smart-account managers call
/// ``OZSmartAccountKitProtocol/multiSignerManager`` directly when a non-empty
/// `selectedSigners` list is supplied. To observe that routing without
/// exercising the real signing pipeline, tests install this fixture on the
/// kit's ``MockOZSmartAccountKit/multiSignerManagerOverride`` slot; the
/// override is returned in place of the lazily-constructed real manager so
/// every sibling-manager submission flows through this recorder.
///
/// Use the ``invocations`` array to assert what was forwarded to
/// ``submitWithMultipleSigners(hostFunction:selectedSigners:forceMethod:resolveContextRuleIds:)``,
/// the method sibling managers call. The fixture returns
/// ``defaultResult`` from every call unless a per-test override is enqueued
/// via ``queuedResults`` or ``throwOnSubmit`` is set.
final class MockOZMultiSignerManager: OZMultiSignerManager, @unchecked Sendable {

    /// Snapshot of a single captured `submitWithMultipleSigners` call.
    struct Invocation {

        /// Host function passed by the caller.
        let hostFunction: HostFunctionXDR

        /// Selected signers passed by the caller.
        let selectedSigners: [OZSelectedSigner]

        /// Submission-method override, if any.
        let forceMethod: OZSubmissionMethod?

        /// Context-rule resolver override, if any.
        let resolveContextRuleIds: OZResolveContextRuleIds?

        /// Wallet mutation intent passed by the caller.
        let mutationIntent: OZMutationIntent
    }

    private let queue = DispatchQueue(label: "MockOZMultiSignerManager.state")
    private var _invocations: [Invocation] = []

    /// Captured invocations in invocation order.
    var invocations: [Invocation] {
        return queue.sync { _invocations }
    }

    /// Canned result returned from every `submitWithMultipleSigners` call when
    /// no per-call override is enqueued.
    var defaultResult: OZTransactionResult = OZTransactionResult(
        success: true,
        hash: "deadbeef"
    )

    /// Optional FIFO queue of canned results consulted before
    /// ``defaultResult``. Tests use this to script multiple sequential
    /// outcomes in cross-manager flow scenarios.
    var queuedResults: [OZTransactionResult] = []

    /// Optional thrown error for `submitWithMultipleSigners`. Lets tests
    /// exercise error-propagation paths without staging a real transaction
    /// failure.
    var throwOnSubmit: Error?

    /// The outcome reported to a bound ``OZSubmissionRecorder``, as the real pipeline reports
    /// it: a hash is reported as sent first, except the uncertain hash of a send that throws
    /// (``throwOnSubmit``), which reaches the recorder only in the outcome. Without one the
    /// recorder receives nothing. A ``throwOnSubmit`` error is thrown after the report.
    var outcome: OZSubmissionOutcome?

    /// The request error reported with ``outcome`` when every poll after the send failed.
    var pollingFailure: Error?

    /// The fixture stands in for the whole pipeline, so the signer-set validation that sibling
    /// managers run before an early refusal does not run either.
    override func validateSignerSet(selectedSigners: [OZSelectedSigner]) async throws -> [String] {
        return []
    }

    /// Recording override of the sibling-manager entry point.
    ///
    /// Captures the call and returns the next canned result (or the default
    /// when the queue is empty). The signing pipeline behind
    /// ``OZMultiSignerManager/submitWithMultipleSigners(hostFunction:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// does not run on this fixture.
    override func submitWithMultipleSignersWithIntent(
        hostFunction: HostFunctionXDR,
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?,
        mutationIntent: OZMutationIntent
    ) async throws -> OZTransactionResult {
        let invocation = Invocation(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: mutationIntent
        )
        let (result, outcome, error) = queue.sync { () -> (OZTransactionResult, OZSubmissionOutcome?, Error?) in
            _invocations.append(invocation)
            let result = queuedResults.isEmpty || throwOnSubmit != nil ? defaultResult : queuedResults.removeFirst()
            return (result, self.outcome, throwOnSubmit)
        }
        if let outcome, let recorder = OZSubmissionRecorder.current {
            switch outcome {
            case .uncertain(let hash?, _):
                if error == nil { await recorder.sent(hash) }
            case .known(let hash, _), .failedOnChain(let hash?, _):
                await recorder.sent(hash)
            default:
                break
            }
            recorder.record(outcome, pollingFailure: pollingFailure)
        }
        if let error { throw error }
        return result
    }

    /// Clears every recorded invocation. Useful between assertion blocks in
    /// the same test.
    func reset() {
        queue.sync {
            _invocations.removeAll()
        }
    }
}
