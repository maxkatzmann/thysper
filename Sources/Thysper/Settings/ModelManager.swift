import Foundation
import os

/// Manages the lifecycle of downloadable ASR models.
@MainActor
final class ModelManager: ObservableObject {

    nonisolated static let defaultModelId = "aufklarer/Parakeet-EOU-120M-CoreML-INT8"

    nonisolated static let availableModels: [ModelInfo] = [
        ModelInfo(
            id: "aufklarer/Parakeet-EOU-120M-CoreML-INT8",
            displayName: "Parakeet EOU 120M (INT8)",
            description: "Fast, CoreML-accelerated streaming ASR. ~200 MB.",
            sizeDescription: "~200 MB"
        )
    ]

    @Published var modelStates: [String: ModelState] = [:]

    private let log = Logger(subsystem: "com.thysper", category: "ModelManager")

    // MARK: - Init

    init() {
        refreshStates()
    }

    // MARK: - Public API

    func refreshStates() {
        for model in Self.availableModels {
            let cached = isDownloaded(modelId: model.id)
            modelStates[model.id] = cached ? .downloaded : .notDownloaded
        }
    }

    func isDownloaded(modelId: String) -> Bool {
        guard let dir = try? HuggingFaceDownloader.getCacheDirectory(for: modelId) else { return false }
        return HuggingFaceDownloader.weightsExist(in: dir)
    }

    func download(modelId: String) async throws {
        modelStates[modelId] = .downloading(progress: 0)
        do {
            let dir = try HuggingFaceDownloader.getCacheDirectory(for: modelId)
            try await HuggingFaceDownloader.downloadWeights(
                modelId: modelId,
                to: dir,
                additionalFiles: [
                    "encoder.mlmodelc/**",
                    "decoder.mlmodelc/**",
                    "joint.mlmodelc/**",
                    "vocab.json",
                    "config.json",
                ]
            ) { [weak self] progress in
                let p = progress
                Task { @MainActor [weak self] in
                    self?.modelStates[modelId] = .downloading(progress: p)
                }
            }
            modelStates[modelId] = .downloaded
            log.info("Model \(modelId) downloaded")
        } catch {
            modelStates[modelId] = .failed(error.localizedDescription)
            throw error
        }
    }

    func remove(modelId: String) {
        guard let dir = try? HuggingFaceDownloader.getCacheDirectory(for: modelId) else { return }
        try? FileManager.default.removeItem(at: dir)
        modelStates[modelId] = .notDownloaded
        log.info("Model \(modelId) removed")
    }

    // MARK: - Types

    struct ModelInfo {
        let id: String
        let displayName: String
        let description: String
        let sizeDescription: String
    }

    enum ModelState: Equatable {
        case notDownloaded
        case downloading(progress: Double)
        case downloaded
        case failed(String)
    }
}
