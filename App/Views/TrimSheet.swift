import AVKit
import ConverterCore
import SwiftUI

/// Asks which part of a video becomes the animated GIF, with the same trim controls as
/// QuickTime Player: drag the yellow handles, play to check, then Trim. Cancel skips the video,
/// and Use Whole Video skips trimming (macOS keeps Trim off until a handle has moved).
struct TrimSheet: View {
    let request: ConversionModel.TrimRequest
    @State private var answer: TrimAnswer

    init(request: ConversionModel.TrimRequest, finish: @escaping (ClosedRange<Double>?) -> Void) {
        self.request = request
        _answer = State(initialValue: TrimAnswer(finish))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose the part for the GIF")
                .font(.headline)
            Text(subtitle)
                .foregroundStyle(.secondary)
            TrimmingPlayer(url: request.url, answer: answer)
                .frame(minWidth: 640, minHeight: 380)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(
                "Drag the yellow handles to where the GIF should start and end, play it to check, then click "
                    + "Trim. Cancel skips this video. A GIF lasts at most 6 seconds: a longer part keeps its "
                    + "first 6 seconds."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Use Whole Video") { answer.give(0...Double.infinity) }
            }
        }
        .padding(20)
        .frame(width: 700)
    }

    private var subtitle: String {
        let name = request.url.lastPathComponent
        return request.count > 1 ? "\(name) (video \(request.position) of \(request.count))" : name
    }
}

/// The answer to one trim sheet, given once: by the trim bar's Trim or Cancel, or by Use Whole
/// Video. Whichever comes second is ignored, so the trim bar closing after Use Whole Video
/// can't be taken as Cancel for the next video.
@MainActor
final class TrimAnswer {
    private var finish: ((ClosedRange<Double>?) -> Void)?

    init(_ finish: @escaping (ClosedRange<Double>?) -> Void) {
        self.finish = finish
    }

    func give(_ range: ClosedRange<Double>?) {
        let finish = finish
        self.finish = nil
        finish?(range)
    }
}

/// macOS's video player, in trimming mode from the moment the video is ready.
private struct TrimmingPlayer: NSViewRepresentable {
    let url: URL
    let answer: TrimAnswer

    func makeCoordinator() -> Coordinator {
        Coordinator(answer: answer)
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = false
        view.player = AVPlayer(url: url)
        context.coordinator.startTrimming(in: view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        view.player?.pause()
    }

    @MainActor
    final class Coordinator {
        private let answer: TrimAnswer

        init(answer: TrimAnswer) {
            self.answer = answer
        }

        /// Trimming can start once the view is on screen and the video has loaded, so this waits
        /// for both, for up to five seconds. If it never can (an unusual video), the whole video
        /// is used, as the wheel does.
        func startTrimming(in view: AVPlayerView) {
            Task { [weak self, weak view] in
                for _ in 0..<100 {
                    guard let view else { return }
                    if view.window != nil && view.canBeginTrimming {
                        let result = await view.beginTrimming()
                        self?.report(result, from: view)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                self?.answer.give(0...Double.infinity)
            }
        }

        /// Trim reports the part between the handles; Cancel reports nothing.
        private func report(_ result: AVPlayerViewTrimResult, from view: AVPlayerView) {
            guard result == .okButton, let item = view.player?.currentItem else {
                answer.give(nil)
                return
            }
            let start = item.reversePlaybackEndTime.isNumeric ? item.reversePlaybackEndTime.seconds : 0
            let end = item.forwardPlaybackEndTime.isNumeric ? item.forwardPlaybackEndTime.seconds : .infinity
            answer.give(start...max(end, start))
        }
    }
}
