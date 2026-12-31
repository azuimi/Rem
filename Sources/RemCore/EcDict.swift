import Foundation

/// A sorted key → record table in a memory-mapped file ("HCD1" layout, see tools/build_dict.py).
/// Opening costs ~nothing; a lookup is a binary search that touches only a few pages
/// (clean, file-backed memory the system can drop at any time).
public final class MappedTable {
    public enum OpenError: Error { case cannotOpen(String), badFormat }

    private let base: UnsafeMutableRawPointer
    private let size: Int
    public let count: Int
    private let keysOffset: Int
    private let recsOffset: Int

    public init(path: String) throws {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw OpenError.cannotOpen(path) }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 32 else { throw OpenError.badFormat }
        size = Int(st.st_size)
        guard let p = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), p != MAP_FAILED else {
            throw OpenError.cannotOpen(path)
        }
        base = p
        madvise(p, size, MADV_RANDOM)            // no read-ahead: keep resident pages minimal
        let magic = String(decoding: UnsafeRawBufferPointer(start: p, count: 4), as: UTF8.self)
        func u32(_ off: Int) -> Int { Int(UInt32(littleEndian: p.load(fromByteOffset: off, as: UInt32.self))) }
        guard magic == "HCD1", u32(4) == 1 else { munmap(p, size); throw OpenError.badFormat }
        count = u32(8)
        keysOffset = u32(12)
        recsOffset = u32(16)
        guard 32 + count * 8 <= keysOffset, keysOffset <= recsOffset, recsOffset <= size else {
            munmap(p, size); throw OpenError.badFormat
        }
    }

    deinit { munmap(base, size) }

    /// Raw records whose key equals `key` (keys are stored lowercased).
    public func records(_ key: String) -> [String] {
        let q = Array(key.lowercased().utf8)
        var i = lowerBound(q)
        var out: [String] = []
        while i < count, compare(q, keyAt(i)) == 0 {
            out.append(record(i))
            i += 1
        }
        return out
    }

    public func contains(_ key: String) -> Bool {
        let q = Array(key.lowercased().utf8)
        let i = lowerBound(q)
        return i < count && compare(q, keyAt(i)) == 0
    }

    private func indexPair(_ i: Int) -> (key: Int, rec: Int) {
        let off = 32 + i * 8
        let k = UInt32(littleEndian: base.load(fromByteOffset: off, as: UInt32.self))
        let r = UInt32(littleEndian: base.load(fromByteOffset: off + 4, as: UInt32.self))
        return (Int(k), Int(r))
    }

    private func keyAt(_ i: Int) -> UnsafePointer<UInt8> {
        UnsafePointer((base + keysOffset + indexPair(i).key).assumingMemoryBound(to: UInt8.self))
    }

    /// Byte-wise comparison with a NUL-terminated key (same order as Python's bytes sort).
    private func compare(_ q: [UInt8], _ k: UnsafePointer<UInt8>) -> Int {
        var i = 0
        while true {
            let kc = k[i]
            if i == q.count { return kc == 0 ? 0 : -1 }
            if kc == 0 { return 1 }
            if q[i] != kc { return q[i] < kc ? -1 : 1 }
            i += 1
        }
    }

    private func lowerBound(_ q: [UInt8]) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if compare(q, keyAt(mid)) > 0 { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func record(_ i: Int) -> String {
        let start = UnsafePointer((base + recsOffset + indexPair(i).rec).assumingMemoryBound(to: UInt8.self))
        let len = strlen(UnsafeRawPointer(start).assumingMemoryBound(to: CChar.self))
        return String(decoding: UnsafeBufferPointer(start: start, count: len), as: UTF8.self)
    }
}

/// One dictionary record.
public struct DictEntry: Equatable {
    public let word: String
    public let phonetic: String
    /// One sense group per line, e.g. "n. 网络, 广播网\n[计] 网络"
    public let translation: String
    public let definition: String
    /// ECDICT exchange field, e.g. "s:networks/i:networking" or "0:network/1:s"
    public let exchange: String
    /// Space separated exam tags: zk gk cet4 cet6 ky toefl ielts gre
    public let tag: String
    public let rank: Int
    public let isCommon: Bool

    /// Lemma if this entry is an inflected form ("0:network").
    public var lemma: String? { field("0") }
    /// Form types relative to the lemma ("1:s3" → "s3").
    public var formTypes: String? { field("1") }

    private func field(_ t: String) -> String? {
        for part in exchange.split(separator: "/") {
            let kv = part.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0] == t { return String(kv[1]) }
        }
        return nil
    }
}

/// ECDICT (770k entries) on top of MappedTable.
public final class EcDict: Lexicon {
    private let table: MappedTable
    public var count: Int { table.count }

    public init(path: String) throws { table = try MappedTable(path: path) }

    /// Entries whose lowercased word equals `word.lowercased()`, exact-case match first.
    public func lookup(_ word: String) -> [DictEntry] {
        let entries = table.records(word).map(Self.parse)
        return entries.sorted { a, b in (a.word == word ? 0 : 1) < (b.word == word ? 0 : 1) }
    }

    public func contains(_ word: String) -> Bool { table.contains(word) }

    public func isWord(_ w: String) -> Bool { table.contains(w) }

    public func isCommonWord(_ w: String) -> Bool {
        let entries = lookup(w)
        if entries.contains(where: { $0.isCommon }) { return true }
        for e in entries {
            if let l = e.lemma, lookup(l).contains(where: { $0.isCommon }) { return true }
        }
        return false
    }

    private static func parse(_ s: String) -> DictEntry {
        let f = s.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 7 else {
            return DictEntry(word: f.first ?? "", phonetic: "", translation: "", definition: "", exchange: "", tag: "", rank: 0, isCommon: false)
        }
        return DictEntry(word: f[0], phonetic: f[1], translation: f[2], definition: f.count > 7 ? f[7] : "", exchange: f[3], tag: f[4],
                         rank: Int(f[5]) ?? 0, isCommon: f[6] == "q")
    }
}

/// English–Chinese example sentences from Tatoeba, keyed by lemma (tools/build_examples.py).
public final class ExampleStore {
    public struct Example: Equatable {
        public let english: String
        public let chinese: String
        public init(english: String, chinese: String) {
            self.english = english
            self.chinese = chinese
        }
    }

    private let table: MappedTable
    public var count: Int { table.count }

    public init(path: String) throws { table = try MappedTable(path: path) }

    public func examples(for lemma: String) -> [Example] {
        guard let rec = table.records(lemma).first else { return [] }
        let f = rec.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
        return stride(from: 0, to: f.count - 1, by: 2).map { Example(english: f[$0], chinese: f[$0 + 1]) }
    }
}
