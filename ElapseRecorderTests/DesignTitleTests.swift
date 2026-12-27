@testable import ElapseRecorder
import XCTest

final class DesignTitleTests: XCTestCase {
    func testAffinityKeepsOrdinaryPercentagesAndNamesContainingAtSigns() {
        let canvas = WindowTitleRules(bundleIdentifier: "com.canva.affinity")
        let literal = [
            "Progress 50%", "Art @ 50% off", "100% @ Home", "Studio @ 50%.png", "A @ 50% [Layer 2]", "A @ 50% [Layer 20%]",
            "A @ 50%（版本 2 草稿）", "Poster（定稿） （75,5％）", "Poster @ 25%)", "Poster (25%",
        ]
        for title in literal { XCTAssertEqual(canvas.match(title).label, title) }
        XCTAssertEqual(canvas.match("Poster @ Home @ 42.5%").label, "Poster @ Home")
        XCTAssertEqual(canvas.match("Price @ 50% @ 100%").label, "Price @ 50%")
        XCTAssertEqual(canvas.match("Poster　＠ ７５，５％").label, "Poster")
        XCTAssertEqual(canvas.match("Poster @ 25% *").label, "Poster")
    }

    func testAffinityLoadingAndExportDoNotHideDocumentDetails() {
        let affinity = WindowTitleRules(bundleIdentifier: "com.seriflabs.affinityphoto2")
        XCTAssertEqual(affinity.match("V2 (75%) @ 200% [Loading 45%]").label, "V2 (75%)")
        XCTAssertEqual(affinity.match("Image @ 50% (Loading 2 documents)").label, "Image")
        XCTAssertEqual(affinity.match("Image (Loading 2 documents)").label, "Image (Loading 2 documents)")
        XCTAssertEqual(affinity.match("Exporting (30%)").label, "Exporting")
        XCTAssertEqual(affinity.match("Export plan (30%)").label, "Export plan (30%)")
    }

    func testEditorDecorationsAreSpecificToTheirAppAndKeepDocumentDetails() {
        let text = WindowTitleRules(bundleIdentifier: "com.example.TextApp")
        let krita = WindowTitleRules(bundleIdentifier: "org.krita")
        for suffix in [" (513.2 MiB) *", " (1,024.0 MiB)", " (1,1 GiB) *", " (1 024,2 KiB)", "*", " *"] {
            let title = "Drawing (2026).kra" + suffix
            XCTAssertEqual(krita.match(title).label, "Drawing (2026).kra")
            XCTAssertEqual(text.match(title).label, title)
        }
        XCTAssertEqual(krita.match("A.kra (Recovered) (1.2 GiB) *").label, "A.kra (Recovered)")
        XCTAssertEqual(krita.match("Brushes (2026) *").label, "Brushes (2026)")
        XCTAssertEqual(krita.match("[Untitled]  (1.2 MiB) *").label, "[Untitled]")
        XCTAssertEqual(krita.match("Budget (20 MiB).kra").label, "Budget (20 MiB).kra")

        let blender = WindowTitleRules(bundleIdentifier: "org.blenderfoundation.blender")
        XCTAssertEqual(blender.match("* Scene - Blender 5.0").label, "Scene - Blender 5.0")
        XCTAssertEqual(blender.match("*Scene").label, "*Scene")
        XCTAssertEqual(text.match("* Scene - Blender 5.0").label, "* Scene - Blender 5.0")
        XCTAssertEqual(text.match("Rendering: 8/12").label, "Rendering: 8/12")
    }

