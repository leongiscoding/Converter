import Testing

@testable import Converter

@MainActor
@Test func windowShowsTheEngineVersion() {
    #expect(ContentView.engineLabel == "Engine 0.1.0")
}
