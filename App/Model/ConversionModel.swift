import ConverterCore
import Foundation
import Observation
import UniformTypeIdentifiers

/// Everything the main window shows and does, kept apart from the views so tests can drive it
/// without clicking.
///
/// Files are grouped by kind (images, documents, audio and so on). Each group has its own
/// "Convert to" choice, because a photo and a song have no format in common. One Convert runs
/// every group.
@MainActor
@Observable
final class ConversionModel {
    /// Where a file is in its conversion.
    enum Status: Equatable {
        case waiting
        /// Converting, with progress from 0 to 1.
        case converting(Double)
        /// Finished; the result is at this address.
        case done(URL)
        /// Failed, with a message for the person.
        case failed(String)
        case cancelled
    }

    /// One file in the list.
    struct Item: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        /// The file, ready to convert, or `nil` if it can't be converted.
        let input: InputFile?
        /// Why the file can't be converted, if it can't.
        let problem: String?
        /// A description such as "PNG image".
        let typeName: String
        /// The size in bytes, if known.
        let size: Int64?
        var status: Status = .waiting

        var name: String { url.lastPathComponent }
        var family: FileFamily? { problem == nil ? input?.family : nil }
    }

    /// The files of one kind, and the formats they can all become.
    struct Group: Identifiable, Equatable {
        let family: FileFamily
        let items: [Item]
        let formats: [OutputFormat]
        var id: FileFamily { family }
    }

    /// How many conversions run at the same time. Big videos use a lot of the computer, so a
    /// few at a time finishes a batch sooner than all at once.
    static let simultaneousJobs = 2

    private(set) var items: [Item] = []
    private(set) var isConverting = false
    /// The chosen format for each kind of file.
    private var choices: [FileFamily: OutputFormat] = [:]

    @ObservationIgnored let runner: JobRunner
    /// Told about failed conversions that asked to be reported: the file's name and the reason.
    @ObservationIgnored var onFailure: (String, String) -> Void = { _, _ in }
    /// Reads the current settings when a conversion starts.
    @ObservationIgnored private let options: () -> ConversionOptions

    init(
        runner: JobRunner = JobRunner(registry: .standard),
        options: @escaping () -> ConversionOptions = { AppSettings.options() }
    ) {
        self.runner = runner
        self.options = options
    }

    // MARK: - Adding and removing files

    /// Adds files to the list, skipping ones already in it.
    func add(_ urls: [URL]) {
        let known = Set(items.map(\.url.standardizedFileURL))
        for url in urls where !known.contains(url.standardizedFileURL) {
            items.append(makeItem(for: url))
        }
    }

    func remove(_ ids: Set<Item.ID>) {
        guard !isConverting else { return }
        items.removeAll { ids.contains($0.id) }
    }

    func clear() {
        guard !isConverting else { return }
        items.removeAll()
    }

    private func makeItem(for url: URL) -> Item {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        let typeName = values?.contentType?.localizedDescription ?? url.pathExtension.uppercased()
        let size = values?.fileSize.map(Int64.init)
        do {
            let input = try InputFile(url: url)
            let convertible =
                !runner.registry.outputFormats(for: input).isEmpty
                || !runner.registry.combinedFormats(for: [input, input]).isEmpty
            let problem =
                convertible
                ? nil
                : InputFile.isCopyProtectedType(url)
                    ? InputFile.copyProtectedReason : "This kind of file can't be converted."
            return Item(url: url, input: input, problem: problem, typeName: typeName, size: size)
        } catch {
            return Item(url: url, input: nil, problem: error.localizedDescription, typeName: typeName, size: size)
        }
    }

    // MARK: - Groups and choices

    /// The files that can be converted, grouped by kind, in the order kinds first appear.
    var groups: [Group] {
        var order: [FileFamily] = []
        var byFamily: [FileFamily: [Item]] = [:]
        for item in items {
            guard let family = item.family else { continue }
            if byFamily[family] == nil { order.append(family) }
            byFamily[family, default: []].append(item)
        }
        return order.map { family in
            let members = byFamily[family] ?? []
            return Group(family: family, items: members, formats: formats(for: members))
        }
    }

    /// The formats every one of `items` can become, plus "Combined PDF" and the like for two or
    /// more files.
    private func formats(for items: [Item]) -> [OutputFormat] {
        let inputs = items.compactMap(\.input)
        var formats = runner.registry.commonOutputFormats(for: inputs)
        if inputs.count > 1 {
            formats += runner.registry.combinedFormats(for: inputs)
        }
        return formats
    }

    /// The format chosen for `group`: the one picked, or the first offered.
    func chosenFormat(for group: Group) -> OutputFormat? {
        if let choice = choices[group.family], group.formats.contains(choice) {
            return choice
        }
        return group.formats.first
    }

    func choose(_ format: OutputFormat, for family: FileFamily) {
        choices[family] = format
    }

    /// Whether the layout notice should show: Word, old Word and OpenDocument files can lose
    /// complex layout, and the conversion itself won't say so (PLAN.md, decision 6).
    var showsLayoutNotice: Bool {
        items.contains { item in
            guard item.family == .document, let type = item.input?.contentType else { return false }
            return Self.layoutSensitiveTypes.contains { type.conforms(to: $0) }
        }
    }

    static let layoutNotice = "Complex layouts like columns, headers and footnotes may be simplified."

    private static let layoutSensitiveTypes = [
        "org.openxmlformats.wordprocessingml.document", "com.microsoft.word.doc", "org.oasis-open.opendocument.text",
    ].compactMap { UTType($0) }

    var canConvert: Bool {
        !isConverting && trimRequest == nil && groups.contains { chosenFormat(for: $0) != nil }
    }

    // MARK: - Choosing the part of a video for a GIF

    /// A video waiting for you to choose which part becomes an animated GIF.
    struct TrimRequest: Identifiable, Equatable {
        let id: Item.ID
        let url: URL
        /// Which of the videos waiting this is, counting from 1, and how many there are.
        let position: Int
        let count: Int
    }

    /// The video whose part the window is asking for, or `nil` when it isn't asking.
    private(set) var trimRequest: TrimRequest?
    /// GIF jobs waiting for their part to be chosen, in order.
    @ObservationIgnored private var awaitingTrim: [Job] = []
    @ObservationIgnored private var trimCount = 0
    /// Called when the model starts asking which part of a video to use, so the app can show
    /// the window and come to the front: after a wheel drop, the window may be closed.
    @ObservationIgnored var onTrimRequested: () -> Void = {}

    /// Called when you've chosen the part of the video in `trimRequest`: converts that part to a
    /// GIF, or, for `nil`, skips the video. Then asks about the next one.
    func finishTrim(_ range: ClosedRange<Double>?) {
        guard !awaitingTrim.isEmpty else { return }
        var job = awaitingTrim.removeFirst()
        if let range {
            job.timeRange = range
            enqueue([job])
        } else {
            setStatus(.cancelled, for: job.ids)
        }
        askForNextTrim()
    }

    /// Adds GIF jobs to those waiting for their part, and starts asking if it wasn't already.
    /// Videos dropped on the wheel while the window is asking join the end of the line.
    private func askForParts(of jobs: [Job]) {
        guard !jobs.isEmpty else { return }
        awaitingTrim += jobs
        trimCount += jobs.count
        let wasAsking = trimRequest != nil
        askForNextTrim()
        if !wasAsking {
            onTrimRequested()
        }
    }

    private func askForNextTrim() {
        guard let job = awaitingTrim.first, let id = job.ids.first, let input = job.inputs.first else {
            trimRequest = nil
            trimCount = 0
            return
        }
        trimRequest = TrimRequest(
            id: id, url: input.url, position: trimCount - awaitingTrim.count + 1, count: trimCount)
    }

    /// Videos becoming animated GIFs ask which part to use first; nothing else does.
    private static func asksForPart(_ job: Job) -> Bool {
        !job.combines && job.format == VideoFormats.gif && job.inputs.first?.family == .video
    }

    // MARK: - Converting

    /// One piece of work: a file to convert, or several files to combine into one.
    private struct Job: Sendable {
        let ids: [Item.ID]
        let inputs: [InputFile]
        let format: OutputFormat
        let combines: Bool
        /// Conversions started from the wheel report failures as a notification, because the
        /// window may not be on screen.
        var notifiesOnFailure = false
        /// The part of a video to use, for animated GIFs.
        var timeRange: ClosedRange<Double>?
    }

    /// Converts every file that can be converted, with each group's chosen format. Videos
    /// becoming animated GIFs first ask which part to use (`trimRequest`); the rest start now.
    func convert() {
        guard canConvert else { return }
        let jobs = makeJobs()
        enqueue(jobs.filter { !Self.asksForPart($0) })
        askForParts(of: jobs.filter(Self.asksForPart))
    }

    /// Converts `urls` to `format`, adding them to the list first. Used by the convert wheel, so
    /// it works while other conversions are running.
    func convert(_ urls: [URL], to format: OutputFormat, notifyOnFailure: Bool = false) {
        add(urls)
        let wanted = Set(urls.map(\.standardizedFileURL))
        let chosen = items.filter { wanted.contains($0.url.standardizedFileURL) && $0.family != nil }
        let inputs = chosen.compactMap(\.input)
        guard !inputs.isEmpty else { return }
        if runner.registry.combinedFormats(for: inputs).contains(format) {
            enqueue([
                Job(
                    ids: chosen.map(\.id), inputs: inputs, format: format, combines: true,
                    notifiesOnFailure: notifyOnFailure)
            ])
        } else {
            let jobs = chosen.compactMap { item in
                item.input.map {
                    Job(
                        ids: [item.id], inputs: [$0], format: format, combines: false,
                        notifiesOnFailure: notifyOnFailure)
                }
            }
            // Videos becoming GIFs ask which part to use, as they do from the window.
            enqueue(jobs.filter { !Self.asksForPart($0) })
            askForParts(of: jobs.filter(Self.asksForPart))
        }
    }

    /// Stops the conversions in progress, and doesn't start the waiting ones.
    func cancel() {
        setStatus(.cancelled, for: awaitingTrim.flatMap(\.ids))
        awaitingTrim.removeAll()
        trimRequest = nil
        trimCount = 0
        let waiting = pending.flatMap(\.ids)
        pending.removeAll()
        queued.subtract(waiting)
        setStatus(.cancelled, for: waiting)
        for task in running.values {
            task.cancel()
        }
        updateConverting()
    }

    /// Waits until every conversion has finished. Used by tests.
    func waitUntilFinished() async {
        while isConverting {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// How many files are waiting or converting, for the menu bar.
    var activeCount: Int {
        items.filter { item in
            switch item.status {
            case .waiting, .converting: queued.contains(item.id)
            default: false
            }
        }
        .count
    }

    /// How far the current conversions have got together, from 0 to 1, or `nil` when nothing is
    /// converting. Waiting files count as 0, so the figure only grows as work is done.
    var overallProgress: Double? {
        let fractions = items.compactMap { item -> Double? in
            switch item.status {
            case .waiting: queued.contains(item.id) ? 0 : nil
            case .converting(let fraction): fraction
            default: nil
            }
        }
        guard !fractions.isEmpty else { return nil }
        return fractions.reduce(0, +) / Double(fractions.count)
    }

    // MARK: - The queue

    /// Jobs not started yet, in order.
    @ObservationIgnored private var pending: [Job] = []
    /// Every file from the moment it's queued until its job ends, including the moment between
    /// leaving `pending` and starting to convert.
    @ObservationIgnored private var queued: Set<Item.ID> = []
    /// Jobs in progress, by the job's first file, so Cancel can stop them.
    @ObservationIgnored private var running: [Item.ID: Task<Void, Never>] = [:]
    /// Settings are read when a batch is queued, so a batch uses one set of settings throughout.
    @ObservationIgnored private var jobOptions: [Item.ID: ConversionOptions] = [:]

    private func enqueue(_ jobs: [Job]) {
        guard !jobs.isEmpty else { return }
        let options = options()
        for job in jobs {
            setStatus(.waiting, for: job.ids)
            if let first = job.ids.first {
                jobOptions[first] = options
            }
        }
        pending += jobs
        queued.formUnion(jobs.flatMap(\.ids))
        startWaitingJobs()
    }

    /// Starts waiting jobs until `simultaneousJobs` are running.
    private func startWaitingJobs() {
        while running.count < Self.simultaneousJobs, !pending.isEmpty {
            let job = pending.removeFirst()
            guard let key = job.ids.first else { continue }
            var options = jobOptions.removeValue(forKey: key) ?? ConversionOptions()
            options.timeRange = job.timeRange
            let runner = runner
            running[key] = Task {
                await self.run(job, runner: runner, options: options)
                self.queued.subtract(job.ids)
                self.running[key] = nil
                self.startWaitingJobs()
            }
        }
        updateConverting()
    }

    private func updateConverting() {
        isConverting = !running.isEmpty || !pending.isEmpty
    }

    private func makeJobs() -> [Job] {
        groups.flatMap { group -> [Job] in
            guard let format = chosenFormat(for: group) else { return [] }
            let inputs = group.items.compactMap(\.input)
            if runner.registry.combinedFormats(for: inputs).contains(format) {
                return [Job(ids: group.items.map(\.id), inputs: inputs, format: format, combines: true)]
            }
            return group.items.compactMap { item in
                item.input.map { Job(ids: [item.id], inputs: [$0], format: format, combines: false) }
            }
        }
    }

    private func run(_ job: Job, runner: JobRunner, options: ConversionOptions) async {
        setStatus(.converting(0), for: job.ids)
        let ids = job.ids
        // Progress arrives on other threads; hand it to the main actor, where the window lives.
        let progress: ProgressHandler = { [weak self] fraction in
            Task { @MainActor in self?.advance(ids, to: fraction) }
        }
        do {
            let result =
                if job.combines {
                    try await runner.combine(job.inputs, to: job.format, options: options, progress: progress)
                } else {
                    try await runner.run(job.inputs[0], to: job.format, options: options, progress: progress)
                }
            setStatus(.done(result), for: ids)
        } catch ConversionError.cancelled {
            setStatus(.cancelled, for: ids)
        } catch {
            setStatus(.failed(error.localizedDescription), for: ids)
            if job.notifiesOnFailure {
                onFailure(job.inputs.first?.url.lastPathComponent ?? "A file", error.localizedDescription)
            }
        }
    }

    private func setStatus(_ status: Status, for ids: [Item.ID]) {
        for index in items.indices where ids.contains(items[index].id) {
            items[index].status = status
        }
    }

    /// Moves progress forward. Updates can arrive out of order, or after the job has finished,
    /// so progress only ever grows, and only while converting.
    private func advance(_ ids: [Item.ID], to fraction: Double) {
        for index in items.indices where ids.contains(items[index].id) {
            if case .converting(let current) = items[index].status, fraction > current {
                items[index].status = .converting(fraction)
            }
        }
    }
}

extension FileFamily {
    /// How a group of this kind is named in the window, such as "3 images".
    func describe(count: Int) -> String {
        let (one, many) =
            switch self {
            case .image: ("image", "images")
            case .video: ("video", "videos")
            case .audio: ("audio file", "audio files")
            case .document: ("document", "documents")
            case .pdf: ("PDF", "PDFs")
            case .subtitles: ("subtitle file", "subtitle files")
            case .table: ("table", "tables")
            }
        return "\(count) \(count == 1 ? one : many)"
    }

    /// The heading for formats of this kind in the "Convert to" menu.
    var menuHeading: String {
        switch self {
        case .image: "Images"
        case .video: "Video"
        case .audio: "Audio"
        case .document: "Documents"
        case .pdf: "PDF"
        case .subtitles: "Subtitles"
        case .table: "Tables"
        }
    }
}
