import Foundation

// Record construction and field copying for archive restore. Generated from the DTO field lists
// in ArchiveModels.swift; every stored property except `id` is copied, including the derived
// version and entry keys, so a restored record is identical to the exported one.

extension ArchiveCategory {
    func apply(to record: CategoryRecord) {
        record.kindRawValue = kindRawValue
        record.canonicalKey = canonicalKey
        record.name = name
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> CategoryRecord {
        let record = CategoryRecord(
            id: id,
            kindRawValue: kindRawValue,
            name: name
        )
        apply(to: record)
        return record
    }
}

extension ArchiveFinancialCategory {
    func apply(to record: FinancialCategoryRecord) {
        record.name = name
        record.kindRawValue = kindRawValue
        record.expenseNatureRawValue = expenseNatureRawValue
        record.canonicalKey = canonicalKey
        record.isArchived = isArchived
        record.sortOrder = sortOrder
        record.colorTokenRawValue = colorTokenRawValue
        record.symbolName = symbolName
        record.summary = summary
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> FinancialCategoryRecord {
        let record = FinancialCategoryRecord(
            id: id,
            name: name,
            kindRawValue: kindRawValue,
            sortOrder: sortOrder
        )
        apply(to: record)
        return record
    }
}

extension ArchiveIncomeSource {
    func apply(to record: IncomeSourceRecord) {
        record.name = name
        record.expectedAmountCanonical = expectedAmountCanonical
        record.expectedCurrencyCode = expectedCurrencyCode
        record.frequencyRawValue = frequencyRawValue
        record.nextExpectedDateISO = nextExpectedDateISO
        record.isEnded = isEnded
        record.endedDateISO = endedDateISO
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> IncomeSourceRecord {
        let record = IncomeSourceRecord(
            id: id,
            name: name,
            frequencyRawValue: frequencyRawValue
        )
        apply(to: record)
        return record
    }
}

extension ArchiveExpectedIncomeEvent {
    func apply(to record: ExpectedIncomeEventRecord) {
        record.sourceID = sourceID
        record.expectedDateISO = expectedDateISO
        record.periodStartISO = periodStartISO
        record.periodEndISO = periodEndISO
        record.expectedAmountCanonical = expectedAmountCanonical
        record.currencyCode = currencyCode
        record.note = note
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> ExpectedIncomeEventRecord {
        let record = ExpectedIncomeEventRecord(
            id: id,
            expectedDateISO: expectedDateISO,
            periodStartISO: periodStartISO,
            periodEndISO: periodEndISO
        )
        apply(to: record)
        return record
    }
}

extension ArchiveTransaction {
    func apply(to record: TransactionRecord) {
        record.kindRawValue = kindRawValue
        record.amountCanonical = amountCanonical
        record.currencyCode = currencyCode
        record.dateISO = dateISO
        record.periodStartISO = periodStartISO
        record.periodEndISO = periodEndISO
        record.accountID = accountID
        record.categoryID = categoryID
        record.linkedExpectedEventID = linkedExpectedEventID
        record.linkedCommitmentID = linkedCommitmentID
        record.linkedSavingsGoalID = linkedSavingsGoalID
        record.linkedTransactionID = linkedTransactionID
        record.conversionEvidenceJSON = conversionEvidenceJSON
        record.transferDirectionRawValue = transferDirectionRawValue
        record.descriptionText = descriptionText ?? ""
        record.note = note
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> TransactionRecord {
        let record = TransactionRecord(
            id: id,
            kindRawValue: kindRawValue,
            amountCanonical: amountCanonical,
            currencyCode: currencyCode,
            dateISO: dateISO,
            periodStartISO: periodStartISO,
            periodEndISO: periodEndISO
        )
        apply(to: record)
        return record
    }
}

extension ArchiveTransactionAmendment {
    func apply(to record: TransactionAmendmentRecord) {
        record.transactionID = transactionID
        record.periodStartISO = periodStartISO
        record.periodEndISO = periodEndISO
        record.kindRawValue = kindRawValue
        record.reason = reason
        record.occurredAt = occurredAt
        record.beforeJSON = beforeJSON
        record.afterJSON = afterJSON
        record.changedFieldsJSON = changedFieldsJSON
    }

