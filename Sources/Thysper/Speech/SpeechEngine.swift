import Foundation
import os

/// Wraps ParakeetStreamingASRModel with audio capture and amplitude-based VAD.
///
/// Callbacks are delivered on an arbitrary thread — callers should dispatch to main.
actor SpeechEngine {

    private let log = Logger(subsystem: "com.thysper", category: "SpeechEngine")

    struct Callbacks: Sendable {
        var onPartialTranscript: (@Sendable (String) -> Void)?
        var onFinalTranscript: (@Sendable (String) -> Void)?
        var onSilenceDetected: (@Sendable () -> Void)?
        var onSpeechResumed: (@Sendable () -> Void)?
    }

    // MARK: - Private state

    private let capture = AudioCapture()
    private var model: ParakeetStreamingASRModel?
    private var session: StreamingSession?
    private var callbacks: Callbacks = Callbacks()

    // Amplitude-based VAD
    private let rmsThreshold: Float = 0.008
    private let silenceTimeoutSec: Double = 1.4
    private var isSilent = false
    private var silenceStartDate: Date?

    private var isRunning = false

    // MARK: - Public API

    func start(callbacks: Callbacks = Callbacks()) async throws {
        guard !isRunning else { return }
        self.callbacks = callbacks

        let model = try await loadCachedModel()
        self.model = model
        self.session = try model.createSession()
        isRunning = true

        try await capture.start { [weak self] samples in
            Task { await self?.handleAudio(samples) }
        }
        log.info("SpeechEngine started")
    }

    func stop() async {
        isRunning = false
        await capture.stop()
        session = nil
        model = nil
        isSilent = false
        silenceStartDate = nil
        log.info("SpeechEngine stopped")
    }

    // MARK: - Audio processing

    private func handleAudio(_ samples: [Float]) {
        guard isRunning, let session else { return }

        // VAD: measure RMS amplitude
        let rms = rmsAmplitude(samples)
        let nowSilent = rms < rmsThreshold

        if nowSilent {
            if silenceStartDate == nil { silenceStartDate = Date() }
            let elapsed = Date().timeIntervalSince(silenceStartDate!)
            if !isSilent && elapsed >= silenceTimeoutSec {
                isSilent = true
                callbacks.onSilenceDetected?()
            }
        } else {
            if isSilent {
                isSilent = false
                silenceStartDate = nil
                callbacks.onSpeechResumed?()
            } else {
                silenceStartDate = nil
            }
        }

        // Feed to ASR (always — helps with EOU detection even during silence)
        if let partials = try? session.pushAudio(samples) {
            for partial in partials {
                if partial.isFinal {
                    callbacks.onFinalTranscript?(partial.text)
                } else if !partial.text.isEmpty {
                    callbacks.onPartialTranscript?(partial.text)
                }
            }
        }
    }

    // MARK: - Model loading (cache only — downloads handled by ModelManager)

    private func loadCachedModel() async throws -> ParakeetStreamingASRModel {
        let modelId = ModelManager.defaultModelId
        let cacheDir = try HuggingFaceDownloader.getCacheDirectory(for: modelId)
        guard HuggingFaceDownloader.weightsExist(in: cacheDir) else {
            throw SpeechError.modelNotDownloaded
        }
        return try await ParakeetStreamingASRModel.fromPretrained(modelId: modelId, progressHandler: nil)
    }

    // MARK: - Helpers

    private func rmsAmplitude(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumSq = samples.reduce(0.0) { $0 + $1 * $1 }
        return (sumSq / Float(samples.count)).squareRoot()
    }
}

// MARK: - Errors

enum SpeechError: Error, LocalizedError {
    case modelNotDownloaded

    var errorDescription: String? {
        switch self {
        case .modelNotDownloaded:
            "Parakeet model not downloaded. Open Settings → Models to download it."
        }
    }
}
