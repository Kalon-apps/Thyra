import Foundation
import simd

/// First byte offset of a term in a packed text index. Callers skip to the next
/// row after a hit. The needle stays pinned for the whole scan.
enum ByteSearch {
    @inline(__always)
    static func first(_ needle: UnsafeRawBufferPointer, in text: UnsafeRawBufferPointer, from start: Int) -> Int? {
        let n = needle.count, last = text.count - n
        guard !needle.isEmpty, start >= 0, start <= last else { return nil }
        let base = text.baseAddress!, term = needle.baseAddress!
        var at = start
        // Check both ends of 16 possible matches together. The last lane's final byte
        // must be inside the buffer, even when the buffer ends on a page boundary.
        // Bound the verification cost for repetitive text and long pasted queries.
        if n >= 2 && n <= 32 {
            let first = needle[0], final = needle[n - 1]
            while at <= last - 15 {
                let a = text.loadUnaligned(fromByteOffset: at, as: SIMD16<UInt8>.self)
                let b = text.loadUnaligned(fromByteOffset: at + n - 1, as: SIMD16<UInt8>.self)
                // A lane is zero iff both bytes match. Swift can lower SIMDMask
                // comparisons to scalar loops. XOR/OR and the reduction stay vectorized.
                let diff = (a ^ first) | (b ^ final)
                if simd_reduce_min(diff) == 0 {
                    for lane in 0..<16 where diff[lane] == 0 {
                        let i = at + lane
                        if n == 2 || memcmp(base + i, term, n) == 0 { return i }
                    }
                }
                at += 16
            }
        }
        guard at <= last, let p = memmem(base + at, text.count - at, term, n) else { return nil }
        return base.distance(to: p)
    }
}
