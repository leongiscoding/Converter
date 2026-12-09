import Compression
import Foundation

/// Reads files out of a zip archive, such as the XML inside a Word (.docx) file.
///
/// Zip files list their contents in a "central directory" at the end. Each file is either stored
/// as it is or compressed with Deflate, which Apple's Compression library decodes. Only what
/// Word files need is supported: no encryption, no archives over 4 GB.
struct ZipReader {
    /// The largest file read out of an archive. A small zip can claim to hold a huge file (a
    /// "zip bomb"), so anything bigger is refused rather than unpacked.
    static let maximumEntrySize = 64 * 1024 * 1024

    private struct Entry {
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let headerOffset: Int
    }

    private let data: Data
    private var entries: [String: Entry] = [:]

    /// The names of the files in the archive, in the archive's order.
    private(set) var names: [String] = []

    init(data: Data) throws {
        self.data = data
        // The "end of central directory" record is in the last 22 bytes, plus up to 64 KB of comment.
        let lowest = max(0, data.count - 22 - 65_535)
        guard data.count >= 22,
            let end = stride(from: data.count - 22, through: lowest, by: -1).first(where: {
                Self.uint32(data, $0) == 0x0605_4B50
            })
        else { throw ZipError.notZip }

        let count = Int(Self.uint16(data, end + 10) ?? 0)
        var offset = Int(Self.uint32(data, end + 16) ?? 0)
        for _ in 0..<count {
            guard Self.uint32(data, offset) == 0x0201_4B50,
                let method = Self.uint16(data, offset + 10),
                let compressedSize = Self.uint32(data, offset + 20),
                let size = Self.uint32(data, offset + 24),
                let nameLength = Self.uint16(data, offset + 28),
                let extraLength = Self.uint16(data, offset + 30),
                let commentLength = Self.uint16(data, offset + 32),
                let headerOffset = Self.uint32(data, offset + 42),
                offset + 46 + Int(nameLength) <= data.count
            else { throw ZipError.damaged }
            let nameBytes = data[data.startIndex + offset + 46..<data.startIndex + offset + 46 + Int(nameLength)]
            let name = String(decoding: nameBytes, as: UTF8.self)
            if entries[name] == nil { names.append(name) }
            entries[name] = Entry(
                method: method, compressedSize: Int(compressedSize), size: Int(size), headerOffset: Int(headerOffset))
            offset += 46 + Int(nameLength) + Int(extraLength) + Int(commentLength)
        }
    }

    /// The contents of the file called `name`, or `nil` if the archive doesn't have it.
    func contents(of name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        guard entry.size <= Self.maximumEntrySize else { throw ZipError.tooLarge }

        // Each file has its own small header first, whose name and extra fields vary in length.
        let header = entry.headerOffset
        guard Self.uint32(data, header) == 0x0403_4B50,
            let nameLength = Self.uint16(data, header + 26),
            let extraLength = Self.uint16(data, header + 28)
        else { throw ZipError.damaged }
        let start = header + 30 + Int(nameLength) + Int(extraLength)
        guard start + entry.compressedSize <= data.count else { throw ZipError.damaged }
        let packed = data[data.startIndex + start..<data.startIndex + start + entry.compressedSize]

        switch entry.method {
        case 0:  // Stored as it is.
            return Data(packed)
        case 8:  // Deflate. Apple's "ZLIB" decoder reads the raw Deflate stream zip files use.
            guard entry.size > 0 else { return Data() }
            var output = Data(count: entry.size)
            let written = output.withUnsafeMutableBytes { target -> Int in
                packed.withUnsafeBytes { source -> Int in
                    guard let to = target.bindMemory(to: UInt8.self).baseAddress,
                        let from = source.bindMemory(to: UInt8.self).baseAddress
                    else { return 0 }
                    return compression_decode_buffer(
                        to, entry.size, from, entry.compressedSize, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.size else { throw ZipError.damaged }
            return output
        default:
            throw ZipError.unsupported
        }
    }

    private static func uint16(_ data: Data, _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        let index = data.startIndex + offset
        return UInt16(data[index]) | UInt16(data[index + 1]) << 8
    }

    private static func uint32(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let index = data.startIndex + offset
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(data[index + $1]) << (8 * UInt32($1)) }
    }
}

enum ZipError: Error {
    case notZip, damaged, tooLarge, unsupported
}
