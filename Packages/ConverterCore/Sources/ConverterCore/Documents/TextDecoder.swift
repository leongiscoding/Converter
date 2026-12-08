import Foundation

/// Turns the bytes of a plain text file into text, working out how they were encoded.
///
/// Text files don't say which encoding they use. This tries, in order: a byte-order mark
/// (which names UTF-8, UTF-16 or UTF-32 outright), then UTF-8 (by far the most common today),
/// then Foundation's detector over the common older encodings, and finally Windows Latin 1,
/// which can decode any bytes.
enum TextDecoder {
    static func decode(_ data: Data) -> String {
        if let text = decodeWithByteOrderMark(data) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        var detected: NSString?
        let encoding = NSString.stringEncoding(
            for: data,
            encodingOptions: [
                .suggestedEncodingsKey: suggestedEncodings,
                .useOnlySuggestedEncodingsKey: true,
                .allowLossyKey: false,
            ],
            convertedString: &detected,
            usedLossyConversion: nil)
        if encoding != 0, let detected {
            return detected as String
        }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// The older encodings most text files that aren't UTF-8 use: Western European, Japanese,
    /// Simplified and Traditional Chinese, and Korean.
    private static let suggestedEncodings: [UInt] = {
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return [
            String.Encoding.windowsCP1252.rawValue,
            String.Encoding.shiftJIS.rawValue,
            gb18030,
            CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)),
            CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)),
        ]
    }()

    private static func decodeWithByteOrderMark(_ data: Data) -> String? {
        let marks: [([UInt8], String.Encoding)] = [
            ([0xEF, 0xBB, 0xBF], .utf8),
            ([0x00, 0x00, 0xFE, 0xFF], .utf32BigEndian),
            ([0xFF, 0xFE, 0x00, 0x00], .utf32LittleEndian),  // Checked before UTF-16: same start.
            ([0xFE, 0xFF], .utf16BigEndian),
            ([0xFF, 0xFE], .utf16LittleEndian),
        ]
        for (mark, encoding) in marks where data.starts(with: mark) {
            return String(data: data.dropFirst(mark.count), encoding: encoding)
        }
        return nil
    }
}
