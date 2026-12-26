import XCTest

@testable import PAIKit

/// The model catalogue and the usage answer as the server serves them once Mistral is a plan of its
/// own, and what a phone draws from them. The JSON is the shape of a real answer, trimmed.
@MainActor
final class MistralModelsAndUsageTests: XCTestCase {
    private let catalogue = """
        {"default_model":"opus","fast_default_model":"sonnet","fast_default_thinking":"low",
         "models":[
          {"id":"opus","effort_levels":["low","high"],"engine":"claude","needs_claude":true,"can_compact":true,
           "can_fork":true,"no_memory_ok":true,"billing":"claude_plan","session_types":null,"label":"Opus",
           "badge_label":"Opus","payer":"claude_plan","payer_label":"Claude plan","payer_tag":null,
           "preview":false,"preview_note":null},
          {"id":"vibe:large","effort_levels":["low","high"],"engine":"vibe","needs_claude":false,"can_compact":true,
           "can_fork":false,"no_memory_ok":false,"billing":"mistral_plan","session_types":["custom","home"],
           "label":"Mistral Large 4","badge_label":"Mistral Large 4","payer":"mistral_plan",
           "payer_label":"Mistral plan","payer_tag":null,"preview":false,"preview_note":null},
          {"id":"vibe:flash","effort_levels":["off","high"],"engine":"vibe","needs_claude":false,"can_compact":true,
           "can_fork":false,"no_memory_ok":false,"billing":"mistral_plan","session_types":["custom","home"],
           "label":"Mistral 5 Flash (Preview)","badge_label":"Mistral 5 Flash (Preview)","payer":"mistral_plan",
           "payer_label":"Mistral plan","payer_tag":null,"preview":true,
           "preview_note":"Preview model: Mistral may use what you send to improve its models, whatever your privacy setting."},
          {"id":"vibe:kimi","effort_levels":["off","high"],"engine":"vibe","needs_claude":false,"can_compact":true,
           "can_fork":false,"no_memory_ok":false,"billing":"api","session_types":["custom","home"],
           "label":"Kimi K2.6","badge_label":"Kimi K2.6 · INF","payer":"infomaniak","payer_label":"Infomaniak",
           "payer_tag":"INF","preview":false,"preview_note":null},
          {"id":"hermes:kimi","effort_levels":[],"engine":"hermes","needs_claude":false,"can_compact":false,
           "can_fork":false,"no_memory_ok":false,"billing":"api","session_types":["custom","home"],
           "label":"Kimi K2.6","badge_label":"Hermes · Kimi K2.6 · INF","payer":"infomaniak",
           "payer_label":"Infomaniak","payer_tag":"INF","preview":false,"preview_note":null}],
         "groups":[{"engine":"claude","label":"Claude","caption":"Claude plan"},
                   {"engine":"vibe","label":"Mistral","caption":"Mistral plan"},
                   {"engine":"hermes","label":"Hermes","caption":"Pay per use"}],
         "mistral_offer":{"available":true,"reason":null,"until":null},
         "start":{"model":"vibe:large","thinking":"high","available":true,"note":null},
         "ultrafast":{"default_model":"claude-haiku-5-5","default_thinking":"none",
           "groups":[{"payer":"anthropic_api","label":"Anthropic API"},{"payer":"mistral_api","label":"Mistral API"}],
           "models":[
            {"id":"mistral-large-4-0","provider":"mistral","label":"Mistral Large 4","hint":"best",
             "effort_levels":["low","high"],"payer":"mistral_api","payer_label":"Mistral API","payer_tag":"MIS",
             "vision":true,"preview":false,"preview_note":null},
            {"id":"claude-haiku-5-5","provider":"anthropic","label":"Haiku 5.5","hint":"fast",
             "effort_levels":["none"],"payer":"anthropic_api","payer_label":"Anthropic API","payer_tag":"ANT",
             "vision":true,"preview":false,"preview_note":null}]}}
        """

    private func response(_ json: String? = nil) throws -> SessionModelsResponse {
        try JSONDecoder().decode(SessionModelsResponse.self, from: Data((json ?? catalogue).utf8))
    }

    // MARK: Decoding

