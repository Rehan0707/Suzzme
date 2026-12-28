#!/usr/bin/env python3
"""Validate the shipping attachment decoder and path guard using synthetic files."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
view = (root / 'Suzzme/Features/Briefing/BriefingView.swift').read_text()
component = view[view.index('struct MacWhatsAppAttachmentPreview:'):].rsplit('#endif', 1)[0]
source = (root / 'Suzzme/Core/Information/WhatsAppLocalSource.swift').read_text()
a = source.index('    static func attachmentURL(')
b = source.index('{', a)
end, depth = b + 1, 1
while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
guard = source[a:end]
fixture = r'''
import SwiftUI
import AppKit
import PDFKit
import ImageIO
actor WhatsAppLocalAccess {
    static let shared = WhatsAppLocalAccess()
    static let selectionChanged = Notification.Name("test.selection")
    struct Attachment: Sendable { let data: Data; let isPDF: Bool }
    private var fixture: Attachment?
    func setFixture(_ attachment: Attachment) { fixture = attachment }
    func attachment(reference: String) throws -> Attachment? { fixture }
__GUARD__
}
__COMPONENT__
@main @MainActor struct Checks {
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 480, pixelsHigh: 320,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 480, height: 320).fill()
        ("Assessment timetable\n9:30 AM – Check in\nBring your calculator" as NSString).draw(
            in: NSRect(x: 24, y: 60, width: 430, height: 220),
            withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        let data = bitmap.representation(using: .png, properties: [:])!
        let image = NSImage(data: data)!
        let preview = MacWhatsAppAttachmentPreview.thumbnail(.init(data: data, isPDF: false), maxPixels: 128)
        precondition(preview != nil, "A supported image produces a preview")
        precondition(MacWhatsAppAttachmentPreview.thumbnail(.init(data: Data([1, 2, 3]), isPDF: false)) == nil)
        let pdf = PDFDocument(); pdf.insert(PDFPage(image: image)!, at: 0)
        let pdfPreview = MacWhatsAppAttachmentPreview.thumbnail(.init(data: pdf.dataRepresentation()!, isPDF: true))
        precondition(pdfPreview != nil, "An accessible PDF produces a first-page preview")
        for i in 1..<9 { pdf.insert(PDFPage(image: image)!, at: i) }
        precondition(MacWhatsAppAttachmentPreview.thumbnail(.init(data: pdf.dataRepresentation()!, isPDF: true)) == nil,
            "Oversized page counts do not enter the viewer")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath().standardizedFileURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Media"), withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("Media/image.png"))
        precondition(WhatsAppLocalAccess.attachmentURL(path: "Media/image.png", root: directory) != nil)
        precondition(WhatsAppLocalAccess.attachmentURL(path: "../outside.pdf", root: directory) == nil)
        precondition(WhatsAppLocalAccess.attachmentURL(path: "/tmp/outside.pdf", root: directory) == nil)
        precondition(WhatsAppLocalAccess.attachmentURL(path: "Media/script.sh", root: directory) == nil)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("escape"), withDestinationURL: directory.deletingLastPathComponent())
        let outside = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pdf")
        try data.write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        precondition(WhatsAppLocalAccess.attachmentURL(path: "escape/" + outside.lastPathComponent, root: directory) == nil)
        let output = URL(fileURLWithPath: "/tmp/suzzme-attachment-previews")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        if let pdfPreview, let tiff = pdfPreview.tiffRepresentation,
           let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) {
            try png.write(to: output.appendingPathComponent("pdf-preview.png"))
        }
        await WhatsAppLocalAccess.shared.setFixture(.init(data: data, isPDF: false))
        let content = HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading) {
                Text("WhatsApp · Academics").font(.caption).foregroundStyle(.secondary)
                Text("Bring your scientific calculator").font(.headline)
            }.frame(maxWidth: .infinity, alignment: .leading)
            MacWhatsAppAttachmentPreview(reference: "synthetic-preview")
        }.padding(20).frame(width: 420, height: 140).background(Color.white)
            .environment(\.colorScheme, .light)
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 420, height: 140),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
                try png.write(to: output.appendingPathComponent("attachment-row.png"))
            }
        }
        window.close()
        print("Attachment decoder and path checks: 9 passed; thumbnail row rendered")
    }
}
'''.replace('__GUARD__', guard).replace('__COMPONENT__', component)
with tempfile.TemporaryDirectory(prefix='SuzzmeAttachment-') as folder:
    work = Path(folder)
    (work / 'Checks.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library',
        str(root / 'Suzzme/DesignSystem/Theme/SuzzmeTheme.swift'),
        str(root / 'Suzzme/DesignSystem/Components/SuzzmeMascotArtwork.swift'),
        str(work / 'Checks.swift'), '-o', str(work / 'checks')], check=True)
    subprocess.run([str(work / 'checks')], check=True)
