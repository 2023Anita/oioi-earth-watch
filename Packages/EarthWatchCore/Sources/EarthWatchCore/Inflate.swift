// OiOi Earth Watch · tiny raw-DEFLATE (RFC 1951) decoder + single-entry ZIP reader.
// Used to read GDELT's 15-minute export ZIP straight from data.gdeltproject.org when no Worker is
// configured. Pure Swift so it behaves the same on iOS and in the Linux test run.
// Algorithm after Mark Adler's public-domain "puff.c" (zlib/contrib/puff).
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation

public enum InflateError: Error, Equatable {
    case notZip, unsupportedMethod(Int), truncated, badBlockType, badStoredLength, badCodes, badDistance, tooLarge
}

public enum Inflate {
    /// Decompress a raw DEFLATE stream (no zlib/gzip header). `limit` guards against zip bombs.
    public static func raw(_ input: [UInt8], limit: Int = 64 << 20) throws -> [UInt8] {
        var s = State(input: input, limit: limit)
        var last = false
        repeat {
            last = try s.bits(1) == 1
            switch try s.bits(2) {
            case 0: try s.stored()
            case 1: try s.codes(Huffman.fixedLen, Huffman.fixedDist)
            case 2: try s.dynamic()
            default: throw InflateError.badBlockType
            }
        } while !last
        return s.out
    }

    /// The first file of a ZIP archive (GDELT exports hold exactly one CSV), decompressed.
    public static func firstZipEntry(_ data: Data, limit: Int = 64 << 20) throws -> Data {
        let b = [UInt8](data)
        guard b.count >= 30, b[0] == 0x50, b[1] == 0x4B, b[2] == 0x03, b[3] == 0x04 else { throw InflateError.notZip }
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        let flags = u16(6), method = u16(8)
        var compressed = u32(18)
        let start = 30 + u16(26) + u16(28)
        guard start <= b.count else { throw InflateError.truncated }
        // Bit 3: sizes live in a data descriptor after the data; read to the end then.
        if flags & 0x08 != 0 || compressed == 0 { compressed = b.count - start }
        let end = min(b.count, start + compressed)
        let body = Array(b[start..<end])
        switch method {
        case 0: return Data(body)
        case 8: return Data(try raw(body, limit: limit))
        default: throw InflateError.unsupportedMethod(method)
        }
    }

    // MARK: internals

    struct Huffman {
        var count: [Int]   // codes per length 0…15
        var symbol: [Int]  // symbols ordered by code

        init(lengths: [Int]) throws {
            count = Array(repeating: 0, count: 16)
            for l in lengths { count[l] += 1 }
            var left = 1
            for len in 1...15 {
                left <<= 1
                left -= count[len]
                if left < 0 { throw InflateError.badCodes }   // over-subscribed
            }
            var offs = Array(repeating: 0, count: 16)
            for len in 1..<15 { offs[len + 1] = offs[len] + count[len] }
            symbol = Array(repeating: 0, count: lengths.count)
            for (sym, l) in lengths.enumerated() where l != 0 {
                symbol[offs[l]] = sym
                offs[l] += 1
            }
        }

        static let fixedLen: Huffman = {
            var l = Array(repeating: 8, count: 288)
            for i in 144..<256 { l[i] = 9 }
            for i in 256..<280 { l[i] = 7 }
            return try! Huffman(lengths: l)
        }()
        static let fixedDist: Huffman = try! Huffman(lengths: Array(repeating: 5, count: 30))
    }

    struct State {
        let input: [UInt8]
        let limit: Int
        var pos = 0
        var bitBuf = 0
        var bitCnt = 0
        var out: [UInt8] = []

        init(input: [UInt8], limit: Int) {
            self.input = input
            self.limit = limit
            out.reserveCapacity(min(limit, input.count * 6))
        }

        mutating func bits(_ need: Int) throws -> Int {
            var val = bitBuf
            while bitCnt < need {
                guard pos < input.count else { throw InflateError.truncated }
                val |= Int(input[pos]) << bitCnt
                pos += 1
                bitCnt += 8
            }
            bitBuf = val >> need
            bitCnt -= need
            return val & ((1 << need) - 1)
        }

        mutating func stored() throws {
            bitBuf = 0; bitCnt = 0
            guard pos + 4 <= input.count else { throw InflateError.truncated }
            let len = Int(input[pos]) | Int(input[pos + 1]) << 8
            let nlen = Int(input[pos + 2]) | Int(input[pos + 3]) << 8
            pos += 4
            guard len == (~nlen & 0xFFFF) else { throw InflateError.badStoredLength }
            guard pos + len <= input.count else { throw InflateError.truncated }
            guard out.count + len <= limit else { throw InflateError.tooLarge }
            out.append(contentsOf: input[pos..<(pos + len)])
            pos += len
        }

        mutating func decode(_ h: Huffman) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1...15 {
                code |= try bits(1)
                let count = h.count[len]
                if code - count < first { return h.symbol[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw InflateError.badCodes
        }

        static let lbase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
        static let lext = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
        static let dbase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                            4097, 6145, 8193, 12289, 16385, 24577]
        static let dext = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

        mutating func codes(_ lencode: Huffman, _ distcode: Huffman) throws {
            while true {
                var sym = try decode(lencode)
                if sym < 256 {
                    guard out.count < limit else { throw InflateError.tooLarge }
                    out.append(UInt8(sym))
                } else if sym == 256 {
                    return
                } else {
                    sym -= 257
                    guard sym < 29 else { throw InflateError.badCodes }
                    let len = Self.lbase[sym] + (try bits(Self.lext[sym]))
                    let dsym = try decode(distcode)
                    guard dsym < 30 else { throw InflateError.badDistance }
                    let dist = Self.dbase[dsym] + (try bits(Self.dext[dsym]))
                    guard dist <= out.count else { throw InflateError.badDistance }
                    guard out.count + len <= limit else { throw InflateError.tooLarge }
                    var from = out.count - dist
                    for _ in 0..<len { out.append(out[from]); from += 1 }
                }
            }
        }

        mutating func dynamic() throws {
            let nlen = try bits(5) + 257, ndist = try bits(5) + 1, ncode = try bits(4) + 4
            guard nlen <= 286, ndist <= 30 else { throw InflateError.badCodes }
            let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
            var lengths = Array(repeating: 0, count: 19)
            for i in 0..<ncode { lengths[order[i]] = try bits(3) }
            let lencode0 = try Huffman(lengths: lengths)
            var all = Array(repeating: 0, count: nlen + ndist)
            var index = 0
            while index < nlen + ndist {
                var sym = try decode(lencode0)
                if sym < 16 {
                    all[index] = sym; index += 1
                } else {
                    var len = 0
                    if sym == 16 {
                        guard index > 0 else { throw InflateError.badCodes }
                        len = all[index - 1]
                        sym = 3 + (try bits(2))
                    } else if sym == 17 {
                        sym = 3 + (try bits(3))
                    } else {
                        sym = 11 + (try bits(7))
                    }
                    guard index + sym <= nlen + ndist else { throw InflateError.badCodes }
                    for _ in 0..<sym { all[index] = len; index += 1 }
                }
            }
            guard all[256] != 0 else { throw InflateError.badCodes }
            try codes(Huffman(lengths: Array(all[0..<nlen])), Huffman(lengths: Array(all[nlen...])))
        }
    }
}
