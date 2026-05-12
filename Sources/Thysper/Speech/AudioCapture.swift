import AVFoundation
import os

/// Captures microphone audio and delivers [Float] PCM chunks at 16 kHz mono.
actor AudioCapture {

    private let log = Logger(subsystem: "com.thysper", category: "AudioCapture")
    private var engine: AVAudioEngine?
    private var isRunning = false

    typealias SampleHandler = @Sendable ([Float]) -> Void

    // MARK: - Start / Stop

    func start(handler: @escaping SampleHandler) throws {
        guard !isRunning else { return }

        let e = AVAudioEngine()
        let input = e.inputNode
        let inputFormat = input.outputFormat(forBus: 0)

        // Resample to 16 kHz mono if needed
        let targetFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!

        // Install converter tap if the hardware format differs from 16 kHz
        if inputFormat.sampleRate == 16_000 && inputFormat.channelCount == 1 {
            input.installTap(onBus: 0, bufferSize: 1024, format: targetFormat) { buf, _ in
                handler(buf.toFloatSamples())
            }
        } else {
            guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
                throw CaptureError.converterUnavailable
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buf, _ in
                let outputFrames = AVAudioFrameCount(
                    Double(buf.frameLength) * 16_000 / inputFormat.sampleRate
                )
                guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrames) else {
                    return
                }
                var error: NSError?
                converter.convert(to: converted, error: &error) { _, outStatus in
                    outStatus.pointee = .haveData
                    return buf
                }
                if error == nil { handler(converted.toFloatSamples()) }
            }
        }

        try e.start()
        engine = e
        isRunning = true
        log.info("Audio capture started at \(inputFormat.sampleRate) Hz → 16000 Hz")
    }

    func stop() {
        guard isRunning else { return }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        isRunning = false
        log.info("Audio capture stopped")
    }
}

// MARK: - AVAudioPCMBuffer helper

private extension AVAudioPCMBuffer {
    func toFloatSamples() -> [Float] {
        guard let channel = floatChannelData else { return [] }
        let count = Int(frameLength)
        return Array(UnsafeBufferPointer(start: channel[0], count: count))
    }
}

// MARK: - Errors

enum CaptureError: Error, LocalizedError {
    case converterUnavailable

    var errorDescription: String? {
        switch self {
        case .converterUnavailable: "Could not create audio format converter."
        }
    }
}
