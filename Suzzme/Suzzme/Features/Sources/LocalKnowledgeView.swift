import SwiftUI
import UniformTypeIdentifiers

struct LocalKnowledgeView: View {
    enum KnowledgeViewMode: String, CaseIterable, Identifiable {
        case list = "Notes"
        case constellation = "Constellation"
        var id: String { rawValue }
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var search = ""
    @State private var question = ""
    @State private var showsAdd = false
    @State private var showsImporter = false
    @State private var showsFolderImporter = false
    @State private var showsExporter = false
    @State private var export = KnowledgeMarkdownDocument(text: "")
    @State private var transferError: String?
    @State private var viewMode: KnowledgeViewMode = .list
    @State private var navigationNoteID: UUID? = nil

    private var library: LocalKnowledgeController { environment.localKnowledge }
    private var filtered: [LocalKnowledgeNote] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? library.notes : library.notes.filter { ($0.title + " " + $0.text).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Group {
            if viewMode == .constellation && !library.notes.isEmpty {
                VaultConstellationView(notes: library.notes) { selectedID in
                    navigationNoteID = selectedID
                }
            } else {
                notesForm
            }
        }
        .navigationTitle("Local Knowledge")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Paste Text", systemImage: "text.append") { showsAdd = true }
                        .accessibilityIdentifier("suzzme-knowledge-add")
                    Button("Choose Files", systemImage: "doc.badge.plus") { showsImporter = true }
                        .accessibilityIdentifier("suzzme-knowledge-import")
                    Button("Choose Folder or Vault", systemImage: "folder.badge.plus") { showsFolderImporter = true }
                        .accessibilityIdentifier("suzzme-knowledge-import-folder")
                } label: {
                    Label("Import", systemImage: "plus")
                }
                .disabled(library.isWorking)
            }
            ToolbarItem(placement: .secondaryAction) {
                Menu {
                    Button(viewMode == .list ? "Show Note Graph" : "Show Saved Excerpts",
                           systemImage: viewMode == .list ? "point.3.connected.trianglepath.dotted" : "list.bullet") {
                        viewMode = viewMode == .list ? .constellation : .list
                    }
                    .disabled(library.notes.isEmpty)
                    Button("Export Markdown", systemImage: "square.and.arrow.up") {
                        export = .init(text: LocalKnowledgeEngine.markdown(library.notes))
                        showsExporter = true
                    }
                    .disabled(library.notes.isEmpty || library.isWorking)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .navigationDestination(item: $navigationNoteID) { id in
            LocalKnowledgeDetail(noteID: id)
        }
        .task { await library.load(); await environment.inspectInformation() }
        .onDisappear { library.cancel() }
        .sheet(isPresented: $showsAdd) { AddKnowledgeTextView(library: library) }
        .fileImporter(isPresented: $showsImporter,
            allowedContentTypes: [.pdf, .plainText, UTType(filenameExtension: "md") ?? .plainText], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): library.importFiles(urls)
                case .failure: transferError = "The selected files couldn’t be opened. Try selecting them again."
                }
            }
        .fileImporter(isPresented: $showsFolderImporter, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let folder = urls.first { library.importFolder(folder) }
                else { transferError = LocalKnowledgeError.unsupportedFolder.localizedDescription }
            case .failure: transferError = "The selected folder couldn’t be opened. Nothing was imported."
            }
        }
        .fileExporter(isPresented: $showsExporter, document: export, contentType: .plainText, defaultFilename: "Suzzme Local Knowledge.md") { result in
            if case .failure = result { transferError = "The Markdown export couldn’t be saved. Choose another location and try again." }
        }
    }

    private var notesForm: some View {
        Form {
            Section {
                Text("Import PDFs, text, Markdown, or an Obsidian vault. Suzzme saves selected excerpts on this device.")
                    .fixedSize(horizontal: false, vertical: true)
                if let date = library.notes.first?.analyzedAt {
                    Text("Latest saved import \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
                DisclosureGroup("Import details") {
                    Text("Re-import a file or folder to add changes. Unchanged documents are skipped. Scanned PDFs need searchable text before they can be imported.")
                        .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if library.isWorking {
                Section {
                    Label(library.status ?? "Analyzing on this device…", systemImage: "hourglass")
                        .accessibilityIdentifier("suzzme-knowledge-working")
                    Button("Stop", role: .cancel) { library.cancel() }
                        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        .accessibilityIdentifier("suzzme-knowledge-stop")
                }
            } else if let status = library.status {
                Section { Text(status).font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary) }
            }
            if let error = library.error ?? transferError {
                Section {
                    Label(error, systemImage: "exclamationmark.circle")
                    Button("Dismiss") { library.dismissError(); transferError = nil }
                }
            }
            #if os(macOS)
            Section("Daily Summary") {
                InformationSourceControls(source: .localKnowledge, canEnable: !library.notes.isEmpty)
                Text("When enabled, only excerpts saved today can appear in the Mac Daily Summary. Suzzme does not watch the folder or rescan original files.")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
            }
            #endif
            Section("Saved excerpts") {
                if !library.isLoaded && library.error == nil {
                    ProgressView("Opening your library…")
                } else if library.notes.isEmpty {
                    Text("Your library is empty. Add a short note or choose a PDF or text file to begin.")
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                } else if filtered.isEmpty {
                    Text("No matching notes. Try another phrase.").foregroundStyle(SuzzmeTheme.textSecondary)
                } else {
                    ForEach(filtered) { note in
                        NavigationLink { LocalKnowledgeDetail(noteID: note.id) } label: {
                            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                                Text(note.title).font(.headline)
                                Text(note.excerpts.first ?? "").font(.subheadline).lineLimit(2)
                                    .foregroundStyle(SuzzmeTheme.textSecondary)
                                Text(note.analyzedAt, format: .dateTime.month().day().hour().minute()).font(.caption)
                                    .foregroundStyle(SuzzmeTheme.textSecondary)
                            }
                            .padding(.vertical, SuzzmeTheme.Spacing.xs)
                        }
                    }
                }
            }
            Section {
                TextField("Ask a question using a name or phrase from a note", text: $question, axis: .vertical)
                    .accessibilityLabel("Question about your local library")
                    .accessibilityIdentifier("suzzme-knowledge-question")
                    .onSubmit { ask() }
                Button("Ask Your Library", systemImage: "text.magnifyingglass", action: ask)
                    .disabled(library.isWorking || library.notes.isEmpty || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || question.count > 1_000)
                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    .accessibilityIdentifier("suzzme-knowledge-ask")
                if let answer = library.answer {
                    Text(answer.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Label(answer.usedModel ? "Generated on this device · Check the sources" : "Local library result",
                        systemImage: "desktopcomputer").font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    ForEach(Array(answer.sources.enumerated()), id: \.offset) { _, note in
                        NavigationLink { LocalKnowledgeDetail(noteID: note.id) } label: {
                            Label(note.title, systemImage: "doc.text")
                        }
                    }
                }
            } header: { Text("Ask about your notes") } footer: {
                Text("Answers use matching saved excerpts, not live source verification. Each question stands on its own. This read-only feature cannot change calendars, send messages, or save Personal Memory.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .suzzmeSettingsForm()
        .searchable(text: $search, prompt: "Search saved excerpts")
    }

    private func ask() {
        guard !library.isWorking, !library.notes.isEmpty, !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, question.count <= 1_000 else { return }
        library.ask(question)
    }
}

private struct AddKnowledgeTextView: View {
    let library: LocalKnowledgeController
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Document") {
                    TextField("Title", text: $title).accessibilityIdentifier("suzzme-knowledge-title")
                    TextField("Paste text to analyze", text: $text, axis: .vertical)
                        .lineLimit(8...16).accessibilityIdentifier("suzzme-knowledge-text")
                    Text("\(text.count.formatted()) of 6,000 characters").font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
                Section { Text("Exact excerpts are retained. Analysis happens locally; without the model, Suzzme saves literal excerpts instead.") }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Text")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Analyze") { library.add([.init(title: title, text: text)]); dismiss() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 100 || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > LocalKnowledgeLimits.characters || library.isWorking)
                        .accessibilityIdentifier("suzzme-knowledge-analyze")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: SuzzmeTheme.Layout.assistantMinimumWidth,
            idealWidth: SuzzmeTheme.Layout.readingWidth, minHeight: SuzzmeTheme.Layout.windowMinHeight)
        #endif
    }
}

private struct LocalKnowledgeDetail: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsRemoval = false
    let noteID: UUID
    private var note: LocalKnowledgeNote? { environment.localKnowledge.notes.first { $0.id == noteID } }
    var body: some View {
        Form {
            if let note {
                Section {
                    Text(note.title).font(.title2.weight(.semibold)).textSelection(.enabled)
                    Text("Analyzed \(note.analyzedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    Text(note.usedModelForSelection == false
                         ? "Literal excerpts saved without the model. These are partial source text, not an AI summary."
                         : "Exact source excerpts selected by the on-device model. They reflect the imported document, which may be outdated.")
                        .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                }
                Section("Summary of saved excerpts") {
                    Button("Summarize", systemImage: "text.alignleft") { environment.localKnowledge.summarize(note) }
                        .disabled(environment.localKnowledge.isWorking)
                        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        .accessibilityIdentifier("suzzme-knowledge-summarize")
                    if environment.localKnowledge.isWorking {
                        ProgressView(environment.localKnowledge.status ?? "Preparing on this device…")
                        Button("Stop", role: .cancel) { environment.localKnowledge.cancel() }
                            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    }
                    if let error = environment.localKnowledge.error {
                        Label(error, systemImage: "exclamationmark.circle")
                    }
                    if let summary = environment.localKnowledge.summary, summary.sources.contains(where: { $0.id == noteID }) {
                        Text(summary.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text(summary.usedModel ? "Generated on this device · Check the source excerpts" : "Excerpt fallback · No generated summary is available")
                            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        NavigationLink { LocalKnowledgeSourceView(noteID: noteID) } label: {
                            Label("Source: \(note.title)", systemImage: "doc.text")
                        }
                        .accessibilityIdentifier("suzzme-knowledge-summary-source")
                    }
                    Text("Covers only the saved excerpts, not the entire original document. Summaries are not saved as source facts.")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
                Section("Source excerpts") {
                    KnowledgeExcerptRows(note: note)
                }
                if !note.effectiveTags.isEmpty {
                    Section("Tags") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: SuzzmeTheme.Spacing.xs) {
                                ForEach(note.effectiveTags, id: \.self) { tag in
                                    Text("#\(tag)")
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(SuzzmeTheme.intelligencePrimary.opacity(0.12), in: Capsule())
                                        .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                if !note.effectiveWikilinks.isEmpty {
                    Section("Links ([[Wikilinks]])") {
                        ForEach(note.effectiveWikilinks, id: \.self) { link in
                            let lower = link.lowercased()
                            if let linkedNote = environment.localKnowledge.notes.first(where: { $0.title.lowercased() == lower && $0.id != note.id }) {
                                NavigationLink {
                                    LocalKnowledgeDetail(noteID: linkedNote.id)
                                } label: {
                                    Label(linkedNote.title, systemImage: "link")
                                }
                            } else {
                                HStack {
                                    Label(link, systemImage: "link.badge.plus")
                                        .foregroundStyle(SuzzmeTheme.textSecondary)
                                    Spacer()
                                    Text("Uncreated")
                                        .font(.caption2)
                                        .foregroundStyle(SuzzmeTheme.textSecondary)
                                }
                            }
                        }
                    }
                }
                let backlinks = environment.localKnowledge.notes.filter { other in
                    other.id != note.id && (other.effectiveWikilinks.contains { $0.lowercased() == note.title.lowercased() } || other.text.localizedCaseInsensitiveContains("[[" + note.title + "]]"))
                }
                if !backlinks.isEmpty {
                    Section("Referenced In (\(backlinks.count) Backlinks)") {
                        ForEach(backlinks) { backlink in
                            NavigationLink {
                                LocalKnowledgeDetail(noteID: backlink.id)
                            } label: {
                                Label(backlink.title, systemImage: "arrow.turn.left.up")
                            }
                        }
                    }
                }
                Section {
                    Button("Remove from Library…", role: .destructive) { confirmsRemoval = true }
                        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                }
            } else { Text("This note is no longer in your library.") }
        }
        .suzzmeSettingsForm().navigationTitle("Knowledge Note")
        .onDisappear { environment.localKnowledge.cancel() }
        .confirmationDialog("Remove this note?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove from Library", role: .destructive) {
                if let note { Task { await environment.localKnowledge.remove(note); if self.note == nil { dismiss() } } }
            }
            Button("Cancel", role: .cancel) { }
        } message: { Text("This removes its saved excerpts and change fingerprint from Suzzme. Original files and exports are unchanged.") }
    }
}

private struct KnowledgeExcerptRows: View {
    let note: LocalKnowledgeNote

    var body: some View {
        ForEach(Array(note.excerpts.enumerated()), id: \.offset) { index, excerpt in
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                if let pages = note.excerptPages, pages.indices.contains(index) {
                    Text("PDF page \(pages[index])")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
                Text(excerpt).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct LocalKnowledgeSourceView: View {
    @Environment(AppEnvironment.self) private var environment
    let noteID: UUID

    var body: some View {
        Form {
            if let note = environment.localKnowledge.notes.first(where: { $0.id == noteID }) {
                Section(note.title) { KnowledgeExcerptRows(note: note) }
            } else {
                Text("This note is no longer in your library.")
            }
        }
        .suzzmeSettingsForm()
        .navigationTitle("Source Excerpts")
    }
}

private struct KnowledgeMarkdownDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? ""
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
