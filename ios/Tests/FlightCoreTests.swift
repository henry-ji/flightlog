import XCTest
@testable import FlightCore

final class FlightCoreTests: XCTestCase {
    var catalog: Catalog!
    var folder: URL!

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url.appendingPathComponent("FlightLog/Catalog.json")))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    func sample() -> Flight {
        var f = Flight()
        f.num = "CA1111"
        f.airline = "CA"
        f.dep = "PEK"
        f.arr = "SHA"
        f.date = "2025-03-13"
        f.depTime = "23:50"
        f.arrTime = "01:55"
        f.depTimeAct = "00:05"
        f.arrTimeAct = "02:15"
        f.calculate(in: catalog)
        return f
    }

    func testOvernight() throws {
        let f = sample()
        XCTAssertEqual(f.durationMin, 125)
        XCTAssertEqual(f.depDelayMin, 15)
        XCTAssertEqual(f.arrDelayMin, 20)
        XCTAssertEqual(f.actualDurationMin, 130)
        XCTAssertEqual(f.timetable(in: catalog).offset, 1)
        XCTAssertTrue(1000...1200 ~= f.distanceKm)
        try f.validate(in: catalog)
        XCTAssertEqual(AirportZone.hours(5.75).label(on: Date()), "UTC+5:45")
        XCTAssertNil(Clock.date("2025-02-29"))
    }

    func testDateLineAndDST() {
        var f = sample()
        f.dep = "LAX"
        f.arr = "SYD"
        f.depTime = "22:30"
        f.arrTime = "08:30"
        f.date = "2025-01-30"
        f.calculate(in: catalog)
        XCTAssertEqual(f.timetable(in: catalog).offset, 2)
        XCTAssertEqual(f.durationMin, 15 * 60)
        f.dep = "JFK"
        f.arr = "LAX"
        f.depTime = "23:45"
        f.arrTime = "03:45"
        f.date = "2025-03-08"
        f.calculate(in: catalog)
        XCTAssertEqual(f.durationMin, 6 * 60)
        f.dep = "SYD"
        f.arr = "LAX"
        f.depTime = "01:00"
        f.arrTime = "20:00"
        f.date = "2025-01-29"
        XCTAssertEqual(f.timetable(in: catalog).offset, -1)
    }

    func testImportExportAndValidation() throws {
        var original = FlightBook()
        original.put(sample())
        original.airlineColors["CA"] = "#ef3355"
        let raw = try original.exported()
        let copy = try FlightBook().importing(raw)
        XCTAssertEqual(copy, original)
        let pasted = try original.importing(Data(#"[{"num":"MU6111","dep":"SHA","arr":"PEK","date":"2026-03-09"}]"#.utf8))
        XCTAssertEqual(pasted.airlineColors, original.airlineColors)
        XCTAssertEqual(pasted.flights.first?.airline, "MU")
        let next = original.replacing(with: pasted)
        XCTAssertNotNil(next.deleted[original.flights[0].id])
        XCTAssertThrowsError(try original.importing(Data(#"[{"date":"2026-01-01"}]"#.utf8)))
        XCTAssertThrowsError(try original.importing(Data("[]".utf8)))
        XCTAssertThrowsError(try original.importing(JSONEncoder().encode(original.flights + original.flights)))
        XCTAssertFalse(String(decoding: raw, as: UTF8.self).contains("token"))
    }

    func testFallbackOnlyForMissingFiles() throws {
        let disk = FlightDisk(folder: folder)
        XCTAssertEqual(try disk.read("flightlog.json", default: FlightBook()), FlightBook())
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("flightlog.json"), withIntermediateDirectories: false)
        XCTAssertThrowsError(try disk.read("flightlog.json", default: FlightBook()))
    }

    func testDiskRotationAndCorruption() throws {
        let disk = FlightDisk(folder: folder)
        var book = FlightBook()
        book.put(sample())
        for i in 0...43 {
            book.flights[0].note = "\(i)"
            try disk.write(book, to: "flightlog.json")
        }
        XCTAssertEqual(disk.snapshots().count, 40)
        XCTAssertEqual(try disk.read("flightlog.json", default: FlightBook()), book)
        let file = folder.appendingPathComponent("flightlog.json")
        try Data("corrupt".utf8).write(to: file)
        XCTAssertThrowsError(try disk.read("flightlog.json", default: FlightBook()))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "corrupt")
    }

    func testMergeTombstonesAndTies() {
        var a = FlightBook(), b = FlightBook()
        let f = sample(), now = Date(timeIntervalSince1970: 1700000000)
        let before = Clock.stamp(now.addingTimeInterval(-60)), after = Clock.stamp(now)
        a.put(f, at: before)
        b.remove(f.id, at: after)
        b.airlineColors2["CA"] = "#44dddd"
        b.deleted["stale"] = Clock.stamp(now.addingTimeInterval(-181 * 86400))
        let merged = a.merged(with: b, now: now)
        XCTAssertTrue(merged.flights.isEmpty)
        XCTAssertEqual(merged.airlineColors2, b.airlineColors2)
        XCTAssertNil(merged.deleted["stale"])
        a.put(f, at: Clock.stamp(now.addingTimeInterval(20)))
        XCTAssertEqual(a.merged(with: b, now: now).flights.count, 1)
        a.fieldTs["airlineColors2"] = after
        XCTAssertTrue(a.merged(with: b, now: now).airlineColors2.isEmpty)
        XCTAssertEqual(Clock.stamp(Date(timeIntervalSince1970: 0)), "1970-01-01T00:00:00.000Z")
    }

    func testStatsAndFilter() {
        let a = sample()
        var b = sample()
        b.num = "MU6101"
        b.airline = "MU"
        b.arrDelayMin = -2
        b.dep = a.arr
        b.arr = a.dep
        b.date = "2026-01-01"
        let stats = Insights([a,b], in: catalog)
        XCTAssertEqual(stats.domestic, 2)
        XCTAssertEqual(stats.routes.count, 1)
        XCTAssertEqual(stats.onTime, 1)
        XCTAssertEqual(stats.airports.count, 2)
        XCTAssertEqual(stats.meanDelay, 9)
        XCTAssertEqual(FlightQuery(search: "北京 MU", year: "2026").results([b,a], in: catalog), [b])
        XCTAssertNil(Insights([], in: catalog).punctuality)
    }

    func testWorkbook() throws {
        var f = sample()
        f.aircraft = "Boeing 777-300ER"
        f.depTime = "00:08"
        f.note = "=1+2 <&> _x000A_"
        f.price = 920
        let data = try Excel.workbook([f])
        XCTAssertEqual(Excel.row(f)[8], "77W")
        XCTAssertEqual(Excel.row(f)[3], "0008")
        XCTAssertEqual(Aircraft("A321neo").code, "21N")
        let file = folder.appendingPathComponent("test.xlsx")
        try data.write(to: file)
        let unzip = Process(), output = Pipe()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", file.path, "xl/worksheets/sheet1.xml"]
        unzip.standardOutput = output
        try unzip.run()
        let xml = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)
        XCTAssertTrue(xml.contains("=1+2 &lt;&amp;&gt; _x005F_x000A_"))
        XCTAssertTrue(xml.contains("<v>920.0</v>"))
        XCTAssertFalse(xml.contains("<f>"))
    }
}
