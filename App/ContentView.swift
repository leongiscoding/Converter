import AppKit
import ConverterCore
import SwiftUI

/// The main window: drop files in, choose formats, convert.
struct ContentView: View {
    @Bindable var model: ConversionModel
    @State private var choosingFiles = false
    @State private var dropTargeted = false
    @State private var selection: Set<ConversionModel.Item.ID> = []

    var body: some View {
        VStack(spacing: 0) {
            if model.items.isEmpty {
                DropPrompt(chooseFiles: { choosingFiles = true })
            } else {
                fileList
                Divider()
                ConvertBar(model: model)
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        // With the window open, Converter is an ordinary app with a Dock icon. Closed, it carries
        // on in the menu bar only, ready for the wheel, like other menu bar utilities.
        .onAppear { NSApp.setActivationPolicy(.regular) }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: {
            dropTargeted = $0
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        // Videos becoming animated GIFs ask which part to use, one at a time.
        .sheet(isPresented: Binding(get: { model.trimRequest != nil }, set: { _ in })) {
            if let request = model.trimRequest {
                TrimSheet(request: request) { model.finishTrim($0) }
                    .id(request.id)
                    .interactiveDismissDisabled()
            }
        }
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) {
            result in
            if case .success(let urls) = result {
                model.add(urls)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button("Add Files…", systemImage: "plus") { choosingFiles = true }
                    .keyboardShortcut("o")
                    .help("Choose files to convert (⌘O)")
                Button("Clear List", systemImage: "trash") {
                    model.clear()
                    selection = []
                }
                .disabled(model.items.isEmpty || model.isConverting)
                .help("Remove every file from the list")
            }
        }
    }

    private var fileList: some View {
        List(selection: $selection) {
            ForEach(model.items) { item in
                FileRow(item: item)
            }
        }
        // Delete or Backspace removes the selected files from the list (never from the disk).
        .onDeleteCommand {
            model.remove(selection)
            selection = []
        }
    }
}

/// What the window shows before any file is added.
struct DropPrompt: View {
    let chooseFiles: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Drop files here to convert them")
                .font(.title3)
            Text("Images, documents, PDFs, audio and video. Files never leave this Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Choose Files…", action: chooseFiles)
                .controlSize(.large)
                .padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview("Empty") {
    ContentView(model: ConversionModel())
}

#Preview("With files") {
    // Files every Mac has: a picture that converts, and a font that can't.
    let model = ConversionModel()
    model.add([
        URL(filePath: "/System/Library/CoreServices/Finder.app/Contents/Resources/Finder.icns"),
        URL(filePath: "/System/Library/Fonts/Helvetica.ttc"),
    ])
    return ContentView(model: model)
}
