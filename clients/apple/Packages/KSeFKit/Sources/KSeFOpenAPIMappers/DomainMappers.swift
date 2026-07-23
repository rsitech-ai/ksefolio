import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Mapping failures from generated OpenAPI schemas into domain types.
public enum OpenAPIMappingError: Error, Equatable, Sendable {
    case invalidMoney(amount: String, currency: String)
    /// Generated open-enum wrapper contained neither its known nor raw branch.
    case missingOpenEnumValue(schema: String)
    /// Generated listInvoices query direction is a closed enum.
    case unsupportedInvoiceDirection(String)
    /// Generated DeviceRegistration.platform is a closed enum (ios|macos).
    case unsupportedDevicePlatform(String)
    /// Generated ManualSettlementRequest.method is a closed enum.
    case unsupportedManualSettlementMethod(String)
    /// Generated ClassifyBankTransactionRequest.reason is a closed enum.
    case unsupportedClassifyBankTransactionReason(String)
    /// Generated ClientPolicyUpdate.aiPolicy is a closed enum.
    case unsupportedClientPolicyAiPolicy(String)
    /// Generated OrganizationExportRequest.format is a closed enum (json|zip).
    case unsupportedOrganizationExportFormat(String)
    /// Generated OrganizationMemberRoleUpdate.role is a closed enum.
    case unsupportedOrganizationMemberRole(String)
}

private func openEnumRawValue<Known: RawRepresentable>(
    known: Known?,
    raw: String?,
    schema: String
) throws -> String where Known.RawValue == String {
    if let known {
        return known.rawValue
    }
    if let raw {
        return raw
    }
    throw OpenAPIMappingError.missingOpenEnumValue(schema: schema)
}

extension Components.Schemas.Money {
    /// Maps generated Money (exact decimal string + currency) to domain `Money`.
    public func asDomain() throws -> Money {
        guard let money = Money(
            rawAmount: amount,
            currency: CurrencyCode(rawValue: currency)
        ) else {
            throw OpenAPIMappingError.invalidMoney(amount: amount, currency: currency)
        }
        return money
    }
}

extension Components.Schemas.Problem {
    /// Maps generated RFC 9457 `Problem` (problem+json) to hand-written `ProblemDetails`.
    public func asDomain() -> ProblemDetails {
        ProblemDetails(
            type: _type,
            title: title,
            status: status,
            code: code,
            detail: detail,
            traceID: traceID
        )
    }
}

