import Foundation

final class LauncherIconRequestCoordinator<Value>: @unchecked Sendable {
    private let lock: NSLock
    private var inFlight: [String: [(Value) -> Void]] = [:]

    init(lock: NSLock = NSLock()) {
        self.lock = lock
    }

    @discardableResult
    func register(key: String, completion: @escaping (Value) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if inFlight[key] != nil {
            inFlight[key, default: []].append(completion)
            return false
        }
        inFlight[key] = [completion]
        return true
    }

    func finish(key: String, value: Value) {
        complete(key: key, value: value)
    }

    func cancel(key: String, value: Value) {
        complete(key: key, value: value)
    }

    private func complete(key: String, value: Value) {
        lock.lock()
        let completions = inFlight.removeValue(forKey: key) ?? []
        lock.unlock()
        completions.forEach { $0(value) }
    }
}