    func makeRecord() -> TransactionAmendmentRecord {
        let record = TransactionAmendmentRecord(
            id: id,
            transactionID: transactionID,
            periodStartISO: periodStartISO,
            periodEndISO: periodEndISO,
            kindRawValue: kindRawValue,
            reason: reason,
            occurredAt: occurredAt,
            beforeJSON: beforeJSON,
            afterJSON: afterJSON,
            changedFieldsJSON: changedFieldsJSON
        )
        return record
    }
}

extension ArchiveFinancialAccount {
    func apply(to record: FinancialAccountRecord) {
        record.name = name
        record.kindRawValue = kindRawValue
        record.currencyCode = currencyCode
        record.openingBalanceCanonical = openingBalanceCanonical
        record.openingBalanceDateISO = openingBalanceDateISO
        record.isArchived = isArchived
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> FinancialAccountRecord {
        let record = FinancialAccountRecord(
            id: id,
            name: name,
            kindRawValue: kindRawValue,
            currencyCode: currencyCode
        )
        apply(to: record)
        return record
    }
}

extension ArchiveBudget {
    func apply(to record: BudgetRecord) {
        record.periodStartISO = periodStartISO
        record.periodEndISO = periodEndISO
        record.statusRawValue = statusRawValue
        record.completedAt = completedAt
        record.completedSnapshotID = completedSnapshotID
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> BudgetRecord {
        let record = BudgetRecord(
            id: id,
            periodStartISO: periodStartISO,
            periodEndISO: periodEndISO,
            statusRawValue: statusRawValue
        )
        apply(to: record)
        return record
    }
}

extension ArchiveBudgetAllocation {
    func apply(to record: BudgetAllocationRecord) {
        record.budgetID = budgetID
        record.categoryID = categoryID
        record.amountCanonical = amountCanonical
        record.currencyCode = currencyCode
        record.note = note
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> BudgetAllocationRecord {
        let record = BudgetAllocationRecord(
            id: id,
            budgetID: budgetID,
            categoryID: categoryID,
            amountCanonical: amountCanonical,
            currencyCode: currencyCode
        )
        apply(to: record)
        return record
    }
}

extension ArchiveCommitment {
    func apply(to record: CommitmentRecord) {
        record.name = name
        record.categoryID = categoryID
        record.kindRawValue = kindRawValue
        record.dueDateISO = dueDateISO
        record.activationDateISO = activationDateISO
        record.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
        record.recurrenceInterval = recurrenceInterval
        record.recurrenceAnchorISO = recurrenceAnchorISO
        record.recurrenceAnchorDay = recurrenceAnchorDay
        record.recurrenceAnchorMonth = recurrenceAnchorMonth
        record.amountCanonical = amountCanonical
        record.currencyCode = currencyCode
        record.note = note
        record.createdAt = createdAt
        record.updatedAt = updatedAt
        record.effectiveEndDateISO = effectiveEndDateISO
    }

    func makeRecord() -> CommitmentRecord {
        let record = CommitmentRecord(
            id: id,
            name: name,
            categoryID: categoryID,
            kindRawValue: kindRawValue
        )
        apply(to: record)
        return record
    }
}

extension ArchivePauseInterval {
    func apply(to record: CommitmentPauseIntervalRecord) {
        record.commitmentID = commitmentID
        record.startDateISO = startDateISO
        record.endDateISO = endDateISO
        record.createdAt = createdAt
    }

