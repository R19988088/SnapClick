import Foundation

// Repeatable microbenchmark for the launcher reorder / preview-resolution path.
// Usage: swiftc -O SnapClick/Modules/Launcher/LauncherModels.swift scripts/bench_launcher_reorder.swift -o /tmp/bench_launcher_reorder && /tmp/bench_launcher_reorder

let itemCount = 175
let ids = (0..<itemCount).map { "app:\($0)" }
let rounds = 100_000

func measure(_ name: String, _ body: () -> Int) {
    let start = DispatchTime.now().uptimeNanoseconds
    let sink = body()
    let end = DispatchTime.now().uptimeNanoseconds
    let elapsed = Double(end - start)
    print("\(name): \(String(format: "%.1f", elapsed / Double(rounds))) ns/op  (sink=\(sink))")
}

var order = ids
var sink = 0

measure("LauncherOrder.moving") {
    for i in 0..<rounds {
        let source = ids[(i * 37) % itemCount]
        let target = ids[(i * 61 + 11) % itemCount]
        order = LauncherOrder.moving(order, sourceID: source, targetID: target, after: i % 2 == 0)
        sink &+= order.count
    }
    return sink
}

// Baseline preview resolution: rebuild the dictionary and reconcile the whole
// order on every drag update, matching LauncherView.visibleItems.
measure("preview resolution (dict+reconcile)") {
    let baseItems = ids
    for _ in 0..<rounds {
        let itemsByID = Dictionary(uniqueKeysWithValues: baseItems.map { ($0, $0) })
        let visible = LauncherOrder.reconciling(order, available: baseItems).compactMap { itemsByID[$0] }
        sink &+= visible.count
    }
    return sink
}

measure("preview resolution (cached index)") {
    let itemsByID = Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) })
    let availableSet = Set(ids)
    for _ in 0..<rounds {
        let visible: [String]
        if order.count == ids.count && order.allSatisfy({ availableSet.contains($0) }) {
            visible = order.compactMap { itemsByID[$0] }
        } else {
            visible = LauncherOrder.reconciling(order, available: ids).compactMap { itemsByID[$0] }
        }
        sink &+= visible.count
    }
    return sink
}

measure("preview resolution (direct cached index)") {
    let itemsByID = Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) })
    for _ in 0..<rounds {
        let visible = order.compactMap { itemsByID[$0] }
        sink &+= visible.count
    }
    return sink
}
