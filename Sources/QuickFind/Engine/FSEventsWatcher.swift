import CoreServices
import Foundation

public struct FSEventRecord: Sendable {
    public let path: String
    public let flags: UInt32
}

public final class FSEventsWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "app.quickfind.fsevents", qos: .utility)
    private let onEvents: @Sendable ([FSEventRecord]) -> Void

    public init(onEvents: @escaping @Sendable ([FSEventRecord]) -> Void) {
        self.onEvents = onEvents
    }

    deinit {
        stop()
    }

    public func start(paths: [String]) {
        stop()
        let existingPaths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existingPaths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPaths, eventFlags, _ in
            guard let info = clientCallBackInfo else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            guard let cfArray = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }

            let count = min(numEvents, cfArray.count)
            guard count > 0 else { return }

            var records: [FSEventRecord] = []
            records.reserveCapacity(count)
            for i in 0..<count {
                records.append(FSEventRecord(path: cfArray[i], flags: eventFlags[i]))
            }
            watcher.onEvents(records)
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer
        )

        guard let streamRef = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            existingPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.20,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(streamRef, queue)
        FSEventStreamStart(streamRef)
        self.stream = streamRef
    }

    public func stop() {
        guard let streamRef = stream else { return }
        FSEventStreamStop(streamRef)
        FSEventStreamInvalidate(streamRef)
        FSEventStreamRelease(streamRef)
        self.stream = nil
    }
}
