import Foundation
import OpenAPIRuntime
import Testing

import KSeFAPI
@testable import KSeFAppSupport

private enum OperationsFixtureError: Error {
    case unexpected
}

@Suite struct OperationsUserMessageTests {
    private func generatedClientError(underlyingError: Error) -> ClientError {
        ClientError(
            operationID: "listDeadLetterJobs",
            operationInput: "private request internals",
            causeDescription: "private generated-client diagnostics",
            underlyingError: underlyingError
        )
    }

    private func problem(status: Int, code: String) -> APIError {
        APIError.problem(
            ProblemDetails(
                type: "about:blank",
                title: "Fixture",
                status: status,
                code: code,
                detail: "untrusted database or worker detail",
                traceID: "private-trace-id"
            )
        )
    }

    @Test func classifiesEveryOperationsFailureCategory() {
        let invalidData = DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "private payload")
        )

        #expect(OperationsUserMessage.classify(URLError(.timedOut)) == .network)
        #expect(
            OperationsUserMessage.classify(problem(status: 401, code: "notAuthenticated"))
                == .authentication
        )
        #expect(
            OperationsUserMessage.classify(problem(status: 403, code: "notAuthorized"))
                == .forbidden
        )
        #expect(
            OperationsUserMessage.classify(problem(status: 404, code: "notFound"))
                == .notFound
        )
        #expect(
            OperationsUserMessage.classify(problem(status: 429, code: "rateLimited"))
                == .rateLimited
        )
        #expect(
            OperationsUserMessage.classify(problem(status: 503, code: "serviceUnavailable"))
                == .server
        )
        #expect(OperationsUserMessage.classify(APIError.invalidResponse) == .server)
        #expect(OperationsUserMessage.classify(invalidData) == .invalidData)
        #expect(
            OperationsUserMessage.classify(
                generatedClientError(underlyingError: invalidData)
            ) == .invalidData
        )
        #expect(
            OperationsUserMessage.classify(OperationsFixtureError.unexpected)
                == .unknown
        )
    }

    @Test func exposesOnlyBoundedRecoveryCopy() {
        let messages: [OperationsUserMessage] = [
            .network,
            .authentication,
            .forbidden,
            .invalidData,
            .notFound,
            .rateLimited,
            .server,
            .unknown,
        ]

        for message in messages {
            #expect(!message.localizationKey.contains("private"))
            #expect(!message.localizationKey.contains("database"))
            #expect(!message.localizationKey.contains("notAuthorized"))
            #expect(!message.localizationKey.contains("trace"))
        }

        #expect(
            OperationsUserMessage.lastAttemptFailedLocalizationKey
                == "Last attempt failed. Use the job ID to inspect server logs."
        )
    }

    @Test func recognizesCancellationThroughTransportAndGeneratedClientWrappers() {
        #expect(OperationsUserMessage.isCancellation(CancellationError()))
        #expect(
            OperationsUserMessage.isCancellation(
                APIError.transport(URLError(.cancelled))
            )
        )
        #expect(
            OperationsUserMessage.isCancellation(
                generatedClientError(
                    underlyingError: APIError.transport(URLError(.cancelled))
                )
            )
        )
        #expect(
            !OperationsUserMessage.isCancellation(
                APIError.transport(URLError(.timedOut))
            )
        )
    }
}

@Suite struct OperationsStateTests {
    @Test func missingDeadLetterCapabilityClearsOnlyDeadLetterState() {
        var state = populatedState()

        state.clearDeadLetterAccess()

        #expect(state.deadLetterJobs.isEmpty)
        #expect(state.deadLettersErrorMessage == nil)
        #expect(state.requeueingJobIDs.isEmpty)
        #expect(state.syncRuns.count == 1)
        #expect(state.syncRunsErrorMessage == "sync fixture")
        #expect(state.isEnqueueingSync)
        #expect(state.auditEvents.count == 1)
        #expect(state.auditErrorMessage == "audit fixture")
    }

    @Test func organizationChangeClearsEveryOperationsValue() {
        var state = populatedState()

        state.clearForOrganizationChange()

        #expect(state == OperationsState())
    }

    private func populatedState() -> OperationsState {
        var state = OperationsState()
        state.syncRuns = [
            SyncRunDTO(
                id: "run-org-a",
                organizationID: "org-a",
                status: "failed",
                startedAt: "2026-07-23T10:00:00Z",
                errorQuarantineCount: 1
            ),
        ]
        state.syncRunsErrorMessage = "sync fixture"
        state.isEnqueueingSync = true
        state.deadLetterJobs = [
            DeadLetterJobDTO(
                id: "job-org-a",
                kind: "ksef_sync",
                attempt: 3,
                lastError: "private worker failure",
                createdAt: "2026-07-23T10:00:00Z",
                updatedAt: "2026-07-23T10:01:00Z"
            ),
        ]
        state.deadLettersErrorMessage = "dead-letter fixture"
        state.requeueingJobIDs = ["job-org-a"]
        state.auditEvents = [
            AuditEventDTO(
                sequence: "1",
                occurredAt: "2026-07-23T10:00:00Z",
                action: "job.requeued",
                resourceType: "job",
                resourceID: "job-org-a"
            ),
        ]
        state.auditErrorMessage = "audit fixture"
        return state
    }
}
