// HuggingFaceDownloader.swift — pure URLSession implementation (no Hub/swift-transformers)
// Drop-in replacement for the speech-swift original.
import Foundation
import os

/// Download errors
public enum DownloadError: Error, LocalizedError {
    case failedToDownload(String)
    case invalidRemoteFileName(String)

    public var errorDescription: String? {
        switch self {
        case .failedToDownload(let file):
            return "Failed to download: \(file)"
        case .invalidRemoteFileName(let file):
            return "Refusing to write unsafe remote file name: \(file)"
        }
    }
}

/// HuggingFace model downloader — pure URLSession implementation.
/// Follows the Hub-style directory layout used by swift-transformers:
///   <base>/models/<org>/<model>/
public enum HuggingFaceDownloader {

    // MARK: - Cache Directory

    /// Return the local directory for a model repo.
    /// Layout: <basePath>/models/<repo-id-with-slashes>/
    public static func getCacheDirectory(for modelId: String, basePath: URL? = nil, cacheDirName: String = "thysper") throws -> URL {
        let base = basePath ?? resolveBaseCacheDir(cacheDirName: cacheDirName)
        let dir = base.appendingPathComponent("models", isDirectory: true)
                      .appendingPathComponent(modelId, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Check if safetensors weights exist in a directory.
    public static func weightsExist(in directory: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return false }
        let contents = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return contents.contains { $0.pathExtension == "safetensors" || $0.pathExtension == "mlmodelc" }
    }

    // MARK: - Download

    /// Download model files from HuggingFace.
    ///
    /// Downloads:
    ///  - `config.json` (always)
    ///  - All `.safetensors` files (unless `additionalFiles` contains explicit .safetensors)
    ///  - Files or glob patterns in `additionalFiles` (supports `**` wildcards)
    public static func downloadWeights(
        modelId: String,
        to directory: URL,
        additionalFiles: [String] = [],
        offlineMode: Bool = false,
        progressHandler: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        if weightsExist(in: directory) {
            progressHandler?(1.0)
            return
        }

        // Discover all files in the repo
        let allFiles = try await listRepoFiles(modelId: modelId)

        var filesToDownload: [String] = []

        let hasExplicitWeights = additionalFiles.contains { $0.hasSuffix(".safetensors") }
        if !hasExplicitWeights {
            filesToDownload += allFiles.filter { $0.hasSuffix(".safetensors") || $0 == "model.safetensors.index.json" }
        }

        // Always include config.json
        if !filesToDownload.contains("config.json") {
            filesToDownload.insert("config.json", at: 0)
        }

        // Expand glob patterns in additionalFiles against the repo file list
        for pattern in additionalFiles {
            if pattern.contains("*") || pattern.contains("?") {
                let matching = allFiles.filter { globMatches(pattern: pattern, path: $0) }
                for file in matching where !filesToDownload.contains(file) {
                    filesToDownload.append(file)
                }
            } else if !filesToDownload.contains(pattern) {
                filesToDownload.append(pattern)
            }
        }

        let total = Double(max(filesToDownload.count, 1))
        for (i, file) in filesToDownload.enumerated() {
            try await downloadFile(file, from: modelId, to: directory)
            progressHandler?(Double(i + 1) / total)
        }
    }

    // MARK: - Glob Matching

    /// Match a file path against a glob pattern.
    /// Supports `*` (any chars within a segment) and `**` (any chars across segments).
    static func globMatches(pattern: String, path: String) -> Bool {
        var patternParts = pattern.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var pathParts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)

        func match(pi: Int, pathi: Int) -> Bool {
            if pi == patternParts.count && pathi == pathParts.count { return true }
            if pi == patternParts.count { return false }

            let pat = patternParts[pi]
            if pat == "**" {
                // ** matches zero or more path segments
                for offset in 0...(pathParts.count - pathi) {
                    if match(pi: pi + 1, pathi: pathi + offset) { return true }
                }
                return false
            }

            if pathi == pathParts.count { return false }
            return segmentMatches(pattern: pat, string: pathParts[pathi]) && match(pi: pi + 1, pathi: pathi + 1)
        }

        return match(pi: 0, pathi: 0)
    }

    private static func segmentMatches(pattern: String, string: String) -> Bool {
        let p = Array(pattern), s = Array(string)
        var dp = Array(repeating: Array(repeating: false, count: s.count + 1), count: p.count + 1)
        dp[0][0] = true
        for i in 1...p.count {
            if p[i - 1] == "*" { dp[i][0] = dp[i - 1][0] }
        }
        for i in 1...p.count {
            for j in 1...s.count {
                if p[i - 1] == "*" {
                    dp[i][j] = dp[i - 1][j] || dp[i][j - 1]
                } else if p[i - 1] == "?" || p[i - 1] == s[j - 1] {
                    dp[i][j] = dp[i - 1][j - 1]
                }
            }
        }
        return dp[p.count][s.count]
    }

    // MARK: - Security Helpers

    public static func sanitizedCacheKey(for modelId: String) -> String {
        let replaced = modelId.replacingOccurrences(of: "/", with: "_")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let cleaned = replaced.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        var result = String(cleaned)
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: "._"))
        return result.isEmpty ? "model" : result
    }

    public static func validatedRemoteFileName(_ file: String) throws -> String {
        let base = URL(fileURLWithPath: file).lastPathComponent
        guard base == file else { throw DownloadError.invalidRemoteFileName(file) }
        guard !base.isEmpty, !base.hasPrefix("."), !base.contains("..") else {
            throw DownloadError.invalidRemoteFileName(file)
        }
        guard base.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            throw DownloadError.invalidRemoteFileName(file)
        }
        return base
    }

    public static func validatedLocalPath(directory: URL, fileName: String) throws -> URL {
        let local = directory.appendingPathComponent(fileName, isDirectory: false)
        let dirPath = directory.standardizedFileURL.path
        let localPath = local.standardizedFileURL.path
        let prefix = dirPath.hasSuffix("/") ? dirPath : (dirPath + "/")
        guard localPath.hasPrefix(prefix) else {
            throw DownloadError.invalidRemoteFileName(fileName)
        }
        return local
    }

    // MARK: - Private

    private static func resolveBaseCacheDir(cacheDirName: String) -> URL {
        let env = ProcessInfo.processInfo.environment
        if let override = env["THYSPER_CACHE_DIR"], !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent(cacheDirName, isDirectory: true)
    }

    /// List all files in a HuggingFace repo using the tree API.
    private static func listRepoFiles(modelId: String) async throws -> [String] {
        let urlString = "https://huggingface.co/api/models/\(modelId)"
        guard let url = URL(string: urlString) else {
            throw DownloadError.failedToDownload("Invalid model id: \(modelId)")
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let siblings = json["siblings"] as? [[String: Any]] else {
            return []
        }
        return siblings.compactMap { $0["rfilename"] as? String }
    }

    /// Download a single file from a HuggingFace repo.
    private static func downloadFile(_ filename: String, from modelId: String, to directory: URL) async throws {
        let urlString = "https://huggingface.co/\(modelId)/resolve/main/\(filename)"
        guard let url = URL(string: urlString) else {
            throw DownloadError.invalidRemoteFileName(filename)
        }
        let dest = directory.appendingPathComponent(filename, isDirectory: false)
        // Skip if already downloaded
        if FileManager.default.fileExists(atPath: dest.path) { return }
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let (tmpURL, _) = try await URLSession.shared.download(from: url)
        try FileManager.default.moveItem(at: tmpURL, to: dest)
    }
}
