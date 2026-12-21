import UIKit
import zlib

/// オフラインの見本専用。実際のファイルは Field の共通書き出し API が作る。
/// 端末だけの見本でも、列を動かしたり日報を提出したりした結果をそのまま確認できる。
enum DemoDashboardFile {
    private struct Document: Decodable {
        struct Section: Decodable {
            struct Row: Decodable {
                struct Cell: Decodable {
                    let text: String?
                    let value: Int?
                    let bp: Int?
                    let kind: String

                    var display: String {
                        if let text { return text }
                        if let bp { return kind == "points" ? InsightFormat.points(bp) : InsightFormat.rate(bp) }
                        return value.map(InsightFormat.count) ?? "未入力"
                    }
                }
                let cells: [Cell]
            }
            let title: String
            let when: String
            let lines: [String]
            let columns: [String]
            let rows: [Row]
        }
        let format: String
        let title: String
        let subtitle: String
        let sections: [Section]
    }

    static func answer(_ data: Data) throws -> Data {
        let document = try JSONDecoder().decode(Document.self, from: data)
        var rows: [[String]] = [[document.title + "（見本）"], [document.subtitle], []]
        var numbers: [Int: [Int: Int]] = [:]
        for section in document.sections {
            rows.append([section.title + "　" + section.when])
            rows += section.lines.map { [$0] }
            if !section.columns.isEmpty { rows.append(section.columns) }
            for row in section.rows {
                for (column, cell) in row.cells.enumerated() {
                    if let amount = cell.value { numbers[rows.count, default: [:]][column] = amount }
                }
                rows.append(row.cells.map(\.display))
            }
            rows.append([])
        }
        if document.format == "xlsx" { return workbook(rows, numbers: numbers) }
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            var y: CGFloat = 36
            for (index, row) in rows.enumerated() {
                if row.isEmpty { y += 12; continue }
                let width = 544 / CGFloat(row.count)
                let font = index == 0 ? UIFont.boldSystemFont(ofSize: 20) :
                    UIFont.systemFont(ofSize: min(13, max(8, width / 8)))
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
                let size = CGSize(width: width - 4, height: .greatestFiniteMagnitude)
                let lines = row.map {
                    ($0 as NSString).boundingRect(with: size, options: .usesLineFragmentOrigin, attributes: attributes, context: nil).height
                }
                let height = ceil(lines.max() ?? 0) + 14
                if y + height > page.maxY - 36 { context.beginPage(); y = 36 }
                for (column, text) in row.enumerated() {
                    let box = CGRect(x: 34 + width * CGFloat(column), y: y + 7, width: width - 4, height: height)
                    (text as NSString).draw(in: box, withAttributes: attributes)
                }
                y += height
                if row.count > 1 {
                    UIColor.lightGray.setFill()
                    context.fill(CGRect(x: 34, y: y, width: 544, height: 0.5))
                }
            }
        }
    }

    /// 見本用の 1 シート。手入力の見出しは数式として解釈させず文字列にする。
    private static func workbook(_ rows: [[String]], numbers: [Int: [Int: Int]]) -> Data {
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let rels = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        func relationship(_ kind: String, _ path: String) -> String {
            """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId1" Type="\(rels)/\(kind)" Target="\(path)"/></Relationships>
            """
        }
        let contents = rows.enumerated().map { index, row in
            let cells = row.enumerated().map { column, value in
                if let amount = numbers[index]?[column] { return #"<c t="n"><v>\#(amount)</v></c>"# }
                let text = value.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                return #"<c t="inlineStr"><is><t>\#(text)</t></is></c>"#
            }
            return "<row>" + cells.joined() + "</row>"
        }.joined()
        return archive([
            ("[Content_Types].xml", """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
            <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
            </Types>
            """),
            ("_rels/.rels", relationship("officeDocument", "xl/workbook.xml")),
            ("xl/workbook.xml", """
            <workbook xmlns="\(main)" xmlns:r="\(rels)"><sheets><sheet name="ダッシュボード" sheetId="1" r:id="rId1"/></sheets></workbook>
            """),
            ("xl/_rels/workbook.xml.rels", relationship("worksheet", "worksheets/sheet1.xml")),
            ("xl/worksheets/sheet1.xml", """
            <worksheet xmlns="\(main)"><cols><col min="1" max="40" width="19" customWidth="1"/></cols>
            <sheetData>\(contents)</sheetData></worksheet>
            """),
        ])
    }

    /// 見本ファイルの固定 5 パートを、圧縮なしの ZIP にまとめる。
    private static func archive(_ files: [(String, String)]) -> Data {
        func bytes<T: FixedWidthInteger>(_ number: T) -> Data {
            withUnsafeBytes(of: number.littleEndian) { Data($0) }
        }
        var body = Data()
        var directory = Data()
        for (name, xml) in files {
            let data = Data(xml.utf8)
            let offset = UInt32(body.count)
            let checksum = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(data.count)) }
            let size = bytes(UInt32(data.count))
            var fields = Data([20, 0, 0, 0, 0, 0, 0, 0, 33, 0])
            fields += bytes(UInt32(checksum)) + size + size
            fields += bytes(UInt16(name.utf8.count)) + Data(count: 2)
            body += Data([80, 75, 3, 4]) + fields + Data(name.utf8) + data
            directory += Data([80, 75, 1, 2, 20, 0]) + fields + Data(count: 10)
            directory += bytes(offset) + Data(name.utf8)
        }
        let count = bytes(UInt16(files.count))
        var end = Data([80, 75, 5, 6, 0, 0, 0, 0])
        end += count + count + bytes(UInt32(directory.count)) + bytes(UInt32(body.count)) + Data(count: 2)
        return body + directory + end
    }
}
