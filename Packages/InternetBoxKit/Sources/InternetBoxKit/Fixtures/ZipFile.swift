import Foundation

/// A ZIP file with one file in it, as the router's answers for a problem report are shared (01 › *Reporting a
/// problem*): GitHub's iPhone app adds a .zip to an issue, but not a .json. Its date is 1 January 2000, as the dates in
/// the file are (`Fixture.forReport()`): when it was made can tell when someone was home.
public enum ZipFile {
    /// A ZIP file of `contents` named `name`, compressed (DEFLATE) unless that doesn't make it smaller. Up to 4 GB.
    public static func data(name: String, contents: Data) -> Data {
        let deflated = try? (contents as NSData).compressed(using: .zlib) as Data
        let (method, stored): (UInt16, Data) =
            if let deflated, deflated.count < contents.count { (8, deflated) } else { (0, contents) }
        let name = Data(name.utf8)

        // What the file's entry and the directory at the end both say about it.
        var about = Data()
        about.appendLittleEndian(UInt16(20))  // ZIP 2.0, for DEFLATE
        about.appendLittleEndian(UInt16(0x0800))  // the name is UTF-8
        about.appendLittleEndian(method)
        about.appendLittleEndian(UInt16(0))  // 00:00
        about.appendLittleEndian(UInt16((2000 - 1980) << 9 | 1 << 5 | 1))  // 1 January 2000
        about.appendLittleEndian(crc32(contents))
        about.appendLittleEndian(UInt32(stored.count))
        about.appendLittleEndian(UInt32(contents.count))
        about.appendLittleEndian(UInt16(name.count))
        about.appendLittleEndian(UInt16(0))  // no extra fields

        var zip = Data()
        zip.appendLittleEndian(UInt32(0x0403_4b50))
        zip.append(about)
        zip.append(name)
        zip.append(stored)

        let directory = zip.count
        zip.appendLittleEndian(UInt32(0x0201_4b50))
        zip.appendLittleEndian(UInt16(20))  // made by ZIP 2.0
        zip.append(about)
        zip.append(Data(count: 10))  // no comment, disk 0, no attributes
        zip.appendLittleEndian(UInt32(0))  // the entry is at the start
        zip.append(name)

        let directorySize = zip.count - directory
        zip.appendLittleEndian(UInt32(0x0605_4b50))
        zip.append(Data(count: 4))  // disk 0, the directory on disk 0
        zip.appendLittleEndian(UInt16(1))
        zip.appendLittleEndian(UInt16(1))
        zip.appendLittleEndian(UInt32(directorySize))
        zip.appendLittleEndian(UInt32(directory))
        zip.appendLittleEndian(UInt16(0))  // no comment
        return zip
    }

    /// CRC-32, as ZIP files check their contents with.
    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let crcTable: [UInt32] = (0..<256).map { byte in
        (0..<8).reduce(UInt32(byte)) { crc, _ in crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
    }
}

extension Data {
    fileprivate mutating func appendLittleEndian<Number: FixedWidthInteger>(_ number: Number) {
        Swift.withUnsafeBytes(of: number.littleEndian) { append(contentsOf: $0) }
    }
}
