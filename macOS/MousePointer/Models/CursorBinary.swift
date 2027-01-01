//
//  CursorBinary.swift
//  MousePointer
//
//  小端字节读写扩展：CUR/ANI/INF 二进制解析用
//

import Foundation

nonisolated extension Data {
    func readLEUInt16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        return UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    func readLEUInt32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        return UInt32(self[offset]) | UInt32(self[offset + 1]) << 8
            | UInt32(self[offset + 2]) << 16 | UInt32(self[offset + 3]) << 24
    }

    func readInt32(at offset: Int) -> Int32 {
        Int32(bitPattern: readLEUInt32(at: offset))
    }

    mutating func setLEUInt16(_ value: UInt16, at offset: Int) {
        guard offset >= 0, offset + 2 <= count else { return }
        self[offset] = UInt8(value & 0xFF)
        self[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    mutating func setLEUInt32(_ value: UInt32, at offset: Int) {
        guard offset >= 0, offset + 4 <= count else { return }
        self[offset] = UInt8(value & 0xFF)
        self[offset + 1] = UInt8((value >> 8) & 0xFF)
        self[offset + 2] = UInt8((value >> 16) & 0xFF)
        self[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    mutating func appendByte(_ value: UInt8) { append(value) }

    mutating func appendLEUInt16(_ value: UInt16) {
        var v = value.littleEndian; append(Data(bytes: &v, count: 2))
    }

    mutating func appendLEUInt32(_ value: UInt32) {
        var v = value.littleEndian; append(Data(bytes: &v, count: 4))
    }

    mutating func appendLEInt32(_ value: Int32) {
        var v = value.littleEndian; append(Data(bytes: &v, count: 4))
    }
}
