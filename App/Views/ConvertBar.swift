import ConverterCore
import SwiftUI

/// The bar under the list: a "Convert to" choice for each kind of file, any notices, and the
/// Convert or Cancel button.
struct ConvertBar: View {
    @Bindable var model: ConversionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.groups) { group in
                GroupChoice(model: model, group: group)
            }
            if model.groups.isEmpty {
                Text("None of these files can be converted.")
                    .foregroundStyle(.secondary)
            }
            if model.showsLayoutNotice {
                Label(ConversionModel.layoutNotice, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                if model.isConverting {
                    Button("Cancel", role: .cancel) { model.cancel() }
                        .keyboardShortcut(.cancelAction)
                }
                Button("Convert") { model.convert() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canConvert)
            }
        }
        .padding(14)
        .background(.bar)
    }
}

/// "3 images → Convert to [JPEG]".
struct GroupChoice: View {
    @Bindable var model: ConversionModel
    let group: ConversionModel.Group

    var body: some View {
        if group.formats.isEmpty {
            Text("\(group.family.describe(count: group.items.count).capitalizedFirst) have no format in common.")
                .foregroundStyle(.secondary)
        } else {
            Picker(selection: choice) {
                // Formats grouped under headings, such as Video, Images and Audio for a video.
                ForEach(sections, id: \.0) { family, formats in
                    Section(family.menuHeading) {
                        ForEach(formats) { format in
                            Text(format.displayName).tag(Optional(format))
                        }
                    }
                }
            } label: {
                Text("\(group.family.describe(count: group.items.count).capitalizedFirst) to")
            }
            .disabled(model.isConverting)
            .frame(maxWidth: 360, alignment: .leading)
        }
    }

    private var choice: Binding<OutputFormat?> {
        Binding(
            get: { model.chosenFormat(for: group) },
            set: { format in
                if let format { model.choose(format, for: group.family) }
            })
    }

    /// The group's formats split by the kind of file they make, keeping their order.
    private var sections: [(FileFamily, [OutputFormat])] {
        var order: [FileFamily] = []
        var byFamily: [FileFamily: [OutputFormat]] = [:]
        for format in group.formats {
            if byFamily[format.family] == nil { order.append(format.family) }
            byFamily[format.family, default: []].append(format)
        }
        return order.map { ($0, byFamily[$0] ?? []) }
    }
}

extension String {
    /// The string with its first letter in capitals: "3 images" stays, "audio" becomes "Audio".
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
