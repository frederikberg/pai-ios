import XCTest

@testable import PAIKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private actor FakeDevicesApi: PushDevicesApiClient {
    var devices: [PushDevice]
    private(set) var patches: [(String, PushDevicePatch)] = []
    var refuses = false
    init(devices: [PushDevice]) { self.devices = devices }
    func refuseWrites() { refuses = true }
    func listPushDevices() async throws -> [PushDevice] { devices }
    /// Keeps what the server keeps: a muted list replaces the device's own.
    func patchPushDevice(id: String, _ patch: PushDevicePatch) async throws {
        if refuses { throw PaiError.detail("names no notification kind: nope", statusCode: 422) }
        patches.append((id, patch))
        guard let muted = patch.mutedChannels, let index = devices.firstIndex(where: { $0.id == id }) else { return }
        let old = devices[index]
        devices[index] = PushDevice(
            id: old.id, kind: old.kind, name: old.name, thisDevice: old.thisDevice, mutedChannels: muted)
    }
}

private actor FakeConnectionsApi: ConnectionsApiClient {
    private(set) var tested: [String] = []
    private(set) var loads = 0
    var failTest = false
    func listConnections() async throws -> [ServiceConnection] {
        loads += 1
        return [
            ServiceConnection(id: "anthropic", label: "Anthropic", kind: .model, testable: true),
            ServiceConnection(id: "home_assistant", label: "Home Assistant", kind: .integration, testable: true),
        ]
    }
    func testConnection(id: String) async throws -> ConnectionTestResult {
        if failTest { throw PaiError.detail("Anthropic has no key or address to test with", statusCode: 409) }
        tested.append(id)
        return ConnectionTestResult(ok: true, latencyMs: 120)
    }
    func setConnectionAddressPart(id: String, value: String?) async throws -> ServiceConnection {
        ServiceConnection(id: id, label: id, kind: .model)
    }
    func failTests() { failTest = true }
}

private actor FakeRoutesApi: ModelRoutesApiClient {
    var features: [ModelFeature]
    var refusal: PaiError?
    private(set) var puts: [(String, ModelRouteUpdate)] = []
    init(features: [ModelFeature]) { self.features = features }
    func refuse(with error: PaiError?) { refusal = error }
    func listModelFeatures() async throws -> [ModelFeature] { features }
    func putModelRoute(feature: String, _ update: ModelRouteUpdate) async throws -> ModelFeature {
        if let refusal { throw refusal }
        puts.append((feature, update))
        let old = features.first { $0.id == feature }!
        return ModelFeature(
            id: old.id, label: old.label, group: old.group, default: update.default, fallback: update.fallback,
            choices: old.choices, fallbackChoices: old.fallbackChoices)
    }
}

/// The delivery settings: this phone's pause and sleep window, the connections list, and the model routes.
final class DeliverySettingsTests: XCTestCase {
    override func tearDown() {
        PaiStubURLProtocol.reset()
        super.tearDown()
    }

    private func client() throws -> PaiApiClient {
        let factory = try PaiRequestFactory(
            baseURL: "https://pai.example.com", deviceName: "Test iPhone", tokenProvider: { "jwt" })
        return PaiApiClient(requestFactory: factory, urlSession: PaiStubURLProtocol.makeSession())
    }

    private func stub(_ json: String) {
        PaiStubURLProtocol.stub = .init(
            statusCode: 200, headers: ["Content-Type": "application/json"], body: Data(json.utf8))
    }

    private func sentBody() throws -> [String: Any] {
        try XCTUnwrap(
            try JSONSerialization.jsonObject(with: XCTUnwrap(PaiStubURLProtocol.capturedBody)) as? [String: Any])
    }

    // MARK: Registration carries the window

