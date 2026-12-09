// Makes a folder of small sample files for checking Converter by hand, with content that shows
// at a glance whether a conversion is right. See docs/manual-test-checklist.md.
//
// Usage: make samples                (writes to ~/Desktop/Converter samples)
//        make samples SAMPLES=<folder>
//
// Only Apple's frameworks are used; nothing is downloaded.

import AVFoundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

struct SampleError: Error, CustomStringConvertible {
    let description: String
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    print("Usage: swift scripts/make-sample-files.swift <folder>")
    exit(2)
}
let folder = URL(filePath: (arguments[1] as NSString).expandingTildeInPath, directoryHint: .isDirectory)
if let existing = try? FileManager.default.contentsOfDirectory(atPath: folder.path), !existing.isEmpty {
    print("\(folder.path) already has files in it. Choose a new folder, so nothing is overwritten.")
    exit(1)
}
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func file(_ name: String) -> URL {
    folder.appending(path: name)
}

// MARK: - Images

/// 400 × 200 pixels: red top left, green top right, blue bottom left, yellow bottom right.
/// A flipped, rotated, cropped or recoloured result is easy to spot.
func pattern() throws -> CGImage {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
            data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw SampleError(description: "Couldn't draw the image") }
    // Core Graphics counts up from the bottom.
    let quarters: [(CGRect, [CGFloat])] = [
        (CGRect(x: 0, y: 100, width: 200, height: 100), [1, 0, 0]),
        (CGRect(x: 200, y: 100, width: 200, height: 100), [0, 0.8, 0]),
        (CGRect(x: 0, y: 0, width: 200, height: 100), [0, 0, 1]),
        (CGRect(x: 200, y: 0, width: 200, height: 100), [1, 0.9, 0]),
    ]
    for (rect, rgb) in quarters {
        context.setFillColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
        context.fill(rect)
    }
    guard let image = context.makeImage() else { throw SampleError(description: "Couldn't draw the image") }
    return image
}

let image = try pattern()
for (name, type) in [
    ("pattern.png", UTType.png), ("pattern.jpg", .jpeg), ("pattern.heic", .heic), ("pattern.tiff", .tiff),
    ("pattern.gif", .gif), ("pattern.bmp", .bmp), ("pattern.avif", UTType("public.avif") ?? .png),
] {
    guard let destination = CGImageDestinationCreateWithURL(file(name) as CFURL, type.identifier as CFString, 1, nil)
    else {
        print("Skipped \(name): this Mac can't write it.")
        continue
    }
    CGImageDestinationAddImage(destination, image, nil)
    if !CGImageDestinationFinalize(destination) {
        print("Skipped \(name): this Mac can't write it.")
    }
}

// MARK: - Documents

/// A heading, styled words, a link, a right-aligned date, a bulleted list, characters from other
/// scripts, and 60 numbered lines so the PDF runs onto a second page.
func document() -> NSAttributedString {
    let text = NSMutableAttributedString()
    let body = NSFont(name: "Helvetica Neue", size: 12) ?? NSFont.systemFont(ofSize: 12)
    func add(_ string: String, _ attributes: [NSAttributedString.Key: Any] = [:]) {
        text.append(NSAttributedString(string: string, attributes: [.font: body].merging(attributes) { $1 }))
    }
    add("Converter sample document\n", [.font: NSFont.boldSystemFont(ofSize: 20)])
    add("Plain, ")
    add("bold", [.font: NSFontManager.shared.convert(body, toHaveTrait: .boldFontMask)])
    add(", ")
    add("italic", [.font: NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)])
    add(", red", [.foregroundColor: NSColor.systemRed])
    add(" and a link: ")
    add("example.com", [.link: URL(string: "https://example.com") as Any])
    add("\n")

    let dated = NSMutableParagraphStyle()
    dated.tabStops = [NSTextTab(textAlignment: .right, location: 430)]
    add("Role on the left\tJan 2024 – Present\n", [.paragraphStyle: dated])

    let list = NSMutableParagraphStyle()
    list.textLists = [NSTextList(markerFormat: .disc, options: 0)]
    list.tabStops = [NSTextTab(textAlignment: .left, location: 11), NSTextTab(textAlignment: .left, location: 36)]
    list.headIndent = 36
    for item in [
        "First bullet", "Second bullet, long enough to wrap onto a second line so the indent shows", "Third bullet",
    ] {
        add("\t•\t\(item)\n", [.paragraphStyle: list])
    }
    add("Other scripts: café, 写字, Ελληνικά, ✓\n")
    for line in 1...60 {
        add("Line \(line) of 60\n")
    }
    return text
}

let words = document()
let whole = NSRange(location: 0, length: words.length)
for (name, type) in [
    ("document.rtf", NSAttributedString.DocumentType.rtf), ("document.docx", .officeOpenXML),
    ("document.odt", .openDocument), ("document.html", .html),
] {
    try words.data(from: whole, documentAttributes: [.documentType: type]).write(to: file(name))
}
try Data(words.string.utf8).write(to: file("document.txt"))

// MARK: - Markdown, subtitles and tables

try Data(
    """
    # Converter sample notes

    Some **bold**, some *italic*, some `code` and a [link](https://example.com).

    - First bullet
    - Second bullet
      - A bullet inside it

    1. Step one
    2. Step two

    ```
    let answer = 42
    ```

    """.utf8
).write(to: file("notes.md"))

