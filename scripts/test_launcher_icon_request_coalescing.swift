import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
enum LauncherIconRequestCoalescingTest {
    static func main() {
        let coordinator = LauncherIconRequestCoordinator<String>()
        let group = DispatchGroup()
        let stateLock = NSLock()
        var ownerCount = 0
        var values: [String] = []

        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            group.enter()
            let owner = coordinator.register(key: "app:/Applications/Sample.app") { value in
                stateLock.lock()
                values.append(value)
                stateLock.unlock()
                group.leave()
            }
            if owner {
                stateLock.lock()
                ownerCount += 1
                stateLock.unlock()
            }
        }

        expect(ownerCount == 1, "same icon key must create one loading owner")
        coordinator.finish(key: "app:/Applications/Sample.app", value: "rasterized")
        group.wait()
        expect(values.count == 12, "all coalesced icon requests must complete")
        expect(Set(values) == ["rasterized"], "all waiters must receive the loaded value")

        print("launcher icon request coalescing tests passed")
    }
}
