import AVFoundation
import Speech
import os

// AVAudioPCMBuffer is safe to send across isolation boundaries when not mutated concurrently.
extension AVAudioPCMBuffer: @unchecked @retroactive Sendable {}

/// Drives speech-to-text transcription using `SpeechAnalyzer` + amplitude-based VAD.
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

    private let languageManager: LanguageManager
    private let audioEngine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var analyzerFormat: AVAudioFormat?

    private var analyzer: SpeechAnalyzer?
    private var streamContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var bufferContinuation: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var analyzeTask: Task<Void, Never>?
    private var resultTask: Task<Void, Never>?
    private var bufferTask: Task<Void, Never>?

    private var callbacks: Callbacks = Callbacks()

    // Amplitude-based VAD
    private let rmsThreshold: Float = 0.008
    private let silenceTimeoutSec: Double = 1.4
    private var isSilent = false
    private var silenceStartDate: Date?

    private var isRunning = false

    // MARK: - Init

    init(languageManager: LanguageManager) {
        self.languageManager = languageManager
    }

    // MARK: - Public API

    func start(callbacks: Callbacks = Callbacks()) async throws {
        guard !isRunning else { return }
        self.callbacks = callbacks

        let transcriber = await languageManager.makeTranscriber()
        try await startAudioEngine(transcriber: transcriber)
        startAnalysis(transcriber: transcriber)
        isRunning = true
        log.info("SpeechEngine started")
    }

    func stop() async {
        isRunning = false
        tearDownAnalysis()
        bufferContinuation?.finish()
        bufferContinuation = nil
        bufferTask?.cancel()
        bufferTask = nil
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        converter = nil
        analyzerFormat = nil
        isSilent = false
        silenceStartDate = nil
        log.info("SpeechEngine stopped")
    }

    /// Discard the current analysis session and start a fresh one.
    /// Call this when the user edits the text field so accumulated ASR context is cleared.
    func resetSession() async {
        guard isRunning else { return }
        tearDownAnalysis()
        let transcriber = await languageManager.makeTranscriber()
        startAnalysis(transcriber: transcriber)
        log.info("SpeechEngine: session reset")
    }

    // MARK: - Audio engine

    private func startAudioEngine(transcriber: SpeechTranscriber) async throws {
        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        let targetFmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
            ?? AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        analyzerFormat = targetFmt

        // Build a buffer stream; the tap closure yields directly to avoid Task-in-tap data-race warnings.
        let (bufStream, bufCont) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        bufferContinuation = bufCont

        if inputFormat.sampleRate == targetFmt.sampleRate &&
           inputFormat.channelCount == targetFmt.channelCount {
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: targetFmt) { buf, _ in
                bufCont.yield(buf)
            }
        } else {
            guard let conv = AVAudioConverter(from: inputFormat, to: targetFmt) else {
                throw SpeechError.audioConverterUnavailable
            }
            converter = conv
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buf, _ in
                let outputFrames = AVAudioFrameCount(
                    Double(buf.frameLength) * targetFmt.sampleRate / buf.format.sampleRate
                )
                guard let converted = AVAudioPCMBuffer(pcmFormat: targetFmt, frameCapacity: outputFrames)
                else { return }
                var convError: NSError?
                conv.convert(to: converted, error: &convError) { _, outStatus in
                    outStatus.pointee = .haveData
                    return buf
                }
                if convError == nil { bufCont.yield(converted) }
            }
        }

        // Drive handleBuffer from the actor's own context.
        bufferTask = Task { [weak self] in
            for await buf in bufStream {
                await self?.handleBuffer(buf)
            }
        }

        try audioEngine.start()
    }

    private func handleBuffer(_ buffer: AVAudioPCMBuffer) {
        guard isRunning else { return }
        streamContinuation?.yield(AnalyzerInput(buffer: buffer))

        guard let channelData = buffer.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: channelData, count: Int(buffer.frameLength)))
        handleVAD(samples)
    }

    // MARK: - SpeechAnalyzer session

    private func startAnalysis(transcriber: SpeechTranscriber) {
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        streamContinuation = continuation

        // Capture Sendable values for use in tasks without retaining the actor.
        let log = log
        let callbacks = callbacks

        analyzeTask = Task {
            do {
                let lastSampleTime = try await analyzer.analyzeSequence(stream)
                if let t = lastSampleTime {
                    try? await analyzer.finalizeAndFinish(through: t)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } catch is CancellationError {
                // Normal cancellation from resetSession() or stop().
            } catch {
                log.error("SpeechAnalyzer error: \(error)")
            }
        }

        resultTask = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    guard !text.isEmpty else { continue }
                    if result.isFinal {
                        log.info("ASR FINAL: '\(text)'")
                        callbacks.onFinalTranscript?(text)
                    } else {
                        log.debug("ASR partial: '\(text)'")
                        callbacks.onPartialTranscript?(text)
                    }
                }
            } catch is CancellationError {
                // Normal.
            } catch {
                log.error("SpeechTranscriber results error: \(error)")
            }
        }
    }

    private func tearDownAnalysis() {
        streamContinuation?.finish()
        streamContinuation = nil
        analyzeTask?.cancel()
        analyzeTask = nil
        resultTask?.cancel()
        resultTask = nil
        analyzer = nil
    }

    // MARK: - VAD

    private func handleVAD(_ samples: [Float]) {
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
    }

    private func rmsAmplitude(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumSq = samples.reduce(0.0) { $0 + $1 * $1 }
        return (sumSq / Float(samples.count)).squareRoot()
    }
}

// MARK: - Errors

enum SpeechError: Error, LocalizedError {
    case audioConverterUnavailable

    var errorDescription: String? {
        switch self {
        case .audioConverterUnavailable:
            "Could not create an audio format converter for the Speech framework."
        }
    }
}