    func testTheServersNamesGroupsAndPayersSurviveDecoding() async throws {
        let decoded = try response()
        XCTAssertEqual(decoded.groups?.map(\.label), ["Claude", "Mistral", "Hermes"])
        XCTAssertEqual(decoded.start?.model, "vibe:large")
        let kimi = try XCTUnwrap(decoded.models.first { $0.id == "vibe:kimi" })
        XCTAssertEqual(kimi.badgeLabel, "Kimi K2.6 · INF")
        XCTAssertEqual(kimi.payerTag, "INF")
        XCTAssertEqual(
            kimi.explanation(groupLabel: "Mistral"), "Kimi K2.6 runs in the Mistral agent, paid by Infomaniak")
        let flash = try XCTUnwrap(decoded.models.first { $0.id == "vibe:flash" })
        XCTAssertTrue(flash.isPreview)
        XCTAssertEqual(
            flash.explanation(groupLabel: "Mistral"),
            "Mistral 5 Flash (Preview) runs in the Mistral agent, paid by Mistral plan. "
                + "Preview model: Mistral may use what you send to improve its models, whatever your privacy setting.")
        XCTAssertEqual(decoded.ultrafast?.sections.map { $0.group?.label }, ["Anthropic API", "Mistral API"])
        XCTAssertEqual(decoded.ultrafast?.sections.last?.models.first?.payerTag, "MIS")
    }

    func testARouteOptionNamesItsModelWithWhoPays() async throws {
        let ultrafast = try XCTUnwrap(try response().ultrafast)
        XCTAssertEqual(ultrafast.optionLabel(provider: "mistral", model: "mistral-large-4-0"), "Mistral Large 4 · MIS")
        XCTAssertEqual(ultrafast.optionLabel(provider: "anthropic", model: "claude-haiku-5-5"), "Haiku 5.5 · ANT")
        XCTAssertEqual(ultrafast.optionLabel(provider: "infomaniak", model: "vendor/unlisted"), "unlisted")
    }

    func testTheMistralApiKeyRowReadsTheConnectionsAndHidesWithoutOne() {
        let held = ServiceConnection(
            id: "mistral", label: "Mistral", kind: .model,
            credential: ConnectionCredential(secret: "mistral_api_key", set: true))
        let missing = ServiceConnection(
            id: "mistral", label: "Mistral", kind: .model,
            credential: ConnectionCredential(secret: "mistral_api_key", set: false))
        XCTAssertEqual(VibeAccountPresenter.apiKeyText([held]), "Set")
        XCTAssertEqual(VibeAccountPresenter.apiKeyText([missing]), "Not set")
        XCTAssertNil(VibeAccountPresenter.apiKeyText(nil))
        XCTAssertNil(
            VibeAccountPresenter.apiKeyText([ServiceConnection(id: "mistral", label: "Mistral", kind: .model)]))
    }

    func testAnAnswerFromAnOlderServerStillDecodesAndDrawsOneFlatList() async throws {
        let old =
            #"{"models":[{"id":"opus","effort_levels":["low"]},{"id":"hermes:kimi","effort_levels":[]}],"#
            + #""fast_default_model":"sonnet","fast_default_thinking":"low"}"#
        let decoded = try response(old)
        XCTAssertNil(decoded.groups)
        XCTAssertNil(decoded.start)
        XCTAssertNil(decoded.mistralOffer)
        let sections = ModelPickerSections.make(models: decoded.models, groups: decoded.groups, offer: nil)
        XCTAssertEqual(sections.count, 1)
        XCTAssertNil(sections[0].group)
        XCTAssertEqual(sections[0].models.count, 2)
    }

    // MARK: Sections

    func testSectionsFollowTheServersGroupOrderAndSeparateTheOperatorsRoutes() async throws {
        let decoded = try response()
        let sections = ModelPickerSections.make(
            models: decoded.models, groups: decoded.groups, offer: decoded.mistralOffer)
        XCTAssertEqual(sections.map(\.id), ["claude", "vibe", "hermes"])
        let mistral = try XCTUnwrap(sections.first { $0.id == "vibe" })
        XCTAssertEqual(mistral.models.map(\.id), ["vibe:large", "vibe:flash", "vibe:kimi"])
        XCTAssertEqual(mistral.dividerIndex, 2)
        XCTAssertEqual(mistral.blocks.map { $0.models.map(\.id) }, [["vibe:large", "vibe:flash"], ["vibe:kimi"]])
        XCTAssertNotNil(mistral.blocks[0].header)
        XCTAssertNil(mistral.blocks[1].header)
        XCTAssertEqual(mistral.blocks[1].groupLabel, "Mistral")
    }