    func makeRecord() -> CommitmentPauseIntervalRecord {
        let record = CommitmentPauseIntervalRecord(
            id: id,
            commitmentID: commitmentID,
            startDateISO: startDateISO
        )
        apply(to: record)
        return record
    }
}

extension ArchiveWorkingAccount {
    func apply(to record: WorkingAccountRecord) {
        record.calendarIdentity = calendarIdentity
        record.periodLineageKey = periodLineageKey
        record.versionKey = versionKey
        record.periodStartDateISO = periodStartDateISO
        record.periodEndDateISO = periodEndDateISO
        record.versionNumber = versionNumber
        record.statusRawValue = statusRawValue
        record.parentSnapshotID = parentSnapshotID
        record.startedAt = startedAt
        record.updatedAt = updatedAt
        record.completedSnapshotID = completedSnapshotID
    }

    func makeRecord() -> WorkingAccountRecord {
        let record = WorkingAccountRecord(
            id: id,
            periodStartDateISO: periodStartDateISO,
            periodEndDateISO: periodEndDateISO
        )
        apply(to: record)
        return record
    }
}

extension ArchiveWorkingEntry {
    func apply(to record: WorkingAccountEntryRecord) {
        record.workingAccountID = workingAccountID
        record.commitmentID = commitmentID
        record.entryKey = entryKey
        record.answerRawValue = answerRawValue
        record.note = note
        record.lastSavedAt = lastSavedAt
    }

    func makeRecord() -> WorkingAccountEntryRecord {
        let record = WorkingAccountEntryRecord(
            id: id,
            workingAccountID: workingAccountID,
            commitmentID: commitmentID
        )
        apply(to: record)
        return record
    }
}

extension ArchiveCompletedSnapshot {
    func apply(to record: CompletedAccountSnapshotRecord) {
        record.calendarIdentity = calendarIdentity
        record.periodLineageKey = periodLineageKey
        record.versionKey = versionKey
        record.periodStartDateISO = periodStartDateISO
        record.periodEndDateISO = periodEndDateISO
        record.versionNumber = versionNumber
        record.parentSnapshotID = parentSnapshotID
        record.completedAt = completedAt
        record.sourceWorkingAccountID = sourceWorkingAccountID
        record.snapshotFormatVersion = snapshotFormatVersion
        record.totalSummaryCanonicalJSON = totalSummaryCanonicalJSON
        record.frozenTotalsCanonicalJSON = frozenTotalsCanonicalJSON
    }

    func makeRecord() -> CompletedAccountSnapshotRecord {
        let record = CompletedAccountSnapshotRecord(
            id: id,
            periodStartDateISO: periodStartDateISO,
            periodEndDateISO: periodEndDateISO,
            versionNumber: versionNumber,
            sourceWorkingAccountID: sourceWorkingAccountID
        )
        apply(to: record)
        return record
    }
}

extension ArchiveCompletedEntry {
    func apply(to record: CompletedAccountEntrySnapshotRecord) {
        record.snapshotID = snapshotID
        record.originalCommitmentID = originalCommitmentID
        record.commitmentName = commitmentName
        record.commitmentKindRawValue = commitmentKindRawValue
        record.categoryID = categoryID
        record.categoryLabel = categoryLabel
        record.dueDateISO = dueDateISO
        record.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
        record.recurrenceAnchorISO = recurrenceAnchorISO
        record.eligibleOccurrenceDatesJSON = eligibleOccurrenceDatesJSON
        record.amountCanonical = amountCanonical
        record.currencyCode = currencyCode
        record.answerRawValue = answerRawValue
        record.note = note
        record.convertedAmountCanonical = convertedAmountCanonical
        record.targetCurrencyCode = targetCurrencyCode
        record.conversionEvidenceJSON = conversionEvidenceJSON
        record.sourceWasEndedAtCompletion = sourceWasEndedAtCompletion
        record.snapshotFormatVersion = snapshotFormatVersion
    }