    func testAdobeCanvasMetadataKeepsTheDocumentIdentity() {
        let photoshop = WindowTitleRules(bundleIdentifier: "com.adobe.Photoshop")
        XCTAssertEqual(photoshop.match("Scene (blue).psd @ 25% (Layer 2, RGB/8*)").label, "Scene (blue).psd")
        XCTAssertEqual(photoshop.match("Scene.psd @ 8,3% (CMYK/16) *").label, "Scene.psd")
        XCTAssertEqual(photoshop.match("Scene.psd @ 25% (Layer 2)").label, "Scene.psd @ 25% (Layer 2)")
        XCTAssertEqual(photoshop.match("Retouch.psd @ 50%").label, "Retouch.psd")
        XCTAssertEqual(photoshop.match("Retouch.psd @ 75% (Background (copy), RGB/8) *").label, "Retouch.psd")
        XCTAssertEqual(
            photoshop.match("Retouch v3.psb @ 50% (Skin highlights, Lab/16#)").label,
            "Retouch v3.psb"
        )
        XCTAssertEqual(
            photoshop.match("Retouch v3.psb @ 50% (Layer 2, Duotone/8)").label,
            "Retouch v3.psb @ 50% (Layer 2, Duotone/8)"
        )

        let illustrator = WindowTitleRules(bundleIdentifier: "com.adobe.illustrator")
        XCTAssertEqual(illustrator.match("画板.ai* @ 25% (RGB/GPU 预览)").label, "画板.ai")
        XCTAssertEqual(illustrator.match("画板.ai*").label, "画板.ai")
        XCTAssertEqual(
            illustrator.match("Poster 25%.ai* @ 66.67% (CMYK/CPU Preview)").label,
            "Poster 25%.ai"
        )
        XCTAssertEqual(
            illustrator.match("Poster.ai @ 66.67% (Draft review)").label,
            "Poster.ai @ 66.67% (Draft review)"
        )
        XCTAssertEqual(
            illustrator.match("Poster A.ai @ 100% (RGB/Preview)").label,
            "Poster A.ai"
        )
        XCTAssertEqual(
            illustrator.match("Poster B.ai @ 100% (RGB/Preview)").label,
            "Poster B.ai"
        )
    }

    func testAdobeProjectTitlesOnlyDiscardKnownViewOrDirtyMarkers() {
        let inDesign = WindowTitleRules(bundleIdentifier: "com.adobe.InDesign")
        XCTAssertEqual(inDesign.match("Catalog 25%.indd* @ 125%").label, "Catalog 25%.indd")
        XCTAssertEqual(inDesign.match("*Annual.indd @ 65% [GPU Preview]").label, "Annual.indd")
        XCTAssertEqual(inDesign.match("Edition [Preview]").label, "Edition [Preview]")
        XCTAssertEqual(inDesign.match("Catalog 25%.indd - Review 125%").label, "Catalog 25%.indd - Review 125%")

        let afterEffects = WindowTitleRules(bundleIdentifier: "com.adobe.AfterEffects.application")
        XCTAssertEqual(afterEffects.match("Campaign v2.aep*").label, "Campaign v2.aep")
        XCTAssertEqual(afterEffects.match("Campaign v3.aep").label, "Campaign v3.aep")

        let premiere = WindowTitleRules(bundleIdentifier: "com.adobe.PremierePro.CC13")
        XCTAssertEqual(premiere.match("Episode 04.prproj*").label, "Episode 04.prproj")
        XCTAssertEqual(premiere.match("Episode 05.prproj").label, "Episode 05.prproj")

        let helper = WindowTitleRules(bundleIdentifier: "com.adobe.PremiereProHelper")
        XCTAssertEqual(helper.match("Episode 04.prproj*").label, "Episode 04.prproj*")
    }

    func testAdobeProjectRangesKeepFilePathsAndRecognizeOnlyTheirOwnFormats() {
        let premiere = WindowTitleRules(bundleIdentifier: "com.adobe.PremierePro.25")
        XCTAssertEqual(premiere.match("Adobe Premiere Pro 2025 - /A/Edit.prproj *").label, "/A/Edit.prproj")
        XCTAssertEqual(premiere.match("Adobe Premiere Pro 2025 - /B/Edit.prproj").label, "/B/Edit.prproj")
        XCTAssertEqual(premiere.match("Effects.aep*").label, "Effects.aep*")
        XCTAssertEqual(premiere.match("Episode 2* - Review").label, "Episode 2* - Review")
        let audition = WindowTitleRules(bundleIdentifier: "com.adobe.Audition")
        XCTAssertEqual(audition.match("Mix.sesx*").label, "Mix.sesx")
        XCTAssertEqual(audition.match("Mix.prproj*").label, "Mix.prproj*")
        let acrobat = WindowTitleRules(bundleIdentifier: "com.adobe.Acrobat.Pro")
        XCTAssertEqual(acrobat.match("Issue 2.pdf* - Adobe Acrobat Pro").label, "Issue 2.pdf")
        XCTAssertEqual(acrobat.match("Literary * - Adobe Acrobat Pro").label, "Literary * - Adobe Acrobat Pro")
    }

