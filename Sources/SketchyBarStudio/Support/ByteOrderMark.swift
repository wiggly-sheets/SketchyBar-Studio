import Foundation

/// The UTF-8 byte-order mark, as bytes and as the string Foundation decodes
/// it to.
///
/// A mark is read from bytes: the UTF-8 decoder of Foundation drops it, so a
/// decoded string can never show it unless the bytes were decoded some other
/// way.
enum ByteOrderMark {
    static let bytes: [UInt8] = [0xEF, 0xBB, 0xBF]
    static let string = "\u{FEFF}"

    /// The mark a file starts with, as the string to put back before a write.
    static func mark(of data: Data) -> String {
        data.starts(with: bytes) ? string : ""
    }

    /// The text without a leading mark.
    static func stripping(from text: String) -> String {
        text.hasPrefix(string) ? String(text.dropFirst()) : text
    }
}
