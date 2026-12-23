import AVFoundation
import CoreMedia
import Foundation

private final class CaptureDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let firstBuffer = DispatchSemaphore(value: 0)

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        firstBuffer.signal()
    }
}

@main
private enum AudioCaptureCompatibilityTest {
    static func main() throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            fputs("microphone access is not authorized for this test process\n", stderr)
            exit(77)
        }
        guard let control = try SystemAudioDevice.controlOutputID() else {
            fputs("control output is not installed\n", stderr)
            exit(1)
        }

        let originalOutput = try SystemAudioDevice.defaultOutputID()
        let watchdog = DispatchWorkItem {
            try? SystemAudioDevice.setDefaultOutput(originalOutput)
            fputs("AVCaptureSession start timed out\n", stderr)
            exit(124)
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + 8,
            execute: watchdog
        )
        defer {
            watchdog.cancel()
            try? SystemAudioDevice.setDefaultOutput(originalOutput)
        }

        guard let microphone = AVCaptureDevice.default(for: .audio) else {
            fputs("default microphone is unavailable\n", stderr)
            exit(1)
        }

        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: microphone)
        let output = AVCaptureAudioDataOutput()
        let delegate = CaptureDelegate()
        output.setSampleBufferDelegate(
            delegate,
            queue: DispatchQueue(label: "com.snapclick.audio-capture-test")
        )
        guard session.canAddInput(input), session.canAddOutput(output) else {
            fputs("AVCaptureSession rejected its audio graph\n", stderr)
            exit(1)
        }
        session.addInput(input)
        session.addOutput(output)
        try SystemAudioDevice.setDefaultOutput(control)
        session.startRunning()
        guard delegate.firstBuffer.wait(timeout: .now() + 2) == .success else {
            session.stopRunning()
            fputs("AVCaptureSession produced no microphone buffers\n", stderr)
            exit(1)
        }
        session.stopRunning()

        puts("control output AVCapture compatibility passed")
    }
}
