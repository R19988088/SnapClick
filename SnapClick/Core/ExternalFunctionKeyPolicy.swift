import Foundation

struct HIDKeyMapping: Codable, Equatable {
    let source: UInt64
    let destination: UInt64

    static let sourceKey = "HIDKeyboardModifierMappingSrc"
    static let destinationKey = "HIDKeyboardModifierMappingDst"

    init(source: UInt64, destination: UInt64) {
        self.source = source
        self.destination = destination
    }

    init?(dictionary: [String: Any]) {
        guard let source = (dictionary[Self.sourceKey] as? NSNumber)?.uint64Value,
              let destination = (dictionary[Self.destinationKey] as? NSNumber)?.uint64Value else {
            return nil
        }
        self.init(source: source, destination: destination)
    }

    var dictionary: [String: NSNumber] {
        [
            Self.sourceKey: NSNumber(value: source),
            Self.destinationKey: NSNumber(value: destination)
        ]
    }
}

enum ExternalFunctionKeyPolicy {
    private static let fKeySources: [UInt64] = (0x3A...0x45).map { 0x700000000 | UInt64($0) }
    private static let mediaDestinations: [UInt64] = [
        0xC00000070, 0xC0000006F, 0xC0000029F, 0xC000002A2,
        0xC0000007A, 0xC00000079, 0xC000000B4, 0xC000000CD,
        0xC000000B3, 0xC000000E2, 0xC000000EA, 0xC000000E9
    ]

    static let mediaMappings = zip(fKeySources, mediaDestinations).map(HIDKeyMapping.init)
    private static let ownedSources = Set(fKeySources)
    private static let ownedMappings = Set(mediaMappings.map { "\($0.source):\($0.destination)" })

    static func baselineSnapshot(from current: [HIDKeyMapping]) -> [HIDKeyMapping] {
        current.filter { !ownedMappings.contains("\($0.source):\($0.destination)") }
    }

    static func applyingMediaMappings(to current: [HIDKeyMapping]) -> [HIDKeyMapping] {
        current.filter { !ownedSources.contains($0.source) } + mediaMappings
    }

    static func restoring(snapshot: [HIDKeyMapping]?, current: [HIDKeyMapping]) -> [HIDKeyMapping] {
        if let snapshot {
            return snapshot
        }
        return current.filter { !ownedMappings.contains("\($0.source):\($0.destination)") }
    }
}

enum ExternalFunctionKeyTopologyEvent: Equatable {
    case matched
    case removed
    case displayChanged
    case wake
    case settingChanged
}

struct ExternalFunctionKeyReconciliationWindow {
    static let retryDelays: [TimeInterval] = [0, 0.1, 0.25, 0.5, 1, 2, 4, 8, 16]
    static let maximumDuration: TimeInterval = 30
    static let minimumStableDuration: TimeInterval = 0.75
    static let displayChangeInitialDelay: TimeInterval = 1.5

    private(set) var deadline: TimeInterval?
    private(set) var attempt = 0
    private(set) var stableAfter: TimeInterval?
    private(set) var isDisplayChangeEvent = false

    mutating func noteEvent(at now: TimeInterval, isDisplayChange: Bool = false) {
        deadline = max(deadline ?? now, now + Self.maximumDuration)
        attempt = 0
        stableAfter = now + Self.minimumStableDuration
        isDisplayChangeEvent = isDisplayChange
    }

    mutating func nextDelay(at now: TimeInterval) -> TimeInterval? {
        guard let deadline, now < deadline else { return nil }
        let index = min(attempt, Self.retryDelays.count - 1)
        attempt += 1
        return min(Self.retryDelays[index], deadline - now)
    }

    func verificationDelay(at now: TimeInterval) -> TimeInterval {
        guard let stableAfter, let deadline else { return 0.1 }
        return min(
            max(0.1, stableAfter - now),
            max(0, deadline - now)
        )
    }

    func canFinishVerification(at now: TimeInterval) -> Bool {
        guard let stableAfter, let deadline else { return false }
        return now >= stableAfter && now < deadline
    }

    mutating func finish() {
        deadline = nil
        attempt = 0
        stableAfter = nil
    }
}

enum ExternalFunctionKeyServiceReadiness: Equatable {
    case temporarilyUnavailable
    case confirmedEmpty
}

struct ExternalFunctionKeyServiceGenerationState {
    private var misses: [UInt64: Int] = [:]

    mutating func recordMiss(for registryID: UInt64) {
        misses[registryID, default: 0] += 1
    }

    func readState(for registryID: UInt64) -> ExternalFunctionKeyServiceReadiness? {
        guard let missCount = misses[registryID] else { return nil }
        return missCount >= 2 ? .confirmedEmpty : .temporarilyUnavailable
    }

    mutating func removeServices(notIn activeRegistryIDs: Set<UInt64>) {
        misses = misses.filter { activeRegistryIDs.contains($0.key) }
    }
}

enum ExternalFunctionKeyReconnectPlan {
    static let delays: [TimeInterval] = ExternalFunctionKeyReconciliationWindow.retryDelays

    static func delay(forAttempt attempt: Int) -> TimeInterval? {
        delays.indices.contains(attempt) ? delays[attempt] : nil
    }
}
