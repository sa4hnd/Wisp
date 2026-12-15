import Foundation
import zlib

/// Small, self-contained WordprocessingML document. Model output only ever
/// becomes escaped text, never raw XML, macros, relationships or archive paths.
enum WordDocument {
    static func render(_ text: String) -> Data {
        var body = ""
        var table = false
        var code = false
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !code && line.hasPrefix("|") {
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|")
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue }
                let header = !table
                if header {
                    let borders = ["top","left","bottom","right","insideH","insideV"].map {
                        "<w:\($0) w:val=\"single\" w:sz=\"4\" w:color=\"CFD6E0\"/>"
                    }.joined()
                    body += "<w:tbl><w:tblPr><w:tblW w:w=\"5000\" w:type=\"pct\"/><w:tblBorders>\(borders)</w:tblBorders></w:tblPr>"
                    body += "<w:tblGrid>" + String(repeating: "<w:gridCol/>", count: cells.count) + "</w:tblGrid>"
                    table = true
                }
                body += "<w:tr>"
                for cell in cells {
                    body += "<w:tc>" + (header ? "<w:tcPr><w:shd w:fill=\"EEF1FA\"/></w:tcPr>" : "")
                    body += paragraph(cell.trimmingCharacters(in: .whitespaces), bold: header) + "</w:tc>"
                }
                body += "</w:tr>"
                continue
            }
            if table { body += "</w:tbl>"; table = false }
            if line.hasPrefix("```") { code.toggle(); continue }
            if code { body += paragraph(raw, code: true); continue }
            guard !line.isEmpty else { continue }
            let level = line.prefix(while: { $0 == "#" }).count
            if level > 0, line.dropFirst(level).first == " " {
                body += paragraph(String(line.dropFirst(level + 1)), heading: min(3, level))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                body += paragraph("•  " + line.dropFirst(2))
            } else {
                body += paragraph(line)
            }
        }
        if table { body += "</w:tbl>" }
        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>\(body)
        <w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/></w:sectPr></w:body></w:document>
        """
        let types = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """
        let rels = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """
        return archive([("[Content_Types].xml", types), ("_rels/.rels", rels), ("word/document.xml", document)])
    }

    private static func paragraph(_ text: String, heading: Int = 0, bold: Bool = false, code: Bool = false) -> String {
        let size = code ? 19 : [22, 40, 30, 25][heading]
        let font = code ? "Courier New" : "Calibri"
        let keep = heading > 0 ? "<w:keepNext/>" : ""
        var xml = "<w:p><w:pPr>\(keep)<w:spacing w:before=\"\(heading > 0 ? 240 : 0)\" w:after=\"\(code ? 0 : 120)\" w:line=\"300\" w:lineRule=\"auto\"/></w:pPr>"
        let parts = code ? [text] : text.components(separatedBy: "**")
        for (i, part) in parts.enumerated() where !part.isEmpty {
            let escaped = String(part.unicodeScalars.filter { ($0.value >= 32 || $0.value == 9) && $0.value != 65534 && $0.value != 65535 })
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            let weight = bold || heading > 0 || i % 2 == 1 ? "<w:b/>" : ""
            xml += "<w:r><w:rPr><w:rFonts w:ascii=\"\(font)\" w:hAnsi=\"\(font)\"/>\(weight)<w:color w:val=\"\(heading > 0 ? "283960" : "202632")\"/><w:sz w:val=\"\(size)\"/></w:rPr><w:t xml:space=\"preserve\">\(escaped)</w:t></w:r>"
        }
        return xml + "</w:p>"
    }

    /// OPC packages support uncompressed ZIP members. Only three fixed entries.
    private static func archive(_ files: [(String, String)]) -> Data {
        var output = Data(), directory = Data()
        for (path, xml) in files {
            let data = Data(xml.utf8)
            let checksum = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(data.count)) }
            var header = Data()
            header.words(20, 0, 0, 0, 33)
            header.dwords(Int(checksum), data.count, data.count)
            header.words(path.utf8.count, 0)
            directory.dwords(0x02014b50)
            directory.words(20)
            directory.append(header)
            directory.words(0, 0, 0)
            directory.dwords(0, output.count)
            directory.append(contentsOf: path.utf8)
            output.dwords(0x04034b50)
            output.append(header)
            output.append(contentsOf: path.utf8)
            output.append(data)
        }
        let offset = output.count
        output.append(directory)
        output.dwords(0x06054b50)
        output.words(0, 0, files.count, files.count)
        output.dwords(directory.count, offset)
        output.words(0)
        return output
    }
}

private extension Data {
    mutating func words(_ values: Int...) {
        for value in values { Swift.withUnsafeBytes(of: UInt16(value).littleEndian) { append(contentsOf: $0) } }
    }
    mutating func dwords(_ values: Int...) {
        for value in values { Swift.withUnsafeBytes(of: UInt32(value).littleEndian) { append(contentsOf: $0) } }
    }
}
