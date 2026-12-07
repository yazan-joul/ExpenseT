import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A sheet as a dense grid of optional string cell values (numbers keep their raw text form).
public struct Sheet: Sendable {
    public let name: String
    public let rows: [[String?]]

    public func cell(_ row: Int, _ col: Int) -> String? {
        guard row >= 0, row < rows.count, col >= 0, col < rows[row].count else { return nil }
        return rows[row][col]
    }
}

public enum XLSXReader {
    public static func isXLSX(_ data: Data) -> Bool {
        data.count > 4 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B
    }

    public static func read(_ data: Data) throws -> [Sheet] {
        let zip = try ZipArchive(data: data)
        let shared: [String] = zip.contains("xl/sharedStrings.xml")
            ? SharedStringsParser.parse(try zip.read("xl/sharedStrings.xml")) : []

        // Workbook → sheet names and relationship ids, rels → file targets.
        let workbook = WorkbookParser.parse(try zip.read("xl/workbook.xml"))
        let rels = zip.contains("xl/_rels/workbook.xml.rels")
            ? RelsParser.parse(try zip.read("xl/_rels/workbook.xml.rels")) : [:]

        var sheets: [Sheet] = []
        for (index, s) in workbook.enumerated() {
            var path: String
            if let target = rels[s.rid] {
                if target.hasPrefix("/") { path = String(target.dropFirst()) }
                else { path = "xl/" + target }
            } else {
                path = "xl/worksheets/sheet\(index + 1).xml"
            }
            path = path.replacingOccurrences(of: "xl/./", with: "xl/")
            guard zip.contains(path) else { continue }
            let rows = SheetParser.parse(try zip.read(path), shared: shared)
            sheets.append(Sheet(name: s.name, rows: rows))
        }
        return sheets
    }

    /// "A" → 0, "AB" → 27
    static func columnIndex(fromRef ref: String) -> Int? {
        var n = 0
        var seen = false
        for ch in ref.unicodeScalars {
            if ch.value >= 65 && ch.value <= 90 {
                n = n * 26 + Int(ch.value - 64)
                seen = true
            } else if ch.value >= 97 && ch.value <= 122 {
                n = n * 26 + Int(ch.value - 96)
                seen = true
            } else { break }
        }
        return seen ? n - 1 : nil
    }
}

// MARK: - XML parsers

/// Some exporters write prefixed elements (`x:sheet`); match on the local name.
private func localName(_ n: String) -> String {
    if let i = n.lastIndex(of: ":") { return String(n[n.index(after: i)...]) }
    return n
}

private final class SharedStringsParser: NSObject, XMLParserDelegate {
    var strings: [String] = []
    var current = ""
    var inSI = false
    var inT = false
    var inPhonetic = false

    static func parse(_ data: Data) -> [String] {
        let d = SharedStringsParser()
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        return d.strings
    }

    func parser(_ parser: XMLParser, didStartElement rawName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = localName(rawName)
        switch name {
        case "si": inSI = true; current = ""
        case "t": inT = true
        case "rPh": inPhonetic = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement rawName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = localName(rawName)
        switch name {
        case "si": strings.append(current); inSI = false
        case "t": inT = false
        case "rPh": inPhonetic = false
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSI && inT && !inPhonetic { current += string }
    }
}

private final class WorkbookParser: NSObject, XMLParserDelegate {
    struct S { let name: String; let rid: String }
    var sheets: [S] = []

    static func parse(_ data: Data) -> [S] {
        let d = WorkbookParser()
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        return d.sheets
    }

    func parser(_ parser: XMLParser, didStartElement rawName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = localName(rawName)
        if name == "sheet" {
            let rid = attributes["r:id"] ?? attributes.first(where: { $0.key.hasSuffix(":id") })?.value ?? ""
            sheets.append(S(name: attributes["name"] ?? "Sheet", rid: rid))
        }
    }
}

private final class RelsParser: NSObject, XMLParserDelegate {
    var map: [String: String] = [:]

    static func parse(_ data: Data) -> [String: String] {
        let d = RelsParser()
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        return d.map
    }

    func parser(_ parser: XMLParser, didStartElement rawName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = localName(rawName)
        if name == "Relationship", let id = attributes["Id"], let t = attributes["Target"] {
            map[id] = t
        }
    }
}

private final class SheetParser: NSObject, XMLParserDelegate {
    let shared: [String]
    var rows: [[String?]] = []
    var currentRow: [Int: String] = [:]
    var currentRowIndex = 0
    var cellCol = 0
    var cellType = ""
    var text = ""
    var inValue = false
    var inInlineT = false
    var nextCol = 0

    init(shared: [String]) { self.shared = shared }

    static func parse(_ data: Data, shared: [String]) -> [[String?]] {
        let d = SheetParser(shared: shared)
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        return d.rows
    }

    func parser(_ parser: XMLParser, didStartElement rawName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = localName(rawName)
        switch name {
        case "row":
            currentRow = [:]
            nextCol = 0
            if let r = attributes["r"], let n = Int(r) { currentRowIndex = n - 1 } else { currentRowIndex = rows.count }
        case "c":
            if let r = attributes["r"], let c = XLSXReader.columnIndex(fromRef: r) { cellCol = c } else { cellCol = nextCol }
            nextCol = cellCol + 1
            cellType = attributes["t"] ?? ""
            text = ""
        case "v":
            inValue = true
        case "t":
            if cellType == "inlineStr" { inInlineT = true }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue || inInlineT { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement rawName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = localName(rawName)
        switch name {
        case "v": inValue = false
        case "t": inInlineT = false
        case "c":
            var value: String? = text
            if cellType == "s", let idx = Int(text.trimmingCharacters(in: .whitespaces)), idx < shared.count {
                value = shared[idx]
            }
            if let v = value, !v.isEmpty { currentRow[cellCol] = v }
        case "row":
            while rows.count < currentRowIndex { rows.append([]) }
            let width = (currentRow.keys.max() ?? -1) + 1
            var arr = [String?](repeating: nil, count: width)
            for (k, v) in currentRow { arr[k] = v }
            if rows.count == currentRowIndex { rows.append(arr) } else if currentRowIndex < rows.count { rows[currentRowIndex] = arr }
        default: break
        }
    }
}
