import Foundation

/// A dependency-free .xlsx writer that produces a spreadsheet with a data table
/// and one embedded line chart. The output is a real OOXML package (a ZIP of XML
/// parts), so it opens in Excel / Numbers with both the data and a live chart.
public enum XLSXExport {

    public struct Column: Sendable {
        public let header: String
        public let values: [Double]
        public init(header: String, values: [Double]) { self.header = header; self.values = values }
    }

    /// Build an xlsx with a data table (a category column plus one column per
    /// series) and a line chart of the column at `chartColumnIndex`.
    public static func build(chartTitle: String,
                             categoryAxis: String,
                             valueAxis: String,
                             categories: [String],
                             columns: [Column],
                             chartColumnIndex: Int) -> Data {
        let n = categories.count
        let cols = columns.isEmpty ? [Column(header: "Value", values: [])] : columns
        let chartIdx = min(max(0, chartColumnIndex), cols.count - 1)
        let valueColLetter = colLetter(2 + chartIdx)   // column A is categories

        let parts: [(String, String)] = [
            ("[Content_Types].xml", contentTypes()),
            ("_rels/.rels", rootRels()),
            ("xl/workbook.xml", workbook()),
            ("xl/_rels/workbook.xml.rels", workbookRels()),
            ("xl/styles.xml", styles()),
            ("xl/worksheets/sheet1.xml", worksheet(categoryHeader: categoryAxis, categories: categories, columns: cols)),
            ("xl/worksheets/_rels/sheet1.xml.rels", sheetRels()),
            ("xl/drawings/drawing1.xml", drawing()),
            ("xl/drawings/_rels/drawing1.xml.rels", drawingRels()),
            ("xl/charts/chart1.xml", chart(chartTitle: chartTitle, categoryAxis: categoryAxis, valueAxis: valueAxis,
                                            categories: categories, column: cols[chartIdx],
                                            valueColLetter: valueColLetter, rowCount: n))
        ]

        var zip = ZipWriter()
        for (name, xml) in parts { zip.add(name, Data(xml.utf8)) }
        return zip.build()
    }

    // MARK: - XML parts

