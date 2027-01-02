import Foundation
import XCTest

struct ZipFixtureRecord {
    let path: String
    let localNameRange: Range<Int>
    let centralNameRange: Range<Int>
    let packedDataRange: Range<Int>
    let isEncrypted: Bool
    let method: Int
    let aesStrength: Int?
}

extension XCTestCase {
    /// Read small, single-volume, non-ZIP64 fixtures independently of the app.
    /// Keep the original indices and order: two entries may have the same name.
    func zipFixtureRecords(in data: Data) throws -> [ZipFixtureRecord] {
        let corrupt = CocoaError(.fileReadCorruptFile)
        func integer(at offset: Int, width: Int) throws -> Int {
            guard offset >= data.startIndex, offset + width <= data.endIndex else { throw corrupt }
            return (0 ..< width).reduce(0) { $0 | Int(data[offset + $1]) << (8 * $1) }
        }

        guard let end = data.range(of: Data([0x50, 0x4B, 0x05, 0x06]), options: .backwards)?.lowerBound,
              try end + 22 + integer(at: end + 20, width: 2) == data.endIndex
        else { throw corrupt }
        let count = try integer(at: end + 10, width: 2)
        let directoryStart = try data.startIndex + integer(at: end + 16, width: 4)
        guard try directoryStart + integer(at: end + 12, width: 4) == end else { throw corrupt }
        var offset = directoryStart
        var records: [ZipFixtureRecord] = []
        for _ in 0 ..< count {
            guard offset + 46 <= end, try integer(at: offset, width: 4) == 0x0201_4B50 else { throw corrupt }
            let flags = try integer(at: offset + 8, width: 2)
            let method = try integer(at: offset + 10, width: 2)
            let packedSize = try integer(at: offset + 20, width: 4)
            let nameLength = try integer(at: offset + 28, width: 2)
            let extraLength = try integer(at: offset + 30, width: 2)
            let commentLength = try integer(at: offset + 32, width: 2)
            let localOffset = try data.startIndex + integer(at: offset + 42, width: 4)
            let centralName = (offset + 46) ..< (offset + 46 + nameLength)
            let extraEnd = centralName.upperBound + extraLength
            guard extraEnd + commentLength <= end, localOffset + 30 <= directoryStart,
                  try integer(at: localOffset, width: 4) == 0x0403_4B50
            else { throw corrupt }
            let localNameLength = try integer(at: localOffset + 26, width: 2)
            let localExtraLength = try integer(at: localOffset + 28, width: 2)
            let localName = (localOffset + 30) ..< (localOffset + 30 + localNameLength)
            let start = localName.upperBound + localExtraLength
            let payload = start ..< (start + packedSize)
            guard payload.upperBound <= directoryStart, data[centralName] == data[localName],
                  let path = String(data: data[centralName], encoding: .utf8)
            else { throw corrupt }

            var aesStrength: Int?
            var extra = centralName.upperBound
            while extra < extraEnd {
                guard extra + 4 <= extraEnd else { throw corrupt }
                let identifier = try integer(at: extra, width: 2)
                let size = try integer(at: extra + 2, width: 2)
                guard extra + 4 + size <= extraEnd else { throw corrupt }
                if identifier == 0x9901 {
                    guard size >= 7 else { throw corrupt }
                    aesStrength = try integer(at: extra + 8, width: 1)
                }
                extra += 4 + size
            }
            records.append(ZipFixtureRecord(path: path, localNameRange: localName, centralNameRange: centralName,
                                            packedDataRange: payload, isEncrypted: flags & 1 != 0, method: method,
                                            aesStrength: aesStrength))
            offset = extraEnd + commentLength
        }
        guard offset == end else { throw corrupt }
        return records
    }

    func uniqueZipFixtureRecords(in data: Data) throws -> [String: ZipFixtureRecord] {
        var result: [String: ZipFixtureRecord] = [:]
        for record in try zipFixtureRecords(in: data) {
            guard result.updateValue(record, forKey: record.path) == nil else { throw CocoaError(.fileReadCorruptFile) }
        }
        return result
    }

    /// Read back plain and ZipCrypto fixtures with the platform tool. Never prompt.
    func unzipFixtureEntry(_ name: String, from archive: URL, password: String? = nil) throws -> Data {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/unzip")
        process.arguments = ["-p", "-P", password ?? "", archive.path, name]
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }
}
