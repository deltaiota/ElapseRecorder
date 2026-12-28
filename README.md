<blockquote>
  <details>
    <summary>
      <code>あ ←→ A</code>
    </summary>
    <!--Head-->
    &emsp;&ensp;<sub><b>Elapse Recorder</b> supports the following languages.</sub>
    <br />
    <!--Body-->
    <br />
    &emsp;&ensp;English
    <br />
    &emsp;&ensp;<a href="/Docs/简体中文.md">简体中文</a>
  </details>
</blockquote>

### <div><!--Empty Lines--><br /><br /></div>

# <p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="/ElapseRecorder/Icon/Elapse%20Recorder-iOS-Dark-1024@1x.png?raw=true" /><img width="172" src="/ElapseRecorder/Icon/Elapse%20Recorder-iOS-Default-1024@1x.png?raw=true" /></picture><br />Elapse Recorder</p><br />

###### <p align="center">Capture your work. Replay your process.</p>

### <div><!--Empty Lines--><br /><br /></div>

Elapse Recorder is a native macOS menu bar app that takes periodic snapshots of selected application windows. It turns long drawing, coding, and 3D work sessions into timelapse videos without recording the whole screen continuously.

## What It Does

- **Records selected apps:** Add applications to the whitelist, set an interval from 1 second to 1 hour, and choose automatic or manual capture. Automatic capture follows the target app's lifetime; apps that are already open are detected at launch.
- **Keeps windows organized:** Each capturable window is recorded separately. One uninterrupted app run becomes a session, with stable window numbers and a history of title changes. Minimized, off-screen, and zero-size windows are skipped.
- **Makes captures easy to review:** Click a document title on the timeline to open that stretch of work, or its window number to open the entire window. Recognized zoom, memory and save indicators don't split a document. Switching to another document and back does. Press `⌘[` to return. **Session Screenshots** opens the whole session; **All Screenshots** spans the entire app. Jump to the latest frame or preview with Quick Look. The average interval uses the original capture times, even after compaction.
- **Exports finished timelapses:** Choose H.264 (`.mp4` or `.mov`) or HEVC (`.mov`), a resolution, and a frame rate or target duration. The app remembers these settings after a successful export. Trim by screenshot number, starting at 1. Under **Image Processing**, add timestamps or crossfades, or skip near-duplicates.
- **Manages disk use:** HEIC frames are compacted into verified HEVC segments in the background. Lossless PNGs stay as individual files. Compaction yields to monitored foreground apps and adapts to CPU load. Optional age, size, and frame-count limits remove the oldest completed sessions first.
- **Recovers from storage problems:** Recording pauses when the capture folder cannot be written and resumes after it becomes available again. Interrupted compaction keeps its source frames for recovery.

## Getting Started

1. Grant Screen Recording access when prompted.
2. Open the library from the menu bar and add the applications you want to record.
3. Set a capture interval and choose **Automatic Capture** or **Manual Capture** for each app.
4. Export the entire gallery or select two or more screenshots to export just those. Selecting one screenshot for preview leaves the export range unchanged.

In the library, press `⌘W` to close the current window without stopping capture, or `⌘Q` to quit Elapse Recorder. The menu bar lets you start or pause capture and toggle **Launch at Login**.

## Document recognition

The timeline reads the original window titles, including those in past sessions. It recognizes title formats used by Word, Excel, PowerPoint, Pages, Numbers, Keynote, WPS Office, Preview, Affinity, Krita, CLIP STUDIO PAINT, Adobe creative apps, AutoCAD, FreeCAD, SketchUp, Blender, Ableton Live, FL Studio, VOCALOID and Synthesizer V Studio. [All adapters](/ElapseRecorder/Domain/Viewer/Timeline/TitleAdapters)

Two windows are never merged. If an app or plug-in doesn't expose a document name, the recorder can't infer it from the contents of the screenshot.

## Privacy and Storage

Captures stay on your Mac. The default folder is `~/Library/Application Support/ElapseRecorder/Captures`. In **Manage Storage**, choose a different folder for new captures only or move existing captures there too. Recording pauses during a move. The app's configured network connection is the Sparkle update feed hosted on GitHub Releases.

