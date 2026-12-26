import CoreMedia
import Foundation
import Speech

/// macOS's recognizer for a language: its transcriber, made for long recordings, or else its dictation, which has more languages
/// (Dutch, Polish, Swedish…). Both give each piece of text its time.
@available(macOS 26, *)
enum TranscriptionModule {
    case transcriber(SpeechTranscriber)
    case dictation(DictationTranscriber)

    /// For the language macOS has closest to `identifier` ("fr_LU" may be "fr_FR"), the transcriber first. nil when neither has it.
    static func make(for identifier: String) async -> TranscriptionModule? {
        let wanted = Locale(identifier: identifier)
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            return .transcriber(SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange]))
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) {
            return .dictation(DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
                                                   reportingOptions: [], attributeOptions: [.audioTimeRange]))
        }
        return nil
    }

    /// Every language either one has, and those that are on this Mac.
    static func languages() async -> (supported: Set<String>, installed: Set<String>, dictationOnly: Set<String>) {
        let transcriber = Set(await SpeechTranscriber.supportedLocales.map(\.identifier))
        let dictation = Set(await DictationTranscriber.supportedLocales.map(\.identifier))
        let installed = Set(await SpeechTranscriber.installedLocales.map(\.identifier))
            .union(await DictationTranscriber.installedLocales.filter { !transcriber.contains($0.identifier) }.map(\.identifier))
        return (transcriber.union(dictation), installed, dictation.subtracting(transcriber))
    }

    var module: any SpeechModule {
        switch self {
        case .transcriber(let transcriber): transcriber
        case .dictation(let dictation): dictation
        }
    }

    var locale: Locale {
        switch self {
        case .transcriber(let transcriber): transcriber.selectedLocales.first ?? .current
        case .dictation(let dictation): dictation.selectedLocales.first ?? .current
        }
    }

    /// Each final result: its text, with a time for each piece, and the time it covers.
    func forEachResult(_ body: (AttributedString, CMTimeRange) -> Void) async throws {
        switch self {
        case .transcriber(let transcriber):
            for try await result in transcriber.results { body(result.text, result.range) }
        case .dictation(let dictation):
            for try await result in dictation.results { body(result.text, result.range) }
        }
    }
}
