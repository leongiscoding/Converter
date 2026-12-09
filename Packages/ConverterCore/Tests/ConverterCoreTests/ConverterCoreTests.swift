import Testing

@testable import ConverterCore

@Test func engineReportsItsVersion() {
    #expect(ConverterCore.version == "0.1.2")
}