    func makeRecord() -> CompletedAccountEntrySnapshotRecord {
        let record = CompletedAccountEntrySnapshotRecord(
            id: id,
            snapshotID: snapshotID,
            originalCommitmentID: originalCommitmentID,
            commitmentName: commitmentName,
            commitmentKindRawValue: commitmentKindRawValue,
            categoryID: categoryID,
            categoryLabel: categoryLabel,
            answerRawValue: answerRawValue
        )
        apply(to: record)
        return record
    }
}

extension ArchiveAmendmentEvent {
    func apply(to record: AmendmentEventRecord) {
        record.periodLineageKey = periodLineageKey
        record.fromSnapshotID = fromSnapshotID
        record.toSnapshotID = toSnapshotID
        record.workingAccountID = workingAccountID
        record.occurredAt = occurredAt
        record.fieldChangesJSON = fieldChangesJSON
    }

    func makeRecord() -> AmendmentEventRecord {
        let record = AmendmentEventRecord(
            id: id,
            periodLineageKey: periodLineageKey,
            workingAccountID: workingAccountID,
            fieldChangesJSON: fieldChangesJSON
        )
        apply(to: record)
        return record
    }
}


// MARK: - FIN-11 savings goals and FIN-10's review records

extension ArchiveSavingsGoal {
    func apply(to record: SavingsGoalRecord) {
        record.name = name
        record.targetAmountCanonical = targetAmountCanonical
        record.currencyCode = currencyCode
        record.targetDateISO = targetDateISO
        record.isArchived = isArchived
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> SavingsGoalRecord {
        let record = SavingsGoalRecord(id: id, name: name)
        apply(to: record)
        return record
    }
}

extension ArchiveRolloverEvent {
    func apply(to record: RolloverEventRecord) {
        record.categoryID = categoryID
        record.fromPeriodStartISO = fromPeriodStartISO
        record.toPeriodStartISO = toPeriodStartISO
        record.amountCanonical = amountCanonical
        record.currencyCode = currencyCode
        record.createdAt = createdAt
    }

    func makeRecord() -> RolloverEventRecord {
        let record = RolloverEventRecord(
            id: id,
            categoryID: categoryID,
            fromPeriodStartISO: fromPeriodStartISO,
            toPeriodStartISO: toPeriodStartISO,
            amountCanonical: amountCanonical,
            currencyCode: currencyCode,
            createdAt: createdAt
        )
        return record
    }
}

extension ArchiveRolloverRule {
    func apply(to record: RolloverRuleRecord) {
        record.ruleRawValue = ruleRawValue
        record.updatedAt = updatedAt
    }

    func makeRecord() -> RolloverRuleRecord {
        let record = RolloverRuleRecord(id: id, categoryID: categoryID, rule: .reset, updatedAt: updatedAt)
        // The raw value is assigned as stored: the archive is checked for unknown rules before it is
        // applied, and nothing here turns one into the default.
        record.ruleRawValue = ruleRawValue
        return record
    }
}

extension ArchiveReviewExplanation {
    func apply(to record: ReviewExplanationRecord) {
        record.periodLineageKey = periodLineageKey
        record.periodStartISO = periodStartISO
        record.periodEndISO = periodEndISO
        record.lineKey = lineKey
        record.explanationText = explanationText
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> ReviewExplanationRecord {
        let record = ReviewExplanationRecord(
            id: id,
            periodLineageKey: periodLineageKey,
            periodStartISO: periodStartISO,
            periodEndISO: periodEndISO,
            lineKey: lineKey,
            explanationText: explanationText
        )
        apply(to: record)
        return record
    }
}

extension ArchiveCompletedReview {
    func apply(to record: CompletedReviewRecord) {
        record.snapshotID = snapshotID
        record.periodLineageKey = periodLineageKey
        record.periodStartISO = periodStartISO
        record.periodEndISO = periodEndISO
        record.completedAt = completedAt
        record.reviewFormatVersion = reviewFormatVersion
        record.payloadJSON = payloadJSON
    }

