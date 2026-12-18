import Foundation

/// Where a take's ledger lives — a sandboxed path (`FileManager.default.urls(for:in:)`) that
/// `LedgerFile`'s pure Foundation code cannot know for itself, the same split
/// `RecordingAudioStorage` (`RecordingsStore.swift`) already draws for a take's audio.
public protocol LedgerStorage: Sendable {
    func ledgerURL(id: String) -> URL
}

/// Reads back a range of a take's own sent audio — the batch backfill's only need from disk. The
/// range is already in bytes past the header (`WavByteRange`, `TakeAddressing.swift`); an
/// implementation is a seek and a read over the sandboxed file `LedgerStorage` names for the same
/// take id.
public protocol TakeAudioReader: Sendable {
    func readSamples(id: String, range: WavByteRange) async throws -> Data
}