    private static let cNS = "http://schemas.openxmlformats.org/drawingml/2006/chart"
    private static let aNS = "http://schemas.openxmlformats.org/drawingml/2006/main"
    private static let rNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    private static func contentTypes() -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        + "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        + "<Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        + "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>"
        + "<Override PartName=\"/xl/drawings/drawing1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/>"
        + "<Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/>"
        + "</Types>"
    }

    private static func rootRels() -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>"
        + "</Relationships>"
    }

    private static func workbook() -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\(rNS)\">"
        + "<sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/></sheets>"
        + "</workbook>"
    }

    private static func workbookRels() -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/>"
        + "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
        + "</Relationships>"
    }

    private static func styles() -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        + "<fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>"
        + "<fills count=\"1\"><fill><patternFill patternType=\"none\"/></fill></fills>"
        + "<borders count=\"1\"><border/></borders>"
        + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
        + "<cellXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/></cellXfs>"
        + "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>"
        + "</styleSheet>"
    }

    private static func worksheet(categoryHeader: String, categories: [String], columns: [Column]) -> String {
        let n = categories.count
        let lastCol = colLetter(1 + columns.count)
        var rows = "<row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>\(esc(categoryHeader))</t></is></c>"
        for (i, col) in columns.enumerated() {
            rows += "<c r=\"\(colLetter(2 + i))1\" t=\"inlineStr\"><is><t>\(esc(col.header))</t></is></c>"
        }
        rows += "</row>"
        for r in 0..<n {
            let rowNum = r + 2
            rows += "<row r=\"\(rowNum)\"><c r=\"A\(rowNum)\" t=\"inlineStr\"><is><t>\(esc(categories[r]))</t></is></c>"
            for (i, col) in columns.enumerated() {
                let v = r < col.values.count ? col.values[r] : 0
                rows += "<c r=\"\(colLetter(2 + i))\(rowNum)\"><v>\(num(v))</v></c>"
            }
            rows += "</row>"
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
            + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\(rNS)\">"
            + "<dimension ref=\"A1:\(lastCol)\(max(1, n + 1))\"/>"
            + "<sheetData>\(rows)</sheetData>"
            + "<drawing r:id=\"rId1\"/>"
            + "</worksheet>"
    }

    private static func sheetRels() -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing\" Target=\"../drawings/drawing1.xml\"/>"
        + "</Relationships>"
    }

    private static func drawing() -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"\(aNS)\">"
        + "<xdr:twoCellAnchor editAs=\"oneCell\">"
        + "<xdr:from><xdr:col>3</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>1</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>"
        + "<xdr:to><xdr:col>13</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>23</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to>"
        + "<xdr:graphicFrame macro=\"\"><xdr:nvGraphicFramePr><xdr:cNvPr id=\"2\" name=\"Chart 1\"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr>"
        + "<xdr:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/></xdr:xfrm>"
        + "<a:graphic><a:graphicData uri=\"\(cNS)\">"
        + "<c:chart xmlns:c=\"\(cNS)\" xmlns:r=\"\(rNS)\" r:id=\"rId1\"/>"
        + "</a:graphicData></a:graphic></xdr:graphicFrame><xdr:clientData/>"
        + "</xdr:twoCellAnchor></xdr:wsDr>"
    }

    private static func drawingRels() -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/>"
        + "</Relationships>"
    }

    private static func chart(chartTitle: String, categoryAxis: String, valueAxis: String,
                              categories: [String], column: Column, valueColLetter: String, rowCount n: Int) -> String {
        let first = 2, last = max(2, n + 1)
        let catRef = "Data!$A$\(first):$A$\(last)"
        let valRef = "Data!$\(valueColLetter)$\(first):$\(valueColLetter)$\(last)"

        var catCache = "<c:ptCount val=\"\(n)\"/>"
        for (i, c) in categories.enumerated() { catCache += "<c:pt idx=\"\(i)\"><c:v>\(esc(c))</c:v></c:pt>" }
        var valCache = "<c:formatCode>General</c:formatCode><c:ptCount val=\"\(n)\"/>"
        for i in 0..<n { let v = i < column.values.count ? column.values[i] : 0; valCache += "<c:pt idx=\"\(i)\"><c:v>\(num(v))</c:v></c:pt>" }

        func axisTitle(_ text: String) -> String {
            "<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>\(esc(text))</a:t></a:r></a:p></c:rich></c:tx><c:overlay val=\"0\"/></c:title>"
        }

        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
            + "<c:chartSpace xmlns:c=\"\(cNS)\" xmlns:a=\"\(aNS)\" xmlns:r=\"\(rNS)\">"
            + "<c:chart>"
            + "<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>\(esc(chartTitle))</a:t></a:r></a:p></c:rich></c:tx><c:overlay val=\"0\"/></c:title>"
            + "<c:autoTitleDeleted val=\"0\"/>"
            + "<c:plotArea><c:layout/>"
            + "<c:lineChart><c:grouping val=\"standard\"/><c:varyColors val=\"0\"/>"
            + "<c:ser><c:idx val=\"0\"/><c:order val=\"0\"/>"
            + "<c:tx><c:strRef><c:f>Data!$\(valueColLetter)$1</c:f><c:strCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>\(esc(column.header))</c:v></c:pt></c:strCache></c:strRef></c:tx>"
            + "<c:cat><c:strRef><c:f>\(catRef)</c:f><c:strCache>\(catCache)</c:strCache></c:strRef></c:cat>"
            + "<c:val><c:numRef><c:f>\(valRef)</c:f><c:numCache>\(valCache)</c:numCache></c:numRef></c:val>"
            + "<c:smooth val=\"0\"/></c:ser>"
            + "<c:marker val=\"1\"/>"
            + "<c:axId val=\"111111111\"/><c:axId val=\"222222222\"/>"
            + "</c:lineChart>"
            + "<c:catAx><c:axId val=\"111111111\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"b\"/>"
            + axisTitle(categoryAxis) + "<c:crossAx val=\"222222222\"/></c:catAx>"
            + "<c:valAx><c:axId val=\"222222222\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"l\"/>"
            + axisTitle(valueAxis) + "<c:crossAx val=\"111111111\"/></c:valAx>"
            + "</c:plotArea>"
            + "<c:legend><c:legendPos val=\"b\"/><c:overlay val=\"0\"/></c:legend>"
            + "<c:plotVisOnly val=\"1\"/><c:dispBlanksAs val=\"gap\"/>"
            + "</c:chart></c:chartSpace>"
    }

    // MARK: - Helpers

    private static func colLetter(_ index: Int) -> String {
        var n = index, s = ""
        while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + UInt8(r))) + s; n = (n - 1) / 26 }
        return s.isEmpty ? "A" : s
    }

    private static func num(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        if v == v.rounded() { return String(Int(v)) }
        return String(format: "%.4f", v)
    }

    private static func esc(_ s: String) -> String {
        var r = s
        r = r.replacingOccurrences(of: "&", with: "&amp;")
        r = r.replacingOccurrences(of: "<", with: "&lt;")
        r = r.replacingOccurrences(of: ">", with: "&gt;")
        r = r.replacingOccurrences(of: "\"", with: "&quot;")
        r = r.replacingOccurrences(of: "'", with: "&apos;")
        return r
    }
}

