import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
enum ExternalFunctionKeyReconnectTest {
    static func main() {
        expect(ExternalFunctionKeyReconnectPlan.delays == [0, 0.1, 0.25, 0.5, 1, 2, 4, 8, 16], "reconnect delays must be bounded")
        expect(ExternalFunctionKeyReconnectPlan.delay(forAttempt: 0) == 0, "first attempt must run immediately")
        expect(ExternalFunctionKeyReconnectPlan.delay(forAttempt: 8) == 16, "last retry must cover the Hub settling interval")
        expect(ExternalFunctionKeyReconnectPlan.delay(forAttempt: 9) == nil, "retry sequence must end after nine attempts")

        let userMapping = HIDKeyMapping(source: 0x70000003A, destination: 0x700000004)
        let baseline = [
            HIDKeyMapping(source: 0x700000039, destination: 0x700000029),
            userMapping,
        ] + ExternalFunctionKeyPolicy.mediaMappings
        expect(
            ExternalFunctionKeyPolicy.baselineSnapshot(from: baseline) == [
                HIDKeyMapping(source: 0x700000039, destination: 0x700000029),
                userMapping,
            ],
            "SnapClick media pairs must not become a new baseline"
        )

        var window = ExternalFunctionKeyReconciliationWindow()
        window.noteEvent(at: 0)
        let firstDeadline = window.deadline
        window.noteEvent(at: 0.3)
        expect(window.deadline! >= firstDeadline!, "late removal must not shorten reconnect coverage")
        expect(window.deadline! >= 8.3, "topology events must extend coverage from the latest event")
        expect(window.nextDelay(at: 0.3) == 0, "a new topology event must request an immediate sweep")
        expect(window.nextDelay(at: 0.3) == 0.1, "retries must back off after the immediate sweep")
        expect(window.verificationDelay(at: 0.3) >= 0.75, "verification must wait for Hub settling")
        expect(!window.canFinishVerification(at: 0.9), "verification must stay open during the settle period")
        expect(window.canFinishVerification(at: 1.1), "verification may finish after the settle period")

        for offset in 0..<20 {
            window.noteEvent(at: 1 + Double(offset) * 0.01)
        }
        expect(window.deadline! >= 31.19, "event storms must keep one extended recovery window")
        expect(window.nextDelay(at: 31.5) == nil, "the recovery window must stop at its deadline")

        var generations = ExternalFunctionKeyServiceGenerationState()
        generations.recordMiss(for: 100)
        expect(generations.readState(for: 100) == .temporarilyUnavailable, "first read miss must remain pending")
        generations.recordMiss(for: 100)
        expect(generations.readState(for: 100) == .confirmedEmpty, "same service may confirm an empty mapping on retry")
        generations.recordMiss(for: 200)
        expect(generations.readState(for: 200) == .temporarilyUnavailable, "new registry ID must start with a fresh read state")
        generations.removeServices(notIn: [200])
        expect(generations.readState(for: 100) == nil, "removed service state must be discarded")

        print("external function key reconnect tests passed")
    }
}
