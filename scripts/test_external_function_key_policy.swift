import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
enum ExternalFunctionKeyPolicyTest {
    static func main() {
        let mappings = ExternalFunctionKeyPolicy.mediaMappings
        expect(mappings.count == 12, "F1-F12 must all be mapped")
        expect(mappings.first == HIDKeyMapping(source: 0x70000003A, destination: 0xC00000070), "F1 must lower display brightness")
        expect(mappings[3] == HIDKeyMapping(source: 0x70000003D, destination: 0xC000002A2), "F4 must emit Launchpad")
        expect(mappings[7] == HIDKeyMapping(source: 0x700000041, destination: 0xC000000CD), "F8 must play or pause")
        expect(mappings.last == HIDKeyMapping(source: 0x700000045, destination: 0xC000000E9), "F12 must raise volume")

        let capsLockSwap = HIDKeyMapping(source: 0x700000039, destination: 0x700000029)
        let oldF1 = HIDKeyMapping(source: 0x70000003A, destination: 0x700000004)
        let baseline = [capsLockSwap, oldF1]
        let enabled = ExternalFunctionKeyPolicy.applyingMediaMappings(to: baseline)
        expect(enabled.contains(capsLockSwap), "unrelated mappings must survive")
        expect(!enabled.contains(oldF1), "the selected mode owns F1-F12 sources")
        expect(enabled.count == 13, "unrelated mapping plus twelve media mappings expected")
        expect(ExternalFunctionKeyPolicy.restoring(snapshot: baseline, current: enabled) == baseline, "saved baseline must restore byte-for-byte")
        expect(ExternalFunctionKeyPolicy.restoring(snapshot: nil, current: enabled) == [capsLockSwap], "missing snapshot must remove only SnapClick media pairs")

        print("external function key policy tests passed")
    }
}