    /// The window and the wake-early moment are always written: an omitted key would leave a window
    /// the person turned off still in force on the server.
    func testRegistrationAlwaysWritesTheSleepWindowAndWakeEarlyAsNullOrValue() async throws {
        stub(#"{"token":"abc","registered":true,"last_seen_at":null}"#)
        _ = try await client().registerDevice(token: "abc")
        let off = try sentBody()
        XCTAssertTrue(off["sleep"] is NSNull)
        XCTAssertTrue(off["sleep_skip_until"] is NSNull)

        let choice = DeviceSleepChoice(
            window: .init(start: "22:00", end: "05:00", tz: "Europe/Berlin"), skipUntil: "2026-11-26T04:00:00+00:00")
        _ = try await client().registerDevice(token: "abc", sleep: choice)
        let on = try sentBody()
        XCTAssertEqual(on["sleep"] as? [String: String], ["start": "22:00", "end": "05:00", "tz": "Europe/Berlin"])
        XCTAssertEqual(on["sleep_skip_until"] as? String, "2026-11-26T04:00:00+00:00")
    }

    func testTheStoreHandsTheServerTheWindowTheSleepStoreHolds() {
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let store = SleepModeStore(
            storage: SettingsInMemoryKeyValueStore(), now: { clock }, zone: { TimeZone(identifier: "Europe/Berlin")! },
            makeSalt: { "00112233445566778899aabbccddeeff" })
        XCTAssertEqual(store.deviceChoice(), .none, "sleep mode off sends nothing, which clears the server's")
        store.enable(window: .standard, pin: "1234")
        XCTAssertEqual(
            store.deviceChoice().window, .init(start: "22:00", end: "05:00", tz: "Europe/Berlin"))
        XCTAssertNil(store.deviceChoice().skipUntil)
    }

    func testUTCStringsCarryTheirOffsetAndWholeSeconds() {
        XCTAssertEqual(
            IsoTimestamp.utcString(from: IsoTimestamp.date(from: "2026-11-26T05:00:00.987+01:00")!),
            "2026-11-26T04:00:00+00:00")
    }

    // MARK: Devices

    func testADevicesPauseEndsWithNullAndStartsWithAnOffsetTime() throws {
        func sent(_ patch: PushDevicePatch) throws -> [String: Any] {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(patch)) as? [String: Any])
        }
        XCTAssertTrue(try sent(PushDevicePatch(pause: .resume))["paused_until"] is NSNull)
        XCTAssertEqual(
            try sent(PushDevicePatch(pause: .until("2026-11-25T23:00:00+00:00")))["paused_until"] as? String,
            "2026-11-25T23:00:00+00:00")
        XCTAssertEqual(
            try sent(PushDevicePatch(mutedChannels: ["reports", "alarm"]))["muted_channels"] as? [String],
            ["reports", "alarm"])
        XCTAssertEqual(
            try sent(PushDevicePatch(mutedChannels: []))["muted_channels"] as? [String], [],
            "every tick back on is an empty list, not an absent key")
        XCTAssertTrue(try sent(PushDevicePatch()).isEmpty)
    }

    func testThePausePresetsEndWhereTheyDoAndTheMorningIsTheNextOne() {
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        let now = IsoTimestamp.date(from: "2026-11-25T23:30:00+01:00")!
        let presets = PushPausePreset.presets(now: now, zone: berlin)
        XCTAssertEqual(presets.map(\.until).prefix(3).map { $0.timeIntervalSince(now) }, [1800, 3600, 10800])
        XCTAssertEqual(presets.last?.until, IsoTimestamp.date(from: "2026-11-26T07:00:00+01:00")!)
        let earlier = PushPausePreset.presets(now: IsoTimestamp.date(from: "2026-11-25T06:00:00+01:00")!, zone: berlin)
        XCTAssertEqual(earlier.last?.until, IsoTimestamp.date(from: "2026-11-25T07:00:00+01:00")!)
    }

    @MainActor
    func testThisPhoneIsTheRowMarkedAndPausingWritesToItsId() async throws {
        let api = FakeDevicesApi(devices: [
            PushDevice(id: "b1", kind: .browser, name: "Firefox"),
            PushDevice(id: "p1", kind: .iphone, name: "iPhone", thisDevice: true),
        ])
        let store = PushDevicesStore(api: api)
        await store.load()
        XCTAssertEqual(store.thisDevice?.id, "p1")
        XCTAssertEqual(store.otherDevices.map(\.id), ["b1"])

        await store.pause(try XCTUnwrap(store.thisDevice), until: Date(timeIntervalSince1970: 1_800_000_000))
        await store.setTick("reports", on: false, for: try XCTUnwrap(store.thisDevice))
        let patches = await api.patches
        XCTAssertEqual(patches.map(\.0), ["p1", "p1"])
        XCTAssertEqual(patches[0].1.pause, .until("2027-01-15T08:00:00+00:00"))
        XCTAssertEqual(patches[1].1.mutedChannels, ["reports"])
    }

    /// A tick is the whole list of unticked kinds: unticking adds one, ticking again takes it out,
    /// and a tick already where it is writes nothing.
    @MainActor
    func testTicksWriteTheWholeUntickedListAndShowAtOnce() async throws {
        let api = FakeDevicesApi(devices: [
            PushDevice(id: "b1", kind: .browser, name: "Firefox", mutedChannels: ["reports"])
        ])
        let store = PushDevicesStore(api: api)
        await store.load()
        let browser = try XCTUnwrap(store.devices?.first)

        await store.setTick("todos", on: false, for: browser)
        XCTAssertEqual(store.devices?.first?.mutedChannels.sorted(), ["reports", "todos"])
        await store.setTick("reports", on: true, for: browser)
        XCTAssertEqual(store.devices?.first?.mutedChannels, ["todos"])
        await store.setTick("reports", on: true, for: browser)

        let patches = await api.patches
        XCTAssertEqual(patches.map { $0.1.mutedChannels?.sorted() }, [["reports", "todos"], ["todos"]])
    }

    @MainActor
    func testARefusedTickIsPutBackAndTheRefusalStaysShown() async throws {
        let api = FakeDevicesApi(devices: [PushDevice(id: "p1", kind: .iphone, name: "iPhone", thisDevice: true)])
        let store = PushDevicesStore(api: api)
        await store.load()
        await api.refuseWrites()

        await store.setTick("alarm", on: false, for: try XCTUnwrap(store.thisDevice))

        XCTAssertEqual(store.thisDevice?.mutedChannels, [])
        XCTAssertNotNil(store.errorMessage)
    }

    func testTheDeviceListDecodesBothKindsAndAPauseInThePastIsNoPause() throws {
        let json = """
            {"devices": [
              {"id": "p1", "kind": "iphone", "name": "iPhone", "this_device": true,
               "paused_until": "2026-11-25T10:00:00+00:00",
               "sleep": {"start": "22:00", "end": "05:00", "tz": "Europe/Berlin", "active": false, "skip_until": null},
               "sleep_skip_until": null, "muted_channels": ["alarm"], "last_success_at": null},
              {"id": "b1", "kind": "browser", "name": "Firefox", "this_device": false,
               "paused_until": null, "sleep": null, "sleep_skip_until": null, "muted_channels": [],
               "last_success_at": "2026-11-25T09:00:00+00:00"}]}
            """
        struct Wrapper: Decodable { let devices: [PushDevice] }
        let devices = try JSONDecoder().decode(Wrapper.self, from: Data(json.utf8)).devices
        XCTAssertEqual(devices[0].sleep?.tz, "Europe/Berlin")
        XCTAssertEqual(devices[1].kind, .browser)
        let later = IsoTimestamp.date(from: "2026-11-25T12:00:00+00:00")!
        XCTAssertNil(devices[0].pausedUntilDate(after: later))
        XCTAssertNotNil(devices[0].pausedUntilDate(after: IsoTimestamp.date(from: "2026-11-25T09:00:00+00:00")!))
    }

    @MainActor
    private func loadedRegistry(_ patch: [String: SettingValue] = [:]) async throws -> SettingsRegistryStore {
        var response = try JSONDecoder().decode(
            SettingsResponse.self, from: Data(PaiFixtures.settingsRegistryOwner.utf8))
        response = SettingsResponse(
            schema: response.schema, person: response.person.merging(patch) { $1 }, instance: response.instance,
            notificationKinds: response.notificationKinds)
        let store = SettingsRegistryStore(
            api: FakeSettingsRegistryApi(response: response), cache: SettingsInMemoryKeyValueStore())
        await store.load()
        return store
    }

    @MainActor
    func testNoPushReachesAnyDeviceWhenEveryKindIsOffOrNoDeviceHasOneTicked() async throws {
        let phone = PushDevice(id: "p", kind: .iphone, name: "iPhone", thisDevice: true)
        let quiet = PushDevice(
            id: "p", kind: .iphone, name: "iPhone", thisDevice: true,
            mutedChannels: ["sessions", "alerts", "todos", "reports", "reminders", "alarm"])
        let allOff = try await loadedRegistry([
            "notify_sessions": .bool(false), "notify_alerts": .bool(false), "notify_todos": .bool(false),
            "notify_reports": .bool(false), "notify_reminders": .bool(false), "notify_alarm": .bool(false),
        ])
        let kinds = allOff.notificationKinds
        XCTAssertTrue(NotificationMatrix.reachesNoDevice(kinds: kinds, store: allOff, devices: [phone]))
        XCTAssertTrue(NotificationMatrix.reachesNoDevice(kinds: kinds, store: allOff, devices: nil))

        let normal = try await loadedRegistry()
        XCTAssertFalse(NotificationMatrix.reachesNoDevice(kinds: kinds, store: normal, devices: [phone]))
        XCTAssertTrue(
            NotificationMatrix.reachesNoDevice(kinds: kinds, store: normal, devices: [quiet]),
            "every kind is on but nothing is ticked anywhere")
        XCTAssertFalse(
            NotificationMatrix.reachesNoDevice(kinds: kinds, store: normal, devices: nil),
            "devices not read yet is not an answer")
        let unread = SettingsRegistryStore(
            api: FakeSettingsRegistryApi(response: SettingsResponse(schema: [:], person: [:])),
            cache: SettingsInMemoryKeyValueStore())
        XCTAssertFalse(NotificationMatrix.reachesNoDevice(kinds: [], store: unread, devices: nil))
    }

    /// An alarm reaches phones only, so a browser's missing tick for it is not a hole in the summary.
    @MainActor
    func testTheKindsLineSaysWhereItReaches() async throws {
        let registry = try await loadedRegistry(["mail_alerts": .bool(true)])
        let byId = Dictionary(uniqueKeysWithValues: registry.notificationKinds.map { ($0.id, $0) })
        let devices = [
            PushDevice(id: "p", kind: .iphone, name: "iPhone", thisDevice: true),
            PushDevice(id: "b1", kind: .browser, name: "Firefox", mutedChannels: ["alerts"]),
            PushDevice(id: "b2", kind: .browser, name: "Chrome"),
        ]
        func line(_ id: String) -> String {
            NotificationMatrix.summary(of: byId[id]!, store: registry, devices: devices)
        }
        XCTAssertEqual(line("sessions"), "This device · 2 of 2 other devices · Mail")
        XCTAssertEqual(line("alerts"), "This device · 1 of 2 other devices · Mail")
        XCTAssertEqual(line("alarm"), "This device")
        XCTAssertEqual(line("todos"), "This device · 2 of 2 other devices")

        let off = try await loadedRegistry(["notify_todos": .bool(false)])
        XCTAssertEqual(
            NotificationMatrix.summary(of: off.notificationKinds[2], store: off, devices: devices), "Off everywhere")
        XCTAssertEqual(
            NotificationMatrix.summary(of: byId["todos"]!, store: registry, devices: []), "Reaches nothing")
    }

    // MARK: Connections

    func testAConnectionDecodesWithoutAKeyOfOurs() throws {
        let json = """
            {"id": "mailverdict", "label": "MailVerdict", "kind": "integration", "base_url": null,
             "base_url_param": null, "credential": null, "extra": [], "status": "ok", "status_detail": null,
             "note": "Each device signs in itself", "testable": false, "used_by": [], "spend": null}
            """
        let connection = try JSONDecoder().decode(ServiceConnection.self, from: Data(json.utf8))
        XCTAssertNil(connection.credential)
        XCTAssertEqual(connection.status, .ok)
        let later = try JSONDecoder().decode(
            ServiceConnection.self,
            from: Data(
                #"{"id":"x","label":"X","kind":"widget","status":"asleep","credential":{"secret":"x_key","set":true,"updated_at":null,"source":"vault"}}"#
                    .utf8))
        XCTAssertEqual(later.kind, .unrecognized("widget"))
        XCTAssertEqual(later.status, .unrecognized("asleep"))
        XCTAssertEqual(later.credential?.source, .unrecognized("vault"))
    }

    @MainActor
    func testATestKeepsItsAnswerAndRereadsTheListAndARefusalIsSaidAsItIs() async throws {
        let api = FakeConnectionsApi()
        let store = ConnectionsStore(api: api)
        await store.load()
        let anthropic = try XCTUnwrap(store.connections?.first)
        await store.test(anthropic)
        XCTAssertEqual(store.tests["anthropic"]?.ok, true)
        let loads = await api.loads
        XCTAssertEqual(loads, 2, "the status can change after a test")

        await api.failTests()
        await store.test(anthropic)
        XCTAssertNil(store.tests["anthropic"])
        XCTAssertEqual(store.testError["anthropic"], "Anthropic has no key or address to test with")
        XCTAssertEqual(store.connections(ofKinds: [.integration]).map(\.id), ["home_assistant"])
    }

    func testTheAddressPartIsWrittenAsNullToGoBackToTheDeployments() async throws {
        stub(#"{"connection":{"id":"infomaniak","label":"Infomaniak","kind":"model","status":"ok"}}"#)
        _ = try await client().setConnectionAddressPart(id: "infomaniak", value: nil)
        XCTAssertEqual(PaiStubURLProtocol.capturedRequest?.httpMethod, "PATCH")
        XCTAssertTrue(try sentBody()["base_url_param"] is NSNull)
        _ = try await client().setConnectionAddressPart(id: "infomaniak", value: "1234")
        XCTAssertEqual(try sentBody()["base_url_param"] as? String, "1234")
    }

    // MARK: Model routes

    private func feature() -> ModelFeature {
        ModelFeature(
            id: "turn_summary", label: "Turn summaries", group: "memory",
            default: ModelStep(provider: "anthropic", model: "haiku", effort: "medium"),
            fallback: ModelStep(provider: "infomaniak", model: "gemma", effort: nil),
            chainNow: [
                ModelChainStep(provider: "anthropic", model: "haiku", effort: "medium", skippedReason: "no key"),
                ModelChainStep(provider: "infomaniak", model: "gemma", effort: nil, skippedReason: nil),
            ],
            choices: [
                "anthropic": ["haiku": ["low", "medium"], "opus": ["high"]],
                "infomaniak": ["gemma": [nil], "qwen": [nil]],
            ],
            fallbackChoices: ["infomaniak": ["gemma": [nil], "qwen": [nil]]])
    }

    func testAFeatureDecodesNullEffortsAndNamesWhatACallWouldDoNow() throws {
        let json = """
            {"id": "ultrafast", "label": "Ultra-fast sessions", "group": "sessions", "editable": true,
             "default": {"provider": "anthropic", "model": "sonnet", "effort": "low"},
             "fallback": {"provider": "infomaniak", "model": "gemma", "effort": null},
             "fallback_allowed": true,
             "chain_now": [{"provider": "anthropic", "model": "sonnet", "effort": "low", "skipped_reason": "no key"},
                           {"provider": "infomaniak", "model": "gemma", "effort": null, "skipped_reason": null}],
             "choices": {"anthropic": {"sonnet": ["low", "high"]}, "infomaniak": {"gemma": [null]}},
             "fallback_choices": {"infomaniak": {"gemma": [null]}}}
            """
        let decoded = try JSONDecoder().decode(ModelFeature.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.choices["infomaniak"]?["gemma"] ?? [], [nil])
        XCTAssertEqual(decoded.nowText, "Now: Anthropic sonnet skipped (no key), then Infomaniak gemma")
    }

    func testMovingToAnotherModelKeepsAnEffortItAcceptsAndOtherwiseTakesItsFirst() {
        var draft = ModelRouteDraft(feature: feature())
        draft.chooseModel("opus", forFallback: false)
        XCTAssertEqual(draft.defaultStep, ModelStep(provider: "anthropic", model: "opus", effort: "high"))
        draft.chooseModel("haiku", forFallback: false)
        XCTAssertEqual(draft.defaultStep.effort, "low", "high is not a haiku effort")
        draft.chooseEffort("medium", forFallback: false)
        draft.chooseProvider("infomaniak", forFallback: false)
        XCTAssertEqual(draft.defaultStep, ModelStep(provider: "infomaniak", model: "gemma", effort: nil))
    }

    func testAFallbackIsAddedFromTheFirstChoiceAndRemovedWithNull() throws {
        var draft = ModelRouteDraft(feature: feature())
        draft.setFallback(enabled: false)
        XCTAssertNil(draft.fallbackStep)
        let removed = try JSONSerialization.jsonObject(with: JSONEncoder().encode(draft.update)) as? [String: Any]
        XCTAssertTrue(removed?["fallback"] is NSNull, "an omitted key would leave the stored fallback in force")
        draft.setFallback(enabled: true)
        XCTAssertEqual(draft.fallbackStep, ModelStep(provider: "infomaniak", model: "gemma", effort: nil))
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(draft.update)) as? [String: Any]
        let fallback = written?["fallback"] as? [String: Any]
        XCTAssertTrue(fallback?["effort"] is NSNull)
    }

    func testAFeatureWithNoFallbackSlotOffersNone() {
        let single = ModelFeature(
            id: "fast", label: "Fast", group: "sessions", default: ModelStep(provider: "claude", model: "sonnet"),
            fallbackAllowed: false, choices: ["claude": ["sonnet": ["low"]]], fallbackChoices: nil)
        var draft = ModelRouteDraft(feature: single)
        XCTAssertFalse(draft.offersFallback)
        draft.setFallback(enabled: true)
        XCTAssertNil(draft.fallbackStep)
    }

    @MainActor
    func testASavedRouteReplacesItsRowAndARefusalKeepsTheOldOneWithTheServersReason() async throws {
        let api = FakeRoutesApi(features: [feature()])
        let store = ModelRoutesStore(api: api)
        await store.load()
        var draft = ModelRouteDraft(feature: try XCTUnwrap(store.features?.first))
        draft.chooseModel("opus", forFallback: false)
        let saved = await store.save(try XCTUnwrap(store.features?.first), draft.update)
        XCTAssertTrue(saved)
        XCTAssertEqual(store.features?.first?.default.model, "opus")

        await api.refuse(with: .detail("Anthropic has no key", statusCode: 409))
        draft.chooseModel("haiku", forFallback: false)
        let refused = await store.save(try XCTUnwrap(store.features?.first), draft.update)
        XCTAssertFalse(refused)
        XCTAssertEqual(store.features?.first?.default.model, "opus")
        XCTAssertEqual(store.saveError, "Anthropic has no key")
    }

    func testTheFixtureCorpusDecodesIntoTheRealModels() throws {
        struct Devices: Decodable { let devices: [PushDevice] }
        struct Connections: Decodable { let connections: [ServiceConnection] }
        struct Models: Decodable { let features: [ModelFeature] }
        let decoder = JSONDecoder()
        let devices = try decoder.decode(Devices.self, from: Data(PaiFixtures.pushDevices.utf8)).devices
        XCTAssertEqual(devices.map(\.kind), [.iphone, .browser])
        let connections = try decoder.decode(Connections.self, from: Data(PaiFixtures.connections.utf8)).connections
        XCTAssertEqual(connections.first { $0.id == "infomaniak" }?.baseUrlParam?.key, "infomaniak_product_id")
        XCTAssertNil(connections.first { $0.id == "mailverdict" }?.credential)
        let features = try decoder.decode(Models.self, from: Data(PaiFixtures.models.utf8)).features
        XCTAssertEqual(features.first { $0.id == "embeddings" }?.editable, false)
        XCTAssertEqual(features.first { $0.id == "fast" }?.fallbackAllowed, false)
    }
}