    func makeRecord() -> CompletedReviewRecord {
        let record = CompletedReviewRecord(
            id: id,
            snapshotID: snapshotID,
            periodLineageKey: periodLineageKey,
            periodStartISO: periodStartISO,
            periodEndISO: periodEndISO,
            completedAt: completedAt,
            reviewFormatVersion: reviewFormatVersion,
            payloadJSON: payloadJSON
        )
        return record
    }
}

// MARK: - Category Intelligence (#262)

extension ArchiveCategoryRule {
    func apply(to record: CategoryRuleRecord) {
        record.scopeRawValue = scopeRawValue
        record.accountID = accountID
        record.transactionKindRawValue = transactionKindRawValue
        record.matchPattern = matchPattern
        record.targetCategoryID = targetCategoryID
        record.isEnabled = isEnabled
        record.provenanceRawValue = provenanceRawValue
        record.evidenceJSON = evidenceJSON
        record.isSuppressed = isSuppressed
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    /// The record's initialiser is the place scope is enforced, so it is built through it and then
    /// given the fields the initialiser does not take. A rule whose scope and account disagree throws
    /// here rather than being stored in a shape nothing can read back.
    func makeRecord() throws -> CategoryRuleRecord {
        guard let scope = CategoryRuleScope(rawValue: scopeRawValue) else {
            throw CategoryIntelligenceError.scopeUnknown(scopeRawValue)
        }
        guard let provenance = CategoryRuleProvenance(rawValue: provenanceRawValue) else {
            throw CategoryIntelligenceError.provenanceUnknown(provenanceRawValue)
        }
        let record = try CategoryRuleRecord(
            id: id,
            scope: scope,
            accountID: accountID,
            transactionKindRawValue: transactionKindRawValue,
            matchPattern: matchPattern,
            targetCategoryID: targetCategoryID,
            isEnabled: isEnabled,
            provenance: provenance,
            evidenceJSON: evidenceJSON,
            isSuppressed: isSuppressed,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        return record
    }
}

extension ArchiveCategoryCandidate {
    func apply(to record: CategoryCandidateRecord) {
        record.transactionKindRawValue = transactionKindRawValue
        record.amountCanonical = amountCanonical
        record.currencyCode = currencyCode
        record.dateISO = dateISO
        record.descriptionText = descriptionText
        record.accountID = accountID
        record.sourceContextJSON = sourceContextJSON
        record.committedTransactionID = committedTransactionID
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> CategoryCandidateRecord {
        let record = CategoryCandidateRecord(
            id: id,
            transactionKindRawValue: transactionKindRawValue,
            amountCanonical: amountCanonical,
            currencyCode: currencyCode,
            dateISO: dateISO,
            descriptionText: descriptionText,
            accountID: accountID,
            sourceContextJSON: sourceContextJSON,
            committedTransactionID: committedTransactionID,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        return record
    }
}

extension ArchiveCategorySuggestion {
    func apply(to record: CategorySuggestionRecord) {
        record.candidateID = candidateID
        record.proposedCategoryID = proposedCategoryID
        record.proposedNewCategoryName = proposedNewCategoryName
        record.evidenceJSON = evidenceJSON
        record.confidenceBandRawValue = confidenceBandRawValue
        record.statusRawValue = statusRawValue
        record.operationID = operationID
        record.committedTransactionID = committedTransactionID
        record.outcomeErrorText = outcomeErrorText
        record.createdAt = createdAt
        record.updatedAt = updatedAt
    }

    func makeRecord() -> CategorySuggestionRecord {
        let record = CategorySuggestionRecord(
            id: id,
            candidateID: candidateID,
            proposedCategoryID: proposedCategoryID,
            proposedNewCategoryName: proposedNewCategoryName,
            evidenceJSON: evidenceJSON,
            confidenceBandRawValue: confidenceBandRawValue,
            status: CategorySuggestionStatus(rawValue: statusRawValue) ?? .pending,
            operationID: operationID,
            committedTransactionID: committedTransactionID,
            outcomeErrorText: outcomeErrorText,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        return record
    }
}
