import Foundation

/// The encrypted part of the corpus: the test key of pai-cloud's shared vectors
/// (`shared/e2e-vectors.json`, a key no one's data is sealed under) and envelopes sealed with it.
/// The personal list holds one encrypted todo, the Me state `encrypted` has the private entries
/// encrypted (one end to end, one on arrival), and `-PaiFixtureEncryption` makes the rich note
/// encrypted, gives the person a key on the server and, as `key`, puts it on the phone.
extension PaiFixtures {
    static let e2eSecret = "HrH8uZWINHGx1EO3qved34YRwO5MDZv78aB-iJrQ6Tk"
    static let e2ePrivateScalar = "12mTaHDyzq65eUjfIP7ZQyL54FiGtKZ3mm1ftvsji-Q"

    /// What `GET /api/e2e/key` answers for the fixture person.
    public static let e2eServerKey =
        #"{"kid":"2_f4NpDKr7U","public_key":"BF19PLn1bl2dTDnNeDzck5KReTYNFMqLs9OHHcIljJjOpG8NoUpHoj9cvDBlteE7wWbAwHEverFOG-RsmK41kqk","wrapped_private":"pe1.s.2_f4NpDKr7U.hXs8yzCPMp6vh2d4.wSNLy2q7E1tr9TBn9asH9Mx6GEUooxsN3M5Utbll2zxUsq68n01h-KhNtY_WEgEEng20KL6J8sGj-1zmXiy5W2ApQQ","created_at":"2026-11-20T09:00:00.000001+00:00"}"#

    /// The fixture key, as a phone holding it has it.
    public static var e2eKey: E2EKey {
        // The vectors' values, which `E2EVectorsTests` holds to the contract.
        try! E2EKey(secret: Base64URL.decode(e2eSecret), privateScalar: Base64URL.decode(e2ePrivateScalar))
    }

    /// `{"title": "Call the dentist"}`.
    static let e2eTodoTitle =
        "pe1.s.2_f4NpDKr7U.i0GRRqgUOhZaZmEX.82GbGZ_jXkYORNyKYHIjcxx0oJjKrCoecARHNR9KwUIzqlKCbk7TViXEpE0"

    /// A private entry written on a phone with the key: "Schlecht geschlafen, aber der Spaziergang
    /// half."
    static let e2eEntryEndToEnd =
        "pe1.s.2_f4NpDKr7U.QTFqUBlyzSnrqIYH.bLUHZPy9pCFw56Yv_1ONWiLKfX8fYy1dmJWinMKTDJYZHAONqR21E6lxZJLXaWTFo-LOzNF43cB5MqfYZIXOYMj8gD3XgD3JPck"

    /// A private entry from the watch, sealed by the server on arrival: "Private entry from the
    /// watch".
    static let e2eEntryOnArrival =
        "pe1.p.2_f4NpDKr7U.BLG6URLKbxf8DHy3ae-qDj3lWpxD94BIwj8jiyjRTwwlSPsB8A2KIZHjz1tbDeruo_puNXb1DAwnGvARbnWTD04.1zLyO5IDYsWNTnxP.ZUstZflBnGcEB6PH-zCYCMLq8rpyuhxyqaAORqUydJIhz_uDaDoEZYcuV4XKKEI5FG0nsCK8xQ"

    /// An encrypted note's body: "Private note", a blank line, "with a [[Link]] and #tag inside the
    /// ciphertext."
    static let e2eNoteBody =
        "```pai-e2e\npe1.s.2_f4NpDKr7U.Tu-zp-Mtpk-_sN8O.avw96GeGmpnriIG2PEDW1cDg5lS-I_0HIqqBaBJ032GNe5kGt92U5njasa0qnoKOIFK2gmYBcXBUVSoqjhHpgOhLfJ_iB6Eko6HS3CBy_0jk5c0_dkzgs1MG\n```\n"

    /// The rich note, encrypted: what `GET /api/notes/{id}` answers for it under
    /// `-PaiFixtureEncryption`.
    public static var noteDetailEncrypted: String {
        smallNote(
            id: noteID,
            name:
                "Engram: how the memory tree is laid out, what reads it back, and why notes are the part written on purpose",
            summary: nil, tags: [],
            body: e2eNoteBody.replacingOccurrences(of: "\n", with: "\\n"))
    }
}