/// Three cues, 2 seconds apart: the second over two lines with italics, the third past an hour.
try Data(
    """
    1
    00:00:01,000 --> 00:00:03,000
    First line of dialogue

    2
    00:00:04,500 --> 00:00:06,000
    <i>Second</i>, over
    two lines

    3
    01:00:00,000 --> 01:00:02,250
    Past the first hour & still right

    """.utf8
).write(to: file("subtitles.srt"))
try Data(
    """
    WEBVTT

    00:00:01.000 --> 00:00:03.000 align:start
    First line of dialogue

    00:00:04.500 --> 00:00:06.000
    <i>Second</i>, over
    two lines

    01:00:00.000 --> 01:00:02.250
    Past the first hour &amp; still right

    """.utf8
).write(to: file("subtitles.vtt"))

/// Fields with a comma, quotes, a line break and accents: each must stay in its own cell.
try Data(
    "Item,Note,Price\r\n\"Coffee, large\",\"Said \"\"hot\"\"\",3.50\r\n\"Two\nlines\",Café,4\r\n".utf8
).write(to: file("table.csv"))
try Data("Item\tNote\tPrice\r\nTea\tGreen, hot\t2.80\r\nCake\t写字\t5\r\n".utf8).write(to: file("table.tsv"))

// MARK: - PDF

/// Three Letter-size pages, each saying which page it is.
func pdf() throws -> Data {
    let data = NSMutableData()
    var page = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil)
    else { throw SampleError(description: "Couldn't make the PDF") }
    for number in 1...3 {
        context.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(string: "Page \(number) of 3", attributes: [.font: NSFont.boldSystemFont(ofSize: 48)])
            .draw(at: CGPoint(x: 72, y: 660))
        NSAttributedString(
            string: "This text should copy out of the PDF as words.",
            attributes: [.font: NSFont.systemFont(ofSize: 14)]
        ).draw(at: CGPoint(x: 72, y: 620))
        NSGraphicsContext.current = nil
        context.endPDFPage()
    }
    context.closePDF()
    return data as Data
}

try pdf().write(to: file("pages.pdf"))

// MARK: - Audio

/// Two seconds of a 440 Hz tone in the left ear only: a swapped or mixed-down result is easy to
/// hear.
func writeTone(to url: URL, settings: [String: Any]) throws {
    let output = try AVAudioFile(
        forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let frames = AVAudioFrameCount(44_100 * 2)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: frames),
        let channels = buffer.floatChannelData
    else { throw SampleError(description: "Couldn't make the sound") }
    buffer.frameLength = frames
    for frame in 0..<Int(frames) {
        channels[0][frame] = Float(sin(2 * Double.pi * 440 * Double(frame) / 44_100) * 0.4)
        channels[1][frame] = 0
    }
    try output.write(from: buffer)
}

let pcm: [String: Any] = [
    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
]
try writeTone(to: file("tone.wav"), settings: pcm.merging([AVLinearPCMIsBigEndianKey: false]) { $1 })
try writeTone(to: file("tone.aiff"), settings: pcm.merging([AVLinearPCMIsBigEndianKey: true]) { $1 })
try writeTone(to: file("tone.caf"), settings: pcm.merging([AVLinearPCMIsBigEndianKey: false]) { $1 })
try writeTone(
    to: file("tone.m4a"),
    settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2])
try writeTone(
    to: file("tone.flac"),
    settings: [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2])

// MARK: - Video

/// Three seconds, 640 × 360: red on the left, blue on the right, and a large number counting
/// 1, 2, 3. A flipped, squashed, reordered or cut result is easy to spot.
func writeCountdown(to url: URL) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360,
        ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? SampleError(description: "Couldn't make the video") }
    writer.startSession(atSourceTime: .zero)

    for frame in 0..<30 {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writer.error ?? SampleError(description: "Video failed") }
            usleep(2_000)
        }
        guard let pool = adaptor.pixelBufferPool else { throw SampleError(description: "Couldn't make the video") }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let pixels = made else { throw SampleError(description: "Couldn't make the video") }
        CVPixelBufferLockBaseAddress(pixels, [])
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixels), width: 640, height: 360, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw SampleError(description: "Couldn't make the video") }
        context.setFillColor(red: 0.9, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 360))
        context.setFillColor(red: 0, green: 0.2, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 320, y: 0, width: 320, height: 360))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(
            string: "\(frame / 10 + 1)",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 160), .foregroundColor: NSColor.white]
        ).draw(at: CGPoint(x: 275, y: 90))
        NSGraphicsContext.current = nil
        CVPixelBufferUnlockBaseAddress(pixels, [])
        adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { throw writer.error ?? SampleError(description: "Video failed") }
}

/// The countdown with the tone added, as MP4, to check "sound alone" and that sound survives.
func addSound(video: URL, sound: URL, to url: URL) async throws {
    let composition = AVMutableComposition()
    let length = CMTime(value: 3, timescale: 1)
    for (source, type) in [(video, AVMediaType.video), (sound, .audio)] {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: type).first,
            let target = composition.addMutableTrack(
                withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw SampleError(description: "Couldn't add the sound") }
        let duration = try await asset.load(.duration)
        try target.insertTimeRange(CMTimeRange(start: .zero, duration: min(duration, length)), of: track, at: .zero)
    }
    guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
        throw SampleError(description: "Couldn't add the sound")
    }
    try await export.export(to: url, as: .mp4)
}

try writeCountdown(to: file("countdown.mov"))
try await addSound(video: file("countdown.mov"), sound: file("tone.m4a"), to: file("countdown-with-sound.mp4"))

print("Made sample files in \(folder.path)")
