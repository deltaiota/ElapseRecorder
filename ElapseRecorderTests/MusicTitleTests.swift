@testable import ElapseRecorder
import XCTest

final class MusicTitleTests: XCTestCase {
    func testLiveKeepsProjectNamesVersionsAndBareSetNames() {
        let live = WindowTitleRules(bundleIdentifier: "com.ableton.live")
        XCTAssertEqual(live.match("EP - Mix v2.als*").label, "EP - Mix v2.als")
        XCTAssertEqual(live.match("Mix.als — Edited").label, "Mix.als")
        XCTAssertEqual(live.match("Remix* [Album A] - Ableton Live 11 Suite").label, "Remix [Album A]")
        XCTAssertEqual(live.match("Remix [Album B]*").label, "Remix [Album B]")
        XCTAssertEqual(live.match("Remix [Album C] *").label, "Remix [Album C]")
        XCTAssertEqual(live.match("Demo v2* - Ableton Live 12 Lite").label, "Demo v2")
        XCTAssertEqual(live.match("Song @ 75%").label, "Song @ 75%")
        XCTAssertEqual(live.match("Synth *").label, "Synth *")
        XCTAssertEqual(live.match("Project.als - Ableton Live Notes").label, "Project.als - Ableton Live Notes")
        XCTAssertEqual(WindowTitleRules(bundleIdentifier: "com.ableton.live.helper").match("Song.als*").label, "Song.als*")
    }

    func testVocaloidKeepsProjectNamesAndOtherEditorsFiles() {
        let vocaloid = WindowTitleRules(bundleIdentifier: "com.yamaha.VOCALOID6-Editor")
        XCTAssertEqual(vocaloid.match("VOCALOID6 Editor - Verse - v2.vpr*").label, "Verse - v2.vpr")
        XCTAssertEqual(vocaloid.match("VOCALOID6 Editor - 名称未設定").label, "名称未設定")
        XCTAssertEqual(vocaloid.match("歌声 - v3.vpr* — VOCALOID6 Editor").label, "歌声 - v3.vpr")
        XCTAssertEqual(vocaloid.match("Project-VOCALOID6 Editor").label, "Project-VOCALOID6 Editor")
        XCTAssertEqual(vocaloid.match("Song.vsqx *").label, "Song.vsqx")
        XCTAssertEqual(vocaloid.match("Song.svp*").label, "Song.svp*")
        XCTAssertEqual(vocaloid.match("VOCALOID6 Editor").label, "VOCALOID6 Editor")
        XCTAssertEqual(vocaloid.match("Note Properties *").label, "Note Properties *")
        XCTAssertEqual(WindowTitleRules(bundleIdentifier: "com.yamaha.VOCALOID5-Editor").match("曲.vpr*").label, "曲.vpr")
        XCTAssertEqual(WindowTitleRules(bundleIdentifier: "com.yamaha.VOCALOID7-Editor").match("曲.vprx*").label, "曲.vprx")
    }

    func testSynthesizerVRequiresTheEditorOrItsProjectFormat() {
        let studio = WindowTitleRules(bundleIdentifier: "com.dreamtonics.svstudio2.pro")
        XCTAssertEqual(studio.match("Synthesizer V Studio 2 Pro - Verse - v2.svp*").label, "Verse - v2.svp")
        XCTAssertEqual(studio.match("My Song - Demo.svp * - Synthesizer V Studio 2 Pro").label, "My Song - Demo.svp")
        XCTAssertEqual(studio.match("/Session 2/Track (50%).SVP*").label, "/Session 2/Track (50%).SVP")
        XCTAssertEqual(studio.match("Demo.s5p*").label, "Demo.s5p")
        XCTAssertEqual(studio.match("Demo.svp — 已编辑").label, "Demo.svp")
        XCTAssertEqual(studio.match("Synthesizer V Studio 2 Pro - untitled*").label, "untitled")
        XCTAssertEqual(studio.match("Demo.svp.bak*").label, "Demo.svp.bak*")
        XCTAssertEqual(studio.match("Demo.vpr*").label, "Demo.vpr*")
        XCTAssertEqual(studio.match("Singer *").label, "Singer *")
        let host = WindowTitleRules(bundleIdentifier: "com.ableton.live")
        let plugin = "Synthesizer V Studio 2 Pro - Take 1.svp*"
        XCTAssertEqual(host.match(plugin).label, plugin)
    }

    func testOpenUtauAndReaperPreservePathsAndMeaningfulBrackets() {
        let utau = WindowTitleRules(bundleIdentifier: "com.stakira.OpenUtau")
        XCTAssertEqual(utau.match("*OpenUtau v0.1.2.3 (Beta) [/A/Take [3].ustx]").label, "/A/Take [3].ustx")
        XCTAssertEqual(utau.match("OpenUtau v0.1.2.3 [/B/Take [3].ustx]").label, "/B/Take [3].ustx")
        XCTAssertEqual(utau.match("OpenUtau v0.1.2.3").label, "OpenUtau v0.1.2.3")
        let reaper = WindowTitleRules(bundleIdentifier: "com.cockos.reaper")
        XCTAssertEqual(reaper.match("Track [Demo] [modified] - REAPER v7.77").label, "Track [Demo]")
        XCTAssertEqual(reaper.match("Mix.RPP [modified]").label, "Mix.RPP")
        XCTAssertEqual(reaper.match("Mix [modified]").label, "Mix [modified]")
        XCTAssertEqual(reaper.match("Edit - REAPER v7.1 - Review").label, "Edit - REAPER v7.1 - Review")
    }
}
