import Foundation
import Compression

/// Minimal read-only ZIP reader (enough for .xlsx files): central directory + stored/deflate entries.
public struct ZipArchive: Sendable {
    public struct Entry: Sendable {
        public let path: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    public enum ZipError: Error, LocalizedError {
        case notAZip
        case corrupt(String)
        case unsupportedCompression(UInt16)
        case missingEntry(String)

        public var errorDescription: String? {
            switch self {
            case .notAZip: return "The file is not a valid Excel (.xlsx) file."
            case .corrupt(let s): return "The file looks damaged (\(s))."
            case .unsupportedCompression(let m): return "Unsupported compression method \(m)."
            case .missingEntry(let p): return "Missing part \(p) in the Excel file."
            }
        }
    }

    private let data: Data
    public let entries: [String: Entry]

    public init(data: Data) throws {
        self.data = data
        guard data.count >= 22 else { throw ZipError.notAZip }
        let bytes = [UInt8](data)

        // Locate End Of Central Directory record (scan backwards, comment can be up to 64KB).
        var eocd = -1
        let minPos = max(0, bytes.count - 22 - 65_535)
        var i = bytes.count - 22
        while i >= minPos {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }

        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> Int {
            Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16 | Int(bytes[o + 3]) << 24
        }

        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var result: [String: Entry] = [:]
        for _ in 0..<count {
            guard p + 46 <= bytes.count, u32(p) == 0x0201_4B50 else { throw ZipError.corrupt("central directory") }
            let method = UInt16(u16(p + 10))
            let csize = u32(p + 20)
            let usize = u32(p + 24)
            let nameLen = u16(p + 28)
            let extraLen = u16(p + 30)
            let commentLen = u16(p + 32)
            let offset = u32(p + 42)
            guard p + 46 + nameLen <= bytes.count else { throw ZipError.corrupt("entry name") }
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            result[name] = Entry(path: name, method: method, compressedSize: csize,
                                 uncompressedSize: usize, localHeaderOffset: offset)
            p += 46 + nameLen + extraLen + commentLen
        }
        self.entries = result
    }

    public func contains(_ path: String) -> Bool { entries[path] != nil }

    public func read(_ path: String) throws -> Data {
        guard let e = entries[path] else { throw ZipError.missingEntry(path) }
        let o = e.localHeaderOffset
        guard o + 30 <= data.count else { throw ZipError.corrupt("local header") }
        let nameLen = Int(data[data.startIndex + o + 26]) | Int(data[data.startIndex + o + 27]) << 8
        let extraLen = Int(data[data.startIndex + o + 28]) | Int(data[data.startIndex + o + 29]) << 8
        let start = o + 30 + nameLen + extraLen
        guard start + e.compressedSize <= data.count else { throw ZipError.corrupt("entry data") }
        let slice = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + e.compressedSize))

        switch e.method {
        case 0:
            return slice
        case 8:
            if e.uncompressedSize == 0 { return Data() }
            var out = Data(count: e.uncompressedSize)
            let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                slice.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!, e.uncompressedSize,
                        src.bindMemory(to: UInt8.self).baseAddress!, e.compressedSize,
                        nil, COMPRESSION_ZLIB)
                }
            }
            guard written == e.uncompressedSize else { throw ZipError.corrupt("inflate \(path)") }
            return out
        default:
            throw ZipError.unsupportedCompression(e.method)
        }
    }
}
