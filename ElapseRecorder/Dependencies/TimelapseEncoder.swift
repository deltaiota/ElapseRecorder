import AppKit
@preconcurrency import AVFoundation
import CoreVideo
import Darwin
import Foundation

// MARK: - Encoder

/// Offline AVFoundation timelapse encoder. Frames are letterboxed onto a canvas sized to
/// the largest frame, so windows that resize mid-session don't distort or crop.
nonisolated enum TimelapseEncoder {
    /// Run off the caller's actor but in its task so cancellation reaches the writer before publication.
    @concurrent
    static func encode(
        _ request: TimelapseExportRequest,
        progress: @escaping TimelapseExportProgress.Handler
    ) async throws {
        guard request.source.count > 0 else { throw TimelapseExportError.noFrames }
        try Task.checkCancellation()
        let canvas = try await canvasSize(
            for: request.source,
            destinationURL: request.destinationURL,
            maxDimension: request.maxOutputDimension
        )
        let temporaryURL = temporaryOutputURL(for: request.destinationURL)
        defer { Darwin.unlink(temporaryURL.path(percentEncoded: false)) }

        let encoding = try makeEncodingContext(
            request: request,
            outputURL: temporaryURL,
            canvas: canvas,
            progress: progress
        )
        do {
            let encodedFrameCount = try await encodeFrames(request: request, canvas: canvas, encoding: encoding)
            try Task.checkCancellation()
            guard encodedFrameCount == request.source.count else {
                throw TimelapseExportError.sourceChanged(
                    expectedFrameCount: request.source.count,
                    actualFrameCount: encodedFrameCount
                )
            }
            try await encoding.finish()
            try Task.checkCancellation()
            try publish(temporaryURL, to: request.destinationURL)
        } catch {
            encoding.cancel()
            throw error
        }
    }

    private static func makeEncodingContext(
        request: TimelapseExportRequest,
        outputURL: URL,
        canvas: CGSize,
        progress: @escaping TimelapseExportProgress.Handler
    ) throws -> EncodingContext {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: request.container.avFileType)
        let frameRate = CMTimeScale(max(1, request.framesPerSecond))
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: request.codec.avCodec,
                AVVideoWidthKey: Int(canvas.width),
                AVVideoHeightKey: Int(canvas.height),
                AVVideoCompressionPropertiesKey: [AVVideoExpectedSourceFrameRateKey: frameRate],
            ]
        )
        // One tick per frame avoids rounding rates like 35 or 240 fps to a 600 Hz clock.
        writer.movieTimeScale = frameRate
        input.mediaTimeScale = frameRate
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(canvas.width),
                kCVPixelBufferHeightKey as String: Int(canvas.height),
            ]
        )
        guard writer.canAdd(input) else {
            throw TimelapseExportError.encodingFailed("writer rejected the video input")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw TimelapseExportError.encodingFailed(writer.error?.localizedDescription ?? "could not start writing")
        }
        writer.startSession(atSourceTime: .zero)
        return EncodingContext(
            writer: writer,
            input: input,
            adaptor: adaptor,
            canvas: canvas,
            outputFrameCount: request.outputFrameCount,
            progress: progress
        )
    }

    private static func encodeFrames(
        request: TimelapseExportRequest,
        canvas: CGSize,
        encoding: EncodingContext
    ) async throws -> Int {
        let maximumPixelSize = Int(max(canvas.width, canvas.height))
        let reader = FrameReader.shared
        let interpolation = max(0, request.interpolationFrames)
        let overlayFormat: Date.FormatStyle? = request.timestampOverlay
            ? Date.FormatStyle(date: .abbreviated, time: .standard)
            : nil
        var iterator = request.source.stream().makeAsyncIterator()
        guard var currentFrame = try await iterator.next() else {
            return 0
        }
        var sourceFrameCount = 1
        var current = try await reader.image(for: currentFrame.frameSource, maximumPixelSize: maximumPixelSize)

        while let nextFrame = try await iterator.next() {
            sourceFrameCount += 1
            let nextDecode = Task {
                try SendableImage(await reader.image(
                    for: nextFrame.frameSource,
                    maximumPixelSize: maximumPixelSize
                ))
            }
            defer { nextDecode.cancel() }
            let text = overlayFormat.map { currentFrame.capturedAt.formatted($0) }
            try await encoding.append { draw(current, timestamp: text, in: $0, canvas: canvas) }
            let next = try await nextDecode.value.value
            if interpolation > 0 {
                for step in 1 ... interpolation {
                    let fraction = Double(step) / Double(interpolation + 1)
                    try await encoding.append { context in
                        drawFrame(current, in: context, canvas: canvas)
                        drawFrame(next, in: context, canvas: canvas, alpha: fraction, clearBackground: false)
                        if let text { drawTimestamp(text, in: context, canvas: canvas) }
                    }
                }
            }
            currentFrame = nextFrame
            current = next
        }
        let finalText = overlayFormat.map { currentFrame.capturedAt.formatted($0) }
        try await encoding.append { draw(current, timestamp: finalText, in: $0, canvas: canvas) }
        return sourceFrameCount
    }

    private static func draw(_ image: CGImage, timestamp: String?, in context: CGContext, canvas: CGSize) {
        drawFrame(image, in: context, canvas: canvas)
        if let timestamp { drawTimestamp(timestamp, in: context, canvas: canvas) }
    }

    private final nonisolated class EncodingContext: @unchecked Sendable {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        let canvas: CGSize
        let frameDuration: CMTime
        let outputFrameCount: Int
        let progress: TimelapseExportProgress.Handler
        var emitted = 0
        private var nextProgress = ContinuousClock.now
        private var videoFormat: CMVideoFormatDescription?

        init(
            writer: AVAssetWriter,
            input: AVAssetWriterInput,
            adaptor: AVAssetWriterInputPixelBufferAdaptor,
            canvas: CGSize,
            outputFrameCount: Int,
            progress: @escaping TimelapseExportProgress.Handler
        ) {
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
            self.canvas = canvas
            frameDuration = CMTime(value: 1, timescale: input.mediaTimeScale)
            self.outputFrameCount = outputFrameCount
            self.progress = progress
        }

        func append(_ draw: (CGContext) -> Void) async throws {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else {
                    throw TimelapseExportError.encodingFailed(
                        writer.error?.localizedDescription ?? "video writer stopped accepting frames"
                    )
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else {
                throw TimelapseExportError.encodingFailed("missing pixel buffer pool")
            }
            let buffer = try TimelapseEncoder.pixelBuffer(canvas: canvas, pool: pool, draw: draw)
            // The adaptor accepts only a PTS. With no neighbouring frame the writer guesses
            // a duration, even if the movie edit list is correct. Supply both on the sample.
            let format = try videoFormat ?? CMVideoFormatDescription(imageBuffer: buffer)
            videoFormat = format
            let timing = CMSampleTimingInfo(
                duration: frameDuration,
                presentationTimeStamp: CMTime(value: CMTimeValue(emitted), timescale: frameDuration.timescale),
                decodeTimeStamp: .invalid
            )
            let sample = try CMSampleBuffer(imageBuffer: buffer, formatDescription: format, sampleTiming: timing)
            guard input.append(sample) else {
                throw TimelapseExportError.encodingFailed(writer.error?.localizedDescription ?? "frame append failed")
            }
            emitted += 1
            // Report the first and last frame, but don't queue hundreds of stale UI updates.
            let now = ContinuousClock.now
            if emitted == outputFrameCount || now >= nextProgress {
                nextProgress = now + .milliseconds(100)
                await progress(TimelapseExportProgress(emittedFrames: emitted, totalFrames: outputFrameCount))
            }
            await Task.yield()
        }

        func finish() async throws {
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else {
                throw TimelapseExportError.encodingFailed(writer.error?.localizedDescription ?? "encoding did not complete")
            }
        }

        func cancel() {
            if writer.status == .writing { writer.cancelWriting() }
        }
    }

    private struct SendableImage: @unchecked Sendable {
        let value: CGImage
        init(_ value: CGImage) {
            self.value = value
        }
    }

    /// The smallest even-sized canvas that fits every frame (H.264/HEVC want even sides).
    /// Descriptor streaming makes this first pass constant-memory even for very large scopes.
    private static func canvasSize(
        for source: ExportFrameStream,
        destinationURL: URL,
        maxDimension: Int?
    ) async throws -> CGSize {
        var maxWidth = 0
        var maxHeight = 0
        var frameCount = 0
        let existingOutput = CaptureFileIdentity(following: destinationURL)
        var lastSource: URL?

        for try await frame in source.stream() {
            try Task.checkCancellation()
            frameCount += 1
            // A new output cannot overwrite a source. For replacements, compare identities
            // rather than spelling, once per consecutive group of frames in the same asset.
            if let existingOutput {
                let media = frame.videoURL ?? frame.url
                if media != lastSource {
                    guard CaptureFileIdentity(following: media) != existingOutput else { throw TimelapseExportError.destinationIsSource }
                    lastSource = media
                }
            }
            let size = if let known = frame.knownPixelSize {
                known
            } else {
                try await FrameReader.shared.pixelSize(for: frame.frameSource)
            }
            maxWidth = max(maxWidth, Int(size.width))
            maxHeight = max(maxHeight, Int(size.height))
        }

        try Task.checkCancellation()
        guard frameCount == source.count else {
            throw TimelapseExportError.sourceChanged(
                expectedFrameCount: source.count,
                actualFrameCount: frameCount
            )
        }
        guard maxWidth > 0, maxHeight > 0 else { throw TimelapseExportError.noFrames }
        if let cap = maxDimension, cap > 0 {
            let longest = max(maxWidth, maxHeight)
            if longest > cap {
                let scale = Double(cap) / Double(longest)
                maxWidth = Int((Double(maxWidth) * scale).rounded())
                maxHeight = Int((Double(maxHeight) * scale).rounded())
            }
        }

        return CGSize(width: max(2, maxWidth + maxWidth % 2), height: max(2, maxHeight + maxHeight % 2))
    }

    private static func temporaryOutputURL(for destinationURL: URL) -> URL {
        destinationURL.deletingLastPathComponent().appending(path: ".\(UUID()).partial.\(destinationURL.pathExtension)", directoryHint: .notDirectory)
    }

    /// A sibling temporary file makes the final rename atomic and keeps the previous destination
    /// intact if encoding, cancellation, or publication fails.
    private static func publish(_ temporaryURL: URL, to destinationURL: URL) throws {
        guard Darwin.rename(temporaryURL.path(percentEncoded: false), destinationURL.path(percentEncoded: false)) == 0 else {
            let code = errno
            throw TimelapseExportError.publishingFailed(String(cString: strerror(code)))
        }
    }

    private static func pixelBuffer(
        canvas: CGSize,
        pool: CVPixelBufferPool,
        draw: (CGContext) -> Void
    ) throws -> CVPixelBuffer {
        var bufferOut: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &bufferOut) == kCVReturnSuccess,
              let buffer = bufferOut
        else {
            throw TimelapseExportError.encodingFailed("could not allocate a frame buffer")
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(canvas.width),
            height: Int(canvas.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            throw TimelapseExportError.encodingFailed("could not create a drawing context")
        }

        draw(context)
        return buffer
    }

    /// Draw a single frame aspect-fit and centered. `alpha` enables crossfade dissolves;
    /// `clearBackground` paints black first (skip it when compositing a second image on top).
    private static func drawFrame(
        _ image: CGImage,
        in context: CGContext,
        canvas: CGSize,
        alpha: CGFloat = 1,
        clearBackground: Bool = true
    ) {
        if clearBackground {
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(origin: .zero, size: canvas))
        }

        let scale = min(canvas.width / CGFloat(image.width), canvas.height / CGFloat(image.height))
        let drawSize = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let origin = CGPoint(x: (canvas.width - drawSize.width) / 2, y: (canvas.height - drawSize.height) / 2)

        context.saveGState()
        context.setAlpha(alpha)
        context.draw(image, in: CGRect(origin: origin, size: drawSize))
        context.restoreGState()
    }

    /// Burn a timestamp into the bottom-left corner with a translucent pill behind it for
    /// legibility. Uses Core Text so it's safe to draw on the background encode task.
    private static func drawTimestamp(_ text: String, in context: CGContext, canvas: CGSize) {
        let fontSize = max(12, canvas.height * 0.028)
        let padding = fontSize * 0.6
        let inset = fontSize * 0.45

        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(
                "HelveticaNeue-Medium" as CFString, fontSize, nil
            ),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                red: 1, green: 1, blue: 1, alpha: 1
            ),
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attributes) as CFAttributedString
        )

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let pillHeight = ascent + descent + inset * 2
        let pillWidth = textWidth + inset * 2
        let pillRect = CGRect(x: padding, y: padding, width: pillWidth, height: pillHeight)

        context.saveGState()
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
        context.addPath(CGPath(roundedRect: pillRect, cornerWidth: inset, cornerHeight: inset, transform: nil))
        context.fillPath()

        context.textPosition = CGPoint(x: padding + inset, y: padding + inset + descent)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
