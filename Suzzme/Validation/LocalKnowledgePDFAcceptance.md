# PDF Local Knowledge and source-linked summaries

## Implementation

- Explicit file and one-time folder imports accept PDF alongside UTF-8 text and Markdown.
- PDFKit extracts text on a background task, with temporary security-scoped access.
- Bounds: eight selected files, 10 MB per PDF, 20 pages, 60,000 extracted characters total,
  and 6,000 characters per page. Larger inputs are refused, never silently truncated.
- Locked/copy-restricted PDFs, malformed PDFs, and PDFs containing pages without
  extractable text are refused. This version does not perform OCR or interpret images.
- Each page is analyzed locally. Up to five exact excerpts spread across the document
  are retained with page numbers. Raw PDF bytes, full text, file paths, and bookmarks
  are not persisted. Existing version-one notes remain readable.
- When the model is unavailable, imports keep labeled literal excerpts. Summary
  fallback quotes those excerpts; it does not claim generated understanding.
- The note detail Summarize control uses the existing bounded on-device answer path.
  Generated summaries require a valid source reference, link to saved source excerpts,
  and are not persisted as source facts. They cover retained excerpts, not the entire PDF.
- Existing opt-in Daily Summary source controls continue to govern inclusion.

## Verification on 11 November 2026

- Xcode Mac build passed after the import, engine, and UI implementation.
- Existing Local Knowledge validation could not compile: the compiler reported
  `No space left on device`. Its unavailable-model assertion was updated for the
  intentional literal-excerpt fallback.
- Added ten Swift Testing tests in `LocalKnowledgePDFTests.swift` covering real generated
  PDF extraction, provenance/reopening, bounds, locked/malformed/scanned documents,
  folder/symlink handling, fallback, citation validation, deletion during summarization,
  and legacy persistence.
- Initial test-package invocation could not write its default module cache. The
  runner now uses a temporary, isolated cache. Execution remains pending while disk
  space is exhausted; these tests are not recorded as passing.
- iPhone compilation, rendered UI, actual model output, and picker acceptance remain pending.

## Resume validation

1. Free several GB of disk space.
2. Run `zsh Validation/local-knowledge-check.sh` and `zsh Validation/local-knowledge-pdf-check.sh`.
3. Build current code for Mac and iPhone in Xcode.
4. Import a text PDF from Sources > Local Knowledge, open its note, and choose Summarize.
5. Verify page labels and Source navigation, model-unavailable fallback, Stop, and removal.
6. Check minimum Mac width, iPhone text sizing, VoiceOver, and light/dark appearance.
