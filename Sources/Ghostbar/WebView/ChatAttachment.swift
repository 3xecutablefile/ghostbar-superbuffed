import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import zlib

// Limits apply before file reads, after conversion, and again when retaining a batch.
enum AttachmentLimits {
    // 32 MiB accommodates an uncompressed 4K/Retina clipboard TIFF before downsampling.
    static let fileBytes = 32 * 1024 * 1024
    static let batchBytes = 64 * 1024 * 1024
    static let sessionBytes = 128 * 1024 * 1024
    static let batchCount = 16
    static let sessionCount = 256
    static let textBytes = 2 * 1024 * 1024
    static let imageDimension = 2048
    static let imagePixels = 100_000_000
    static let pdfPages = 100
    static let zipEntries = 2048
    static let expandedBytes = 16 * 1024 * 1024
}

struct AttachmentError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ChatAttachment {
    enum Kind: String { case image, pdf, text }
    let id: String
    let name: String
    let size: Int
    let kind: Kind
    let bytes: Data
    let text: String?
    let preview: String?

    var retainedBytes: Int { max(size, bytes.count) + (text?.utf8.count ?? 0) + (preview?.utf8.count ?? 0) }
    var metadata: [String: Any] {
        var result: [String: Any] = ["id": id, "name": name, "size": size, "kind": kind.rawValue]
        if let preview { result["preview"] = preview }
        return result
    }
}

// Owned on the bridge's main thread. Sent IDs stay pinned for history and retries.
final class ChatAttachmentStore {
    private(set) var attachments: [String: ChatAttachment] = [:]
    private(set) var retainedBytes = 0
    private var used = Set<String>()
    var remainingBytes: Int { AttachmentLimits.sessionBytes - retainedBytes }
    var remainingCount: Int { AttachmentLimits.sessionCount - attachments.count }

    func insert(_ batch: [ChatAttachment]) throws {
        guard !batch.isEmpty, batch.count <= AttachmentLimits.batchCount,
              batch.reduce(0, { $0 + $1.size }) <= AttachmentLimits.batchBytes,
              batch.reduce(0, { $0 + $1.retainedBytes }) <= AttachmentLimits.batchBytes else {
            throw AttachmentError("Import at most 16 files and 64 MiB per batch (including converted content).")
        }
        let cost = batch.reduce(0) { $0 + $1.retainedBytes }
        guard retainedBytes + cost <= AttachmentLimits.sessionBytes,
              attachments.count + batch.count <= AttachmentLimits.sessionCount else {
            throw AttachmentError("This chat reached its 128 MiB / 256 attachment limit. Remove unused attachments or restart Ghostbar for a fresh session.")
        }
        guard Set(batch.map(\.id)).count == batch.count,
              batch.allSatisfy({ attachments[$0.id] == nil }) else {
            throw AttachmentError("Duplicate attachment ID.")
        }
        for attachment in batch { attachments[attachment.id] = attachment }
        retainedBytes += cost
    }

    func retainHistory(_ messages: [AttachmentMessage]) {
        used.formUnion(messages.flatMap(\.attachments).filter { attachments[$0] != nil })
    }

    func removePending(_ id: String) throws {
        guard UUID(uuidString: id) != nil else { throw AttachmentError("Invalid attachment ID.") }
        guard !used.contains(id) else { return }
        if let attachment = attachments.removeValue(forKey: id) { retainedBytes -= attachment.retainedBytes }
    }
}

enum AttachmentImporter {
    static func validateSize(_ size: Int, name: String) throws {
        guard size > 0 else { throw AttachmentError("\(name): the file is empty.") }
        guard size <= AttachmentLimits.fileBytes else { throw AttachmentError("\(name): files must be 32 MiB or smaller.") }
    }