/// Minimal ZIP writer (STORED entries) used to assemble the xlsx package.
private struct ZipWriter {
    private struct Entry { let name: [UInt8]; let size: Int; let crc: UInt32; let offset: Int }
    private var entries: [Entry] = []
    private var buffer: [UInt8] = []

    mutating func add(_ name: String, _ data: Data) {
        let nameBytes = [UInt8](name.utf8)
        let dataBytes = [UInt8](data)
        let crc = ZipWriter.crc32(dataBytes)
        let offset = buffer.count
        appendU32(0x04034b50)
        appendU16(20); appendU16(0); appendU16(0)      // version, flags, method(stored)
        appendU16(0); appendU16(0x5221)                // mod time, mod date
        appendU32(crc)
        appendU32(UInt32(dataBytes.count)); appendU32(UInt32(dataBytes.count))
        appendU16(UInt16(nameBytes.count)); appendU16(0)
        buffer.append(contentsOf: nameBytes)
        buffer.append(contentsOf: dataBytes)
        entries.append(Entry(name: nameBytes, size: dataBytes.count, crc: crc, offset: offset))
    }

    mutating func build() -> Data {
        let cdStart = buffer.count
        for e in entries {
            appendU32(0x02014b50)
            appendU16(20); appendU16(20); appendU16(0); appendU16(0)  // made by, needed, flags, method
            appendU16(0); appendU16(0x5221)
            appendU32(e.crc)
            appendU32(UInt32(e.size)); appendU32(UInt32(e.size))
            appendU16(UInt16(e.name.count)); appendU16(0); appendU16(0) // name, extra, comment
            appendU16(0); appendU16(0); appendU32(0)                    // disk, internal, external
            appendU32(UInt32(e.offset))
            buffer.append(contentsOf: e.name)
        }
        let cdSize = buffer.count - cdStart
        appendU32(0x06054b50)
        appendU16(0); appendU16(0)
        appendU16(UInt16(entries.count)); appendU16(UInt16(entries.count))
        appendU32(UInt32(cdSize)); appendU32(UInt32(cdStart))
        appendU16(0)
        return Data(buffer)
    }

    private mutating func appendU16(_ v: UInt16) {
        buffer.append(UInt8(v & 0xff)); buffer.append(UInt8((v >> 8) & 0xff))
    }

    private mutating func appendU32(_ v: UInt32) {
        buffer.append(UInt8(v & 0xff)); buffer.append(UInt8((v >> 8) & 0xff))
        buffer.append(UInt8((v >> 16) & 0xff)); buffer.append(UInt8((v >> 24) & 0xff))
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for b in bytes {
            crc ^= UInt32(b)
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : (crc >> 1) }
        }
        return crc ^ 0xffffffff
    }
}
