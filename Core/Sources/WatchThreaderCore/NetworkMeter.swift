import Foundation

/// Counts the bytes each process sends and receives, through NetworkStatistics, the private framework behind `nettop`.
///
/// The kernel also reports the final count of a connection when it closes, so short connections are not missed.
/// Traffic that never leaves the Mac (localhost) is left out.
final class NetworkMeter: @unchecked Sendable {  // Mutable state is only touched on `queue`.
    /// One connection, or one UDP socket.
    private final class Connection {
        var pid: pid_t?
        var coalition: UInt64 = 0
        var isLoopback = false
        /// Open since before the meter was created. Its first count is only a starting point.
        var needsStartingPoint = false
        var hasCounts = false
        var received: UInt64 = 0
        var sent: UInt64 = 0
        /// The parts of the totals already handed out by `newTraffic`.
        var reportedReceived: UInt64 = 0
        var reportedSent: UInt64 = 0
        var isClosed = false
    }

    private typealias Manager = OpaquePointer
    private typealias Source = OpaquePointer
    private typealias CreateManager =
        @convention(c) (CFAllocator?, DispatchQueue, @escaping @convention(block) (Source?) -> Void) -> Manager?
    private typealias AddAll = @convention(c) (Manager, UInt64, UInt64) -> Int32
    private typealias SetDictionaryBlock =
        @convention(c) (Source, @escaping @convention(block) (NSDictionary?) -> Void) -> Void
    private typealias SetRemovedBlock = @convention(c) (Source, @escaping @convention(block) () -> Void) -> Void
    private typealias QuerySource = @convention(c) (Source) -> Void
    private typealias QueryAll = @convention(c) (Manager, @escaping @convention(block) () -> Void) -> Void
    private typealias DestroyManager = @convention(c) (Manager) -> Void

    private let queue = DispatchQueue(label: "WatchThreader.NetworkMeter", qos: .utility)
    private let queryAll: QueryAll
    private let destroy: DestroyManager
    private var manager: Manager?
    private var connections: [Connection] = []

    /// - Parameter coalition: Finds the coalition of a process. Called while the process is still alive.
    init?(coalition: @escaping @Sendable (pid_t) -> UInt64) {
        let path = "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics"
        guard let library = dlopen(path, RTLD_NOW) else { return nil }
        func function<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(library, name).map { unsafeBitCast($0, to: type) }
        }
        guard let create = function("NStatManagerCreate", as: CreateManager.self),
              let addTCP = function("NStatManagerAddAllTCPWithFilter", as: AddAll.self),
              let addUDP = function("NStatManagerAddAllUDPWithFilter", as: AddAll.self),
              let setDescription = function("NStatSourceSetDescriptionBlock", as: SetDictionaryBlock.self),
              let setCounts = function("NStatSourceSetCountsBlock", as: SetDictionaryBlock.self),
              let setRemoved = function("NStatSourceSetRemovedBlock", as: SetRemovedBlock.self),
              let queryDescription = function("NStatSourceQueryDescription", as: QuerySource.self),
              let queryAll = function("NStatManagerQueryAllSources", as: QueryAll.self),
              let destroy = function("NStatManagerDestroy", as: DestroyManager.self)
        else { return nil }
        self.queryAll = queryAll
        let creationTime = mach_absolute_time()
        self.destroy = destroy

        manager = create(kCFAllocatorDefault, queue) { [weak self] source in
            guard let self, let source else { return }
            let connection = Connection()
            connections.append(connection)
            setDescription(source) { info in
                guard let info else { return }
                // System services such as nsurlsessiond name the app they work for as the effective process.
                let effective = (info["epid"] as? NSNumber)?.int32Value ?? 0
                let pid = effective > 0 ? effective : (info["processID"] as? NSNumber)?.int32Value
                connection.isLoopback = info["ifLoopback"] != nil
                guard let pid, connection.pid == nil else { return }
                connection.pid = pid
                connection.coalition = coalition(pid)
                let start = (info["startAbsoluteTime"] as? NSNumber)?.uint64Value ?? 0
                connection.needsStartingPoint = start < creationTime
            }
            setCounts(source) { info in
                guard let info else { return }
                connection.hasCounts = true
                connection.received = (info["rxBytes"] as? NSNumber)?.uint64Value ?? connection.received
                connection.sent = (info["txBytes"] as? NSNumber)?.uint64Value ?? connection.sent
            }
            setRemoved(source) { connection.isClosed = true }
            queryDescription(source)
        }
        guard let manager, addTCP(manager, 0, 0) != 0, addUDP(manager, 0, 0) != 0 else {
            stop()
            return nil
        }
    }

    deinit { stop() }

    private func stop() {
        if let manager { destroy(manager) }
        manager = nil
    }

    /// What moved since the previous call. If the system does not answer in time this is empty,
    /// and the next call includes what is missing.
    func newTraffic() -> [NetworkUse] {
        let answered = DispatchSemaphore(value: 0)
        queue.async { [self] in
            if let manager { queryAll(manager) { answered.signal() } }
        }
        guard answered.wait(timeout: .now() + 0.2) == .success else { return [] }

        return queue.sync {
            var traffic: [NetworkUse] = []
            for connection in connections {
                guard let pid = connection.pid, connection.hasCounts else { continue }
                let received = connection.received.increase(from: connection.reportedReceived)
                let sent = connection.sent.increase(from: connection.reportedSent)
                connection.reportedReceived = connection.received
                connection.reportedSent = connection.sent
                if connection.needsStartingPoint {
                    connection.needsStartingPoint = false
                } else if !connection.isLoopback, received + sent > 0 {
                    traffic.append(NetworkUse(
                        pid: pid, coalition: connection.coalition, receivedBytes: received, sentBytes: sent))
                }
            }
            connections.removeAll { $0.isClosed }
            return traffic
        }
    }
}
