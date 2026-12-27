@testable import ElapseRecorder
import XCTest

final class ProductivityTitleTests: XCTestCase {
    func testWordRemovesOnlyOfficeDecorations() {
        XCTAssertEqual(label("com.microsoft.Word", "Quarterly - plan.docx - Saved to My Mac"), "Quarterly - plan.docx")
        XCTAssertEqual(label("com.microsoft.Word", "Client - legacy.doc [Compatibility Mode]"), "Client - legacy.doc")
        XCTAssertEqual(label("com.microsoft.Word", "Proposal-v3.docx *"), "Proposal-v3.docx")
        XCTAssertEqual(label("com.microsoft.Word", "提案.doc* [兼容模式] — 已保存到 OneDrive"), "提案.doc")
        XCTAssertEqual(label("com.microsoft.Word", "合同.docx · 正在保存…"), "合同.docx")
        XCTAssertEqual(label("com.microsoft.Word", "Draft.xlsx*"), "Draft.xlsx*")
        XCTAssertEqual(label("com.microsoft.Word", "Notes.docx [Read-Only] - Microsoft Word"), "Notes.docx")
        XCTAssertEqual(label("com.microsoft.Word", "Glossary - Word"), "Glossary - Word")
        XCTAssertEqual(label("com.microsoft.Word", "Draft.docx - Excel"), "Draft.docx - Excel")
        XCTAssertEqual(label("com.microsoft.Word", "Saving... Notes.docx"), "Saving... Notes.docx")
        XCTAssertEqual(label("com.microsoft.Word", "Proposal - Saved for review.docx"), "Proposal - Saved for review.docx")
    }

    func testExcelPreservesWorkbookWindowIdentity() {
        XCTAssertEqual(label("com.microsoft.Excel", "Forecast-APAC.xlsx:2 *"), "Forecast-APAC.xlsx:2")
        XCTAssertEqual(label("com.microsoft.Excel", "Forecast-APAC.xlsx:1"), "Forecast-APAC.xlsx:1")
        XCTAssertEqual(label("com.microsoft.Excel", "Forecast-APAC.xlsx:2"), "Forecast-APAC.xlsx:2")
        XCTAssertEqual(label("com.microsoft.Excel", "Budget - final.xlsx"), "Budget - final.xlsx")
        XCTAssertEqual(label("com.microsoft.Excel", "Budget.xlsx:2 — Edited"), "Budget.xlsx:2")
        XCTAssertEqual(label("com.microsoft.Excel", "Conference — Edited"), "Conference — Edited")
    }

    func testPowerPointRemovesSaveStateWithoutCollapsingPresentations() {
        XCTAssertEqual(label("com.microsoft.Powerpoint", "Launch - Q4.pptx - Autosaved to my Mac"), "Launch - Q4.pptx")
        XCTAssertEqual(label("com.microsoft.Powerpoint", "Launch - Q4.pptx - Saving…"), "Launch - Q4.pptx")
        XCTAssertEqual(label("com.microsoft.Powerpoint", "Launch - Q4.pptx"), "Launch - Q4.pptx")
        XCTAssertEqual(label("com.microsoft.Powerpoint", "Launch - Q5.pptx"), "Launch - Q5.pptx")
    }

    func testOfficeBundleIdentifiersAreExact() {
        XCTAssertEqual(
            label("com.microsoft.word.preview", "Quarterly.docx - Saved to My Mac"),
            "Quarterly.docx - Saved to My Mac"
        )
    }

    func testPagesRemovesTheAutoSaveEditedDecoration() {
        XCTAssertEqual(label("com.apple.iWork.Pages", "Product Plan - Edited"), "Product Plan")
        XCTAssertEqual(label("com.apple.Pages", "Product Plan — Edited"), "Product Plan")
        XCTAssertEqual(label("com.apple.Pages", "产品规划 - 已编辑"), "产品规划")
        XCTAssertEqual(label("com.apple.Pages", "產品規劃 – 已編輯"), "產品規劃")
        XCTAssertEqual(label("com.apple.iWork.Pages", "原稿 — 編集済み"), "原稿")
        XCTAssertEqual(label("com.apple.Pages", "Product Plan - Edited notes"), "Product Plan - Edited notes")
    }

    func testNumbersAndKeynotePreserveMeaningfulWindowDetail() {
        XCTAssertEqual(label("com.apple.iWork.Numbers", "FY26 - Finance - Edited"), "FY26 - Finance")
        XCTAssertEqual(label("com.apple.Numbers", "FY26 - Finance — Cash Flow"), "FY26 - Finance — Cash Flow")
        XCTAssertEqual(label("com.apple.iWork.Keynote", "Launch – Deck - Edited"), "Launch – Deck")
        XCTAssertEqual(label("com.apple.Keynote", "Launch – Deck @ 50%"), "Launch – Deck @ 50%")
    }

    func testIWorkBundleIdentifiersAreExact() {
        XCTAssertEqual(label("com.apple.pages.preview", "Product Plan - Edited"), "Product Plan - Edited")
    }

    func testWPSKeepsExtensionsAndNonDocumentWindows() {
        let office = WindowTitleRules(bundleIdentifier: "com.kingsoft.wpsoffice.mac")
        XCTAssertEqual(office.match("项目 A.wps* - WPS 文字").label, "项目 A.wps")
        XCTAssertEqual(office.match("月报.et * - WPS表格").label, "月报.et")
        XCTAssertEqual(office.match("Project.dps* - WPS Office").label, "Project.dps")
        XCTAssertEqual(office.match("Project.pptx*").label, "Project.pptx")
        XCTAssertEqual(office.match("Editor * - WPS Office").label, "Editor * - WPS Office")
        XCTAssertEqual(office.match("List.xlsx — 复核").label, "List.xlsx — 复核")
    }

    func testPreviewRemovesPagePositionButDoesNotInferItFromArbitraryNumbers() {
        let preview = WindowTitleRules(bundleIdentifier: "com.apple.Preview")
        for suffix in [" (page 1 of 12)", " (Page 6 of 12) — Edited", " (页码：7/12)", " (頁面8/12)", " (9/12ページ)", "（页码：10/12）"] {
            XCTAssertEqual(preview.match("Catalogue 2026.pdf" + suffix).label, "Catalogue 2026.pdf")
        }
        for name in ["Catalogue (3/5)", "Catalogue (page 2 of 6).pdf", "Report 2026 — Draft", "Report @ 50%"] {
            XCTAssertEqual(preview.match(name).label, name)
        }
    }

    func testCodeEditorKeepsTheWorkspaceForIdenticallyNamedFiles() {
        for identifier in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.vscodium"] {
            XCTAssertEqual(label(identifier, "\u{25CF} main.swift — A"), "main.swift — A")
            XCTAssertEqual(label(identifier, "\u{25CF} main.swift — B"), "main.swift — B")
            XCTAssertEqual(label(identifier, "main.swift — \u{25CF} B"), "main.swift — \u{25CF} B")
        }
    }

    private func label(_ bundleIdentifier: String, _ title: String) -> String? {
        WindowTitleRules(bundleIdentifier: bundleIdentifier).match(title).label
    }
}
