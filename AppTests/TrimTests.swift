import ConverterCore
import Foundation
import ImageIO
import Testing

@testable import Converter

/// Videos becoming animated GIFs ask which part to use first, through the window's model.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct TrimTests {
    private func makeModel() -> ConversionModel {
        ConversionModel(runner: JobRunner(registry: .standard), options: { ConversionOptions() })
    }

    @Test func asksForThePartThenMakesAGIFOfJustThatPart() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            let video = try await makeVideo("clip.mov", in: folder, seconds: 3)
            let note = try makeTextFile("note.txt", in: folder)
            model.add([video, note])
            model.choose(VideoFormats.gif, for: .video)
            model.choose(DocumentFormats.pdf, for: .document)

            model.convert()
            // The note converts at once; the video waits for its part.
            let request = try #require(model.trimRequest)
            #expect(request.url.standardizedFileURL == video.standardizedFileURL)
            #expect(request.position == 1 && request.count == 1)
            #expect(!model.canConvert)
            await model.waitUntilFinished()
            #expect(try fileNames(in: folder) == ["clip.mov", "note.pdf", "note.txt"])

            model.finishTrim(1.0...2.0)
            #expect(model.trimRequest == nil)
            await model.waitUntilFinished()
            let gif = folder.appending(path: "clip.gif")
            let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 15)  // One second at 15 frames a second.
        }
    }

    @Test func asksAboutEachVideoInTurnAndCancelSkipsOne() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            model.add([
                try await makeVideo("first.mov", in: folder), try await makeVideo("second.mov", in: folder),
            ])
            model.choose(VideoFormats.gif, for: .video)
            model.convert()

            let first = try #require(model.trimRequest)
            #expect(first.position == 1 && first.count == 2)
            model.finishTrim(nil)  // Cancel: skip this video.
            let second = try #require(model.trimRequest)
            #expect(second.position == 2 && second.count == 2 && second.id != first.id)
            model.finishTrim(0...Double.infinity)  // The whole video.
            await model.waitUntilFinished()

            #expect(try fileNames(in: folder).filter { $0.hasSuffix(".gif") }.count == 1)
            let statuses = model.items.map(\.status)
            #expect(statuses.contains { if case .cancelled = $0 { true } else { false } })
            #expect(statuses.contains { if case .done = $0 { true } else { false } })
        }
    }

    @Test func wheelDropsAskForThePartTooAndQueueUp() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            var asked = 0
            model.onTrimRequested = { asked += 1 }
            let first = try await makeVideo("first.mov", in: folder, seconds: 3)
            let second = try await makeVideo("second.mov", in: folder)

            model.convert([first], to: VideoFormats.gif, notifyOnFailure: true)
            #expect(asked == 1)  // The app is told to show the window.
            #expect(model.trimRequest?.url.standardizedFileURL == first.standardizedFileURL)
            #expect(model.trimRequest?.count == 1)

            // Another drop while the window is asking joins the line, without asking again.
            model.convert([second], to: VideoFormats.gif, notifyOnFailure: true)
            #expect(asked == 1)
            #expect(model.trimRequest?.url.standardizedFileURL == first.standardizedFileURL)
            #expect(model.trimRequest?.position == 1 && model.trimRequest?.count == 2)

            model.finishTrim(0.0...1.0)
            #expect(model.trimRequest?.url.standardizedFileURL == second.standardizedFileURL)
            #expect(model.trimRequest?.position == 2 && model.trimRequest?.count == 2)
            model.finishTrim(nil)
            #expect(model.trimRequest == nil)
            await model.waitUntilFinished()
            #expect(try fileNames(in: folder) == ["first.gif", "first.mov", "second.mov"])

            // The next drop starts counting again, and asks for the window again.
            model.convert([second], to: VideoFormats.gif, notifyOnFailure: true)
            #expect(asked == 2 && model.trimRequest?.count == 1)
        }
    }

    @Test func otherVideoFormatsDontAsk() async throws {
        try await withTemporaryFolder { folder in
            let model = makeModel()
            model.add([try await makeVideo("clip.mov", in: folder)])
            model.choose(VideoFormats.mp4H264, for: .video)
            model.convert()
            #expect(model.trimRequest == nil)
            await model.waitUntilFinished()
            #expect(try fileNames(in: folder) == ["clip.mov", "clip.mp4"])
        }
    }
}