Window captures can contain private text, account details, notifications, or other sensitive material. Whitelist only apps you intend to record.

In **Manage Storage**, select one or more apps and a cutoff date to delete completed sessions that started before that date. **Delete All Captures** in the sidebar also removes the app from the whitelist. Both commands use the files’ recorded locations, including previous capture folders. Connect external drives before running **Integrity Sweep**.

Screen Recording permission is required. Elapse Recorder may also request Accessibility access to distinguish visible windows from windows stowed by Stage Manager; capture still works without that optional permission.

## Requirements

- macOS 15.7 or later
- Screen Recording permission (System Settings → Privacy & Security → Screen & System Audio Recording)

## Install

1. Download the latest ZIP from [GitHub Releases](https://github.com/deltaiota/ElapseRecorder/releases/latest).
2. Extract `Elapse Recorder.app` and move it to `/Applications`.
3. For the first launch, right-click the app and choose **Open**. If macOS still blocks it, allow Elapse Recorder in System Settings → Privacy & Security, then open it again.

> [!NOTE]
>
> Releases are signed with a free Apple Development certificate and updates are authenticated with Sparkle EdDSA. They are not notarized, so macOS may require manual approval on first launch.

## Build from Source

The release workflow uses Xcode 26.3 and Swift 6.2. Use a toolchain that can compile the locked dependencies and Icon Composer assets.

```sh
# Build
xcodebuild build -project ElapseRecorder.xcodeproj -scheme ElapseRecorder \
  -destination 'platform=macOS,arch=arm64' \
  -skipMacroValidation -skipPackagePluginValidation

# Test
xcodebuild test -project ElapseRecorder.xcodeproj -scheme ElapseRecorder \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:ElapseRecorderTests \
  -skipMacroValidation -skipPackagePluginValidation -quiet
```

You can also open `ElapseRecorder.xcodeproj` in Xcode.

### Add support for an app

1. Implement [WindowTitleAdapter](/ElapseRecorder/Domain/Viewer/Timeline/WindowTitleAdapter.swift) in [TitleAdapters](/ElapseRecorder/Domain/Viewer/Timeline/TitleAdapters), following [KritaTitles](/ElapseRecorder/Domain/Viewer/Timeline/TitleAdapters/KritaTitles.swift). Match the lowercase macOS bundle ID, not the app's display name. Return `.document` for a known format, `.progress` for explicit progress, or `nil` to keep the original title.
2. Register the type once in [WindowTitleRules.adapters](/ElapseRecorder/Domain/Viewer/Timeline/WindowTitleRules.swift). The first matching adapter handles that app. No capture or database changes are needed.
3. Add [anonymized examples](/ElapseRecorderTests/DesignTitleTests.swift): two titles for the same document, a similar but distinct name, and a title that must be left alone. Add a row to `testAdapterChangesKeepSingleFrameSwitchesAndExportBoundaries` in [the timeline tests](/ElapseRecorderTests/GRDBPersistenceTimelineTests.swift) to check frame ranges.

## Project Layout

Elapse Recorder uses SwiftUI and [The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture). GRDB/SQLite stores indexed metadata, while captures move through a durable image spool into AVFoundation-verified HEVC segments. ScreenCaptureKit, workspace events, storage, and media encoding are isolated behind dependency clients.

- `Backend/`: recording, scheduling, storage, recovery, and library services
- `Domain/`: capture, window, storage, and export models
- `Dependencies/`: system-facing dependency clients
- `Persistence/`: GRDB operations and database models
- `Features/`: TCA reducers
- `Views/`: SwiftUI interface

Major dependencies include [The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture), [Defaults](https://github.com/sindresorhus/Defaults), [TranslateKit](https://github.com/FlineDev/TranslateKit), [SFSafeSymbols](https://github.com/SFSafeSymbols/SFSafeSymbols), [LogOutLoud](https://github.com/Aeastr/LogOutLoud), and [LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern).
