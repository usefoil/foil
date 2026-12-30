import AppKit
import SwiftUI

enum HistoryVocabularyRecleanResult: Equatable {
    case updated
    case saveRejected
    case cleanupUnavailable
    case cleanupFailed
}

enum HistoryTransformResult: Equatable {
    case added
    case cleanupUnavailable
    case transformFailed
}

struct HistoryPopoverView: View {
    @Environment(\.foilPalette) private var palette

    enum Filter: String, CaseIterable {
        case all = "All"
        case successful = "Successful"
        case failed = "Failed"
    }

    var history: TranscriptionHistory
    var onRetry: ((TranscriptionRecord) -> Void)?
    var onPaste: ((String) -> Void)?
    var onSaveVocabularyTerm: ((String, String?) -> VocabularyTerm?)?
    var onSaveVocabularyCorrection: ((String, String, String?, UUID?, String?) -> VocabularyCorrection?)?
    var onSaveAndRecleanVocabularyCorrection: ((String, String, String?, UUID, String?) async -> HistoryVocabularyRecleanResult)?
    var onTransformTranscript: ((HistoryTransformKind, UUID, String, String?) async -> HistoryTransformResult)?
    var canSaveAndRecleanVocabularyCorrection = false
    var canTransformHistoryTranscripts = false
    var showsHeader = true

    private struct VocabularyCorrectionDraft: Identifiable {
        let id = UUID()
        let recordID: UUID
        let selectedText: String
        let sourceAppName: String?
    }

    private enum VocabularySaveMode: String, CaseIterable, Identifiable {
        case preferredTerm = "Preferred term"
        case correction = "Correction"

        var id: String { rawValue }
    }

    private struct VocabularyToken: Identifiable {
        let id: Int
        let text: String
        let correctionText: String
    }

    private struct VocabularyTokenSelection: Equatable {
        let recordID: UUID
        var lowerTokenID: Int
        var upperTokenID: Int

        init(recordID: UUID, tokenID: Int) {
            self.recordID = recordID
            self.lowerTokenID = tokenID
            self.upperTokenID = tokenID
        }

        var range: ClosedRange<Int> {
            lowerTokenID...upperTokenID
        }
    }

    private struct PendingHistoryTransform: Equatable {
        let recordID: UUID
        let kind: HistoryTransformKind
    }

    private struct HistoryTransformError: Equatable {
        let recordID: UUID
        let message: String
    }

    private struct VocabularyCorrectionPopover: View {
        @Environment(\.foilPalette) private var palette
        let draft: VocabularyCorrectionDraft
        let canShowSaveAndReclean: Bool
        let onCancel: () -> Void
        let onSaveVocabularyTerm: ((String, String?) -> VocabularyTerm?)?
        let onSaveVocabularyCorrection: ((String, String, String?, UUID?, String?) -> VocabularyCorrection?)?
        let onSaveAndRecleanVocabularyCorrection: ((String, String, String?, UUID, String?) async -> HistoryVocabularyRecleanResult)?
        let onRecleanUpdated: () -> Void

        @State private var saveMode: VocabularySaveMode = .correction
        @State private var term: String
        @State private var writtenAs: String
        @State private var correctVersion = ""
        @State private var note = ""
        @State private var saveError: String?
        @State private var isSavingAndRecleaning = false

        init(
            draft: VocabularyCorrectionDraft,
            canShowSaveAndReclean: Bool,
            onCancel: @escaping () -> Void,
            onSaveVocabularyTerm: ((String, String?) -> VocabularyTerm?)?,
            onSaveVocabularyCorrection: ((String, String, String?, UUID?, String?) -> VocabularyCorrection?)?,
            onSaveAndRecleanVocabularyCorrection: ((String, String, String?, UUID, String?) async -> HistoryVocabularyRecleanResult)?,
            onRecleanUpdated: @escaping () -> Void
        ) {
            self.draft = draft
            self.canShowSaveAndReclean = canShowSaveAndReclean
            self.onCancel = onCancel
            self.onSaveVocabularyTerm = onSaveVocabularyTerm
            self.onSaveVocabularyCorrection = onSaveVocabularyCorrection
            self.onSaveAndRecleanVocabularyCorrection = onSaveAndRecleanVocabularyCorrection
            self.onRecleanUpdated = onRecleanUpdated
            _term = State(initialValue: draft.selectedText)
            _writtenAs = State(initialValue: draft.selectedText)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Vocabulary", systemImage: "text.badge.plus")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        isSavingAndRecleaning = false
                        onCancel()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .controlSize(.small)
                    .help("Cancel")
                    .accessibilityLabel("Cancel")
                    .accessibilityIdentifier("history.vocabulary.cancelButton")
                }
                .foilSectionHeader(palette)