    func testClipStudioRecognizesStrictCanvasMetadata() {
        let paint = WindowTitleRules(bundleIdentifier: "jp.co.celsys.CLIPSTUDIOPAINT")
        XCTAssertEqual(paint.match("Sample* (1000 x 300px 72dpi 125%)").label, "Sample")
        XCTAssertEqual(paint.match("封面.clip*").label, "封面.clip")
        XCTAssertEqual(paint.match("封面.clip* - CLIP STUDIO PAINT PRO").label, "封面.clip")
        XCTAssertEqual(
            paint.match(
                "表紙* (210,0 × 297,0mm 350dpi 66,7％ CMYK/Japan Color 2001 Coated) - CLIP STUDIO PAINT EX"
            ).label,
            "表紙"
        )
        XCTAssertEqual(
            paint.match("Page 03.clip (2480 x 3508px 600dpi 12.5% Monochrome) - CLIP STUDIO PAINT PRO").label,
            "Page 03.clip"
        )
        XCTAssertEqual(
            paint.match("Page 04.clip (2480 x 3508px 600dpi 12.5% Monochrome) - CLIP STUDIO PAINT PRO").label,
            "Page 04.clip"
        )
    }

    func testClipStudioDoesNotConsumeGenericOrIncompleteTitles() {
        let paint = WindowTitleRules(bundleIdentifier: "jp.co.celsys.clipstudiopaint")
        XCTAssertEqual(
            paint.match("Illustration (2025) - CLIP STUDIO PAINT EX").label,
            "Illustration (2025) - CLIP STUDIO PAINT EX"
        )
        XCTAssertEqual(
            paint.match("Draft 600dpi 50% - CLIP STUDIO PAINT EX").label,
            "Draft 600dpi 50% - CLIP STUDIO PAINT EX"
        )

        let drawing = WindowTitleRules(bundleIdentifier: "com.example.Drawing")
        let title = "Illustration* (2453 x 1433px 72dpi 100.0% RGB/sRGB IEC61966-2.1) - CLIP STUDIO PAINT EX"
        XCTAssertEqual(drawing.match(title).label, "Illustration")
        let office = WindowTitleRules(bundleIdentifier: "com.microsoft.Word")
        XCTAssertEqual(office.match(title).label, title)
        XCTAssertEqual(drawing.match("Illustration (2025) - CLIP STUDIO PAINT EX").label, "Illustration (2025) - CLIP STUDIO PAINT EX")

        let unrelated = WindowTitleRules(bundleIdentifier: "jp.co.celsys.clipstudiopaint.preview")
        XCTAssertEqual(unrelated.match("Canvas*").label, "Canvas*")
        let canvas = "Sample* (1000 x 300px 72dpi 125%)"
        XCTAssertEqual(unrelated.match(canvas).label, canvas)
        XCTAssertEqual(unrelated.match(canvas + " - CLIP STUDIO PAINT EX").label, "Sample")
        XCTAssertEqual(paint.match("Sketch (210 x 300px 72dpi 100% personal note)").label, "Sketch (210 x 300px 72dpi 100% personal note)")
    }

    func testOpenSourceCanvasViewsDoNotCollapseIdenticallyNamedDocuments() {
        let gimp = WindowTitleRules(bundleIdentifier: "org.gimp.gimp")
        XCTAssertEqual(gimp.match("*Map.xcf-2.1 (RGB color, sRGB, 17 layers) 2400x1200 – GIMP").label, "Map.xcf-2.1")
        XCTAssertEqual(gimp.match("Map.xcf-3.1 (RGB color, sRGB, 1 layer) 900x400 – GIMP").label, "Map.xcf-3.1")
        XCTAssertEqual(gimp.match("Map-1.1 (old).xcf-4.1 (RGB, P3, 3 layers) 60x40 – GIMP").label, "Map-1.1 (old).xcf-4.1")
        XCTAssertEqual(gimp.match("Map.xcf-2.1 (Review) 900x400 – GIMP").label, "Map.xcf-2.1 (Review) 900x400 – GIMP")
        let inkscape = WindowTitleRules(bundleIdentifier: "org.inkscape.Inkscape")
        XCTAssertEqual(inkscape.match("*Logo.svg: 2 (outline, grayscale) - Inkscape 1.4.2").label, "Logo.svg: 2")
        XCTAssertEqual(inkscape.match("Logo.svg (template) - Inkscape").label, "Logo.svg (template)")
        XCTAssertEqual(inkscape.match("Logo.svg: 3 (print colors preview) - Inkscape").label, "Logo.svg: 3")
    }
}