    func testTheMistralGroupStaysWithItsReasonWhileThePlanIsNotOnOffer() async throws {
        let decoded = try response()
        let offer = MistralOffer(available: false, reason: MistralOffer.guestShareUsedUp, until: nil)
        let plan = decoded.models.filter { $0.billing == "mistral_plan" }
        // A guest's list: the plan routes only, and none is offered.
        let sections = ModelPickerSections.make(models: plan, groups: decoded.groups, offer: offer)
        let mistral = try XCTUnwrap(sections.first { $0.id == "vibe" })
        XCTAssertEqual(mistral.unavailableSentence, "The guests’ Mistral share is used up")
        XCTAssertTrue(plan.allSatisfy { !ModelPickerSections.isOffered($0, offer: offer) })
        XCTAssertTrue(ModelPickerSections.isOffered(decoded.models[0], offer: offer))
        let kimi = try XCTUnwrap(decoded.models.first { $0.id == "vibe:kimi" })
        XCTAssertTrue(ModelPickerSections.isOffered(kimi, offer: offer), "an operator route is not the plan's")
        // No Mistral entry at all and the group still stands, so the sentence can be drawn.
        let none = ModelPickerSections.make(models: [decoded.models[0]], groups: decoded.groups, offer: offer)
        XCTAssertEqual(none.map(\.id), ["claude", "vibe"])
    }

    func testThePlansOwnWeekUsedUpIsNamedInThePickerWithItsResetTime() async throws {
        let decoded = try response()
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let now = try XCTUnwrap(IsoTimestamp.date(from: "2027-01-01T10:00:00+00:00"))
        let locale = Locale(identifier: "en_GB")
        let offer = MistralOffer(
            available: false, reason: MistralOffer.planUsedUp, until: "2027-01-02T07:21:33+00:00")
        XCTAssertEqual(
            ModelPickerSections.offerSentence(offer, now: now, timeZone: berlin, locale: locale),
            "The Mistral plan’s week is used up until Sat 08:21")
        let undated = MistralOffer(available: false, reason: MistralOffer.planUsedUp, until: nil)
        XCTAssertEqual(ModelPickerSections.offerSentence(undated), "The Mistral plan’s week is used up")
        let plan = decoded.models.filter { $0.billing == "mistral_plan" }
        XCTAssertTrue(plan.allSatisfy { !ModelPickerSections.isOffered($0, offer: offer) })
        let sections = ModelPickerSections.make(models: plan, groups: decoded.groups, offer: undated)
        XCTAssertEqual(
            sections.first { $0.id == "vibe" }?.unavailableSentence, "The Mistral plan’s week is used up")
    }

    // MARK: The new-session screen

    func testTheStartModelIsSelectedOnlyWhenTheServerSaysItCanStart() async throws {
        let api = FakeCreateSessionApi()
        await api.setSessionModelsResult(.success(try response()))
        let store = CreateSessionStore(machines: MachineStore(api: FakeMachineDirectoryApi()), api: api)
        await store.start()
        store.selectSessionType("home")
        let applied = store.applyStartChoice()
        XCTAssertEqual(applied, CreateSessionStore.StartSelection(model: "vibe:large", thinking: "high"))
        XCTAssertEqual(store.selectedModel, "vibe:large")
        XCTAssertEqual(store.selectedThinking, "high")
        XCTAssertNil(store.startNote)
        XCTAssertEqual(store.planBadgeKind, .mistral)

        // Not available now: nothing is selected and the server's own words are shown.
        let blocked = catalogue.replacingOccurrences(
            of: #""start":{"model":"vibe:large","thinking":"high","available":true,"note":null}"#,
            with:
                #""start":{"model":"vibe:large","thinking":null,"available":false,"note":"Mistral Large 4 is not available right now, starting on Default."}"#
        )
        await api.setSessionModelsResult(.success(try response(blocked)))
        let second = CreateSessionStore(machines: MachineStore(api: FakeMachineDirectoryApi()), api: api)
        await second.start()
        second.selectSessionType("home")
        XCTAssertNil(second.applyStartChoice())
        XCTAssertNil(second.selectedModel)
        XCTAssertEqual(second.startNote, "Mistral Large 4 is not available right now, starting on Default.")
    }

