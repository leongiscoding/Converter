import ConverterCore
import SwiftUI

/// Placeholder window for Phase 0. The drop zone and job list arrive in Phase 6.
struct ContentView: View {
    static let engineLabel = "Engine \(ConverterCore.version)"

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Converter")
                .font(.title2)
            Text(Self.engineLabel)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 360, minHeight: 260)
        .padding()
    }
}
