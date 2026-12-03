// Run: swiftc Sources/Ghostbar/WebView/ChatAttachment.swift Checks/AttachmentCheck.swift -o /tmp/ghostbar-attachment-check && /tmp/ghostbar-attachment-check
import AppKit
import ImageIO
import PDFKit
import CoreText
import UniformTypeIdentifiers
import zlib

private func require(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try value() else { throw AttachmentError("CHECK FAILED: " + message) }
}

private func rejects(_ label: String, containing: String = "", _ work: () throws -> Void) throws {
    do { try work() }
    catch {
        try require(containing.isEmpty || error.localizedDescription.localizedCaseInsensitiveContains(containing), "\(label): unexpected error")
        return
    }
    throw AttachmentError("CHECK FAILED: \(label) was accepted")
}

private func image(_ type: UTType, width: Int = 40, height: Int = 24, frames: Int = 1) throws -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, frames, nil) else {
        throw AttachmentError("Fixture image encoder unavailable")
    }
    for _ in 0..<frames { CGImageDestinationAddImage(destination, context.makeImage()!, nil) }
    guard CGImageDestinationFinalize(destination) else { throw AttachmentError("Fixture image encoding failed") }
    return output as Data
}

private func pdf(text: String? = "PDF fixture: alpha beta", pages: Int = 1) -> Data {
    let output = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 300, height: 200)
    let context = CGContext(consumer: CGDataConsumer(data: output)!, mediaBox: &box, nil)!
    for _ in 0..<pages {
        context.beginPDFPage(nil)
        if let text {
            context.textPosition = CGPoint(x: 20, y: 100)
            let string = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 12, nil)])
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        context.endPDFPage()
    }
    context.closePDF()
    return output as Data
}