    func testAMistralPlanRowStaysListedButCannotBePickedWhileTheOfferIsOff() async throws {
        let off = catalogue.replacingOccurrences(
            of: #""mistral_offer":{"available":true,"reason":null,"until":null}"#,
            with: #""mistral_offer":{"available":false,"reason":"signed_out","until":null}"#)
        let api = FakeCreateSessionApi()
        await api.setSessionModelsResult(.success(try response(off)))
        let store = CreateSessionStore(machines: MachineStore(api: FakeMachineDirectoryApi()), api: api)
        await store.start()
        store.selectSessionType("home")
        let large = try XCTUnwrap(store.pickerModels.first { $0.id == "vibe:large" })
        XCTAssertTrue(store.isModelDisabled(large))
        XCTAssertNil(store.startSelection, "a start model that is disabled is not selected")
        let mistral = try XCTUnwrap(store.pickerSections.first { $0.id == "vibe" })
        XCTAssertEqual(mistral.unavailableSentence, "Mistral is signed out on the VM")
    }

    // MARK: Plan badge

    func testTheHeaderReadsTheBillingOfTheSessionsOwnModel() async throws {
        let catalog = SessionModelCatalog(try response())
        func kind(model: String?) -> PlanBadgeKind {
            let session = SessionFixture.make(model: model)
            return PlanBadgeKind(billing: SessionModelSwitch.billing(session, live: nil, catalog: catalog))
        }
        XCTAssertEqual(kind(model: "opus"), .claude)
        XCTAssertEqual(kind(model: nil), .claude)
        XCTAssertEqual(kind(model: "vibe:large"), .mistral)
        XCTAssertEqual(kind(model: "vibe:kimi"), .none)
        // A switch in flight decides before the launch name.
        let switching = SessionFixture.make(model: "opus", pendingModel: "vibe:flash")
        XCTAssertEqual(
            PlanBadgeKind(billing: SessionModelSwitch.billing(switching, live: nil, catalog: catalog)), .mistral)
        XCTAssertEqual(
            SessionModelSwitch.badgeLabel(SessionFixture.make(model: "vibe:kimi"), live: nil, catalog: catalog),
            "Kimi K2.6 · INF")
    }

    // MARK: Usage

    private let usageJSON = """
        {"five_hour":{"utilization":10.0,"resets_at":"2027-01-01T05:00:00+00:00"},
         "seven_day":{"utilization":40.0,"resets_at":"2027-01-01T00:00:00+00:00"},
         "mistral":{"plan":"Pro",
           "week":{"utilization":0.0514,"resets_at":"2027-01-02T07:21:33+00:00","pace":{"line_percent":10.0,
             "delta_points":-9.9,"level":"on_pace"}},
           "month":{"utilization":null,"resets_at":null,"pace":null},
           "payg":false,"api_month":null,"reported_at":"2026-12-26T07:22:41+00:00","stale":false,"source":"billing",
           "guests":{"share":{"percent":35.0,"used_percent":7.0,"limit_percent":20.0,"level":"on_pace",
             "resets_at":null}}}}
        """

    func testTheOwnersMistralPlanDecodesWithFiguresNotReadYetAsNilNeverZero() async throws {
        let usage = try JSONDecoder().decode(Usage.self, from: Data(usageJSON.utf8))
        let display = try XCTUnwrap(usage.mistral.map(MistralUsageDisplay.init))
        XCTAssertEqual(display.weekText, "0.1%")
        XCTAssertEqual(display.monthText, "–")
        XCTAssertEqual(display.title, "Mistral · Pro")
        XCTAssertEqual(display.guestsSentence, "Guests used 35% of their 20% of the Mistral week.")
        let rows = display.rows
        XCTAssertEqual(rows.map(\.isNotRead), [false, true, true])
        XCTAssertNotNil(rows[2].why)
        XCTAssertEqual(display.paygSentence, "Pay-as-you-go is off: usage stops when the allowance is used up.")
        // The Claude windows are untouched.
        XCTAssertEqual(usage.sevenDay?.utilization, 40.0)
    }

    func testAMalformedMistralObjectNeverCostsTheClaudeWindows() async throws {
        let broken =
            #"{"five_hour":{"utilization":10.0,"resets_at":null},"seven_day":null,"mistral":"unexpected","guest_mistral":[1]}"#
        let usage = try JSONDecoder().decode(Usage.self, from: Data(broken.utf8))
        XCTAssertEqual(usage.fiveHour?.utilization, 10.0)
        XCTAssertNil(usage.mistral)
        XCTAssertNil(usage.guestMistral)
    }

    func testPlanPercentagesReadWholeFromOneOneDecimalBelowAndSmallestAsLessThan() async {
        XCTAssertEqual(MistralUsageDisplay.percentText(nil), "–")
        XCTAssertEqual(MistralUsageDisplay.percentText(0), "0%")
        XCTAssertEqual(MistralUsageDisplay.percentText(0.04), "<0.1%")
        XCTAssertEqual(MistralUsageDisplay.percentText(0.05), "0.1%")
        XCTAssertEqual(MistralUsageDisplay.percentText(0.99), "1.0%")
        XCTAssertEqual(MistralUsageDisplay.percentText(1), "1%")
        XCTAssertEqual(MistralUsageDisplay.percentText(41.6), "42%")
    }

    func testAGuestsMistralShareStopsAtTheLimitAndSaysUntilWhen() async throws {
        let json =
            #"{"five_hour":null,"seven_day":null,"guest_mistral":{"share":null,"plan_alert":["week","month"],"available":false,"until":"2027-01-02T07:21:33+00:00"}}"#
        let usage = try JSONDecoder().decode(Usage.self, from: Data(json.utf8))
        let display = try XCTUnwrap(usage.guestMistral.map(GuestMistralDisplay.init))
        XCTAssertTrue(display.isStopped)
        XCTAssertFalse(display.isEmpty)
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let now = try XCTUnwrap(IsoTimestamp.date(from: "2027-01-01T10:00:00+00:00"))
        XCTAssertEqual(
            display.stoppedSentence(now: now, timeZone: berlin, locale: Locale(identifier: "en_GB")),
            "The guests’ Mistral share is used up until Sat 08:21")
        XCTAssertTrue(display.alertNote.contains("its week and its month"))
        XCTAssertTrue(PlanBadgeKind.mistral.shows(usage))
        XCTAssertFalse(PlanBadgeKind.none.shows(usage))
    }

    func testTheGuestBannerOffersTheStartModelWhenItIsClaudeElseTheDefault() async throws {
        let guestOffer = catalogue.replacingOccurrences(
            of: #""mistral_offer":{"available":true,"reason":null,"until":null}"#,
            with: #""mistral_offer":{"available":false,"reason":"guest_share_used_up","until":null}"#)
        let catalog = SessionModelCatalog(try response(guestOffer))
        let session = SessionFixture.make(model: "vibe:large")
        let banner = try XCTUnwrap(
            GuestMistralBanner.make(
                isGuest: true, session: session, live: nil, catalog: catalog, startModel: "vibe:large"))
        XCTAssertEqual(banner.switchTarget, "opus")
        XCTAssertTrue(banner.message.hasSuffix("what you type stays in the composer."))
        XCTAssertNil(
            GuestMistralBanner.make(isGuest: false, session: session, live: nil, catalog: catalog, startModel: nil))
        XCTAssertNil(
            GuestMistralBanner.make(
                isGuest: true, session: SessionFixture.make(model: "opus"), live: nil, catalog: catalog, startModel: nil
            ))
    }

    func testTheGuestBannerNamesAUsedUpPlanWithItsResetTime() async throws {
        let planOffer = catalogue.replacingOccurrences(
            of: #""mistral_offer":{"available":true,"reason":null,"until":null}"#,
            with:
                #""mistral_offer":{"available":false,"reason":"plan_used_up","until":"2027-01-02T07:21:33+00:00"}"#)
        let catalog = SessionModelCatalog(try response(planOffer))
        let session = SessionFixture.make(model: "vibe:large")
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let now = try XCTUnwrap(IsoTimestamp.date(from: "2027-01-01T10:00:00+00:00"))
        let banner = try XCTUnwrap(
            GuestMistralBanner.make(
                isGuest: true, session: session, live: nil, catalog: catalog, startModel: nil, now: now,
                timeZone: berlin, locale: Locale(identifier: "en_GB")))
        XCTAssertEqual(
            banner.message,
            "The Mistral plan’s week is used up until Sat 08:21. Sending here is refused until then; what you type stays in the composer."
        )
        XCTAssertEqual(banner.switchTarget, "opus")
        XCTAssertNil(
            GuestMistralBanner.make(
                isGuest: true, session: SessionFixture.make(model: "opus"), live: nil, catalog: catalog,
                startModel: nil))
    }
}
