import Foundation

/// Writes a zip archive, such as a Word (.docx) file. Files are stored as they are, without
/// compression: every zip reader, Word included, accepts that, and it needs no compressor.
struct ZipWriter {
    private var archive = Data()
    private var directory = Data()
    private var count = 0

    /// Adds a file called `name` holding `contents`.
    mutating func add(_ name: String, _ contents: Data) {
        let offset = UInt32(archive.count)
        let nameBytes = Data(name.utf8)
        let crc = Self.crc32(contents)
        let size = UInt32(contents.count)
        // Local file header: version 2.0, no flags, stored, no time, then sizes and the name.
        archive.append(le: 0x0403_4B50 as UInt32)
        archive.append(le: 20 as UInt16)
        archive.append(le: 0 as UInt16)
        archive.append(le: 0 as UInt16)
        archive.append(le: 0 as UInt32)
        archive.append(le: crc)
        archive.append(le: size)
        archive.append(le: size)
        archive.append(le: UInt16(nameBytes.count))
        archive.append(le: 0 as UInt16)
        archive.append(nameBytes)
        archive.append(contents)
        // The same, in the central directory at the end, with where to find the file.
        directory.append(le: 0x0201_4B50 as UInt32)
        directory.append(le: 20 as UInt16)
        directory.append(le: 20 as UInt16)
        directory.append(le: 0 as UInt16)
        directory.append(le: 0 as UInt16)
        directory.append(le: 0 as UInt32)
        directory.append(le: crc)
        directory.append(le: size)
        directory.append(le: size)
        directory.append(le: UInt16(nameBytes.count))
        directory.append(le: 0 as UInt16)  // Extra field.
        directory.append(le: 0 as UInt16)  // Comment.
        directory.append(le: 0 as UInt16)  // Disk.
        directory.append(le: 0 as UInt16)  // Internal attributes.
        directory.append(le: 0 as UInt32)  // External attributes.
        directory.append(le: offset)
        directory.append(nameBytes)
        count += 1
    }

    /// The finished archive.
    var data: Data {
        var result = archive
        result.append(directory)
        result.append(le: 0x0605_4B50 as UInt32)
        result.append(le: 0 as UInt16)
        result.append(le: 0 as UInt16)
        result.append(le: UInt16(count))
        result.append(le: UInt16(count))
        result.append(le: UInt32(directory.count))
        result.append(le: UInt32(archive.count))
        result.append(le: 0 as UInt16)
        return result
    }

    /// The zip checksum: CRC-32 with the reflected polynomial 0xEDB88320.
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = value & 1 == 1 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1
        }
        return value
    }

    static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(0xFFFF_FFFF as UInt32) { crc, byte in
            (crc >> 8) ^ table[Int((crc ^ UInt32(byte)) & 0xFF)]
        }
    }
}

extension Data {
    fileprivate mutating func append<T: FixedWidthInteger>(le value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
