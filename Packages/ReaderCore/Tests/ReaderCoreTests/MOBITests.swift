import Foundation
import Testing
@testable import ReaderCore

private func fixtureCopy(_ name: String, _ ext: String) throws -> URL {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures")
        ?? Bundle.module.url(forResource: name, withExtension: ext))
    let copy = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ext)")
    try FileManager.default.copyItem(at: url, to: copy)
    return copy
}

/// sample.mobi is calibre's old-style (MOBI 6) conversion of sample.fb2: page breaks between chapters,
/// filepos links, recindex images, an NCX.
@Test func mobi6SplitsAtPageBreaksAndResolvesLinks() throws {
    let book = try #require(try DocumentOpener.open(try fixtureCopy("sample", "mobi")) as? AZW3Source)
    print("MOBI title=\(book.title ?? "-") chapters=\(book.chapterTitles) outline=\(book.outline.map(\.title))")
    #expect(book.title == "Тепло и порядок")
    #expect(book.pageCount >= 2)
    let all = (0..<book.pageCount).map { (try? String(contentsOf: book.chapterURL(at: $0), encoding: .utf8)) ?? "" }.joined()
    #expect(!all.contains("filepos=") && !all.contains("recindex") && !all.contains("mbp:"))
    #expect(all.range(of: #"href="(part\d{4}\.html)?#filepos\d+""#, options: .regularExpression) != nil)   // links kept
    #expect(all.contains("src=\"img/"))
    #expect(book.outline.contains { $0.title.contains("Глава первая") })
    let text = (0..<book.pageCount).compactMap { book.embeddedText(at: $0)?.plainText }.joined(separator: " ")
    #expect(text.contains("Больцман") && text.contains("Энтропия не убывает"))
    #expect((try? book.renderPage(at: 0, maxPixelSize: 64)) != nil)        // cover
}

/// A HUFF table where every code is 8 bits and terminal: byte c selects phrase 255 - c. Phrase 0 (byte 0xFF)
/// is itself compressed and expands to phrases 1 and 2.
@Test func huffCDICDecodesPhrasesIncludingNestedOnes() throws {
    func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    var huff = Array("HUFF".utf8) + [0, 0, 0, 0x18] + be32(24) + be32(24 + 1024) + be32(0) + be32(0)
    for _ in 0..<256 { huff += be32(255 << 8 | 0x80 | 8) }
    huff += [UInt8](repeating: 0, count: 64 * 4)
    let phrases: [([UInt8], Bool)] = [([0xFE, 0xFD], false), (Array("Heat ".utf8), true), (Array("flows".utf8), true)]
    var offsets: [Int] = [], blob: [UInt8] = []
    for (bytes, literal) in phrases {
        offsets.append(phrases.count * 2 + blob.count)
        blob += be16(bytes.count | (literal ? 0x8000 : 0)) + bytes
    }
    let cdic = Array("CDIC".utf8) + [0, 0, 0, 0x10] + be32(UInt32(phrases.count)) + be32(8) + offsets.flatMap(be16) + blob
    let reader = try #require(HuffCDIC([huff, cdic]))
    #expect(String(decoding: try reader.unpack([0xFE, 0xFD, 0xFF]), as: UTF8.self) == "Heat flowsHeat flows")
}

@Test func rtfBecomesAReflowableBookWithoutItsFontsAndColours() throws {
    let book = try #require(try DocumentOpener.open(try fixtureCopy("sample", "rtf")) as? RTFSource)
    // The larger short paragraphs are the chapter headings: one chapter each, listed in the contents.
    #expect(book.pageCount == 2)
    #expect(book.outline.map(\.title) == ["Chapter One", "Chapter Two"])
    let html = try String(contentsOf: book.chapterURL(at: 0), encoding: .utf8)
    print("RTF chapter 1:\n\(html)")
    #expect(html.contains("<meta charset=\"utf-8\"/>"))
    #expect(!html.contains("Times") && !html.contains("color:") && !html.contains("px '"))   // no fonts or colours
    #expect(html.contains("font-size: 1.5em"))                               // heading size relative to the text
    #expect(html.contains("<b>") && html.contains("<i>"))                    // emphasis kept
    #expect(html.contains("<img src=\"img/1.png\""))                         // the picture (not Word's fallback copy)
    #expect(!html.contains("img/2") && !html.contains("rtf-picture"))
    #expect(FileManager.default.fileExists(atPath: book.contentRoot.appending(path: "img/1.png").path))
    let text = try #require(book.embeddedText(at: 0)?.plainText)
    #expect(text.contains("Chapter One") && text.contains("Heat flows from hot to cold.") && text.contains("Энтропия grows."))
    #expect(BookFormat.sniffExtension(try fixtureCopy("sample", "rtf")) == "rtf")
}

/// Manual probe: BOOK_PROBE=/path/book.mobi (or .rtf) swift test --filter probeRealBook
@Test(.enabled(if: ProcessInfo.processInfo.environment["BOOK_PROBE"] != nil))
func probeRealBook() throws {
    let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOOK_PROBE"]!)
    let start = Date()
    let book = try #require(try DocumentOpener.open(url) as? any ReflowableSource)
    print("PROBE parts=\(book.pageCount) time=\(String(format: "%.2f", Date().timeIntervalSince(start)))s")
    print("PROBE titles: \(book.chapterTitles.prefix(12).joined(separator: " | "))")
    print("PROBE outline: \(book.outline.count) top-level: \(book.outline.prefix(6).map(\.title))")
    let all = (0..<book.pageCount).map { (try? String(contentsOf: book.chapterURL(at: $0), encoding: .utf8)) ?? "" }.joined()
    print("PROBE imgs=\(all.components(separatedBy: "<img").count - 1) links=\(all.components(separatedBy: "#filepos").count - 1) dead=\(all.components(separatedBy: "href=\"#\"").count - 1)")
    print("PROBE text: \(book.embeddedText(at: min(3, book.pageCount - 1))?.plainText.prefix(300) ?? "")")
    print("PROBE cover: \((try? book.renderPage(at: 0, maxPixelSize: 64)) != nil)")
}