    static func importFiles(_ urls: [URL], byteBudget: Int = AttachmentLimits.sessionBytes,
                            countBudget: Int = AttachmentLimits.sessionCount) throws -> [ChatAttachment] {
        guard !urls.isEmpty, urls.count <= AttachmentLimits.batchCount else {
            throw AttachmentError("Select between 1 and 16 files.")
        }
        guard urls.count <= countBudget else { throw AttachmentError("This chat has reached its 256 attachment limit.") }
        // Hold the descriptors across preflight and reading; paths cannot be swapped underneath us.
        var descriptors: [(URL, Int32, Int, Bool)] = []
        defer {
            for (url, fd, _, scoped) in descriptors {
                close(fd)
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
        }
        var total = 0
        for url in urls {
            guard url.isFileURL else { throw AttachmentError("Only local files can be attached.") }
            let scoped = url.startAccessingSecurityScopedResource()
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else {
                if scoped { url.stopAccessingSecurityScopedResource() }
                throw AttachmentError("\(url.lastPathComponent): cannot read this file (symbolic links are not supported).")
            }
            descriptors.append((url, fd, 0, scoped))
            var info = stat()
            guard fstat(fd, &info) == 0 else { throw AttachmentError("Cannot inspect \(url.lastPathComponent).") }
            guard (info.st_mode & S_IFMT) == S_IFREG else {
                throw AttachmentError("\(url.lastPathComponent): directories and non-regular files cannot be attached.")
            }
            guard info.st_size <= AttachmentLimits.fileBytes else {
                throw AttachmentError("\(url.lastPathComponent): files must be 32 MiB or smaller.")
            }
            let size = Int(info.st_size)
            try validateSize(size, name: url.lastPathComponent)
            total += size
            guard total <= AttachmentLimits.batchBytes else { throw AttachmentError("The selected files exceed 64 MiB.") }
            guard total <= byteBudget else { throw AttachmentError("The selected files exceed this chat's remaining 128 MiB attachment allowance.") }
            descriptors[descriptors.count - 1].2 = size
        }
        var convertedBytes = 0
        return try descriptors.map { url, fd, size, _ in
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            var bytes = Data()
            while let chunk = try handle.read(upToCount: min(64 * 1024, size + 1 - bytes.count)), !chunk.isEmpty {
                bytes.append(chunk)
                guard bytes.count <= size else { throw AttachmentError("\(url.lastPathComponent): file changed during import. Try again.") }
            }
            guard bytes.count == size else { throw AttachmentError("\(url.lastPathComponent): file changed during import. Try again.") }
            let attachment = try decode(bytes, name: url.lastPathComponent)
            convertedBytes += attachment.retainedBytes
            guard convertedBytes <= AttachmentLimits.batchBytes else { throw AttachmentError("Converted attachments exceed 64 MiB per batch.") }
            guard convertedBytes <= byteBudget else { throw AttachmentError("Converted attachments exceed this chat's remaining 128 MiB allowance.") }
            return attachment
        }
    }

    static func decode(_ data: Data, name rawName: String) throws -> ChatAttachment {
        let name = String(rawName.prefix(255))
        try validateSize(data.count, name: name)
        let ext = (name as NSString).pathExtension.lowercased()
        let id = UUID().uuidString
        if let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
           let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true {
            guard CGImageSourceGetCount(source) == 1 else { throw AttachmentError("\(name): animated or multi-page images are not supported. Export a single image.") }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            guard width > 0, height > 0, width <= AttachmentLimits.imagePixels / height else {
                throw AttachmentError("\(name): image dimensions exceed 100 megapixels or cannot be read.")
            }
            let png = try imagePNG(source, dimension: AttachmentLimits.imageDimension)
            try validateSize(png.count, name: name)
            let preview = try imagePNG(source, dimension: 256)
            return ChatAttachment(id: id, name: name, size: data.count, kind: .image, bytes: png,
                                  text: nil, preview: "data:image/png;base64," + preview.base64EncodedString())
        }
        if data.starts(with: Data("%PDF-".utf8)) || ext == "pdf" {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
                throw AttachmentError("\(name): unreadable or password-protected PDF.")
            }
            guard pdf.pageCount <= AttachmentLimits.pdfPages else { throw AttachmentError("\(name): PDFs must have at most 100 pages.") }
            var text = ""
            for index in 0..<pdf.pageCount {
                let page = pdf.page(at: index)?.string ?? ""
                guard text.utf8.count + page.utf8.count + 1 <= AttachmentLimits.textBytes else {
                    throw AttachmentError("\(name): extracted PDF text exceeds 2 MiB.")
                }
                text += page + "\n"
            }
            return ChatAttachment(id: id, name: name, size: data.count, kind: .pdf, bytes: data,
                                  text: text.trimmingCharacters(in: .whitespacesAndNewlines), preview: nil)
        }
        let text: String
        if ["docx", "odt", "xlsx", "pptx"].contains(ext) {
            text = try OfficeText.extract(data, extension: ext)
        } else if ["rtf", "doc"].contains(ext) {
            guard data.count <= AttachmentLimits.textBytes else { throw AttachmentError("\(name): DOC and RTF files must be at most 2 MiB.") }
            if ext == "rtf" {
                guard data.starts(with: Data("{\\rtf".utf8)) else { throw AttachmentError("\(name): invalid RTF.") }
                let raw = String(decoding: data, as: UTF8.self).lowercased()
                guard !raw.contains("\\pict"), !raw.contains("\\object") else {
                    throw AttachmentError("\(name): RTF embedded images/objects are unsupported. Export as PDF.")
                }
            } else if !data.starts(with: Data([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1])) {
                throw AttachmentError("\(name): invalid legacy Word document.")
            }
            let type: NSAttributedString.DocumentType = ext == "rtf" ? .rtf : .docFormat
            guard let document = try? NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil) else {
                throw AttachmentError("\(name): macOS could not read this document. Export as PDF or text.")
            }
            text = document.string.replacingOccurrences(of: "\u{FFFC}", with: "")
        } else {
            if let type = UTType(filenameExtension: ext),
               [UTType.audio, .movie, .archive, .executable].contains(where: { type.conforms(to: $0) }) {
                throw AttachmentError("\(name): media, archives and executables are not supported.")
            }
            text = try plainText(data, name: name)
        }
        guard text.utf8.count <= AttachmentLimits.textBytes else { throw AttachmentError("\(name): extracted text exceeds 2 MiB.") }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AttachmentError("\(name): no readable text was found. Export as PDF if this document contains images.")
        }
        return ChatAttachment(id: id, name: name, size: data.count, kind: .text, bytes: Data(), text: text, preview: nil)
    }

    static func plainText(_ data: Data, name: String) throws -> String {
        var result: String?
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            result = String(data: data, encoding: .utf16)
        } else {
            result = String(data: data, encoding: .utf8)
            // BOM-less UTF-16 is accepted only when alternating NUL bytes make it unambiguous.
            if result == nil || result!.contains("\0") {
                let sample = Array(data.prefix(4096))
                if sample.count >= 4, data.count % 2 == 0 {
                    let pairs = sample.count / 2
                    let even = stride(from: 0, to: pairs * 2, by: 2).filter { sample[$0] == 0 }.count
                    let odd = stride(from: 1, to: pairs * 2, by: 2).filter { sample[$0] == 0 }.count
                    if odd > pairs / 2, even == 0 { result = String(data: data, encoding: .utf16LittleEndian) }
                    else if even > pairs / 2, odd == 0 { result = String(data: data, encoding: .utf16BigEndian) }
                }
            }
        }
        guard let text = result, text.utf8.count <= AttachmentLimits.textBytes,
              !text.unicodeScalars.contains(where: { ($0.value < 32 && ![9, 10, 13].contains($0.value)) || (127...159).contains($0.value) }) else {
            throw AttachmentError("\(name): expected readable UTF-8/UTF-16 text (at most 2 MiB), an image, PDF or supported Office document.")
        }
        return text
    }

    private static func imagePNG(_ source: CGImageSource, dimension: Int) throws -> Data {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: dimension,
            kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw AttachmentError("macOS could not decode this image.")
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw AttachmentError("Could not encode the image.")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw AttachmentError("Could not encode the image.") }
        return output as Data
    }
}

