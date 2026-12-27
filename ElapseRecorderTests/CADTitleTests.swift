@testable import ElapseRecorder
import XCTest

final class CADTitleTests: XCTestCase {
    func testAutoCADRemovesOnlyDocumentSaveMarker() {
        let bundleIdentifier = "com.autodesk.AutoCAD2025"

        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: bundleIdentifier)
                .match("/Projects/Transit/A-01 – Roof @ 25%.dwg *").label,
            "/Projects/Transit/A-01 – Roof @ 25%.dwg"
        )
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: bundleIdentifier)
                .match("/Projects/Transit/A-01 – Roof @ 25%.dwg").label,
            "/Projects/Transit/A-01 – Roof @ 25%.dwg"
        )
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: bundleIdentifier).match("Drawing12*").label,
            "Drawing12"
        )
    }

    func testAutoCADPreservesRealDrawingIdentity() {
        let rules = WindowTitleRules(bundleIdentifier: "com.autodesk.autocad2025")

        XCTAssertEqual(rules.match("/Client A/Site.plan.v2.dwg*").label, "/Client A/Site.plan.v2.dwg")
        XCTAssertEqual(rules.match("/Client B/Site.plan.v2.dwg*").label, "/Client B/Site.plan.v2.dwg")
        XCTAssertEqual(rules.match("A-01.dwg").label, "A-01.dwg")
        XCTAssertEqual(rules.match("A-02.dwg").label, "A-02.dwg")
        XCTAssertEqual(rules.match("Scale 1-50 notes.txt*").label, "Scale 1-50 notes.txt*")
        XCTAssertEqual(rules.match("Autodesk AutoCAD 2025 - B1.dwg *").label, "B1.dwg")
        XCTAssertEqual(rules.match("AutoCAD 2025 - Layer 1*").label, "AutoCAD 2025 - Layer 1*")
    }

    func testAutoCADLTAndBundleBoundaries() {
        XCTAssertEqual(WindowTitleRules(bundleIdentifier: "com.autodesk.AutoCAD").match("Shop.dxf*").label, "Shop.dxf")
        XCTAssertEqual(WindowTitleRules(bundleIdentifier: "com.autodesk.AutoCADLT2025_StandAlone").match("Shop.dwg*").label, "Shop.dwg")
        XCTAssertEqual(WindowTitleRules(bundleIdentifier: "com.autodesk.AutoCAD+2025").match("Shop.dwg*").label, "Shop.dwg*")
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "com.autodesk.AutoCADLT2023_StandAlone")
                .match("Warehouse.dwt*").label,
            "Warehouse.dwt"
        )
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "com.autodesk.autocad2025.beta")
                .match("Warehouse.dwg*").label,
            "Warehouse.dwg*"
        )
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "com.example.autocad2025")
                .match("Warehouse.dwg*").label,
            "Warehouse.dwg*"
        )
    }

    func testFreeCADRemovesVersionAndSaveStateButKeepsViewNumber() {
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "org.freecadweb.FreeCAD")
                .match("* Gearbox : 2 - FreeCAD 1.0.2").label,
            "Gearbox : 2"
        )
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "org.freecadteam.freecad")
                .match("Gearbox : 1* - FreeCAD 0.21.2").label,
            "Gearbox : 1"
        )
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "org.freecadweb.freecad")
                .match("Gearbox : 2 - FreeCAD 1.0.2").label,
            "Gearbox : 2"
        )
    }

    func testFreeCADPreservesDocumentDetailsAndRejectsBareAppTitle() {
        let rules = WindowTitleRules(bundleIdentifier: "org.freecadweb.freecad")

        XCTAssertEqual(
            rules.match("/Projects/A&B/Gearbox-v2.FCStd - FreeCAD 1.1.0dev").label,
            "/Projects/A&B/Gearbox-v2.FCStd"
        )
        XCTAssertEqual(rules.match("Star*Part : 3 - FreeCAD").label, "Star*Part : 3")
        XCTAssertEqual(rules.match(" Gearbox : 2 - FreeCAD 1.0.2").label, "Gearbox : 2")
        XCTAssertEqual(rules.match("Housing.FCStd*").label, "Housing.FCStd")
        XCTAssertEqual(rules.match("FreeCAD 1.1.0").label, "FreeCAD 1.1.0")
    }

    func testSketchUpRemovesProductAndSaveStateSuffix() {
        let rules = WindowTitleRules(bundleIdentifier: "com.sketchup.SketchUp.2024")

        XCTAssertEqual(rules.match("A.01 – Kitchen* - SketchUp 2024").label, "A.01 – Kitchen")
        XCTAssertEqual(rules.match("A.01 – Kitchen - SketchUp 2024").label, "A.01 – Kitchen")
        XCTAssertEqual(rules.match("A.02 – Kitchen - SketchUp 2024").label, "A.02 – Kitchen")
        XCTAssertEqual(rules.match("Model 02.skp*").label, "Model 02.skp")
    }

    func testQGISKeepsCustomProfilesAndIgnoresUnrelatedStars() {
        let maps = WindowTitleRules(bundleIdentifier: "org.qgis.qgis3")
        XCTAssertEqual(maps.match("*Terrain — QGIS [Field]").label, "Terrain — QGIS [Field]")
        XCTAssertEqual(maps.match("Terrain — QGIS [Survey]").label, "Terrain — QGIS [Survey]")
        XCTAssertEqual(maps.match("*Terrain").label, "*Terrain")
    }

    func testSketchUpRequiresMatchingVersionedBundleAndTitleGrammar() {
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "com.sketchup.sketchup.2024")
                .match("House - SketchUp 2025").label,
            "House - SketchUp 2025"
        )
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "com.sketchup.layout.2024")
                .match("House* - SketchUp 2024").label,
            "House* - SketchUp 2024"
        )
        XCTAssertEqual(
            WindowTitleRules(bundleIdentifier: "com.example.sketchup.2024")
                .match("House* - SketchUp 2024").label,
            "House* - SketchUp 2024"
        )
    }
}