private func zip(_ files: [(String, Data)], deflated: Bool = false, declaredSize: Int? = nil) -> Data {
    func int(_ value: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
    var archive = Data(), directory = Data()
    for (name, source) in files {
        let nameData = Data(name.utf8)
        var compressed = source
        if deflated {
            // A raw DEFLATE stored block exercises the inflater without an external fixture/tool.
            precondition(source.count <= 65535)
            compressed = Data([1]) + int(source.count, 2) + int(0xffff ^ source.count, 2) + source
        }
        let offset = archive.count
        let size = declaredSize ?? source.count
        let crc = source.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
        let common = int(deflated ? 8 : 0, 2) + Data(repeating: 0, count: 4) + int(Int(crc), 4)
            + int(compressed.count, 4) + int(size, 4) + int(nameData.count, 2) + int(0, 2)
        archive += int(0x04034b50, 4) + int(20, 2) + int(0, 2) + common + nameData + compressed
        directory += int(0x02014b50, 4) + int(20, 2) + int(20, 2) + int(0, 2) + common
        directory += Data(repeating: 0, count: 10) + int(offset, 4) + nameData
    }
    let offset = archive.count
    archive += directory
    archive += int(0x06054b50, 4) + Data(repeating: 0, count: 4) + int(files.count, 2) + int(files.count, 2)
        + int(directory.count, 4) + int(offset, 4) + int(0, 2)
    return archive
}

@main
struct AttachmentCheck {
    static func main() {
        do { try run() }
        catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
    }

    static func run() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ghostbar-attachments-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let pngData = try image(.png)
        let png = try AttachmentImporter.decode(pngData, name: "screenshot.png")
        let tiff = try AttachmentImporter.decode(image(.tiff), name: "macOS screenshot.tiff")
        let retinaTIFF = try AttachmentImporter.decode(image(.tiff, width: 3456, height: 2234), name: "Retina screenshot.tiff")
        try require(retinaTIFF.kind == .image, "full-size Retina clipboard TIFF")
        let jpeg = try AttachmentImporter.decode(image(.jpeg), name: "photo.jpg")
        try require([png, tiff, jpeg].allSatisfy { $0.kind == .image && $0.bytes.starts(with: [137, 80, 78, 71]) }, "image normalization")
        try require(png.preview?.hasPrefix("data:image/png;base64,") == true, "bounded image preview")
        try require(Set(png.metadata.keys) == Set(["id", "name", "size", "kind", "preview"]), "bridge exposes metadata/thumbnail only")
        try require(png.id != tiff.id, "immutable unique IDs")
        let heic = try AttachmentImporter.decode(image(.heic), name: "photo.heic")
        try require(heic.kind == .image, "HEIC decoding")
        let large = try AttachmentImporter.decode(image(.png, width: 4096, height: 1024), name: "large.png")
        let source = CGImageSourceCreateWithData(large.bytes as CFData, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        try require((properties[kCGImagePropertyPixelWidth] as! Int) == 2048, "image dimension bound")
        try rejects("multi-page TIFF") { _ = try AttachmentImporter.decode(image(.tiff, frames: 2), name: "pages.tiff") }
        var hugePNG = pngData
        for offset in [16, 20] {
            for byte in 0..<4 { hugePNG[offset + byte] = UInt8(truncatingIfNeeded: 20_000 >> ((3 - byte) * 8)) }
        }
        let headerCRC = hugePNG.subdata(in: 12..<29).withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
        for byte in 0..<4 { hugePNG[29 + byte] = UInt8(truncatingIfNeeded: headerCRC >> ((3 - byte) * 8)) }
        try rejects("image pixel limit", containing: "100 megapixels") { _ = try AttachmentImporter.decode(hugePNG, name: "huge.png") }

        let text = "let answer = 42\nΔ Unicode\t✓"
        for (name, data) in [("source.weirdextension", Data(text.utf8)), ("document.json", Data("{\"ok\": true}".utf8)),
                             ("code.sh", Data("#!/bin/sh\ntrue\n".utf8)), ("code.py", Data("print('hello')\n".utf8)),
                             ("table.csv", Data("one,two\n1,2".utf8)), ("notes.md", Data("# Heading".utf8)),
                             ("utf16.txt", text.data(using: .utf16)!), ("le.txt", "plain text".data(using: .utf16LittleEndian)!),
                             ("be.txt", "plain text".data(using: .utf16BigEndian)!)] {
            let file = try AttachmentImporter.decode(data, name: name)
            try require(file.kind == .text && !(file.text ?? "").isEmpty, "UTF/text fixture \(name)")
        }
        let txt = try AttachmentImporter.decode(Data(text.utf8), name: "source.swift")
        let rich = try AttachmentImporter.decode(Data("{\\rtf1\\ansi Rich \\b bold\\b0 text}".utf8), name: "notes.rtf")
        try require(rich.text?.contains("bold") == true, "native RTF extraction")
        let docData = try NSAttributedString(string: "Legacy Word fixture").data(from: NSRange(location: 0, length: 19), documentAttributes: [.documentType: NSAttributedString.DocumentType.docFormat])
        let doc = try AttachmentImporter.decode(docData, name: "legacy.doc")
        try require(doc.text?.contains("Legacy Word") == true, "native DOC extraction")

        let pdfData = pdf()
        let document = try AttachmentImporter.decode(pdfData, name: "document.pdf")
        try require(document.kind == .pdf && document.text?.contains("alpha beta") == true, "PDF text extraction")
        let scanned = try AttachmentImporter.decode(pdf(text: nil), name: "scanned.pdf")
        try require(scanned.text == "", "image-only PDF detection")
        try rejects("PDF page limit", containing: "100 pages") { _ = try AttachmentImporter.decode(pdf(pages: 101), name: "huge.pdf") }
        try rejects("corrupt PDF") { _ = try AttachmentImporter.decode(Data("%PDF-garbage".utf8), name: "bad.pdf") }

        let contentTypes = ("[Content_Types].xml", Data("<Types/>".utf8))
        let word = ("word/document.xml", Data("<w:document xmlns:w='word'><w:body><w:p><w:r><w:t>Word fixture</w:t></w:r></w:p></w:body></w:document>".utf8))
        let docx = try AttachmentImporter.decode(zip([contentTypes, word], deflated: true), name: "report.docx")
        try require(docx.text?.contains("Word fixture") == true, "deflated DOCX extraction")
        let odt = try AttachmentImporter.decode(zip([("mimetype", Data("application/vnd.oasis.opendocument.text".utf8)),
            ("content.xml", Data("<office xmlns:text='text'><text:p>ODT fixture</text:p></office>".utf8))]), name: "report.odt")
        try require(odt.text?.contains("ODT fixture") == true, "ODT extraction")
        let pptx = try AttachmentImporter.decode(zip([contentTypes,
            ("ppt/slides/slide2.xml", Data("<slide xmlns:a='draw'><a:p><a:r><a:t>Second slide</a:t></a:r></a:p></slide>".utf8)),
            ("ppt/slides/slide1.xml", Data("<slide xmlns:a='draw'><a:p><a:r><a:t>First slide</a:t></a:r></a:p></slide>".utf8))]), name: "deck.pptx")
        try require(pptx.text?.contains("First slide") == true && pptx.text?.contains("Second slide") == true, "PPTX text extraction")
        let xlsx = try AttachmentImporter.decode(zip([contentTypes,
            ("xl/sharedStrings.xml", Data("<sst><si><t>Shared cell</t></si></sst>".utf8)),
            ("xl/worksheets/sheet1.xml", Data("<worksheet><sheetData><row><c t='s'><v>0</v></c><c><v>42</v></c><c t='inlineStr'><is><t>Inline cell</t></is></c></row></sheetData></worksheet>".utf8))]), name: "table.xlsx")
        try require(xlsx.text?.contains("Shared cell\t42\tInline cell") == true, "XLSX shared/inline/numeric cells")
        try rejects("ZIP expansion limit", containing: "oversized") { _ = try AttachmentImporter.decode(zip([contentTypes, word], declaredSize: AttachmentLimits.expandedBytes + 1), name: "bomb.docx") }
        try rejects("deflate dishonest size") { _ = try AttachmentImporter.decode(zip([contentTypes, word], deflated: true, declaredSize: 1), name: "lie.docx") }
        try rejects("truncated ZIP") { _ = try AttachmentImporter.decode(Data(zip([contentTypes, word]).dropLast(6)), name: "broken.docx") }
        try rejects("ZIP traversal") { _ = try AttachmentImporter.decode(zip([contentTypes, word, ("../escape", Data([1]))]), name: "unsafe.docx") }
        try rejects("duplicate ZIP path") { _ = try AttachmentImporter.decode(zip([contentTypes, word, word]), name: "duplicate.docx") }
        try rejects("XML entities") {
            _ = try AttachmentImporter.decode(zip([contentTypes, (word.0, Data("<!DOCTYPE x [<!ENTITY e 'expanded'>]><x>&e;</x>".utf8))]), name: "entity.docx")
        }
        try rejects("ZIP entry limit", containing: "2048") {
            _ = try AttachmentImporter.decode(zip((0..<2049).map { ("entry\($0)", Data([1])) }), name: "entries.docx")
        }
        try rejects("XML nesting limit", containing: "nesting") {
            let xml = String(repeating: "<p>", count: 129) + "text" + String(repeating: "</p>", count: 129)
            _ = try AttachmentImporter.decode(zip([contentTypes, (word.0, Data(xml.utf8))]), name: "nested.docx")
        }

        for (name, data) in [("binary", Data([0, 1, 2, 3, 255])), ("archive.zip", zip([word])),
                             ("movie.mp4", Data([0, 0, 0, 20, 102, 116, 121, 112])), ("program.exe", Data([77, 90, 0, 0, 1])),
                             ("empty.txt", Data()), ("bad-image.png", Data([137, 80, 78, 71, 0]))] {
            try rejects("unsupported \(name)") { _ = try AttachmentImporter.decode(data, name: name) }
        }
        try rejects("RTF embedded image") { _ = try AttachmentImporter.decode(Data("{\\rtf1 {\\pict 00}}".utf8), name: "image.rtf") }
        try rejects("text limit") { _ = try AttachmentImporter.decode(Data(repeating: 65, count: AttachmentLimits.textBytes + 1), name: "big.txt") }
        try rejects("file limit") { try AttachmentImporter.validateSize(AttachmentLimits.fileBytes + 1, name: "large") }
        try AttachmentImporter.validateSize(AttachmentLimits.fileBytes, name: "boundary")
        let fileURL = directory.appendingPathComponent("fixture.swift")
        try Data(text.utf8).write(to: fileURL)
        try require(AttachmentImporter.importFiles([fileURL])[0].text == text, "file reading")
        try rejects("directory", containing: "directories") { _ = try AttachmentImporter.importFiles([directory]) }
        let linkURL = directory.appendingPathComponent("symlink.swift")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: fileURL)
        try rejects("symlink") { _ = try AttachmentImporter.importFiles([linkURL]) }
        try rejects("file batch count") { _ = try AttachmentImporter.importFiles(Array(repeating: fileURL, count: 17)) }
        try rejects("session preflight bytes", containing: "remaining") { _ = try AttachmentImporter.importFiles([fileURL], byteBudget: 1) }
        try rejects("session preflight count") { _ = try AttachmentImporter.importFiles([fileURL], countBudget: 0) }
        let hugeURL = directory.appendingPathComponent("sparse.txt")
        FileManager.default.createFile(atPath: hugeURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: hugeURL)
        try handle.truncate(atOffset: UInt64(AttachmentLimits.fileBytes + 1))
        try handle.close()
        try rejects("file preflight", containing: "32 MiB") { _ = try AttachmentImporter.importFiles([hugeURL]) }
        let sizedHandle = try FileHandle(forWritingTo: hugeURL)
        try sizedHandle.truncate(atOffset: UInt64(AttachmentLimits.fileBytes))
        try sizedHandle.close()
        try rejects("batch preflight", containing: "64 MiB") { _ = try AttachmentImporter.importFiles([hugeURL, hugeURL, hugeURL]) }

        let store = ChatAttachmentStore()
        try store.insert([png, document, txt, scanned])
        let raw: [[String: Any]] = [["role": "system", "content": "Be concise"],
            ["role": "user", "content": "First turn", "attachments": [png.id, document.id, txt.id]],
            ["role": "assistant", "content": "First answer"], ["role": "user", "content": "Second turn", "attachments": [png.id]]]
        let messages = try AttachmentMessage.parse(raw)
        store.retainHistory(messages)
        let before = store.retainedBytes
        try store.removePending(png.id)
        try require(store.attachments[png.id] != nil && store.retainedBytes == before, "history survives pending remove")
        try store.removePending(scanned.id)
        try require(store.attachments[scanned.id] == nil && store.retainedBytes < before, "only unused requested ID removed")
        try store.insert([scanned])
        for provider in [AttachmentProvider.openAI, .openRouter, .anthropic, .ollama, .responses] {
            let body = try AttachmentPayload.build(messages: messages, model: "fixture-model", provider: provider, store: store.attachments)
            _ = try JSONSerialization.data(withJSONObject: body)
            let converted = body[provider == .responses ? "input" : "messages"] as! [[String: Any]]
            let firstUser = converted.first { $0["role"] as? String == "user" }!
            let lastUser = converted.last!
            try require(converted.count == (provider == .anthropic ? 3 : 4), "provider history length")
            if provider == .ollama {
                try require((firstUser["images"] as? [String])?.count == 1 && (lastUser["images"] as? [String])?.count == 1, "Ollama images across history")
                try require((firstUser["content"] as? String)?.contains("alpha beta") == true && (firstUser["content"] as? String)?.contains(text) == true, "Ollama text/PDF fallback")
            } else {
                let blocks = firstUser["content"] as! [[String: Any]]
                let lastBlocks = lastUser["content"] as! [[String: Any]]
                try require(blocks.count == 3 && lastBlocks.count == 2, "multimodal history on every turn")
                try require((blocks[0]["text"] as? String)?.contains(text) == true, "text attachment included")
                if provider == .anthropic {
                    try require(blocks[1]["type"] as? String == "image" && blocks[2]["type"] as? String == "document", "Anthropic block types")
                    try require((blocks[2]["source"] as? [String: String])?["media_type"] == "application/pdf", "Anthropic PDF source")
                    try require(body["system"] as? String == "Be concise", "Anthropic system separation")
                } else if provider == .responses {
                    try require(blocks[1]["type"] as? String == "input_image" && blocks[2]["type"] as? String == "input_file", "Responses attachment types")
                    try require((blocks[2]["file_data"] as? String)?.hasPrefix("data:application/pdf;base64,") == true, "Responses PDF source")
                    try require(body["store"] as? Bool == false && body["tool_choice"] == nil && body["tools"] == nil, "Legacy Responses payload must not request hosted search")
                } else {
                    try require(blocks[1]["type"] as? String == "image_url" && blocks[2]["type"] as? String == "file", "OpenAI/OpenRouter blocks")
                    try require((blocks[2]["file"] as? [String: String])?["file_data"] == "data:application/pdf;base64," + pdfData.base64EncodedString(), "native PDF bytes")
                }
            }
            let retry = try AttachmentPayload.build(messages: messages, model: "fixture-model", provider: provider, store: store.attachments)
            try require(NSDictionary(dictionary: body).isEqual(to: retry), "immutable retry payload")
        }
        let scannedMessage = try AttachmentMessage.parse([["role": "user", "content": "Read", "attachments": [scanned.id]]])
        try rejects("Ollama scanned PDF", containing: "scanned") { _ = try AttachmentPayload.build(messages: scannedMessage, model: "fixture", provider: .ollama, store: store.attachments) }
        _ = try AttachmentPayload.build(messages: scannedMessage, model: "fixture", provider: .openAI, store: store.attachments)
        try rejects("missing historical attachment", containing: "missing") { _ = try AttachmentPayload.build(messages: messages, model: "fixture", provider: .openAI, store: [:]) }
        try rejects("invalid model") { _ = try AttachmentPayload.build(messages: messages, model: "", provider: .openAI, store: store.attachments) }
        for raw in [[["role": "tool", "content": "x"]], [["role": "user", "content": ["image": "base64"]]],
                    [["role": "user", "content": "x", "attachments": ["bad-id"]]],
                    [["role": "assistant", "content": "x", "attachments": [png.id]]],
                    [["role": "user", "content": "x", "attachments": [png.id, png.id]]]] as [[[String: Any]]] {
            try rejects("bridge validation") { _ = try AttachmentMessage.parse(raw) }
        }
        try rejects("oversized message") { _ = try AttachmentMessage.parse([["role": "user", "content": String(repeating: "x", count: AttachmentLimits.textBytes + 1)]]) }
        try rejects("message count") { _ = try AttachmentMessage.parse(Array(repeating: ["role": "user", "content": "x"], count: 513)) }
        try rejects("conversation text limit") {
            _ = try AttachmentMessage.parse(Array(repeating: ["role": "user", "content": String(repeating: "x", count: AttachmentLimits.textBytes)], count: 5))
        }
        try rejects("atomic duplicate import") { try store.insert([png]) }
        let bounded = ChatAttachmentStore()
        // Large logical sizes exercise store accounting without allocating 128 MiB in the check.
        func sized(_ size: Int) -> ChatAttachment { ChatAttachment(id: UUID().uuidString, name: "size fixture", size: size, kind: .text, bytes: Data(), text: nil, preview: nil) }
        try rejects("batch byte limit") { try bounded.insert([sized(AttachmentLimits.batchBytes + 1)]) }
        for _ in 0..<4 { try bounded.insert([sized(AttachmentLimits.fileBytes)]) }
        try require(bounded.retainedBytes == AttachmentLimits.sessionBytes, "session boundary")
        try rejects("session byte limit") { try bounded.insert([sized(1)]) }
        let counted = ChatAttachmentStore()
        for _ in 0..<16 { try counted.insert((0..<16).map { _ in sized(1) }) }
        try rejects("session count limit") { try counted.insert([sized(1)]) }
        try require(counted.attachments.count == 256, "atomic failed import")

        print("Attachment checks passed: PNG/TIFF/JPEG/HEIC, UTF-8/16, PDF, DOC/RTF/DOCX/ODT/XLSX/PPTX; bounded file/ZIP/XML import, bridge validation, store lifetime, and all five provider payload/history/retry shapes.")
    }
}
