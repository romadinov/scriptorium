import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Rich Text Format (`.rtf`). The system's RTF reader turns it into an attributed string, which is saved once as
/// HTML (in Caches, like the other converted formats) and read as a reflowable book. The document's own fonts,
/// sizes and colours are dropped so the reader's text size and themes apply; bold, italics, alignment and
/// indents stay.
public final class RTFSource: ReflowableSource, @unchecked Sendable {
    public let url: URL
    public let contentRoot: URL
    public private(set) var title: String?
    public private(set) var chapterTitles: [String] = []
    public private(set) var outline: [OutlineItem] = []
    private var chapters: [URL] = []
    private let textLock = NSLock()
    private var textCache: [Int: PageText] = [:]

    /// Bump when the conversion changes so documents are converted again.
    static let converterVersion = "6"

    public static func canOpen(_ url: URL) -> Bool { url.pathExtension.lowercased() == "rtf" }

    public init(url: URL) throws {
        self.url = url
        contentRoot = BookCache.directory(for: url, kind: "Books")
        let converted = contentRoot.appending(path: "converted-v\(Self.converterVersion).html")
        let html: String
        if let cached = try? String(contentsOf: converted, encoding: .utf8) {
            html = cached
        } else {
            try? FileManager.default.removeItem(at: contentRoot)
            try FileManager.default.createDirectory(at: contentRoot.appending(path: "img"), withIntermediateDirectories: true)
            html = try Self.convert(Data(contentsOf: url), images: contentRoot)
            try html.write(to: converted, atomically: true, encoding: .utf8)
        }
        for (index, part) in HTMLSplitter.chapters(of: html).enumerated() {
            let file = contentRoot.appending(path: "ch\(index).html")
            try part.html.write(to: file, atomically: true, encoding: .utf8)
            chapters.append(file)
            chapterTitles.append(part.title ?? (index == 0 ? url.deletingPathExtension().lastPathComponent : "Section \(index + 1)"))
            if let title = part.title { outline.append(OutlineItem(title: title, pageIndex: index, children: [])) }
        }
        title = Self.documentTitle(html)
    }

    /// The HTML of an RTF document; its pictures are saved under `images`/img (the system's RTF reader skips them).
    static func convert(_ data: Data, images root: URL? = nil) throws -> String {
        let (rtf, pictures) = extractPictures(data)
        var names: [Int: String] = [:]
        if let root {
            for (n, bytes) in pictures {
                guard let ext = KF8Converter.imageType(bytes) else { continue }   // e.g. Windows metafiles
                let name = "img/\(n).\(ext)"
                if (try? bytes.write(to: root.appending(path: name))) != nil { names[n] = name }
            }
        }
        let text = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        let exported = try text.data(from: NSRange(location: 0, length: text.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.html,
                                                          .characterEncoding: String.Encoding.utf8.rawValue])
        let html = replace(#"\[\[rtf-picture-(\d+)\]\]"#, in: String(decoding: exported, as: UTF8.self)) { m in
            names[Int(m[1]) ?? 0].map { "<img src=\"\($0)\" style=\"max-width: 100%\" alt=\"\"/>" } ?? ""
        }
        return clean(html)
    }