// Text-only Office import: no layout, charts, slide notes, OCR, or formula evaluation (XLSX uses cached values).
// In-memory ZIP reader: no subprocesses, extracted paths, links, ZIP64, encryption or external XML entities.
private enum OfficeText {
    struct Entry { let name: String; let method: Int; let size: Int; let crc: UInt32; let bytes: Data }

    static func entries(_ data: Data) throws -> [Entry] {
        func number(_ offset: Int, _ count: Int) throws -> Int {
            guard offset >= 0, offset <= data.count - count else { throw AttachmentError("Truncated Office archive.") }
            return (0..<count).reduce(0) { $0 | Int(data[offset + $1]) << ($1 * 8) }
        }
        guard data.count >= 22 else { throw AttachmentError("Invalid Office archive.") }
        var end: Int?
        for offset in stride(from: data.count - 22, through: max(0, data.count - 65557), by: -1) {
            if try number(offset, 4) == 0x06054b50, try offset + 22 + number(offset + 20, 2) == data.count { end = offset; break }
        }
        guard let end, try number(end + 4, 2) == 0, try number(end + 6, 2) == 0 else {
            throw AttachmentError("Invalid or multi-volume Office archive.")
        }
        let count = try number(end + 10, 2)
        guard count > 0, count <= AttachmentLimits.zipEntries, try number(end + 8, 2) == count else {
            throw AttachmentError("Office archives must have at most 2048 entries; ZIP64 is unsupported.")
        }
        var cursor = try number(end + 16, 4)
        let directorySize = try number(end + 12, 4)
        guard cursor + directorySize == end else { throw AttachmentError("Invalid Office archive directory.") }
        var expanded = 0
        var compressedTotal = 0
        var result: [Entry] = []
        var names = Set<String>()
        for _ in 0..<count {
            guard try number(cursor, 4) == 0x02014b50 else { throw AttachmentError("Invalid Office archive entry.") }
            let flags = try number(cursor + 8, 2), method = try number(cursor + 10, 2)
            let crc = try number(cursor + 16, 4), compressed = try number(cursor + 20, 4), size = try number(cursor + 24, 4)
            let nameLength = try number(cursor + 28, 2), extra = try number(cursor + 30, 2), comment = try number(cursor + 32, 2)
            let local = try number(cursor + 42, 4)
            guard flags & 1 == 0, [0, 8].contains(method), size <= AttachmentLimits.expandedBytes,
                  compressed <= data.count, nameLength > 0, cursor + 46 + nameLength + extra + comment <= end else {
                throw AttachmentError("Encrypted, oversized or unsupported Office archive entry.")
            }
            expanded += size
            compressedTotal += compressed
            guard expanded <= AttachmentLimits.expandedBytes else { throw AttachmentError("Office archive expands beyond 16 MiB.") }
            guard compressedTotal <= data.count, method != 0 || compressed == size else {
                throw AttachmentError("Invalid or overlapping Office archive sizes.")
            }
            let name = String(decoding: data[(cursor + 46)..<(cursor + 46 + nameLength)], as: UTF8.self)
            guard names.insert(name).inserted, !name.hasPrefix("/"), !name.split(separator: "/").contains(".."), !name.contains("\\") else {
                throw AttachmentError("Unsafe or duplicate Office archive path.")
            }
            guard try number(local, 4) == 0x04034b50, try number(local + 6, 2) == flags,
                  try number(local + 8, 2) == method, try number(local + 26, 2) == nameLength else {
                throw AttachmentError("Invalid Office archive local header.")
            }
            let start = try local + 30 + number(local + 26, 2) + number(local + 28, 2)
            guard start >= 0, start + compressed <= end - directorySize else { throw AttachmentError("Invalid Office archive data bounds.") }
            guard data[(local + 30)..<(local + 30 + nameLength)] == data[(cursor + 46)..<(cursor + 46 + nameLength)] else {
                throw AttachmentError("Mismatched Office archive path.")
            }
            result.append(Entry(name: name, method: method, size: size, crc: UInt32(crc), bytes: data.subdata(in: start..<(start + compressed))))
            cursor += 46 + nameLength + extra + comment
        }
        guard cursor == end else { throw AttachmentError("Invalid Office archive directory size.") }
        return result
    }