extension Components.Schemas.InvoiceSummary {
    /// Maps generated InvoiceSummary into the hand-written domain type.
    ///
    /// ponytail: ceiling — generated direction/paymentState enums are closed;
    /// unknown wire values fail generated decode (domain keeps `.unknown`).
    /// Upgrade: open enums or catch-all before façade swap.
    public func asDomain() throws -> InvoiceSummary {
        InvoiceSummary(
            id: InvoiceID(rawValue: id),
            organizationID: OrganizationID(rawValue: organizationID),
            direction: InvoiceDirection(rawValue: direction.rawValue),
            counterpartyName: counterpartyName,
            counterpartyNIP: counterpartyNIP,
            invoiceNumber: invoiceNumber,
            ksefNumber: ksefNumber,
            issueDate: issueDate,
            dueDate: dueDate,
            grossAmount: try grossAmount.asDomain(),
            openAmount: try openAmount.asDomain(),
            paymentState: PaymentState(rawValue: paymentState.rawValue),
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.InvoicePage {
    /// Maps generated InvoicePage into hand-written `InvoicePageDTO`.
    public func asDomain() throws -> InvoicePageDTO {
        InvoicePageDTO(
            invoices: try invoices.map { try $0.asDomain() },
            nextCursor: nextCursor
        )
    }
}

extension Components.Schemas.BankTransactionSummary {
    /// Maps generated BankTransactionSummary into the hand-written domain type.
    public func asDomain() throws -> BankTransactionSummary {
        BankTransactionSummary(
            id: BankTransactionID(rawValue: id),
            organizationID: OrganizationID(rawValue: organizationID),
            bookingDate: bookingDate,
            amount: try amount.asDomain(),
            availableAmount: try availableAmount.asDomain(),
            credit: credit,
            remittance: remittance,
            counterpartyName: counterpartyName,
            classification: classification?.rawValue,
            classificationNote: classificationNote,
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.BankTransactionPage {
    /// Maps generated BankTransactionPage into hand-written `BankTransactionPageDTO`.
    ///
    /// `nextCursor` is nullable end-of-page (empty / past-end), matching live
    /// server + hand-written DTO (`String?`).
    public func asDomain() throws -> BankTransactionPageDTO {
        BankTransactionPageDTO(
            transactions: try transactions.map { try $0.asDomain() },
            nextCursor: nextCursor
        )
    }
}

extension Components.Schemas.FeatureContribution {
    /// Maps generated FeatureContribution into the hand-written domain type.
    public func asDomain() -> FeatureContribution {
        FeatureContribution(code: code, points: points)
    }
}

extension Components.Schemas.ReconciliationSuggestion {
    /// Maps generated ReconciliationSuggestion into the hand-written domain type.
    ///
    /// ponytail: ceiling — generated `features` is optional (nil → []); domain decode
    /// does the same. Upgrade: none needed unless contract makes features required.
    public func asDomain() throws -> ReconciliationSuggestion {
        ReconciliationSuggestion(
            id: SuggestionID(rawValue: id),
            organizationID: organizationID.map(OrganizationID.init(rawValue:)),
            bankTransactionID: BankTransactionID(rawValue: bankTransactionID),
            invoiceID: InvoiceID(rawValue: invoiceID),
            confidence: confidence,
            engineVersion: engineVersion,
            features: (features ?? []).map { $0.asDomain() },
            proposedAmount: try proposedAmount.map { try $0.asDomain() },
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.ReconciliationInboxPage {
    /// Maps generated ReconciliationInboxPage into hand-written `ReconciliationInboxPageDTO`.
    ///
    /// Reuses `ReconciliationSuggestion.asDomain()`.
    ///
    /// `nextCursor` is nullable end-of-page (empty / past-end), matching live
    /// server + hand-written DTO (`String?`).
    public func asDomain() throws -> ReconciliationInboxPageDTO {
        ReconciliationInboxPageDTO(
            suggestions: try suggestions.map { try $0.asDomain() },
            nextCursor: nextCursor
        )
    }
}

extension Components.Schemas.Organization {
    /// Maps generated Organization into the hand-written `OrganizationDTO`.
    ///
    /// No `OrganizationSummary` in the contract; this is the closest twin.
    public func asDomain() -> OrganizationDTO {
        OrganizationDTO(id: id, name: name, nip: nip)
    }
}

extension Components.Schemas.ServerCompatibility {
    /// Maps generated ServerCompatibility into hand-written `ServerCompatibilityDTO`.
    public func asDomain() -> ServerCompatibilityDTO {
        ServerCompatibilityDTO(
            version: version,
            minimumClientVersion: minimumClientVersion,
            openAPIHash: openAPIHash
        )
    }
}

extension Components.Schemas.Bootstrap {
    /// Maps generated Bootstrap into hand-written `BootstrapDTO`.
    ///
    /// Reuses `Organization.asDomain()`, `ClientPolicy.asDomain()`,
    /// `ServerCompatibility.asDomain()`, and `InvoiceSummary.asDomain()`.
    /// Closest op for organization membership on session start (`listOrganizations`
    /// is not in the contract).
    public func asDomain() throws -> BootstrapDTO {
        BootstrapDTO(
            changeCursor: changeCursor,
            organizations: organizations.map { $0.asDomain() },
            capabilities: capabilities,
            policy: policy.asDomain(),
            server: server.asDomain(),
            invoices: try invoices.map { try $0.map { try $0.asDomain() } }
        )
    }
}

extension Components.Schemas.SyncFreshness {
    /// Maps generated SyncFreshness into hand-written `SyncFreshnessDTO`.
    ///
    /// The response-only OpenAPI enum preserves unknown wire values in its raw
    /// branch. Known values remain typed. `lastSuccessAt` is `Date?` with DTO
    /// wire `String?` via `Date.ISO8601Format()`.
    public func asDomain() throws -> SyncFreshnessDTO {
        SyncFreshnessDTO(
            status: try openEnumRawValue(
                known: status.value1,
                raw: status.value2,
                schema: "SyncFreshnessStatus"
            ),
            lastSuccessAt: lastSuccessAt.map { $0.ISO8601Format() }
        )
    }
}

extension Components.Schemas.CertificateExpiryAlert {
    /// Maps generated CertificateExpiryAlert into hand-written `CertificateAlertDTO`.
    ///
    /// The response-only OpenAPI enum preserves unknown wire values in its raw
    /// branch. Known values remain typed. `validUntil` is `Date` with DTO wire
    /// `String` via `Date.ISO8601Format()`.
    public func asDomain() throws -> CertificateAlertDTO {
        CertificateAlertDTO(
            credentialID: credentialID,
            subject: subject,
            certificateFingerprint: certificateFingerprint,
            validUntil: validUntil.ISO8601Format(),
            daysRemaining: daysRemaining,
            severity: try openEnumRawValue(
                known: severity.value1,
                raw: severity.value2,
                schema: "CertificateAlertSeverity"
            )
        )
    }
}

extension Components.Schemas.DashboardOverview {
    /// Maps generated DashboardOverview into hand-written `DashboardOverviewDTO`.
    ///
    /// Reuses `Money.asDomain()`, `SyncFreshness.asDomain()`, and
    /// `CertificateExpiryAlert.asDomain()`.
    ///
    /// ponytail: ceiling — generated `asOf` is `Date`; DTO keeps wire `String`
    /// via `Date.ISO8601Format()`.
    public func asDomain() throws -> DashboardOverviewDTO {
        DashboardOverviewDTO(
            asOf: asOf.ISO8601Format(),
            currency: currency,
            dueSoonDays: dueSoonDays,
            receivablesTotal: try receivablesTotal.asDomain(),
            receivablesOverdueTotal: try receivablesOverdueTotal.asDomain(),
            payablesTotal: try payablesTotal.asDomain(),
            payablesDueSoonTotal: try payablesDueSoonTotal.asDomain(),
            reconciliationPendingCount: reconciliationPendingCount,
            unmatchedBankTransactionTotal: try unmatchedBankTransactionTotal.asDomain(),
            ksefSync: try ksefSync.asDomain(),
            bankImport: try bankImport.asDomain(),
            certificateAlerts: try certificateAlerts.map { try $0.asDomain() }
        )
    }
}

extension Components.Schemas.AgingBucket {
    /// Maps generated AgingBucket into hand-written `AgingBucketDTO`.
    public func asDomain() throws -> AgingBucketDTO {
        AgingBucketDTO(
            key: try openEnumRawValue(
                known: key.value1,
                raw: key.value2,
                schema: "AgingBucketKey"
            ),
            amount: amount
        )
    }
}

extension Components.Schemas.AgingSide {
    /// Maps generated AgingSide into hand-written `AgingSideDTO`.
    ///
    /// Reuses `AgingBucket.asDomain()`.
    public func asDomain() throws -> AgingSideDTO {
        AgingSideDTO(
            buckets: try buckets.map { try $0.asDomain() },
            total: total,
            currency: currency
        )
    }
}

extension Components.Schemas.AgingReport {
    /// Maps generated AgingReport into hand-written `AgingReportDTO`.
    ///
    /// Reuses `AgingSide.asDomain()` (and nested `AgingBucket.asDomain()`).
    ///
    /// ponytail: ceiling — generated `asOf` is `Date`; DTO keeps wire `String`
    /// via `Date.ISO8601Format()`.
    public func asDomain() throws -> AgingReportDTO {
        AgingReportDTO(
            asOf: asOf.ISO8601Format(),
            currency: currency,
            receivables: try receivables.asDomain(),
            payables: try payables.asDomain()
        )
    }
}

extension Components.Schemas.CashFlowBucket {
    /// Maps generated CashFlowBucket into hand-written `CashFlowBucketDTO`.
    public func asDomain() throws -> CashFlowBucketDTO {
        CashFlowBucketDTO(
            key: try openEnumRawValue(
                known: key.value1,
                raw: key.value2,
                schema: "CashFlowBucketKey"
            ),
            amount: amount
        )
    }
}

extension Components.Schemas.CashFlowSide {
    /// Maps generated CashFlowSide into hand-written `CashFlowSideDTO`.
    ///
    /// Reuses `CashFlowBucket.asDomain()`.
    public func asDomain() throws -> CashFlowSideDTO {
        CashFlowSideDTO(
            buckets: try buckets.map { try $0.asDomain() },
            total: total,
            currency: currency
        )
    }
}

extension Components.Schemas.CashFlowReport {
    /// Maps generated CashFlowReport into hand-written `CashFlowReportDTO`.
    ///
    /// Reuses `CashFlowSide.asDomain()` (and nested `CashFlowBucket.asDomain()`).
    ///
    /// ponytail: ceiling — generated `asOf` is `Date`; DTO keeps wire `String`
    /// via `Date.ISO8601Format()`.
    public func asDomain() throws -> CashFlowReportDTO {
        CashFlowReportDTO(
            asOf: asOf.ISO8601Format(),
            currency: currency,
            receivables: try receivables.asDomain(),
            payables: try payables.asDomain()
        )
    }
}

extension Components.Schemas.ClientPolicy {
    /// Maps generated ClientPolicy into the hand-written `ClientPolicyDTO`.
    ///
    /// ponytail: ceiling — generated `aiPolicy` is a closed enum; unknown wire
    /// values fail generated decode (DTO keeps `String` for safe fallback).
    /// Upgrade: open enum or catch-all before façade swap.
    public func asDomain() -> ClientPolicyDTO {
        ClientPolicyDTO(
            aiPolicy: aiPolicy.rawValue,
            spotlightIndexingAllowed: spotlightIndexingAllowed,
            cacheRetentionDays: cacheRetentionDays,
            notificationPreviewAllowed: notificationPreviewAllowed,
            requireLocalAuthForSensitiveActions: requireLocalAuthForSensitiveActions
        )
    }
}

extension Components.Schemas.Device {
    /// Maps generated Device into the hand-written `DeviceDTO`.
    ///
    /// ponytail: ceiling — generated `createdAt` is `Date?`; DTO keeps wire
    /// `String?`. Map uses `Date.ISO8601Format()`. Upgrade: align DTO to
    /// `Date` or generated to `String` before façade swap.
    public func asDomain() -> DeviceDTO {
        DeviceDTO(
            id: id,
            platform: platform,
            createdAt: createdAt.map { $0.ISO8601Format() }
        )
    }
}

extension Components.Schemas.ReconciliationReviewResult {
    /// Maps generated ReconciliationReviewResult into hand-written DTO.
    ///
    /// ponytail: ceiling — generated `status` is a closed enum
    /// (`confirmed`/`rejected`); unknown wire values fail generated decode
    /// (domain keeps `.unknown`). Upgrade: open enum or catch-all before
    /// façade swap.
    public func asDomain() -> ReconciliationReviewResultDTO {
        ReconciliationReviewResultDTO(
            suggestionID: suggestionID,
            status: SuggestionReviewStatus(rawValue: status.rawValue),
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.ManualSettlementResult {
    /// Maps generated ManualSettlementResult into hand-written DTO.
    ///
    /// ponytail: ceiling — generated `method` / `paymentState` are closed
    /// enums; unknown wire values fail generated decode (DTO keeps
    /// `String` / domain `.unknown`). Contract requires `excessAmount`
    /// (hand-written keeps `Money?`). Upgrade: open enums before façade swap.
    public func asDomain() throws -> ManualSettlementResultDTO {
        ManualSettlementResultDTO(
            settlementEventID: settlementEventID,
            invoiceID: invoiceID,
            amount: try amount.asDomain(),
            method: method.rawValue,
            paymentState: PaymentState(rawValue: paymentState.rawValue),
            openAmount: try openAmount.asDomain(),
            excessAmount: try excessAmount.asDomain(),
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.SplitAllocationLineResult {
    /// Maps generated SplitAllocationLineResult into hand-written DTO.
    ///
    /// ponytail: ceiling — generated `paymentState` is a closed enum;
    /// unknown wire values fail generated decode (DTO keeps domain
    /// `.unknown`). Contract requires `excessAmount` (hand-written keeps
    /// `Money?`). Upgrade: open enum before façade swap.
    public func asDomain() throws -> SplitAllocationLineResultDTO {
        SplitAllocationLineResultDTO(
            settlementEventID: settlementEventID,
            invoiceID: invoiceID,
            amount: try amount.asDomain(),
            paymentState: PaymentState(rawValue: paymentState.rawValue),
            openAmount: try openAmount.asDomain(),
            excessAmount: try excessAmount.asDomain(),
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.SplitAllocationResult {
    /// Maps generated SplitAllocationResult into hand-written DTO.
    ///
    /// Reuses `SplitAllocationLineResult.asDomain()`.
    public func asDomain() throws -> SplitAllocationResultDTO {
        SplitAllocationResultDTO(
            bankTransactionID: bankTransactionID,
            allocatedTotal: try allocatedTotal.asDomain(),
            availableAmount: try availableAmount.asDomain(),
            bankTransactionResourceVersion: bankTransactionResourceVersion,
            lines: try lines.map { try $0.asDomain() }
        )
    }
}

extension Components.Schemas.CombineAllocationSourceResult {
    /// Maps generated CombineAllocationSourceResult into hand-written DTO.
    public func asDomain() throws -> CombineAllocationSourceResultDTO {
        CombineAllocationSourceResultDTO(
            settlementEventID: settlementEventID,
            bankTransactionID: bankTransactionID,
            amount: try amount.asDomain(),
            availableAmount: try availableAmount.asDomain(),
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.CombineAllocationResult {
    /// Maps generated CombineAllocationResult into hand-written DTO.
    ///
    /// Reuses `CombineAllocationSourceResult.asDomain()`.
    ///
    /// ponytail: ceiling — generated `paymentState` is a closed enum;
    /// unknown wire values fail generated decode (DTO keeps domain
    /// `.unknown`). Contract requires `excessAmount` (hand-written keeps
    /// `Money?`). Upgrade: open enum before façade swap.
    public func asDomain() throws -> CombineAllocationResultDTO {
        CombineAllocationResultDTO(
            invoiceID: invoiceID,
            allocatedTotal: try allocatedTotal.asDomain(),
            openAmount: try openAmount.asDomain(),
            excessAmount: try excessAmount.asDomain(),
            paymentState: PaymentState(rawValue: paymentState.rawValue),
            resourceVersion: resourceVersion,
            sources: try sources.map { try $0.asDomain() }
        )
    }
}

extension Components.Schemas.SettlementReverseResult {
    /// Maps generated SettlementReverseResult into hand-written DTO.
    ///
    /// ponytail: ceiling — generated `paymentState` is a closed enum;
    /// unknown wire values fail generated decode (DTO keeps domain
    /// `.unknown`). Upgrade: open enum before façade swap.
    public func asDomain() throws -> SettlementReverseResultDTO {
        SettlementReverseResultDTO(
            settlementEventID: settlementEventID,
            reversesEventID: reversesEventID,
            invoiceID: invoiceID,
            amount: try amount.asDomain(),
            paymentState: PaymentState(rawValue: paymentState.rawValue),
            openAmount: try openAmount.asDomain(),
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.ClassifyBankTransactionResult {
    /// Maps generated ClassifyBankTransactionResult into hand-written DTO.
    ///
    /// ponytail: ceiling — generated `classification` is a closed enum;
    /// unknown wire values fail generated decode (DTO keeps `String`).
    /// Upgrade: open enum before façade swap.
    public func asDomain() throws -> ClassifyBankTransactionResultDTO {
        ClassifyBankTransactionResultDTO(
            bankTransactionID: bankTransactionID,
            classification: classification.rawValue,
            classificationNote: classificationNote,
            availableAmount: try availableAmount.asDomain(),
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.BankImport {
    /// Maps generated BankImport into hand-written `BankImportDTO`.
    ///
    /// ponytail: ceiling — generated `status` is a closed enum; unknown wire
    /// values fail generated decode (DTO keeps `String`). Upgrade: open enum
    /// before façade swap.
    public func asDomain() -> BankImportDTO {
        BankImportDTO(
            id: id,
            status: status.rawValue,
            formatId: formatId,
            sourceSha256: sourceSha256,
            transactionCount: transactionCount,
            resourceVersion: resourceVersion
        )
    }
}

extension Components.Schemas.DeviceSession {
    /// Maps generated DeviceSession into the hand-written `DeviceSessionDTO`.
    ///
    /// ponytail: ceiling — generated `createdAt` / `revokedAt` are `Date` /
    /// `Date?`; DTO keeps wire `String` / `String?` via `Date.ISO8601Format()`.
    /// Upgrade: align date representations before façade swap.
    public func asDomain() -> DeviceSessionDTO {
        DeviceSessionDTO(
            id: id,
            platform: platform,
            createdAt: createdAt.ISO8601Format(),
            revokedAt: revokedAt.map { $0.ISO8601Format() },
            current: current
        )
    }
}

extension Components.Schemas.SessionList {
    /// Maps generated SessionList into hand-written `SessionListDTO`.
    ///
    /// Reuses `DeviceSession.asDomain()`.
    public func asDomain() -> SessionListDTO {
        SessionListDTO(sessions: sessions.map { $0.asDomain() })
    }
}

extension Components.Schemas.AuditEventPage {
    /// Maps generated AuditEventPage into hand-written `AuditEventPageDTO`.
    ///
    /// Reuses `AuditEvent.asDomain()`.
    ///
    /// `nextCursor` is nullable end-of-page (empty / past-end), matching live
    /// server + hand-written DTO (`String?`).
    public func asDomain() throws -> AuditEventPageDTO {
        AuditEventPageDTO(
            events: try events.map { try $0.asDomain() },
            nextCursor: nextCursor
        )
    }
}

extension Components.Schemas.AuditEvent {
    /// Maps generated AuditEvent into the hand-written `AuditEventDTO`.
    ///
    /// ponytail: ceiling — generated `occurredAt` is `Date`; DTO keeps wire
    /// `String` via `Date.ISO8601Format()`. Generated `detail` is required
    /// free-form object; DTO keeps `JSONValue?` via encode→decode.
    /// Upgrade: align date/detail representations before façade swap.
    public func asDomain() throws -> AuditEventDTO {
        AuditEventDTO(
            sequence: sequence,
            occurredAt: occurredAt.ISO8601Format(),
            actorUserID: actorUserID,
            action: action,
            resourceType: resourceType,
            resourceID: resourceID,
            detail: try detail.asJSONValue()
        )
    }
}

extension Components.Schemas.AuditEvent.DetailPayload {
    fileprivate func asJSONValue() throws -> JSONValue {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}

extension Components.Schemas.SyncRunPage {
    /// Maps generated SyncRunPage into hand-written `SyncRunPageDTO`.
    ///
    /// Reuses `SyncRun.asDomain()`.
    ///
    /// `nextCursor` is nullable end-of-page (empty / past-end), matching live
    /// server + hand-written DTO (`String?`).
    public func asDomain() throws -> SyncRunPageDTO {
        SyncRunPageDTO(
            runs: try runs.map { try $0.asDomain() },
            nextCursor: nextCursor
        )
    }
}

extension Components.Schemas.SyncRun {
    /// Maps generated SyncRun into the hand-written `SyncRunDTO`.
    ///
    /// ponytail: ceiling — generated `status` is a closed enum; unknown wire
    /// values fail generated decode (DTO keeps `String`). Dates are `Date` /
    /// `Date?` with DTO wire `String` / `String?` via `Date.ISO8601Format()`.
    /// Generated `detail` is required free-form object; DTO keeps `JSONValue?`.
    /// Upgrade: align status/date/detail representations before façade swap.
    public func asDomain() throws -> SyncRunDTO {
        SyncRunDTO(
            id: id,
            organizationID: organizationID,
            jobID: jobID,
            status: status.rawValue,
            startedAt: startedAt.ISO8601Format(),
            finishedAt: finishedAt.map { $0.ISO8601Format() },
            hwmAfter: hwmAfter.map { $0.ISO8601Format() },
            errorQuarantineCount: errorQuarantineCount,
            skipReason: skipReason,
            detail: try detail.asJSONValue()
        )
    }
}

extension Components.Schemas.SyncRun.DetailPayload {
    fileprivate func asJSONValue() throws -> JSONValue {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}

extension Components.Schemas.InvoiceDocumentRelation {
    /// Maps generated InvoiceDocumentRelation into the hand-written domain type.
    ///
    /// ponytail: ceiling — generated `role` is a closed enum; unknown wire
    /// values fail generated decode (domain keeps `.unknown(rawValue:)`).
    /// Upgrade: open enum or catch-all before façade swap.
    public func asDomain() -> InvoiceDocumentRelation {
        InvoiceDocumentRelation(
            invoiceID: InvoiceID(rawValue: invoiceID),
            kind: kind,
            role: InvoiceDocumentRelation.Role(rawValue: role.rawValue)
        )
    }
}

extension Components.Schemas.SettlementEvent {
    /// Maps generated SettlementEvent into the hand-written `SettlementEventDTO`.
    ///
    /// ponytail: ceiling — generated `kind` is a closed enum; unknown wire
    /// values fail generated decode (DTO keeps `String`). `occurredAt` is
    /// `Date` with DTO wire `String` via `Date.ISO8601Format()`.
    /// Upgrade: align kind/date representations before façade swap.
    public func asDomain() throws -> SettlementEventDTO {
        SettlementEventDTO(
            id: id,
            kind: kind.rawValue,
            amount: try amount.asDomain(),
            occurredAt: occurredAt.ISO8601Format(),
            note: note,
            reversesEventID: reversesEventID
        )
    }
}

extension Components.Schemas.InvoiceDetail {
    /// Maps generated InvoiceDetail (`allOf` summary + detail) into
    /// hand-written `InvoiceDetailDTO`.
    ///
    /// Nested `InvoiceDocumentRelation` / `SettlementEvent` map via their
    /// own `asDomain()` (closed role/kind enums; settlement `occurredAt`
    /// Date → ISO8601 string). Upgrade: align those before façade swap.
    public func asDomain() throws -> InvoiceDetailDTO {
        InvoiceDetailDTO(
            summary: try value1.asDomain(),
            saleDate: value2.saleDate,
            vatAmount: try value2.vatAmount.map { try $0.asDomain() },
            bankAccounts: value2.bankAccounts,
            relatedInvoiceIDs: value2.relatedInvoiceIDs,
            relations: value2.relations?.map { $0.asDomain() },
            settlements: try value2.settlements.map { settlements in
                try settlements.map { try $0.asDomain() }
            }
        )
    }
}

extension Components.Schemas.OrganizationMember {
    /// Maps generated OrganizationMember into the hand-written `OrganizationMemberDTO`.
    ///
    /// ponytail: ceiling — generated `role` is a closed enum; unknown wire
    /// values fail generated decode (DTO keeps `String`). `createdAt` is
    /// `Date` with DTO wire `String` via `Date.ISO8601Format()`.
    /// Upgrade: align role/date representations before façade swap.
    public func asDomain() -> OrganizationMemberDTO {
        OrganizationMemberDTO(
            userID: userID,
            email: email,
            displayName: displayName,
            role: role.rawValue,
            createdAt: createdAt.ISO8601Format()
        )
    }
}

extension Components.Schemas.OrganizationMemberList {
    /// Maps generated OrganizationMemberList into hand-written `OrganizationMemberListDTO`.
    ///
    /// Reuses `OrganizationMember.asDomain()`.
    public func asDomain() -> OrganizationMemberListDTO {
        OrganizationMemberListDTO(members: members.map { $0.asDomain() })
    }
}

extension Components.Schemas.DeadLetterJobPage {
    /// Maps generated DeadLetterJobPage into hand-written `DeadLetterJobPageDTO`.
    ///
    /// Reuses `DeadLetterJob.asDomain()`.
    ///
    /// `nextCursor` is nullable end-of-page (empty / past-end), matching live
    /// server + hand-written DTO (`String?`).
    public func asDomain() throws -> DeadLetterJobPageDTO {
        DeadLetterJobPageDTO(
            jobs: try jobs.map { try $0.asDomain() },
            nextCursor: nextCursor
        )
    }
}

extension Components.Schemas.DeadLetterJob {
    /// Maps generated DeadLetterJob into the hand-written `DeadLetterJobDTO`.
    ///
    /// ponytail: ceiling — generated `createdAt` / `updatedAt` are `Date`;
    /// DTO keeps wire `String` via `Date.ISO8601Format()`. Generated
    /// `payload` is required free-form object; DTO keeps `JSONValue?` via
    /// encode→decode. Upgrade: align date/payload representations before
    /// façade swap.
    public func asDomain() throws -> DeadLetterJobDTO {
        DeadLetterJobDTO(
            id: id,
            kind: kind,
            payload: try payload.asJSONValue(),
            attempt: attempt,
            lastError: lastError,
            createdAt: createdAt.ISO8601Format(),
            updatedAt: updatedAt.ISO8601Format()
        )
    }
}

extension Components.Schemas.DeadLetterJob.PayloadPayload {
    fileprivate func asJSONValue() throws -> JSONValue {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}

extension Components.Schemas.RequeuedJob {
    /// Maps generated RequeuedJob into the hand-written `RequeuedJobDTO`.
    ///
    /// ponytail: ceiling — generated `createdAt` / `updatedAt` are `Date`;
    /// DTO keeps wire `String` via `Date.ISO8601Format()`. Generated
    /// `payload` is required free-form object; DTO keeps `JSONValue?` via
    /// encode→decode. Generated `state` is a closed enum (`pending`); DTO
    /// keeps `String` via `rawValue`. Upgrade: align date/payload/state
    /// representations before façade swap.
    public func asDomain() throws -> RequeuedJobDTO {
        RequeuedJobDTO(
            id: id,
            kind: kind,
            payload: try payload.asJSONValue(),
            attempt: attempt,
            state: state.rawValue,
            createdAt: createdAt.ISO8601Format(),
            updatedAt: updatedAt.ISO8601Format()
        )
    }
}

extension Components.Schemas.RequeuedJob.PayloadPayload {
    fileprivate func asJSONValue() throws -> JSONValue {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}

extension Components.Schemas.KsefConnection {
    /// Maps generated KsefConnection into the hand-written `KsefConnectionDTO`.
    ///
    /// ponytail: ceiling — generated `providerKind` / `status` are closed enums;
    /// unknown wire values fail generated decode (DTO keeps `String`). Dates are
    /// `Date` / `Date?` with DTO wire `String` / `String?` via
    /// `Date.ISO8601Format()`. Upgrade: align enum/date representations before
    /// façade swap.
    public func asDomain() -> KsefConnectionDTO {
        KsefConnectionDTO(
            id: id,
            organizationID: organizationID,
            certificateSerial: certificateSerial,
            certificateFingerprint: certificateFingerprint,
            subject: subject,
            validFrom: validFrom.ISO8601Format(),
            validUntil: validUntil.ISO8601Format(),
            providerKind: providerKind.rawValue,
            providerKeyReference: providerKeyReference,
            status: status.rawValue,
            createdAt: createdAt.ISO8601Format(),
            rotatedAt: rotatedAt.map { $0.ISO8601Format() },
            revokedAt: revokedAt.map { $0.ISO8601Format() }
        )
    }
}

extension Components.Schemas.KsefConnectionList {
    /// Maps generated KsefConnectionList into hand-written `KsefConnectionListDTO`.
    ///
    /// Reuses `KsefConnection.asDomain()`.
    public func asDomain() -> KsefConnectionListDTO {
        KsefConnectionListDTO(connections: connections.map { $0.asDomain() })
    }
}

extension Components.Schemas.NotificationEvent {
    /// Maps generated NotificationEvent into the hand-written `NotificationEventDTO`.
    ///
    /// ponytail: ceiling — generated `createdAt` is `Date`; DTO keeps wire
    /// `String` via `Date.ISO8601Format()`. Generated `detail` is required
    /// free-form object; DTO keeps `JSONValue?` via encode→decode.
    /// Upgrade: align date/detail representations before façade swap.
    public func asDomain() throws -> NotificationEventDTO {
        NotificationEventDTO(
            id: id,
            category: category,
            routeToken: routeToken,
            createdAt: createdAt.ISO8601Format(),
            detail: try detail.asJSONValue()
        )
    }
}

extension Components.Schemas.NotificationEvent.DetailPayload {
    fileprivate func asJSONValue() throws -> JSONValue {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}

extension Components.Schemas.Change {
    /// Maps generated Change into the hand-written `ChangeDTO`.
    ///
    /// ponytail: ceiling — generated `operation` is a closed enum; unknown wire
    /// values fail generated decode (DTO keeps `String`). Generated `payload`
    /// is a `oneOf` (InvoiceSummary / BankTransactionSummary /
    /// ReconciliationSuggestion / free-form object); DTO keeps `JSONValue?`
    /// via encode→decode. Upgrade: align operation/payload representations
    /// before façade swap.
    public func asDomain() throws -> ChangeDTO {
        ChangeDTO(
            sequence: sequence,
            resourceType: resourceType,
            resourceID: resourceID,
            operation: operation.rawValue,
            resourceVersion: resourceVersion,
            payload: try payload.map { try $0.asJSONValue() }
        )
    }
}

extension Components.Schemas.Change.PayloadPayload {
    fileprivate func asJSONValue() throws -> JSONValue {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}

extension Components.Schemas.ChangePage {
    /// Maps generated ChangePage into hand-written `ChangePageDTO`.
    ///
    /// Reuses `Change.asDomain()`.
    public func asDomain() throws -> ChangePageDTO {
        ChangePageDTO(
            changes: try changes.map { try $0.asDomain() },
            nextCursor: nextCursor,
            highWaterMark: highWaterMark
        )
    }
}

extension Components.Schemas.ObjectStoreReconcileReport {
    /// Maps generated ObjectStoreReconcileReport into hand-written DTO.
    ///
    /// Field-identical Int counts; no representation gaps.
    public func asDomain() -> ObjectStoreReconcileReportDTO {
        ObjectStoreReconcileReportDTO(
            orphans: orphans,
            missing: missing,
            storeObjects: storeObjects,
            referencedObjects: referencedObjects
        )
    }
}

extension Components.Schemas.OrganizationExport {
    /// Maps generated OrganizationExport into hand-written `OrganizationExportDTO`.
    ///
    /// ponytail: ceiling — generated `status` / `format` are closed enums;
    /// unknown wire values fail generated decode (DTO keeps `String`). Dates
    /// are `Date` / `Date?` with DTO wire `String` / `String?` via
    /// `Date.ISO8601Format()`. Upgrade: align enum/date representations
    /// before façade swap.
    public func asDomain() -> OrganizationExportDTO {
        OrganizationExportDTO(
            id: id,
            organizationID: organizationID,
            requestedByUserID: requestedByUserID,
            jobID: jobID,
            status: status.rawValue,
            format: format.rawValue,
            includeRaw: includeRaw,
            invoiceCount: invoiceCount,
            settlementCount: settlementCount,
            createdAt: createdAt.ISO8601Format(),
            finishedAt: finishedAt.map { $0.ISO8601Format() },
            expiresAt: expiresAt.map { $0.ISO8601Format() },
            errorSafe: errorSafe,
            byteLength: byteLength,
            contentType: contentType,
            sha256: sha256,
            downloadPath: downloadPath
        )
    }
}

extension Components.Schemas.DeletionRequest {
    /// Maps generated DeletionRequest into hand-written `DeletionRequestDTO`.
    ///
    /// ponytail: ceiling — generated `status` is a closed enum; unknown wire
    /// values fail generated decode (DTO keeps `String`). `createdAt` is
    /// `Date` with DTO wire `String` via `Date.ISO8601Format()`. Upgrade:
    /// align enum/date representations before façade swap.
    public func asDomain() -> DeletionRequestDTO {
        DeletionRequestDTO(
            id: id,
            status: status.rawValue,
            legalHoldNote: legalHoldNote,
            operatorProcess: operatorProcess,
            sessionsCleared: sessionsCleared,
            createdAt: createdAt.ISO8601Format()
        )
    }
}