    /// Takes each picture group (`{\pict … hex}`, with Word's `{\*\shppict …}` wrapper) out of the RTF, leaving a
    /// `[[rtf-picture-n]]` placeholder, and returns the pictures' bytes. Word's fallback copies
    /// (`{\nonshppict …}`) are dropped.
    static func extractPictures(_ data: Data) -> (rtf: Data, pictures: [Int: Data]) {
        let b = [UInt8](data)
        func starts(_ word: String, at i: Int) -> Bool {
            let w = Array(word.utf8)
            guard i + w.count <= b.count, Array(b[i..<i + w.count]) == w else { return false }
            let next = i + w.count < b.count ? b[i + w.count] : 0x20
            return !(next >= 0x61 && next <= 0x7A)   // the whole control word, not a prefix of a longer one
        }
        /// Index just past the group that opens at `i` (a "{").
        func groupEnd(_ i: Int) -> Int {
            var depth = 0, j = i
            while j < b.count {
                switch b[j] {
                case 0x5C: j += 1                      // escaped character: skip it
                case 0x7B: depth += 1
                case 0x7D: depth -= 1; if depth == 0 { return j + 1 }
                default: break
                }
                j += 1
            }
            return b.count
        }
        func hexBytes(_ group: ArraySlice<UInt8>) -> Data {
            var out = Data(), depth = 0, high: UInt8?, i = group.startIndex
            func nibble(_ c: UInt8) -> UInt8? {
                switch c { case 0x30...0x39: c - 0x30; case 0x61...0x66: c - 0x57; case 0x41...0x46: c - 0x37; default: nil }
            }
            while i < group.endIndex {
                let c = group[i]
                if c == 0x7B { depth += 1; i += 1; continue }
                if c == 0x7D { depth -= 1; i += 1; continue }
                if c == 0x5C {                          // control word: skip it and its parameter
                    i += 1
                    while i < group.endIndex, (group[i] >= 0x61 && group[i] <= 0x7A) { i += 1 }
                    if i < group.endIndex, group[i] == 0x2D { i += 1 }
                    while i < group.endIndex, group[i] >= 0x30 && group[i] <= 0x39 { i += 1 }
                    if i < group.endIndex, group[i] == 0x20 { i += 1 }
                    continue
                }
                if depth == 1, let v = nibble(c) {      // nested groups ({\*\blipuid …}) aren't picture data
                    if let h = high { out.append(h << 4 | v); high = nil } else { high = v }
                }
                i += 1
            }
            return out
        }
        var out = Data(), pictures: [Int: Data] = [:], i = 0, copied = 0
        while i < b.count {
            guard b[i] == 0x7B else { i += 1; continue }
            var j = i + 1
            while j < b.count, b[j] == 0x20 || b[j] == 0x0D || b[j] == 0x0A { j += 1 }
            let isShp = starts("\\*\\shppict", at: j), isNonShp = starts("\\nonshppict", at: j), isPict = starts("\\pict", at: j)
            guard isShp || isNonShp || isPict else { i += 1; continue }
            let end = groupEnd(i)
            out.append(contentsOf: b[copied..<i])
            if !isNonShp {
                var pict = i
                if isShp, let k = (i..<end).first(where: { b[$0] == 0x7B && starts("\\pict", at: $0 + 1) }) { pict = k }
                let n = pictures.count + 1
                pictures[n] = hexBytes(b[pict..<(isShp ? groupEnd(pict) : end)])
                out.append(contentsOf: Array(" [[rtf-picture-\(n)]] ".utf8))
            }
            copied = end
            i = end
        }
        out.append(contentsOf: b[copied...])
        return (out, pictures)
    }