    static func expand(_ entry: Entry) throws -> Data {
        var output: Data
        if entry.method == 0 { output = entry.bytes }
        else {
            output = Data(count: entry.size + 1)
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw AttachmentError("Could not decode Office archive.")
            }
            defer { inflateEnd(&stream) }
            let status = output.withUnsafeMutableBytes { dest in
                entry.bytes.withUnsafeBytes { source in
                    stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                    stream.avail_in = uInt(source.count)
                    stream.next_out = dest.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(dest.count)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard status == Z_STREAM_END, stream.total_out == entry.size, stream.total_in == entry.bytes.count else {
                throw AttachmentError("Invalid or oversized compressed Office content.")
            }
            output.count = entry.size
        }
        let crc = output.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
        guard output.count == entry.size, UInt32(crc) == entry.crc else { throw AttachmentError("Corrupt Office archive content.") }
        return output
    }

    static func extract(_ data: Data, extension ext: String) throws -> String {
        let files = try entries(data)
        guard files.contains(where: { $0.name == (ext == "odt" ? "mimetype" : "[Content_Types].xml") }) else {
            throw AttachmentError("Not a recognized Office document.")
        }
        let selected = files.filter { entry in
            switch ext {
            case "docx": return entry.name == "word/document.xml"
            case "odt": return entry.name == "content.xml"
            case "pptx": return entry.name.range(of: #"^ppt/slides/slide[0-9]+\.xml$"#, options: .regularExpression) != nil
            case "xlsx": return entry.name.range(of: #"^xl/worksheets/sheet[0-9]+\.xml$"#, options: .regularExpression) != nil
            default: return false
            }
        }.sorted { $0.name.compare($1.name, options: .numeric) == .orderedAscending }
        guard !selected.isEmpty else { throw AttachmentError("The Office document has no supported text parts.") }
        var shared: [String] = []
        if ext == "xlsx", let entry = files.first(where: { $0.name == "xl/sharedStrings.xml" }) {
            shared = try XMLText.read(expand(entry), mode: "shared").strings
        }
        var result = ""
        for entry in selected {
            let content = try XMLText.read(expand(entry), mode: ext, shared: shared).text
            let section = selected.count > 1 ? "\n[\(entry.name)]\n" : ""
            guard result.utf8.count + content.utf8.count + section.utf8.count <= AttachmentLimits.textBytes else {
                throw AttachmentError("Extracted Office text exceeds 2 MiB.")
            }
            result += section + content
        }
        return result
    }

    final class XMLText: NSObject, XMLParserDelegate {
        let mode: String
        let shared: [String]
        var text = "", strings: [String] = []
        var path: [String] = [], cellType = "", buffer = ""
        var count = 0
        var failure: String?
        init(mode: String, shared: [String]) { self.mode = mode; self.shared = shared }

        static func read(_ data: Data, mode: String, shared: [String] = []) throws -> XMLText {
            // Reject DTDs before XMLParser can expand internal entities, including UTF-16 XML.
            let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? ""
            guard !decoded.isEmpty, !decoded.uppercased().contains("<!DOCTYPE"), !decoded.uppercased().contains("<!ENTITY") else {
                throw AttachmentError("Office XML contains unsupported entities or encoding.")
            }
            let parser = XMLParser(data: Data(decoded.utf8))
            let reader = XMLText(mode: mode, shared: shared)
            parser.shouldProcessNamespaces = true
            parser.shouldResolveExternalEntities = false
            parser.delegate = reader
            guard parser.parse(), reader.failure == nil else { throw AttachmentError(reader.failure ?? "Malformed Office XML.") }
            return reader
        }

        func append(_ value: String, parser: XMLParser) {
            count += value.utf8.count
            guard count <= AttachmentLimits.textBytes else { failure = "Extracted Office text exceeds 2 MiB."; parser.abortParsing(); return }
            text += value
        }

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            path.append(element)
            if path.count > 128 { failure = "Office XML nesting is too deep."; parser.abortParsing() }
            if element == "si", mode == "shared" { buffer = "" }
            if element == "c", mode == "xlsx" { cellType = attributes["t"] ?? ""; buffer = "" }
            if ["tab", "br", "line-break"].contains(element) { append(element == "tab" ? "\t" : "\n", parser: parser) }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            let element = path.last ?? ""
            if mode == "shared" || mode == "xlsx" {
                if element == "t" || element == "v" {
                    if buffer.utf8.count + string.utf8.count > AttachmentLimits.textBytes { failure = "Office cell text exceeds 2 MiB."; parser.abortParsing() }
                    else { buffer += string }
                }
            } else if element == "t" || (mode == "odt" && path.contains(where: { $0 == "p" || $0 == "h" })) {
                append(string, parser: parser)
            }
        }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            if element == "si", mode == "shared" {
                count += buffer.utf8.count
                if count > AttachmentLimits.textBytes || strings.count >= 100_000 { failure = "Office shared strings exceed their limit."; parser.abortParsing() }
                else { strings.append(buffer) }
            } else if element == "c", mode == "xlsx" {
                if cellType == "s" {
                    guard let index = Int(buffer), shared.indices.contains(index) else { failure = "Invalid spreadsheet shared string."; parser.abortParsing(); return }
                    append(shared[index] + "\t", parser: parser)
                } else { append(buffer + "\t", parser: parser) }
            } else if ["p", "h", "row"].contains(element) { append("\n", parser: parser) }
            if !path.isEmpty { path.removeLast() }
        }
    }
}

struct AttachmentMessage {
    let role: String
    let content: String
    let attachments: [String]

