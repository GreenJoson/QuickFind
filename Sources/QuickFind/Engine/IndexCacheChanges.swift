import Foundation

// 槽位相对于最后一次完整快照。删除时交换到空位的尾项也必须记录。
struct IndexCacheChanges {
    static let maxSlots = 4096
    var baseDate: Date?
    var slots: Set<Int> = []
    var dirty = false

    mutating func resetForRebuild() {
        self = IndexCacheChanges(dirty: true)
    }

    mutating func record(_ slot: Int) {
        dirty = true
        guard baseDate != nil else { return }
        slots.insert(slot)
        if slots.count > Self.maxSlots { resetForRebuild() }
    }
}

struct IndexDelta: Codable {
    struct Row: Codable {
        let path: String
        let directory: Bool
        let size: Int64
        let modified: TimeInterval

        init(_ entry: FileEntry) {
            path = entry.path
            directory = entry.isDirectory
            size = entry.size
            modified = entry.modifiedAt
        }
    }

    let baseDate: Date
    let eventID: UInt64
    let count: Int
    let rows: [Int: Row]

    func apply(to entries: inout [FileEntry], makeEntry: (Row) -> FileEntry) -> Bool {
        guard count >= 0, rows.count <= IndexCacheChanges.maxSlots,
              count <= entries.count + rows.count,
              rows.keys.allSatisfy({ $0 >= 0 && $0 < count }) else { return false }
        if count > entries.count {
            for index in entries.count..<count where rows[index] == nil { return false }
        }
        if entries.count > count { entries.removeLast(entries.count - count) }
        for (slot, row) in rows where slot < entries.count {
            entries[slot] = makeEntry(row)
        }
        while entries.count < count {
            guard let row = rows[entries.count] else { return false }
            entries.append(makeEntry(row))
        }
        return true
    }
}

struct IndexCheckpointMeta: Codable {
    let lastEventId: UInt64
    let expectedEntryCount: Int
    let roots: [String]
    let excludedNames: [String]
    let excludedSubpaths: [String]
    let includeHiddenFiles: Bool
    let savedAt: Date

    func matches(_ config: IndexConfig) -> Bool {
        roots == config.roots
            && Set(excludedNames) == config.excludedNames
            && excludedSubpaths == config.excludedSubpaths
            && includeHiddenFiles == config.includeHiddenFiles
    }
}

enum IndexSnapshotCodec {
    static func writeSnapshot(to cacheFileURL: URL, _ snapshot: [FileEntry], metadata: IndexCheckpointMeta) throws {
        let metaData = try JSONEncoder().encode(metadata)
        var bytes = Data()
        bytes.reserveCapacity(12 + metaData.count + snapshot.reduce(0) { $0 + 19 + $1.path.utf8.count })

        @inline(__always)
        func appendLE<T>(_ value: T) {
            var v = value
            withUnsafeBytes(of: &v) { raw in
                bytes.append(contentsOf: raw)
            }
        }

        appendLE(UInt32(0x5146_4932)) // "QFI2"
        appendLE(UInt32(metaData.count))
        if !metaData.isEmpty {
            bytes.append(contentsOf: metaData)
        }
        appendLE(UInt32(snapshot.count))

        for entry in snapshot {
            let utf8 = entry.path.utf8
            let len = min(utf8.count, Int(UInt16.max))
            appendLE(UInt16(len))
            bytes.append(entry.isDirectory ? 1 : 0)
            appendLE(entry.size)
            appendLE(entry.modifiedAt)
            if len == utf8.count {
                bytes.append(contentsOf: utf8)
            } else {
                bytes.append(contentsOf: utf8.prefix(len))
            }
        }

        try bytes.write(to: cacheFileURL, options: .atomic)
    }

    static func read(from cacheFileURL: URL, deltaURL: URL,
                     makeEntry: (String, Bool, Int64, TimeInterval) -> FileEntry)
        -> ([FileEntry], IndexCacheChanges, IndexCheckpointMeta)? {
        guard let data = try? Data(contentsOf: cacheFileURL, options: .mappedIfSafe), data.count >= 12 else {
            return nil
        }

        var loaded: [FileEntry] = []
        var parsedMeta: IndexCheckpointMeta?
        let ok: Bool = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            let limit = rawBuf.count
            let magic = base.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            guard magic == 0x5146_4932 else { return false }
            let metaLen = Int(base.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
            guard 8 + metaLen + 4 <= limit else { return false }
            if metaLen > 0 {
                let metaSlice = Data(bytes: base.advanced(by: 8), count: metaLen)
                parsedMeta = try? JSONDecoder().decode(IndexCheckpointMeta.self, from: metaSlice)
            }
            var offset = 8 + metaLen
            let count = Int(base.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            offset += 4
            guard count > 0, count <= (limit - offset) / 19 else { return false }
            loaded.reserveCapacity(count)

            for _ in 0..<count {
                guard offset + 19 <= limit else { return false }
                let pathLen = Int(base.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                let flags = base.loadUnaligned(fromByteOffset: offset + 2, as: UInt8.self)
                let size = base.loadUnaligned(fromByteOffset: offset + 3, as: Int64.self)
                let mtime = base.loadUnaligned(fromByteOffset: offset + 11, as: TimeInterval.self)
                offset += 19
                guard offset + pathLen <= limit else { return false }

                let pathPtr = base.advanced(by: offset).assumingMemoryBound(to: UInt8.self)
                let path = String(decoding: UnsafeBufferPointer(start: pathPtr, count: pathLen), as: UTF8.self)
                offset += pathLen

                loaded.append(makeEntry(path, flags & 1 != 0, size, mtime))
            }
            // Reject truncated or trailing-garbage cache files strictly!
            return loaded.count == count && offset == limit
        }

        guard ok, !loaded.isEmpty else { return nil }

        guard let meta = parsedMeta, meta.expectedEntryCount == loaded.count else { return nil }
        var changes = IndexCacheChanges(baseDate: meta.savedAt)
        if let data = try? Data(contentsOf: deltaURL),
           let delta = try? JSONDecoder().decode(IndexDelta.self, from: data),
           delta.baseDate == meta.savedAt, delta.eventID >= meta.lastEventId,
           delta.apply(to: &loaded, makeEntry: {
               makeEntry($0.path, $0.directory, $0.size, $0.modified)
           }) {
            changes.slots = Set(delta.rows.keys)
            parsedMeta = IndexCheckpointMeta(lastEventId: delta.eventID, expectedEntryCount: loaded.count,
                roots: meta.roots, excludedNames: meta.excludedNames, excludedSubpaths: meta.excludedSubpaths,
                includeHiddenFiles: meta.includeHiddenFiles, savedAt: meta.savedAt)
        }
        return (loaded, changes, parsedMeta ?? meta)
    }
}
