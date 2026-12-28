import Foundation
import CoreGraphics
import CoreText
import PDFKit
import Testing

private actor PDFKnowledgeModel: SuzzmeIntelligenceService {
    var reply: SuzzmeKnowledgeReply? = .init(answer: "The rehearsal is in Cedar Studio.", sourceNumbers: [1])
    var calls = 0
    private var blocked = false
    private var entered = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func capability() async -> IntelligenceCapability { .available }
    func understand(text: String, referenceDate: Date) async throws -> [ExtractedSuzzmeItem] { [] }
    func summarize(text: String) async throws -> String { "" }
    func selectKnowledge(from text: String) async throws -> SuzzmeKnowledgeSelection {
        calls += 1
        return .init(keep: true, sensitive: false, excerpts: [String(text.prefix(200))])
    }
    func answerKnowledge(question: String, evidence: String) async throws -> SuzzmeKnowledgeReply? {
        if blocked {
            entered = true
            arrival?.resume(); arrival = nil
            await withCheckedContinuation { release = $0 }
        }
        return reply
    }
    func setReply(_ reply: SuzzmeKnowledgeReply?) { self.reply = reply }
    func block() { blocked = true }
    func waitForCall() async { if !entered { await withCheckedContinuation { arrival = $0 } } }
    func unblock() { blocked = false; release?.resume(); release = nil }
}

private struct KnowledgeTestFiles {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("KnowledgePDFTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
    func pdf(_ pages: [String], name: String = "Selected.pdf") throws -> URL {
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        for text in pages {
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 30, y: 740)
            let attributes = [kCTFontAttributeName as NSAttributedString.Key: CTFontCreateWithName("Helvetica" as CFString, 12, nil)]
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), context)
            context.endPDFPage()
        }
        context.closePDF()
        let url = root.appendingPathComponent(name)
        try (data as Data).write(to: url)
        return url
    }
}

