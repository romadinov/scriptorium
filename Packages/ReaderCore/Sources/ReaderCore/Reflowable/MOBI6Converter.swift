import Foundation

/// Old-style MOBI (MOBI 6, what `.mobi` files from before KF8 hold, and the first half of many joint files).
/// The text is one HTML stream with Mobipocket tags: `<mbp:pagebreak/>` between chapters, links as byte
/// offsets (`filepos`), pictures as image record numbers (`recindex`). It's split into one file per chapter
/// at the page breaks, with the link targets turned into ids. Follows the MobileRead wiki and calibre's
/// MOBI reader.
extension KF8Converter {
    func convertMOBI6(header: Header, into directory: URL) throws -> AZW3Source.Manifest {
        let raw = try text(header: header, firstRecord: 1)
        guard !raw.isEmpty else { throw AZW3Source.Failure.damaged("no text") }
        // Latin-1 keeps one character per byte, so string offsets are the byte offsets filepos counts in.
        // The real encoding (UTF-8 or Windows-1252) is applied to each chapter at the end.
        let text = String(data: raw, encoding: .isoLatin1) ?? ""
        let ns = text as NSString

        // Link targets, plus contents entries (they point at byte offsets too).
        let index = (try? readIndex(header.ncx, kf8: { records.indices.contains($0) ? records[$0] : nil }, header: header))
        let ncx = index?.table ?? []
        var targets = Set<Int>()
        let fileposRegex = try! NSRegularExpression(pattern: #"filepos\s*=\s*['"]?0*(\d+)"#, options: .caseInsensitive)
        for m in fileposRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if let n = Int(ns.substring(with: m.range(at: 1))) { targets.insert(n) }
        }
        for entry in ncx { if let pos = entry.tags[1]?.first { targets.insert(pos) } }

        // Anchors at the targets: never inside a tag; one that points at a page break goes after it,
        // so it lands at the top of the chapter that follows.
        var withAnchors = ""
        var last = 0
        for pos in targets.sorted() where pos >= 0 && pos <= ns.length {
            var at = pos
            let window = NSRange(location: max(0, at - 4096), length: at - max(0, at - 4096))
            let lt = ns.range(of: "<", options: .backwards, range: window)
            let gt = ns.range(of: ">", options: .backwards, range: window)
            if lt.location != NSNotFound, gt.location == NSNotFound || gt.location < lt.location { at = lt.location }
            let ahead = NSRange(location: at, length: min(64, ns.length - at))
            let pagebreak = ns.range(of: #"^<mbp:pagebreak[^>]*>"#, options: [.regularExpression, .caseInsensitive], range: ahead)
            if pagebreak.location != NSNotFound { at = pagebreak.location + pagebreak.length }
            at = max(at, last)
            withAnchors += ns.substring(with: NSRange(location: last, length: at - last)) + "<a id=\"filepos\(pos)\"></a>"
            last = at
        }
        withAnchors += ns.substring(from: last)

        // Body only (the head holds the <guide>), split at page breaks; chapters with nothing to show join the next.
        var body = withAnchors
        if let open = body.range(of: #"<body[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            body = String(body[open.upperBound...])
        } else if let head = body.range(of: #"</head>"#, options: .caseInsensitive) {
            body = String(body[head.upperBound...])
        }
        body = Self.replace(#"</body>[\s\S]*$"#, in: body) { _ in "" }
        var pieces: [String] = []
        var pending = ""
        for piece in Self.split(body) {
            let candidate = pending + piece
            let visible = candidate.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if visible.isEmpty && candidate.range(of: "<img", options: .caseInsensitive) == nil {
                pending = candidate
            } else {
                pieces.append(candidate)
                pending = ""
            }
        }
        if !pending.isEmpty { if pieces.isEmpty { pieces.append(pending) } else { pieces[pieces.count - 1] += pending } }
        guard !pieces.isEmpty else { throw AZW3Source.Failure.damaged("no text") }

        let fileName = { (i: Int) in String(format: "part%04d.html", i) }
        var anchorPart: [Int: Int] = [:]
        let idRegex = try! NSRegularExpression(pattern: #"<a id="filepos(\d+)"></a>"#)
        for (i, piece) in pieces.enumerated() {
            for m in idRegex.matches(in: piece, range: NSRange(location: 0, length: (piece as NSString).length)) {
                if let n = Int((piece as NSString).substring(with: m.range(at: 1))) { anchorPart[n] = i }
            }
        }

        // Pictures: recindex counts image records from the first one, starting at 1.
        let imageDir = directory.appending(path: "img")
        try FileManager.default.createDirectory(at: imageDir, withIntermediateDirectories: true)
        var images: [Int: String] = [:]
        let firstImage = header.firstImage == nullIndexValue ? header.textRecords + 1 : header.firstImage
        if firstImage > 0, firstImage < records.count {
            for i in firstImage..<records.count {
                guard let ext = Self.imageType(records[i]) else { continue }
                let name = String(format: "img/%05d.%@", i - firstImage + 1, ext)
                try records[i].write(to: directory.appending(path: name))
                images[i - firstImage + 1] = name
            }
        }

        let decode: (String) -> String = { latin1 in
            let bytes = Data(latin1.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
            return header.isUTF8 ? String(decoding: bytes, as: UTF8.self) : (String(data: bytes, encoding: .windowsCP1252) ?? "")
        }
        for (i, piece) in pieces.enumerated() {
            var html = Self.replace(#"<a([^>]*?)\sfilepos\s*=\s*['"]?0*(\d+)['"]?([^>]*)>"#, in: piece) { m in
                let n = Int(m[2]) ?? 0
                let href = anchorPart[n].map { ($0 == i ? "" : fileName($0)) + "#filepos\(n)" } ?? "#"
                return "<a\(m[1]) href=\"\(href)\"\(m[3])>"
            }
            html = Self.replace(#"<img([^>]*?)\srecindex\s*=\s*['"]?0*(\d+)['"]?([^>]*)>"#, in: html) { m in
                guard let n = Int(m[2]), let src = images[n] else { return "" }
                return "<img\(m[1]) src=\"\(src)\"\(m[3])>"
            }
            html = Self.replace(#"</?mbp:[^>]*>"#, in: html) { _ in "" }
            html = Self.replace(#"\s(?:hi|lo)recindex\s*=\s*['"]?\d+['"]?"#, in: html) { _ in "" }
            let page = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"/></head><body>\(decode(html))</body></html>"
            try page.write(to: directory.appending(path: fileName(i)), atomically: true, encoding: .utf8)
        }

        // Contents: the NCX if the book has one, else each chapter's first heading.
        var outline: [AZW3Source.Manifest.Entry] = []
        var partTitles: [Int: String] = [:]
        let entries: [(title: String, part: Int, parent: Int)] = ncx.map { entry in
            let label = entry.tags[3].flatMap { index?.cncx[$0.first ?? -1] } ?? entry.name
            let part = entry.tags[1]?.first.flatMap { anchorPart[$0] } ?? -1
            return (Self.unescape(label), part, entry.tags[21]?.first ?? -1)
        }
        func children(of parent: Int) -> [AZW3Source.Manifest.Entry] {
            entries.enumerated().filter { $0.element.parent == parent && $0.element.part >= 0 && !$0.element.title.isEmpty }
                .map { k, e in AZW3Source.Manifest.Entry(title: e.title, page: e.part, children: children(of: k)) }
        }
        outline = children(of: -1)
        for e in entries where e.part >= 0 && partTitles[e.part] == nil && !e.title.isEmpty { partTitles[e.part] = e.title }
        let titles = pieces.indices.map { i in
            partTitles[i] ?? Self.firstHeading(in: directory.appending(path: fileName(i))) ?? "Section \(i + 1)"
        }

        let title = header.exthString(503) ?? (header.fullName.isEmpty ? nil : decode(header.fullName))
        let cover = header.exthInt(201).flatMap { images[$0 + 1] }
            ?? images.keys.min().flatMap { images[$0] }
        return AZW3Source.Manifest(title: title, chapterFiles: pieces.indices.map(fileName), chapterTitles: titles,
                                   cover: cover, outline: outline)
    }

    /// The text between `<mbp:pagebreak>` tags.
    static func split(_ body: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"<mbp:pagebreak[^>]*>"#, options: .caseInsensitive)
        let ns = body as NSString
        var out: [String] = []
        var last = 0
        for m in regex.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            last = m.range.location + m.range.length
        }
        out.append(ns.substring(from: last))
        return out
    }
}

private let nullIndexValue = 0xFFFF_FFFF

/// Huffman/CDIC text compression (Mobipocket "DH", 17480), used by many Kindle-made MOBI files: a HUFF record
/// with the code tables and CDIC records holding the phrase dictionary (phrases may themselves be compressed).
/// After calibre's HuffReader.
final class HuffCDIC {
    private var dict1: [(codeLength: Int, terminal: Bool, maxCode: UInt64)] = []
    private var minCode: [UInt64] = []
    private var maxCode: [UInt64] = []
    private var dictionary: [(bytes: [UInt8], expanded: Bool)?] = []

    init?(_ records: [[UInt8]]) {
        guard let huff = records.first, huff.count >= 24, huff.starts(with: Array("HUFF".utf8) + [0, 0, 0, 0x18]) else { return nil }
        let off1 = Int(huff.u32(8)), off2 = Int(huff.u32(12))
        guard off1 + 256 * 4 <= huff.count, off2 + 64 * 4 <= huff.count else { return nil }
        for i in 0..<256 {
            let v = huff.u32(off1 + i * 4)
            let length = Int(v & 0x1F)
            guard length > 0 else { return nil }
            let max = ((UInt64(v >> 8) + 1) << (32 - UInt64(length))) &- 1
            dict1.append((length, v & 0x80 != 0, max))
        }
        minCode = [0]; maxCode = [UInt64(0xFFFF_FFFF)]
        for length in 1...32 {
            let lo = UInt64(huff.u32(off2 + (length - 1) * 8)), hi = UInt64(huff.u32(off2 + (length - 1) * 8 + 4))
            minCode.append(lo << (32 - UInt64(length)))
            maxCode.append(((hi + 1) << (32 - UInt64(length))) &- 1)
        }
        for cdic in records.dropFirst() {
            guard cdic.count >= 16, cdic.starts(with: Array("CDIC".utf8) + [0, 0, 0, 0x10]) else { return nil }
            let phrases = Int(cdic.u32(8)), bits = Int(cdic.u32(12))
            let n = min(1 << bits, phrases - dictionary.count)
            guard n > 0 else { continue }
            for i in 0..<n {
                let off = Int(cdic.u16(16 + i * 2))
                guard 18 + off <= cdic.count else { dictionary.append(nil); continue }
                let blen = Int(cdic.u16(16 + off))
                let end = min(cdic.count, 18 + off + (blen & 0x7FFF))
                dictionary.append((Array(cdic[(18 + off)..<end]), blen & 0x8000 != 0))
            }
        }
    }

    func unpack(_ data: [UInt8], depth: Int = 0) throws -> [UInt8] {
        guard depth < 32 else { throw AZW3Source.Failure.damaged("huffman nesting") }
        let padded = data + [UInt8](repeating: 0, count: 8)
        func word(_ at: Int) -> UInt64 {
            var v: UInt64 = 0
            for k in 0..<8 { v = v << 8 | UInt64(padded[at + k]) }
            return v
        }
        var bitsLeft = data.count * 8
        var pos = 0
        var x = word(0)
        var n = 32
        var out: [UInt8] = []
        while true {
            if n <= 0 {
                pos += 4
                guard pos + 8 <= padded.count else { break }
                x = word(pos)
                n += 32
            }
            let code = (x >> UInt64(n)) & 0xFFFF_FFFF
            var (length, terminal, max) = dict1[Int(code >> 24)]
            if !terminal {
                while length < 32, code < minCode[length] { length += 1 }
                max = maxCode[length]
            }
            n -= length
            bitsLeft -= length
            if bitsLeft < 0 { break }
            let r = Int((max &- code) >> (32 - UInt64(length)))
            guard dictionary.indices.contains(r), let entry = dictionary[r] else { throw AZW3Source.Failure.damaged("huffman code") }
            if entry.expanded {
                out += entry.bytes
            } else {
                dictionary[r] = nil   // guards against a phrase that contains itself
                let expanded = try unpack(entry.bytes, depth: depth + 1)
                dictionary[r] = (expanded, true)
                out += expanded
            }
        }
        return out
    }
}

private extension Array where Element == UInt8 {
    func u16(_ at: Int) -> UInt16 { at + 2 <= count ? UInt16(self[at]) << 8 | UInt16(self[at + 1]) : 0 }
    func u32(_ at: Int) -> UInt32 {
        guard at + 4 <= count else { return 0 }
        return UInt32(self[at]) << 24 | UInt32(self[at + 1]) << 16 | UInt32(self[at + 2]) << 8 | UInt32(self[at + 3])
    }
}