    /// Takes the document's fonts and colours out of the exported CSS and inline styles. Sizes become relative to
    /// the body text (so the reader's text size applies), and short paragraphs set clearly larger than it become
    /// headings: RTF has no headings of its own, and they give long documents chapters and contents.
    static func clean(_ html: String) -> String {
        // Class rules ("p.p2 {… font: bold 20.0px Times …}") and how often each paragraph class is used.
        var sizes: [String: Double] = [:]
        for m in matches(#"\b([ps]\.[ps]\d+)\s*\{[^}]*?font(?:-size)?\s*:[^;}]*?([\d.]+)px"#, in: html) {
            sizes[String(m[1].dropFirst(2))] = Double(m[2])
        }
        // Uses count paragraphs with text (empty ones are spacing, often in a larger size).
        let visible = { (inner: String) in
            inner.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var uses: [String: Int] = [:]
        for m in matches(#"<p class="(p\d+)">([\s\S]*?)</p>"#, in: html) where !visible(m[2]).isEmpty { uses[m[1], default: 0] += 1 }
        var bodySizeUse: [Double: Int] = [:]
        for (cls, n) in uses { if let size = sizes[cls] { bodySizeUse[size, default: 0] += n } }
        let base = bodySizeUse.max { $0.value < $1.value }?.key ?? 12

        // Headings: paragraph classes at least 1.3× the body size whose paragraphs are all short.
        var headingClasses = Set<String>()
        for (cls, size) in sizes where cls.hasPrefix("p") && size >= base * 1.3 {
            let texts = matches(#"<p class="\#(cls)">([\s\S]*?)</p>"#, in: html).map { visible($0[1]) }.filter { !$0.isEmpty }
            if !texts.isEmpty, texts.allSatisfy({ $0.count < 200 }) { headingClasses.insert(cls) }
        }
        // The heading size used most splits chapters (h1); bigger ones (a title page) too; smaller ones are h2.
        var headingUse: [Double: Int] = [:]
        for cls in headingClasses { headingUse[sizes[cls]!, default: 0] += uses[cls] ?? 0 }
        let chapterSize = headingUse.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key ?? .infinity

        let dropped = #"(?:font-family|color|background-color|-webkit-text-stroke|line-height|min-height)\s*:\s*[^;}"]*;?\s*"#
        let relative: (String) -> String = { css in
            var css = replace(#"font\s*:\s*([^;}"]*)"#, in: css) { m in
                var kept: [String] = []
                if let px = firstNumber(before: "px", in: m[1]) { kept.append(emSize(px, base: base)) }
                if m[1].contains("bold") { kept.append("font-weight: bold") }
                if m[1].contains("italic") { kept.append("font-style: italic") }
                return kept.joined(separator: "; ")
            }
            css = replace(#"font-size\s*:\s*([\d.]+)(?:px|pt)"#, in: css) { m in emSize(Double(m[1]) ?? base, base: base) }
            return replace(dropped, in: css) { _ in "" }
        }
        var out = replace(#"<style[^>]*>[\s\S]*?</style>"#, in: html) { m in relative(m[0]) }
        out = replace(#"\sstyle\s*=\s*"([^"]*)""#, in: out) { m in
            let kept = relative(m[1])
            return kept.trimmingCharacters(in: .whitespaces).isEmpty ? "" : " style=\"\(kept)\""
        }
        for cls in headingClasses {
            let tag = sizes[cls]! >= chapterSize ? "h1" : "h2"
            out = replace(#"<p class="\#(cls)">([\s\S]*?)</p>"#, in: out) { m in
                visible(m[1]).isEmpty ? m[0] : "<\(tag) class=\"\(cls)\">\(m[1])</\(tag)>"
            }
        }
        // Headings in a row (a title page's lines), with only subheadings or blank lines between, start one chapter: the ones after the first become subheadings.
        while true {
            let merged = replace(#"</h1>((?:\s*(?:<p class="p\d+">(?:\s|<br>|&nbsp;)*</p>|<h2[^>]*>[\s\S]*?</h2>))*\s*)<h1 class="(p\d+)">([\s\S]*?)</h1>"#, in: out) { m in
                "</h1>\(m[1])<h2 class=\"\(m[2])\">\(m[3])</h2>"
            }
            if merged == out { break }
            out = merged
        }
        // Class rules apply whatever the element ("p.p2" → ".p2"), so they style the headings too.
        out = replace(#"<style[^>]*>[\s\S]*?</style>"#, in: out) { m in
            replace(#"(^|[\s,}])[ps]\.([ps]\d+)"#, in: m[0]) { r in "\(r[1]).\(r[2])" }
        }
        if !headingClasses.isEmpty {   // headings keep the document's look, not the reader's default heading style
            out = out.replacingOccurrences(of: "</style>", with: "h1, h2 { font-weight: normal; }\n</style>")
        }
        out = replace(#"</?font[^>]*>"#, in: out) { _ in "" }
        if out.range(of: "<meta charset", options: .caseInsensitive) == nil,
           let head = out.range(of: #"<head[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            out.insert(contentsOf: "<meta charset=\"utf-8\"/>", at: head.upperBound)
        }
        return out
    }

    private static func replace(_ pattern: String, in text: String, with transform: ([String]) -> String) -> String {
        KF8Converter.replace(pattern, in: text, with: transform)
    }

    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }

    private static func firstNumber(before unit: String, in text: String) -> Double? {
        matches(#"([\d.]+)\#(unit)"#, in: text).first.flatMap { Double($0[1]) }
    }

    /// A size as a multiple of the body text's, or nothing where it is the body size.
    private static func emSize(_ px: Double, base: Double) -> String {
        let ratio = px / base
        return abs(ratio - 1) < 0.05 ? "" : String(format: "font-size: %.2gem", ratio)
    }

    private static func documentTitle(_ html: String) -> String? {
        guard let r = html.range(of: #"<title>[\s\S]*?</title>"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let t = String(html[r]).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : KF8Converter.unescape(t)
    }

    // MARK: PageSource

    public var pageCount: Int { chapters.count }
    public func pageSize(at index: Int) -> CGSize { CGSize(width: 600, height: 800) }
    public func renderPage(at index: Int, maxPixelSize: Int) throws -> CGImage { throw DocumentError.renderFailed(page: index) }

    public func embeddedText(at index: Int) -> PageText? {
        guard chapters.indices.contains(index) else { return nil }
        textLock.lock()
        defer { textLock.unlock() }
        if let cached = textCache[index] { return cached }
        let text = HTMLText.pageText(fromHTMLFile: chapters[index])
        textCache[index] = text
        return text
    }

    public func chapterURL(at index: Int) -> URL { chapters[min(max(0, index), chapters.count - 1)] }
}
