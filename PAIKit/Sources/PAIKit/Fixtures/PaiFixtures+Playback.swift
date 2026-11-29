import Foundation

extension PaiFixtures {
    /// The assistant reply of the corpus the playback screens read: it has prose and a first-words
    /// title, and `GET /api/session/{id}/playback/{message_id}` answers for it.
    public static let playbackReplyId = 9054

    /// `GET /api/session/{id}/playback/{message_id}` — two short segments, nothing synthesised yet.
    public static let playbackManifest: String = #"""
        {
          "message_id": 9054, "voice_id": null, "model": "wavenet",
          "segments": [
            { "index": 0, "chars": 180, "est_ms": 2000, "duration_ms": null, "ready": false,
              "provider": "google" },
            { "index": 1, "chars": 160, "est_ms": 2000, "duration_ms": null, "ready": false,
              "provider": "google" }
          ],
          "usage": {
            "chars_used": 1200, "daily_char_cap": 250000,
            "credits_used": 1200, "daily_credit_cap": 250000, "resets_at": "2026-08-30T00:00:00+00:00"
          }
        }
        """#

    /// `GET /api/playback/voices` — the owner's model's voices in the person's language; the
    /// person has picked none, so the default reads for them. `elevenlabs` repeats `voices` as the
    /// backend does for the build in the field.
    public static let playbackVoices: String = #"""
        {
          "model": "wavenet",
          "voices": [
            { "voice_id": "de-DE-Wavenet-H", "name": "Wavenet H", "language": "de-DE", "gender": "female" },
            { "voice_id": "de-DE-Wavenet-G", "name": "Wavenet G", "language": "de-DE", "gender": "female" },
            { "voice_id": "de-DE-Wavenet-F", "name": "Wavenet F", "language": "de-DE", "gender": null }
          ],
          "elevenlabs": [
            { "voice_id": "de-DE-Wavenet-H", "name": "Wavenet H", "language": "de-DE", "gender": "female" }
          ],
          "default_voice_id": "de-DE-Wavenet-H", "builtin_voice_id": "de-DE-Wavenet-H"
        }
        """#

    /// `GET /api/playback/usage` (owner only): the month so far.
    public static let playbackMonthUsage: String = #"""
        {
          "month": "2026-11", "starts_at": "2026-11-01T08:00:00+00:00", "ends_at": "2026-12-01T08:00:00+00:00",
          "model": "wavenet", "total_chars": 412000,
          "models": [
            { "model": "wavenet", "label": "WaveNet", "chars": 412000, "free_chars": 4000000,
              "free_share": 0.103, "usd_per_million": 4.0, "billed_usd": 0.0 },
            { "model": "neural2", "label": "Neural2", "chars": 0, "free_chars": 1000000,
              "free_share": 0.0, "usd_per_million": 16.0, "billed_usd": 0.0 }
          ],
          "people": [
            { "user_id": "00000000-0000-0000-0000-000000000001", "name": "Freddy", "chars": 380000, "by_model": { "wavenet": 380000 } },
            { "user_id": "00000000-0000-0000-0000-000000000002", "name": "Guest", "chars": 32000, "by_model": { "wavenet": 32000 } }
          ]
        }
        """#

    /// The refusal `-PaiFixturePlayback error` answers the manifest with: `detail` is an object.
    public static let playbackRefused: String = #"""
        { "detail": { "code": "playback_cap_reached", "message": "Today's playback limit is reached. It resets at midnight." } }
        """#

    /// A silent mono 8 kHz, 8-bit WAV: audio any player accepts, without a recording in the repo.
    public static func silentWav(seconds: Int) -> Data {
        let rate = 8000
        let samples = rate * seconds
        func le32(_ value: Int) -> [UInt8] { (0..<4).map { UInt8((value >> ($0 * 8)) & 0xff) } }
        func le16(_ value: Int) -> [UInt8] { (0..<2).map { UInt8((value >> ($0 * 8)) & 0xff) } }
        var bytes: [UInt8] = Array("RIFF".utf8) + le32(36 + samples) + Array("WAVEfmt ".utf8)
        bytes += le32(16) + le16(1) + le16(1) + le32(rate) + le32(rate) + le16(1) + le16(8)
        bytes += Array("data".utf8) + le32(samples) + [UInt8](repeating: 128, count: samples)
        return Data(bytes)
    }
}