    static func parse(_ raw: Any) throws -> [AttachmentMessage] {
        guard let messages = raw as? [[String: Any]], !messages.isEmpty, messages.count <= 512 else {
            throw AttachmentError("A request must contain between 1 and 512 messages.")
        }
        var total = 0
        return try messages.map { message in
            guard let role = message["role"] as? String, ["user", "assistant", "system"].contains(role),
                  let content = message["content"] as? String, content.utf8.count <= AttachmentLimits.textBytes else {
                throw AttachmentError("Invalid message role or content (maximum 2 MiB per message).")
            }
            guard message["attachments"] == nil || message["attachments"] is [String] else { throw AttachmentError("Attachment IDs must be strings.") }
            let ids = message["attachments"] as? [String] ?? []
            guard ids.count <= AttachmentLimits.batchCount, Set(ids).count == ids.count,
                  ids.allSatisfy({ $0.utf8.count == 36 && UUID(uuidString: $0) != nil }), ids.isEmpty || role == "user" else {
                throw AttachmentError("Only user messages may attach up to 16 unique UUIDs.")
            }
            total += content.utf8.count
            guard total <= 8 * 1024 * 1024 else { throw AttachmentError("Conversation text exceeds 8 MiB.") }
            return AttachmentMessage(role: role, content: content, attachments: ids)
        }
    }
}

enum AttachmentProvider { case openAI, openRouter, anthropic, ollama, responses }

enum AttachmentPayload {
    static func build(messages: [AttachmentMessage], model: String, provider: AttachmentProvider,
                      store: [String: ChatAttachment]) throws -> [String: Any] {
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, model.utf8.count <= 1024 else {
            throw AttachmentError("Select a valid model.")
        }
        var expandedBytes = 0
        let converted: [[String: Any]] = try messages.map { message in
            let files = try message.attachments.map { id -> ChatAttachment in
                guard let file = store[id] else { throw AttachmentError("An attachment is missing from this chat. Reattach the file before sending or retrying.") }
                expandedBytes += max(file.bytes.count * 4 / 3 + 4, file.text?.utf8.count ?? 0)
                guard expandedBytes <= AttachmentLimits.sessionBytes else { throw AttachmentError("Attachment payload exceeds 128 MiB. Start a shorter conversation.") }
                return file
            }
            if files.isEmpty { return ["role": message.role, "content": message.content] }
            var text = message.content
            for file in files where file.kind == .text || (file.kind == .pdf && provider == .ollama) {
                guard let contents = file.text, !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw AttachmentError("\(file.name): Ollama cannot read scanned/image-only PDFs. Use a PDF-capable provider or OCR the file first.")
                }
                text += "\n\n[Attached file: \(file.name)]\n" + contents + "\n[End attached file]"
            }
            if provider == .ollama {
                var result: [String: Any] = ["role": message.role, "content": text]
                let images = files.filter { $0.kind == .image }.map { $0.bytes.base64EncodedString() }
                if !images.isEmpty { result["images"] = images }
                return result
            }
            var blocks: [[String: Any]] = []
            if !text.isEmpty { blocks.append(["type": provider == .responses ? "input_text" : "text", "text": text]) }
            for file in files where file.kind != .text {
                let base64 = file.bytes.base64EncodedString()
                let mime = file.kind == .image ? "image/png" : "application/pdf"
                let uri = "data:\(mime);base64," + base64
                if provider == .anthropic {
                    blocks.append(["type": file.kind == .image ? "image" : "document",
                                   "source": ["type": "base64", "media_type": mime, "data": base64]])
                } else if provider == .responses {
                    blocks.append(file.kind == .image ? ["type": "input_image", "image_url": uri]
                        : ["type": "input_file", "filename": file.name, "file_data": uri])
                } else {
                    blocks.append(file.kind == .image ? ["type": "image_url", "image_url": ["url": uri]]
                        : ["type": "file", "file": ["filename": file.name, "file_data": uri]])
                }
            }
            return ["role": message.role, "content": blocks]
        }
        var body: [String: Any] = ["model": model, "stream": true]
        if provider == .responses {
            body["input"] = converted
            body["store"] = false
            body["tools"] = [["type": "web_search"]]
            body["tool_choice"] = "required"
        } else if provider == .anthropic {
            body["messages"] = converted.filter { $0["role"] as? String != "system" }
            let system = messages.filter { $0.role == "system" }.map(\.content).joined(separator: "\n\n")
            if !system.isEmpty { body["system"] = system }
            body["max_tokens"] = 8096
        } else { body["messages"] = converted }
        return body
    }
}
