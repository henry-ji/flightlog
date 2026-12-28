import Foundation

/// Offline, single-sheet OOXML export. All user text is stored as inline strings, never formulas.
enum Excel {
    private static let columns = "日期 航班号 实际承运航司 出发时间 到达时间 出发机场 到达机场 经停机场 机型 注册号 舱位 子舱位代码 座位号 票价 备注".components(separatedBy: " ").map { L($0) }

    static func row(_ f: Flight) -> [String] {
        func time(_ raw: String) -> String {
            let digits = raw.replacingOccurrences(of: ":", with: "")
            return digits.count == 3 ? "0" + digits : String(digits.prefix(4))
        }
        let airline = (f.operatingAirline ?? "").or(f.airline).compactCode
        return [f.date.replacingOccurrences(of: "-", with: ""), f.num.compactCode,
                airline.matches("^[A-Z0-9]{2}$") ? airline : "",
                time(f.depTime.or(f.depTimeAct)), time(f.arrTime.or(f.arrTimeAct)),
                f.dep.compactCode, f.arr.compactCode, f.stopover?.compactCode ?? "",
                Aircraft(f.aircraft).code, f.reg.compactCode, L(f.cabin == "商务舱" ? "公务舱" : f.cabin),
                f.bookingClass?.compactCode ?? "", f.seat.compactCode, f.price.map { String($0) } ?? "", f.note]
    }

    private static func escaped(_ text: String) throws -> String {
        guard text.utf16.count <= 32767 else { throw FlightError(L("单元格内容超过 Excel 字数限制")) }
        return text.replacingOccurrences(of: #"[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "_x([0-9a-fA-F]{4})_", with: "_x005F_x$1_", options: .regularExpression)
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func workbook(_ flights: [Flight]) throws -> Data {
        guard !flights.isEmpty, flights.count < 1_048_576 else { throw FlightError(L("请检查需要导出的航段数量")) }
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        func link(_ kind: String, _ target: String) -> String {
            "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/\(kind)\" Target=\"\(target)\"/></Relationships>"
        }
        var rows = ""
        for i in 0...flights.count {
            let values = i == 0 ? columns : row(flights[i - 1])
            rows += "<row r=\"\(i + 1)\">"
            for (column, value) in values.enumerated() where !value.isEmpty {
                let ref = "\(UnicodeScalar(65 + column)!)\(i + 1)"
                if column == 13 && i > 0 {
                    rows += "<c r=\"\(ref)\"><v>\(value)</v></c>"
                } else {
                    rows += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(try escaped(value))</t></is></c>"
                }
            }
            rows += "</row>"
        }
        let types = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        </Types>
        """
        let workbook = """
        <workbook xmlns="\(main)" xmlns:r="\(rel)"><sheets><sheet name="\(L("我的行程"))" sheetId="1" r:id="rId1"/></sheets></workbook>
        """
        let sheet = """
        <worksheet xmlns="\(main)"><dimension ref="A1:O\(flights.count + 1)"/>
        <cols><col min="1" max="14" width="18" customWidth="1"/><col min="15" max="15" width="45" customWidth="1"/></cols>
        <sheetData>\(rows)</sheetData></worksheet>
        """
        return try zip([("[Content_Types].xml", types), ("_rels/.rels", link("officeDocument", "xl/workbook.xml")),
                        ("xl/workbook.xml", workbook), ("xl/_rels/workbook.xml.rels", link("worksheet", "worksheets/sheet1.xml")),
                        ("xl/worksheets/sheet1.xml", sheet)])
    }

    // ZIP STORE, ASCII filenames. The five parts are generated locally and have known sizes.
    private static func zip(_ entries: [(String, String)]) throws -> Data {
        var archive = Data(), directory = Data()
        for (path, content) in entries {
            let name = Data(path.utf8), data = Data(content.utf8)
            guard data.count + archive.count < Int(UInt32.max) else { throw FlightError(L("Excel 文件过大")) }
            var crc = UInt32.max
            for byte in data {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb88320 : 0) }
            }
            var common = Data()
            common.words([20, 0, 0, 0, 33])
            common.dwords([~crc, UInt32(data.count), UInt32(data.count)])
            common.words([UInt16(name.count), 0])
            directory.dwords([0x02014b50])
            directory.words([20])
            directory.append(common)
            directory.words([0, 0, 0, 0, 0])
            directory.dwords([UInt32(archive.count)])
            directory.append(name)
            archive.dwords([0x04034b50])
            archive.append(common)
            archive.append(name)
            archive.append(data)
        }
        let offset = UInt32(archive.count)
        archive.append(directory)
        archive.dwords([0x06054b50])
        archive.words([0, 0, UInt16(entries.count), UInt16(entries.count)])
        archive.dwords([UInt32(directory.count), offset])
        archive.words([0])
        return archive
    }
}

private extension Data {
    mutating func words(_ values: [UInt16]) {
        for var value in values.map(\.littleEndian) { Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) } }
    }

    mutating func dwords(_ values: [UInt32]) {
        for var value in values.map(\.littleEndian) { Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) } }
    }
}