@Suite("PDF import and source-linked summaries")
struct LocalKnowledgePDFTests {
    @Test func pdfImportRetainsPageProvenanceAcrossRestart() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let url = try files.pdf(["Rehearsal is in Cedar Studio.", "Bring the revised presentation."])
        let inputs = try await LocalKnowledgeController.readFiles([url])
        #expect(inputs.count == 1)
        #expect(inputs[0].pages?.count == 2)
        #expect(inputs[0].title == "Selected")
        let store = files.root.appendingPathComponent("library.json")
        let model = PDFKnowledgeModel()
        let pipeline = SuzzmeUnderstandingPipeline(primary: model)
        let engine = LocalKnowledgeEngine(pipeline: pipeline, fileURL: store)
        let result = try await engine.analyze(inputs, owner: UUID())
        #expect(result.kept == 1)
        let note = try #require(try await engine.notes().first)
        #expect(note.excerptPages == [1, 2])
        #expect(note.pageCount == 2)
        #expect(note.usedModelForSelection == true)
        #expect(try await LocalKnowledgeEngine(pipeline: pipeline, fileURL: store).notes() == [note])
        let export = LocalKnowledgeEngine.markdown([note])
        #expect(export.contains("PDF page 2"))
        #expect(!export.contains(files.root.path))
        #expect(try await engine.analyze(inputs, owner: UUID()).unchanged == 1)
        #expect(await model.calls == 2)
    }

    @Test func longPDFKeepsBoundedExcerptsAcrossPages() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let pages = (1...20).map { "Page \($0): " + String(repeating: "project context ", count: 30) }
        let engine = LocalKnowledgeEngine(pipeline: .init(primary: PDFKnowledgeModel()), fileURL: files.root.appendingPathComponent("library.json"))
        _ = try await engine.analyze([.init(title: "Long PDF", text: pages.joined(separator: "\n\n"), pages: pages)], owner: UUID())
        let note = try #require(try await engine.notes().first)
        #expect(note.excerpts.count == 5)
        #expect(note.excerptPages?.first == 1)
        #expect(note.excerptPages?.last == 20)
        for (index, excerpt) in note.excerpts.enumerated() {
            let page = try #require(note.excerptPages?[index])
            #expect(pages[page - 1].contains(excerpt))
        }
    }

    @Test func scannedPageRejectsWholePDFBeforeImport() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let url = try files.pdf(["A valid first page.", ""])
        await #expect(throws: LocalKnowledgeError.unreadablePDF) { try await LocalKnowledgeController.readFiles([url]) }
    }

    @Test func lockedAndMalformedPDFsAreRejected() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let valid = try files.pdf(["A project note."])
        let document = try #require(PDFDocument(url: valid))
        let locked = files.root.appendingPathComponent("Locked.pdf")
        #expect(document.write(to: locked, withOptions: [.ownerPasswordOption: "owner", .userPasswordOption: "reader"]))
        await #expect(throws: LocalKnowledgeError.lockedPDF) { try await LocalKnowledgeController.readFiles([locked]) }
        let malformed = files.root.appendingPathComponent("Malformed.pdf")
        try Data("This is not a PDF".utf8).write(to: malformed)
        await #expect(throws: LocalKnowledgeError.invalidPDF) { try await LocalKnowledgeController.readFiles([malformed]) }
    }

    @Test func pageAndByteLimitsRejectRatherThanTruncate() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let pages = try files.pdf(Array(repeating: "Project note.", count: 21))
        await #expect(throws: LocalKnowledgeError.oversizedPDF) { try await LocalKnowledgeController.readFiles([pages]) }
        let large = files.root.appendingPathComponent("Large.pdf")
        try Data(repeating: 0, count: LocalKnowledgeLimits.pdfBytes + 1).write(to: large)
        await #expect(throws: LocalKnowledgeError.oversizedPDF) { try await LocalKnowledgeController.readFiles([large]) }
    }

    @Test func folderImportIncludesPDFAndRefusesSymlink() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let pdf = try files.pdf(["A local project note."])
        let link = files.root.appendingPathComponent("Alias.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: pdf)
        #expect(try await LocalKnowledgeController.readFolder(files.root).count == 1)
        await #expect(throws: LocalKnowledgeError.unsupportedFile) { try await LocalKnowledgeController.readFiles([link]) }
    }

    @Test func modelUnavailableUsesLiteralImportAndSummary() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let text = "Rehearsal may be in Cedar Studio. Confirm with the organizer."
        let engine = LocalKnowledgeEngine(pipeline: .init(primary: BasicIntelligenceService()), fileURL: files.root.appendingPathComponent("library.json"))
        _ = try await engine.analyze([.init(title: "Rehearsal", text: text)], owner: UUID())
        let note = try #require(try await engine.notes().first)
        #expect(note.usedModelForSelection == false)
        #expect(note.excerpts.allSatisfy(text.contains))
        let summary = try await engine.summarize(noteID: note.id, owner: UUID())
        #expect(!summary.usedModel)
        #expect(summary.sources == [note])
        #expect(summary.text == "• " + text)
    }

    @Test func summaryRequiresValidCitationAndNeverPersistsGeneratedText() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let model = PDFKnowledgeModel()
        let store = files.root.appendingPathComponent("library.json")
        let engine = LocalKnowledgeEngine(pipeline: .init(primary: model), fileURL: store)
        _ = try await engine.analyze([.init(title: "Rehearsal", text: "Rehearsal is in Cedar Studio.")], owner: UUID())
        let note = try #require(try await engine.notes().first)
        let before = try Data(contentsOf: store)
        let summary = try await engine.summarize(noteID: note.id, owner: UUID())
        #expect(summary.usedModel && summary.sources == [note])
        #expect(try Data(contentsOf: store) == before)
        await model.setReply(.init(answer: "Unverified response", sourceNumbers: [2]))
        let invalid = try await engine.summarize(noteID: note.id, owner: UUID())
        #expect(!invalid.usedModel && !invalid.text.contains("Unverified response"))
        await model.setReply(.init(answer: "Uncited response", sourceNumbers: []))
        let uncited = try await engine.summarize(noteID: note.id, owner: UUID())
        #expect(!uncited.usedModel)
    }

    @Test func deletionInvalidatesInFlightSummary() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let model = PDFKnowledgeModel()
        let engine = LocalKnowledgeEngine(pipeline: .init(primary: model), fileURL: files.root.appendingPathComponent("library.json"))
        _ = try await engine.analyze([.init(title: "Rehearsal", text: "Rehearsal is in Cedar Studio.")], owner: UUID())
        let note = try #require(try await engine.notes().first)
        await model.block()
        let task = Task { try await engine.summarize(noteID: note.id, owner: UUID()) }
        await model.waitForCall()
        try await engine.remove(id: note.id)
        await model.unblock()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await engine.notes().isEmpty)
    }

    @Test func legacyLibraryWithoutMetadataStillLoads() async throws {
        let files = try KnowledgeTestFiles(); defer { files.clean() }
        let store = files.root.appendingPathComponent("library.json")
        let note = LocalKnowledgeNote(id: UUID(), title: "Legacy", excerpts: ["Existing source excerpt."], analyzedAt: .now, fingerprint: String(repeating: "a", count: 64))
        let encoded = try JSONEncoder().encode(note)
        let object = try JSONSerialization.jsonObject(with: encoded)
        let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "notes": [object], "processed": []])
        try data.write(to: store)
        #expect(try await LocalKnowledgeEngine(fileURL: store).notes() == [note])
    }
}
