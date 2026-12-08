import AppKit
import SwiftUI

/// One file in the list: its icon, name, kind and size, and how its conversion is going.
struct FileRow: View {
    let item: ConversionModel.Item

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path(percentEncoded: false)))
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(isProblem ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(2)
            }

            Spacer(minLength: 8)
            status
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(detail)")
    }

    /// The second line: kind and size, or what went wrong.
    private var detail: String {
        if let problem = item.problem {
            return problem
        }
        if case .failed(let message) = item.status {
            return message
        }
        if case .done(let result) = item.status {
            return "Saved as \(result.lastPathComponent)"
        }
        let size = item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        return [item.typeName, size].compactMap(\.self).joined(separator: " · ")
    }

    private var isProblem: Bool {
        if item.problem != nil { return true }
        if case .failed = item.status { return true }
        return false
    }

    @ViewBuilder
    private var status: some View {
        switch item.status {
        case .waiting:
            EmptyView()
        case .converting(let fraction):
            ProgressView(value: fraction)
                .frame(width: 90)
                .accessibilityLabel("Converting")
                .accessibilityValue("\(Int(fraction * 100)) percent")
        case .done(let result):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Done")
                Button("Show in Finder", systemImage: "magnifyingglass") {
                    NSWorkspace.shared.activateFileViewerSelecting([result])
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Show \(result.lastPathComponent) in Finder")
            }
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .accessibilityLabel("Failed")
        case .cancelled:
            Text("Cancelled")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
