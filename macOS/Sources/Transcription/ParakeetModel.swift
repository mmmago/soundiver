import Foundation

/// The files of Parakeet TDT 0.6b v3, made by NVIDIA (CC BY 4.0) and converted for sherpa-onnx. The app comes without them.
enum ParakeetModel {
    private struct Part {
        let name: String
        let length: Int64
        let sha256: String
    }

    /// 25 European languages: it finds by itself which one is spoken.
    static let languages = ["bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it", "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk"]

    private static let source = URL(string: "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/1b9656b62082e659d631466eedad15e7fa75b2e0")!
    private static let parts = [
        Part(name: "tokens.txt", length: 93_939, sha256: "d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"),
        Part(name: "joiner.int8.onnx", length: 6_355_277, sha256: "cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98"),
        Part(name: "decoder.int8.onnx", length: 11_845_274, sha256: "0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5"),
        Part(name: "encoder.int8.onnx", length: 653_312_901, sha256: "75746d7d8c3c386eb12e4a853f97bc821c577f2635aba078777ed3466c5dfd2f"),
    ]

    /// The tests can have it elsewhere.
    static let folder = ProcessInfo.processInfo.environment["PARAKEET_MODEL"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        ?? AppIdentity.supportFolder.appending(path: "Models/parakeet-tdt-0.6b-v3-int8", directoryHint: .isDirectory)
    static var length: Int64 { parts.reduce(0) { $0 + $1.length } }
    /// "671.6 MB".
    static var size: String { ByteCountFormatter.string(fromByteCount: length, countStyle: .file) }

    /// A file only has its name once it's whole and checked.
    static var isInstalled: Bool { parts.allSatisfy { FileManager.default.fileExists(atPath: folder.appending(path: $0.name).path(percentEncoded: false)) } }

    /// Goes on from where it was stopped. `progress`: from 0 to 1, on any thread.
    @concurrent static func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let whole = Double(length)
        var before: Int64 = 0
        for part in parts {
            let file = folder.appending(path: part.name), partial = folder.appending(path: part.name + ".part")
            if !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                let start = before
                try await FileDownload.fetch(source.appending(path: part.name), to: partial, length: part.length, sha256: part.sha256) {
                    progress(Double(start + $0) / whole)
                }
                try FileManager.default.moveItem(at: partial, to: file)
            }
            before += part.length
        }
    }

    static func remove() throws {
        if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) { try FileManager.default.removeItem(at: folder) }
    }
}
