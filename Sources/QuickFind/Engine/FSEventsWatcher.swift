import CoreServices
import Foundation

public struct FSEventRecord: Sendable {
    public let path: String
    public let flags: UInt32
    public let eventId: UInt64

    public init(path: String, flags: UInt32, eventId: UInt64 = 0) {
        self.path = path
        self.flags = flags
        self.eventId = eventId
    }
}

public final class FSEventsWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let lifecycleQueue = DispatchQueue(label: "app.quickfind.fsevents.lifecycle", qos: .utility)
    private let queue = DispatchQueue(label: "app.quickfind.fsevents", qos: .background)
    private let onEvents: @Sendable ([FSEventRecord]) -> Void
    private var isStoppedForShutdown = false

    public init(onEvents: @escaping @Sendable ([FSEventRecord]) -> Void) {
        self.onEvents = onEvents
    }

    deinit {
        stop()
    }

    public static func currentKernelEventId() -> UInt64 {
        UInt64(FSEventsGetCurrentEventId())
    }

    @discardableResult
    public func start(
        paths: [String],
        sinceWhen: FSEventStreamEventId = FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
    ) -> Bool {
        lifecycleQueue.sync {
            guard !isStoppedForShutdown else { return false }
            stopLocked()
            let existingPaths = paths.filter { FileManager.default.fileExists(atPath: $0) }
            guard !existingPaths.isEmpty else { return false }

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )

            let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPaths, eventFlags, eventIds in
                guard let info = clientCallBackInfo else { return }
                let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
                guard let cfArray = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }

                let count = min(numEvents, cfArray.count)
                guard count > 0 else { return }

                var records: [FSEventRecord] = []
                records.reserveCapacity(count)
                for i in 0..<count {
                    records.append(FSEventRecord(
                        path: cfArray[i],
                        flags: eventFlags[i],
                        eventId: UInt64(eventIds[i])
                    ))
                }
                watcher.onEvents(records)
            }

            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagWatchRoot
            )

            guard let streamRef = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                existingPaths as CFArray,
                sinceWhen,
                0.35,
                flags
            ) else {
                return false
            }

            FSEventStreamSetDispatchQueue(streamRef, queue)
            guard FSEventStreamStart(streamRef) else {
                FSEventStreamInvalidate(streamRef)
                FSEventStreamRelease(streamRef)
                return false
            }
            self.stream = streamRef
            return true
        }
    }

    public func stop(permanently: Bool = false) {
        lifecycleQueue.sync {
            if permanently {
                isStoppedForShutdown = true
            }
            stopLocked()
        }
        // Drain any in-flight callback already executing on `queue` so callers can snapshot state cleanly.
        queue.sync {}
    }

    private func stopLocked() {
        guard let streamRef = stream else { return }
        FSEventStreamStop(streamRef)
        FSEventStreamInvalidate(streamRef)
        FSEventStreamRelease(streamRef)
        self.stream = nil
    }
}