                HStack(spacing: 6) {
                    ForEach(VocabularySaveMode.allCases) { mode in
                        Button {
                            saveError = nil
                            saveMode = mode
                        } label: {
                            Text(mode.rawValue)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(HistoryFilterStyle(selected: saveMode == mode))
                        .controlSize(.small)
                        .accessibilityAddTraits(saveMode == mode ? .isSelected : [])
                        .accessibilityValue(saveMode == mode ? "Selected" : "Not selected")
                        .accessibilityIdentifier(
                            mode == .preferredTerm
                                ? "history.vocabulary.mode.preferredTerm"
                                : "history.vocabulary.mode.correction"
                        )
                    }
                }

                if saveMode == .preferredTerm {
                    field("Preferred term") {
                        TextField("Name or phrase to preserve", text: $term, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...3)
                            .accessibilityIdentifier("history.vocabulary.termField")
                            .accessibilityValue(term)
                    }
                } else {
                    field("Foil wrote") {
                        TextField("Phrase Foil wrote", text: $writtenAs, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...3)
                            .accessibilityIdentifier("history.vocabulary.writtenAsField")
                            .accessibilityValue(writtenAs)
                    }

                    field("Use instead") {
                        TextField("Correct version", text: $correctVersion)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("history.vocabulary.correctVersionField")
                    }
                }

                field("Note") {
                    TextField("Optional context", text: $note)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("history.vocabulary.noteField")
                }

                if let saveError {
                    Text(saveError)
                        .font(.caption)
                        .foregroundStyle(palette.warning)
                        .accessibilityIdentifier("history.vocabulary.error")
                }

                HStack(spacing: 10) {
                    Spacer()
                    Button {
                        save()
                    } label: {
                        Label(saveButtonTitle, systemImage: "checkmark")
                    }
                    .buttonStyle(FoilPrimaryButtonStyle())
                    .disabled(!canSave || isFormIncomplete)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.regular)
                    .accessibilityIdentifier("history.vocabulary.saveButton")

                    if saveMode == .correction && canShowSaveAndReclean {
                        Button {
                            Task {
                                await saveAndReclean()
                            }
                        } label: {
                            if isSavingAndRecleaning {
                                Label("Re-cleaning", systemImage: "wand.and.stars")
                            } else {
                                Label("Save and Re-clean", systemImage: "wand.and.stars")
                            }
                        }
                        .disabled(isSavingAndRecleaning || isFormIncomplete)
                        .controlSize(.regular)
                        .accessibilityIdentifier("history.vocabulary.saveAndRecleanButton")
                    }
                }
            }
            .padding(14)
            .frame(width: 360)
            .background(palette.paper)
            .foregroundStyle(palette.text)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondary)
                content()
            }
        }

        private var isFormIncomplete: Bool {
            switch saveMode {
            case .preferredTerm:
                term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .correction:
                writtenAs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                correctVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }

        private var canSave: Bool {
            switch saveMode {
            case .preferredTerm:
                onSaveVocabularyTerm != nil
            case .correction:
                onSaveVocabularyCorrection != nil
            }
        }

        private var saveButtonTitle: String {
            switch saveMode {
            case .preferredTerm: "Save Term"
            case .correction: "Save Correction"
            }
        }

        private func save() {
            saveError = nil
            switch saveMode {
            case .preferredTerm:
                guard let onSaveVocabularyTerm else { return }
                if onSaveVocabularyTerm(term, note) == nil {
                    saveError = "Add a term or phrase for Cleanup to preserve."
                } else {
                    onCancel()
                }
            case .correction:
                guard let onSaveVocabularyCorrection else { return }
                let savedCorrection = onSaveVocabularyCorrection(
                    writtenAs,
                    correctVersion,
                    note,
                    draft.recordID,
                    draft.sourceAppName
                )
                if savedCorrection == nil {
                    saveError = "Add both the phrase Foil wrote and the corrected version."
                } else {
                    onCancel()
                }
            }
        }

        private func saveAndReclean() async {
            guard let onSaveAndRecleanVocabularyCorrection else { return }
            isSavingAndRecleaning = true
            saveError = nil
            let result = await onSaveAndRecleanVocabularyCorrection(
                writtenAs,
                correctVersion,
                note,
                draft.recordID,
                draft.sourceAppName
            )
            isSavingAndRecleaning = false

            switch result {
            case .updated:
                onRecleanUpdated()
            case .saveRejected:
                saveError = "Add both the phrase Foil wrote and the corrected version."
            case .cleanupUnavailable:
                saveError = "Turn on transcript cleanup and choose a cleanup provider to re-clean this transcript."
            case .cleanupFailed:
                saveError = "Could not re-clean this transcript. The History item was left unchanged."
            }
        }
    }

    @State private var searchText = ""
    @State private var filter: Filter = .all
    @State private var sourceAppFilter: String?
    @State private var isShowingClearConfirmation = false
    @State private var isShowingDeleteOlderConfirmation = false
    @State private var isShowingDeleteFilteredConfirmation = false
    @State private var deleteOlderDays: Int = 7
    @State private var pendingDeleteRecord: TranscriptionRecord?
    @State private var pendingDetailDeleteRecord: TranscriptionRecord?
    @State private var selectedRecord: TranscriptionRecord?
    @State private var editedText = ""
    @State private var vocabularyDraft: VocabularyCorrectionDraft?
    @State private var vocabularySelection: VocabularyTokenSelection?
    @State private var pendingHistoryTransform: PendingHistoryTransform?
    @State private var historyTransformError: HistoryTransformError?

    private var filteredRecords: [TranscriptionRecord] {
        history.records.filter { record in
            let matchesFilter = switch filter {
            case .all: true
            case .successful: !record.isFailure
            case .failed: record.isFailure
            }
            guard matchesFilter else { return false }

            if let sourceAppFilter, record.sourceAppName != sourceAppFilter {
                return false
            }

            if searchText.isEmpty { return true }
            if let text = record.text {
                return text.localizedCaseInsensitiveContains(searchText)
            }
            if let error = record.error {
                return error.localizedCaseInsensitiveContains(searchText)
            }
            return false
        }
    }

    private var sourceAppFilters: [String] {
        let names = history.records.compactMap { record -> String? in
            let trimmed = record.sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        return Array(Set(names)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                header
                if let original = history.lastRecoverableOriginalText {
                    originalRecoveryBar(original)
                }
            }
            searchAndFilters
            palette.divider.frame(height: 1).accessibilityHidden(true)
            if filteredRecords.isEmpty {
                emptyState
            } else {
                recordsList
            }
        }
        .accessibilityIdentifier("history.root")
        .frame(minWidth: 420, idealWidth: 560, minHeight: 420, idealHeight: 560)
        .foregroundStyle(palette.text)
        .background(palette.paper)
        .alert("Clear History?", isPresented: $isShowingClearConfirmation) {
            Button("Clear History", role: .destructive) {
                history.clear()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all stored transcripts and any retained failed-audio retry files from this Mac.")
        }
        .alert("Delete History Item?", isPresented: pendingDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                if let pendingDeleteRecord {
                    history.delete(id: pendingDeleteRecord.id)
                    if selectedRecord?.id == pendingDeleteRecord.id {
                        selectedRecord = nil
                    }
                }
                pendingDeleteRecord = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteRecord = nil
            }
        } message: {
            Text("This removes the selected transcript and any retained failed-audio retry file from this Mac.")
        }
        .alert("Delete Old Records?", isPresented: $isShowingDeleteOlderConfirmation) {
            Button("Delete", role: .destructive) {
                let cutoff = Calendar.current.date(byAdding: .day, value: -deleteOlderDays, to: Date()) ?? Date()
                history.deleteOlderThan(cutoff)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently delete all transcriptions older than \(deleteOlderDays) days.")
        }
        .alert("Delete Filtered History?", isPresented: $isShowingDeleteFilteredConfirmation) {
            Button("Delete Filtered", role: .destructive) {
                history.deleteFiltered(filteredRecords)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes the currently visible filtered transcripts and any retained failed-audio retry files from this Mac.")
        }
        .sheet(item: $selectedRecord) { record in
            detailView(for: history.records.first { $0.id == record.id } ?? record)
        }
        .onReceive(NotificationCenter.default.publisher(for: .foilHistoryUITestCommandRelay)) { notification in
            guard let command = HistoryUITestCommand(notification: notification) else { return }
            handleUITestHistoryCommand(command)
        }
    }

    private var pendingDeleteConfirmation: Binding<Bool> {
        Binding(
            get: { pendingDeleteRecord != nil },
            set: { isPresented in
                if !isPresented {
                    pendingDeleteRecord = nil
                }
            }
        )
    }

    private func handleUITestHistoryCommand(_ command: HistoryUITestCommand) {
        switch command.name {
        case "search":
            searchText = command.query ?? ""
        case "filter":
            if let value = command.filter,
               let nextFilter = Filter(rawValue: value) {
                filter = nextFilter
            }
        case "appFilter":
            if let appName = command.appName, sourceAppFilters.contains(appName) {
                sourceAppFilter = appName
            } else {
                sourceAppFilter = nil
            }
        case "showDeleteFirst":
            pendingDeleteRecord = filteredRecords.first
        case "cancelDeleteFirst":
            pendingDeleteRecord = nil
        case "selectDetail":
            guard filteredRecords.indices.contains(command.index) else { return }
            let record = filteredRecords[command.index]
            selectedRecord = record
            editedText = record.text ?? ""
        case "showDetailDelete":
            pendingDetailDeleteRecord = selectedRecord
        case "cancelDetailDelete":
            pendingDetailDeleteRecord = nil
        case "dismissDetail":
            selectedRecord = nil
        case "showDeleteFiltered":
            isShowingDeleteFilteredConfirmation = true
        case "cancelDeleteFiltered":
            isShowingDeleteFilteredConfirmation = false
        case "showClear":
            isShowingClearConfirmation = true
        case "clear":
            isShowingClearConfirmation = false
            history.clear()
        case "transform":
            guard filteredRecords.indices.contains(command.index),
                  let transformKindRaw = command.transformKind,
                  let transformKind = HistoryTransformKind(rawValue: transformKindRaw),
                  let text = filteredRecords[command.index].text else {
                return
            }
            let record = filteredRecords[command.index]
            transformTranscript(record: record, text: text, kind: transformKind)
        default:
            break
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("History")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(history.isPersistenceEnabled ? "\(history.records.count) of \(history.retentionLimit) stored" : "History storage off")
                    .font(.caption)
                    .foregroundStyle(palette.headerSecondary)
            }

            Spacer()

            Button {
                copy(history.exportMarkdown())
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .padding(.horizontal, 6)
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("history.exportButton")
            .disabled(history.records.isEmpty)

            Button(role: .destructive) {
                isShowingClearConfirmation = true
            } label: {
                Text("Clear")
                    .padding(.horizontal, 6)
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("history.clearButton")
            .disabled(!history.canClear)

            Menu {
                Button("Delete Older Than 7 Days") {
                    deleteOlderDays = 7
                    isShowingDeleteOlderConfirmation = true
                }
                Button("Delete Older Than 30 Days") {
                    deleteOlderDays = 30
                    isShowingDeleteOlderConfirmation = true
                }
                Divider()
                Button("Delete All Filtered", role: .destructive) {
                    isShowingDeleteFilteredConfirmation = true
                }
                .disabled(filteredRecords.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: 24, minHeight: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityIdentifier("history.moreMenu")
            .accessibilityLabel("More actions")
        }
        .buttonStyle(.plain)
        .tint(palette.headerText)
        .foilSectionHeader(palette)
        .accessibilityIdentifier("history.header")
    }

    private func originalRecoveryBar(_ original: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle")
                .foregroundStyle(palette.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Latest original is available")
                    .font(.caption.weight(.semibold))
                Text("Kept in memory until Foil quits or History is cleared.")
                    .font(.caption2)
                    .foregroundStyle(palette.secondary)
            }
            Spacer()
            Button("Copy original") {
                copy(original)
            }
            .controlSize(.small)
            .accessibilityIdentifier("history.original.copyButton")
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .accessibilityIdentifier("history.original.recoveryBar")
    }

    private var searchAndFilters: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.secondary)
                TextField("Search transcriptions...", text: $searchText)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("history.searchField")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(palette.subtle, in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(palette.outline)
                    .allowsHitTesting(false)
            }

            HStack {
                ForEach(Filter.allCases, id: \.self) { filter in
                    Button(filter.rawValue) {
                        self.filter = filter
                    }
                    .buttonStyle(HistoryFilterStyle(selected: self.filter == filter))
                    .controlSize(.small)
                    .accessibilityAddTraits(self.filter == filter ? .isSelected : [])
                    .accessibilityValue(self.filter == filter ? "Selected" : "Not selected")
                }
            }
            .accessibilityIdentifier("history.filterPicker")

            if !sourceAppFilters.isEmpty {
                HStack {
                    Button("All apps") {
                        sourceAppFilter = nil
                    }
                    .buttonStyle(HistoryFilterStyle(selected: sourceAppFilter == nil))
                    .controlSize(.small)
                    .accessibilityIdentifier("history.appFilter.allApps")
                    .accessibilityAddTraits(sourceAppFilter == nil ? .isSelected : [])
                    .accessibilityValue(sourceAppFilter == nil ? "Selected" : "Not selected")

                    ForEach(sourceAppFilters, id: \.self) { appName in
                        Button(appName) {
                            sourceAppFilter = appName
                        }
                        .buttonStyle(HistoryFilterStyle(selected: sourceAppFilter == appName))
                        .controlSize(.small)
                        .accessibilityIdentifier("history.appFilter.\(appName)")
                        .accessibilityAddTraits(sourceAppFilter == appName ? .isSelected : [])
                        .accessibilityValue(sourceAppFilter == appName ? "Selected" : "Not selected")
                    }
                }
                .accessibilityIdentifier("history.appFilterPicker")
            }
        }
        .padding(10)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: emptyStateImage)
                .font(.title2)
                .foregroundStyle(palette.secondary)
            Text(emptyStateTitle)
                .font(.headline)
                .foregroundStyle(palette.text)
                .accessibilityIdentifier("history.emptyState.title")
            Text(emptyStateDetail)
                .font(.caption)
                .foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
                .accessibilityIdentifier("history.emptyState.detail")
            Spacer()
        }
        .accessibilityLabel("\(emptyStateTitle). \(emptyStateDetail)")
        .accessibilityIdentifier("history.emptyState")
    }

    private var emptyStateImage: String {
        if !history.isPersistenceEnabled { return "clock.badge.xmark" }
        if !searchText.isEmpty { return "magnifyingglass" }
        switch filter {
        case .all:
            return "clock"
        case .successful:
            return "text.bubble"
        case .failed:
            return "exclamationmark.triangle"
        }
    }

    private var emptyStateTitle: String {
        if !history.isPersistenceEnabled { return "History storage is off" }
        if !searchText.isEmpty || sourceAppFilter != nil { return "No matches" }
        switch filter {
        case .all:
            return "No transcriptions yet"
        case .successful:
            return "No successful transcriptions"
        case .failed:
            return "No failed transcriptions"
        }
    }

    private var emptyStateDetail: String {
        if !history.isPersistenceEnabled {
            return "Turn on history retention in Settings to keep future transcripts here."
        }
        if !searchText.isEmpty || sourceAppFilter != nil {
            return "Clear the search or change the filter to see more history."
        }
        switch filter {
        case .all:
            return "Record with your hotkey or the Start button, then completed transcripts will appear here."
        case .successful:
            return "Successful transcripts will appear here after recording and transcription finish."
        case .failed:
            return "Retryable failures appear here with their retained audio when transcription fails."
        }
    }

    private var recordsList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(filteredRecords) { record in
                    recordRow(record)
                    palette.divider.frame(height: 1).accessibilityHidden(true)
                }
            }
        }
    }

    private func recordRow(_ record: TranscriptionRecord) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: record.isFailure ? "exclamationmark.triangle.fill" : "text.bubble")
                .foregroundStyle(record.isFailure ? palette.warning : palette.secondary)
                .font(.caption)
                .padding(.top, 3)

            VStack(alignment: .leading, spacing: 4) {
                transcriptSummary(for: record)
                HStack(spacing: 5) {
                    Text(record.relativeTimestamp)
                    if let sourceAppName = record.sourceAppName {
                        Text("·")
                        Text(sourceAppName)
                    }
                    if let transformKind = record.transformKind {
                        Text("·")
                        Label(transformKind.displayName, systemImage: transformKind.systemImage)
                    }
                }
                .font(.caption)
                .foregroundStyle(palette.secondary)
                Button {
                    selectedRecord = record
                    editedText = record.text ?? ""
                } label: {
                    Label("Details", systemImage: "info.circle")
                }
                .accessibilityIdentifier("history.row.detailsButton")
                .buttonStyle(.borderless)
                .controlSize(.small)
                .frame(minHeight: 18)
            }

            Spacer()

            rowActions(for: record)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history.row")
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func transcriptSummary(for record: TranscriptionRecord) -> some View {
        if let text = record.text {
            VStack(alignment: .leading, spacing: 5) {
                WrappingHStack(horizontalSpacing: 3, verticalSpacing: 3) {
                    ForEach(vocabularyTokens(from: text)) { token in
                        vocabularyTokenButton(record: record, token: token)
                    }

                    if transcriptNeedsEllipsis(text) {
                        Text("...")
                            .font(.body)
                            .foregroundStyle(palette.secondary)
                    }
                }

                if let selectedText = selectedVocabularyText(for: record, tokens: vocabularyTokens(from: text)) {
                    HStack(spacing: 8) {
                        Text(selectedText)
                            .font(.caption)
                            .lineLimit(1)
                            .foregroundStyle(palette.secondary)
                            .accessibilityIdentifier("history.vocabulary.selectedText")

                        Button {
                            beginVocabularyCorrection(for: record, writtenAs: selectedText)
                        } label: {
                            Label("Add selected", systemImage: "text.badge.plus")
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("history.vocabulary.addSelectionButton")
                        .popover(
                            isPresented: vocabularyPopoverPresentation(for: record),
                            attachmentAnchor: .rect(.bounds),
                            arrowEdge: .bottom
                        ) {
                            if let draft = vocabularyDraft, draft.recordID == record.id {
                                vocabularyCorrectionPopover(for: draft)
                            }
                        }

                        Button {
                            clearVocabularySelection()
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.plain)
                        .controlSize(.small)
                        .help("Clear Vocabulary selection")
                        .accessibilityLabel("Clear Vocabulary selection")
                        .accessibilityIdentifier("history.vocabulary.clearSelectionButton")
                    }
                }

                if pendingHistoryTransform?.recordID == record.id {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Transforming with \(pendingHistoryTransform?.kind.displayName ?? "selected action")...")
                    }
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .accessibilityIdentifier("history.transform.progress")
                }

                if historyTransformError?.recordID == record.id, let message = historyTransformError?.message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(palette.warning)
                        .accessibilityIdentifier("history.transform.error")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(record.error ?? "")
                .lineLimit(3)
                .font(.body)
                .textSelection(.enabled)
                .foregroundStyle(palette.warning)
        }
    }

    private func vocabularyTokenButton(record: TranscriptionRecord, token: VocabularyToken) -> some View {
        let isSelected = isVocabularyTokenSelected(record: record, token: token)
        return Button {
            selectVocabularyToken(record: record, token: token)
        } label: {
            Text(token.text)
                .font(.body)
                .lineLimit(1)
                .foregroundStyle(isSelected ? palette.paper : palette.text)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(
                    isSelected ? palette.text : palette.subtle,
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .help("Select \(token.correctionText) for Vocabulary")
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("history.row.transcriptVocabularyToken")
        .accessibilityLabel("\(isSelected ? "Selected" : "Select") \(token.correctionText) for Vocabulary")
    }

    @ViewBuilder
    private func rowActions(for record: TranscriptionRecord) -> some View {
        HStack(spacing: 8) {
            if let text = record.text {
                Button {
                    copy(text)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel("Copy")
                .accessibilityIdentifier("history.row.copyButton")
                .help("Copy")
                .frame(minWidth: 24, minHeight: 18)

                Menu {
                    ForEach(HistoryTransformKind.allCases) { transformKind in
                        Button {
                            transformTranscript(record: record, text: text, kind: transformKind)
                        } label: {
                            Label(transformKind.displayName, systemImage: transformKind.systemImage)
                        }
                        .accessibilityIdentifier("history.transform.\(transformKind.rawValue)")
                    }
                } label: {
                    Image(systemName: "wand.and.stars")
                }
                .accessibilityLabel("Transform")
                .accessibilityIdentifier("history.row.transformMenu")
                .help("Transform")
                .disabled(!canTransformHistoryTranscripts || pendingHistoryTransform != nil)
                .frame(minWidth: 24, minHeight: 18)

                Button {
                    onPaste?(text)
                } label: {
                    Image(systemName: "arrow.turn.down.left")
                }
                .accessibilityLabel("Paste Again")
                .accessibilityIdentifier("history.row.pasteAgainButton")
                .help("Paste Again")
                .frame(minWidth: 24, minHeight: 18)
            }

            if record.isFailure, record.audioFileURL != nil {
                Button {
                    onRetry?(record)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Retry")
                .accessibilityIdentifier("history.row.retryButton")
                .help("Retry")
                .frame(minWidth: 24, minHeight: 18)
            }

            Button(role: .destructive) {
                pendingDeleteRecord = record
            } label: {
                Image(systemName: "trash")
            }
            .accessibilityLabel("Delete")
            .accessibilityIdentifier("history.row.deleteButton")
            .help("Delete")
            .frame(minWidth: 24, minHeight: 18)
        }
        .buttonStyle(.borderless)
    }

    private func transformTranscript(record: TranscriptionRecord, text: String, kind: HistoryTransformKind) {
        guard pendingHistoryTransform == nil else { return }
        guard let onTransformTranscript else {
            historyTransformError = HistoryTransformError(
                recordID: record.id,
                message: "Choose a cleanup provider before transforming this transcript."
            )
            return
        }

        pendingHistoryTransform = PendingHistoryTransform(recordID: record.id, kind: kind)
        historyTransformError = nil
        Task {
            let result = await onTransformTranscript(kind, record.id, text, record.sourceAppName)
            await MainActor.run {
                pendingHistoryTransform = nil
                switch result {
                case .added:
                    historyTransformError = nil
                case .cleanupUnavailable:
                    historyTransformError = HistoryTransformError(
                        recordID: record.id,
                        message: "Choose a cleanup provider before transforming this transcript."
                    )
                case .transformFailed:
                    historyTransformError = HistoryTransformError(
                        recordID: record.id,
                        message: "Could not transform this transcript. The original was left unchanged."
                    )
                }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func detailView(for record: TranscriptionRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(record.isFailure ? "Failure" : "Transcript")
                    .font(.headline)
                Spacer()
                Text(record.relativeTimestamp)
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
            }

            if let text = record.text {
                EditableTranscriptTextView(
                    text: $editedText,
                    accessibilityIdentifier: "history.detail.editor"
                )
                    .frame(minHeight: 180)

                HStack {
                    Button {
                        history.updateSuccess(id: record.id, text: editedText)
                    } label: {
                        Label("Save", systemImage: "checkmark")
                    }
                    .accessibilityIdentifier("history.detail.saveButton")
                    .frame(minHeight: 18)

                    Button {
                        copy(editedText)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .accessibilityIdentifier("history.detail.copyButton")
                    .frame(minHeight: 18)

                    Button {
                        onPaste?(editedText)
                    } label: {
                        Label("Paste", systemImage: "arrow.turn.down.left")
                    }
                    .accessibilityIdentifier("history.detail.pasteButton")
                    .frame(minHeight: 18)

                    Spacer()

                    Button("Revert") {
                        editedText = text
                    }
                    .frame(minHeight: 18)
                }
                .buttonStyle(.borderless)
            } else {
                Text(record.error ?? "")
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(palette.warning)
                    .accessibilityIdentifier("history.detail.error")

                if record.audioFileURL != nil {
                    Button {
                        onRetry?(record)
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                    .accessibilityIdentifier("history.detail.retryButton")
                    .frame(minHeight: 18)
                }
            }

            palette.divider.frame(height: 1).accessibilityHidden(true)

            if pendingDetailDeleteRecord?.id == record.id {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Delete this history item?")
                        .font(.callout.weight(.semibold))
                    Text("This removes the selected transcript and any retained failed-audio retry file from this Mac.")
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                    HStack {
                        Button("Confirm Delete", role: .destructive) {
                            history.delete(id: record.id)
                            pendingDetailDeleteRecord = nil
                            selectedRecord = nil
                        }
                        .accessibilityIdentifier("history.detail.confirmDeleteButton")

                        Button("Cancel") {
                            pendingDetailDeleteRecord = nil
                        }
                        .accessibilityIdentifier("history.detail.cancelDeleteButton")
                    }
                    .buttonStyle(.borderless)
                }
                .padding(10)
                .background(palette.subtle, in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(palette.warning)
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("history.detail.deleteConfirmation")
            }

            HStack {
                Button(role: .destructive) {
                    pendingDetailDeleteRecord = record
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .accessibilityIdentifier("history.detail.deleteButton")
                .frame(minHeight: 18)

                Spacer()

                Button("Done") {
                    selectedRecord = nil
                }
                .buttonStyle(FoilPrimaryButtonStyle())
                .accessibilityIdentifier("history.detail.doneButton")
                .frame(minHeight: 18)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 520)
        .frame(minHeight: 320)
        .foregroundStyle(palette.text)
        .background(palette.paper)
        .onAppear {
            editedText = record.text ?? ""
        }
    }

    private func beginVocabularyCorrection(for record: TranscriptionRecord, writtenAs: String) {
        let normalizedWrittenAs = writtenAs.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedWrittenAs.isEmpty else { return }

        vocabularyDraft = VocabularyCorrectionDraft(
            recordID: record.id,
            selectedText: normalizedWrittenAs,
            sourceAppName: record.sourceAppName
        )
    }

    private func selectVocabularyToken(record: TranscriptionRecord, token: VocabularyToken) {
        guard var selection = vocabularySelection, selection.recordID == record.id else {
            vocabularySelection = VocabularyTokenSelection(recordID: record.id, tokenID: token.id)
            return
        }

        if token.id < selection.lowerTokenID {
            selection.lowerTokenID = token.id
        } else if token.id > selection.upperTokenID {
            selection.upperTokenID = token.id
        } else if selection.lowerTokenID == selection.upperTokenID {
            clearVocabularySelection()
            return
        } else {
            selection = VocabularyTokenSelection(recordID: record.id, tokenID: token.id)
        }

        vocabularySelection = selection
    }

    private func clearVocabularySelection() {
        vocabularySelection = nil
    }

    private func isVocabularyTokenSelected(record: TranscriptionRecord, token: VocabularyToken) -> Bool {
        guard let selection = vocabularySelection, selection.recordID == record.id else { return false }
        return selection.range.contains(token.id)
    }

    private func selectedVocabularyText(for record: TranscriptionRecord, tokens: [VocabularyToken]) -> String? {
        guard let selection = vocabularySelection, selection.recordID == record.id else { return nil }
        let selectedTokens = tokens.filter { selection.range.contains($0.id) }
        guard !selectedTokens.isEmpty else { return nil }
        return selectedTokens.map(\.correctionText).joined(separator: " ")
    }

    private func vocabularyPopoverPresentation(for record: TranscriptionRecord) -> Binding<Bool> {
        Binding(
            get: { vocabularyDraft?.recordID == record.id },
            set: { isPresented in
                if !isPresented, vocabularyDraft?.recordID == record.id {
                    vocabularyDraft = nil
                }
            }
        )
    }

    private func vocabularyCorrectionPopover(for draft: VocabularyCorrectionDraft) -> some View {
        VocabularyCorrectionPopover(
            draft: draft,
            canShowSaveAndReclean: canShowSaveAndReclean,
            onCancel: { vocabularyDraft = nil },
            onSaveVocabularyTerm: onSaveVocabularyTerm,
            onSaveVocabularyCorrection: onSaveVocabularyCorrection,
            onSaveAndRecleanVocabularyCorrection: onSaveAndRecleanVocabularyCorrection,
            onRecleanUpdated: {
                clearVocabularySelection()
                vocabularyDraft = nil
            }
        )
    }

    private var canShowSaveAndReclean: Bool {
        onSaveAndRecleanVocabularyCorrection != nil && canSaveAndRecleanVocabularyCorrection
    }

    private func vocabularyTokens(from text: String) -> [VocabularyToken] {
        text.split(whereSeparator: \.isWhitespace)
            .prefix(28)
            .enumerated()
            .compactMap { index, rawToken in
                let displayText = String(rawToken)
                let correctionText = displayText.trimmingCharacters(in: .punctuationCharacters)
                guard !correctionText.isEmpty else { return nil }
                return VocabularyToken(id: index, text: displayText, correctionText: correctionText)
            }
    }

    private func transcriptNeedsEllipsis(_ text: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace).count > 28
    }
}

private struct HistoryFilterStyle: ButtonStyle {
    @Environment(\.foilPalette) private var palette
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? palette.paper : palette.text)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(selected ? palette.text : palette.subtle, in: Capsule())
            .overlay {
                Capsule().strokeBorder(configuration.isPressed ? palette.text : palette.outline)
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
    }
}

private struct EditableTranscriptTextView: NSViewRepresentable {
    @Environment(\.foilPalette) private var palette
    @Binding var text: String
    let accessibilityIdentifier: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.borderType = .bezelBorder

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.string = text
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.drawsBackground = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityIdentifier(accessibilityIdentifier)

        scrollView.documentView = textView
        applyColors(to: textView, in: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            textView.string = text
            textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        }
        applyColors(to: textView, in: scrollView)
    }

    private func applyColors(to textView: NSTextView, in scrollView: NSScrollView) {
        let paper = NSColor(palette.paper)
        let ink = NSColor(palette.text)
        scrollView.backgroundColor = paper
        textView.backgroundColor = paper
        if textView.textColor != ink {
            textView.textColor = ink
            textView.insertionPointColor = ink
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}

private struct WrappingHStack: Layout {
    var horizontalSpacing: CGFloat = 4
    var verticalSpacing: CGFloat = 4

    private struct Item {
        let index: Int
        let size: CGSize
    }

    private struct Row {
        var items: [Item] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, maxWidth: proposal.width ?? .greatestFiniteMagnitude)
        let width = proposal.width ?? rows.map(\.width).max() ?? 0
        let height = rows.enumerated().reduce(CGFloat.zero) { partial, item in
            partial + item.element.height + (item.offset == 0 ? 0 : verticalSpacing)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(for: subviews, maxWidth: bounds.width)
        var y = bounds.minY

        for row in rows {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private func rows(for subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        let constrainedWidth = maxWidth.isFinite ? maxWidth : .greatestFiniteMagnitude

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let nextWidth = current.items.isEmpty ? size.width : current.width + horizontalSpacing + size.width

            if !current.items.isEmpty, nextWidth > constrainedWidth {
                rows.append(current)
                current = Row()
            }

            current.items.append(Item(index: index, size: size))
            current.width = current.items.count == 1 ? size.width : current.width + horizontalSpacing + size.width
            current.height = max(current.height, size.height)
        }

        if !current.items.isEmpty {
            rows.append(current)
        }

        return rows
    }
}
