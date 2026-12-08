import Testing

@testable import ConverterCore

struct OutputNamerTests {
    @Test(arguments: [
        (1, "photo.jpg"),
        (2, "photo 2.jpg"),
        (12, "photo 12.jpg"),
    ])
    func numbersLaterAttemptsLikeFinder(attempt: Int, expected: String) {
        #expect(OutputNamer.name(base: "photo", fileExtension: "jpg", attempt: attempt) == expected)
    }

    @Test func leavesOutTheDotWhenThereIsNoExtension() {
        #expect(OutputNamer.name(base: "notes", fileExtension: "", attempt: 1) == "notes")
        #expect(OutputNamer.name(base: "notes", fileExtension: "", attempt: 3) == "notes 3")
    }

    @Test func namesAnEmptyBaseUntitled() {
        #expect(OutputNamer.name(base: "", fileExtension: "png", attempt: 1) == "Untitled.png")
    }

    @Test func shortensLongNamesButKeepsTheNumberAndExtension() {
        let name = OutputNamer.name(base: String(repeating: "a", count: 300), fileExtension: "jpg", attempt: 3)
        #expect(name.utf8.count <= OutputNamer.maximumNameLength)
        #expect(name.hasSuffix("a 3.jpg"))
    }

    @Test func neverCutsAMultiByteCharacterInHalf() {
        // Each "写" is 3 bytes in UTF-8, so 200 of them are 600 bytes.
        let name = OutputNamer.name(base: String(repeating: "写", count: 200), fileExtension: "png", attempt: 1)
        #expect(name.utf8.count <= OutputNamer.maximumNameLength)
        #expect(name.hasSuffix("写.png"))
        #expect(name.dropLast(4).allSatisfy { $0 == "写" })
    }
}
