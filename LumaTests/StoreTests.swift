import XCTest
import Speech
@testable import Luma

@MainActor
final class StoreTests: XCTestCase {
    func testSpeechAuthorizationCanReturnOnBackgroundQueue() async {
        let status = await LiveTranscription.speechAuthorization { callback in
            DispatchQueue.global().async { callback(.authorized) }
        }
        XCTAssertEqual(status, .authorized)
    }
    func testTranscriptionNormalizesUnsupportedCharactersForThePanel() {
        XCTAssertEqual(LiveTranscription.clean("l’été"), "L'ÉTÉ")
        XCTAssertEqual(LiveTranscription.clean("garçon🙂"), "GARÇON")
        XCTAssertEqual(LiveTranscription.clean("forêt"), "FORÊT")
        XCTAssertEqual(LiveTranscription.clean(String(repeating: "a", count: 70)).count, 70)
    }
    func testTranscriptionKeepsWordsUntilQueueLimitAndGroupsThem() {
        var queue = Array(repeating: "BONJOUR", count: 50)
        XCTAssertFalse(LiveTranscription.trimQueue(&queue))
        let batch = LiveTranscription.takeBatch(&queue)
        XCTAssertEqual(batch, Array(repeating: "BONJOUR", count: 7).joined(separator: " "))
        XCTAssertEqual(queue.count, 43)
        queue = Array(repeating: "BONJOUR", count: 120)
        XCTAssertTrue(LiveTranscription.trimQueue(&queue))
        XCTAssertLessThanOrEqual(queue.joined(separator: " ").count, 800)
    }
    func testTranscriptionKeepsEarlierRecognizedPhrases() {
        XCTAssertEqual(LiveTranscription.transcript(history: "TEST", phrase: "1212"), "TEST 1212")
        XCTAssertEqual(LiveTranscription.transcript(history: "TEST", phrase: ""), "TEST")
        XCTAssertEqual(LiveTranscription.transcript(history: String(repeating: "A", count: 500), phrase: "B").count, 500)
    }
    private var defaults: UserDefaults!
    private var suite: String!
    override func setUp() async throws {
        try await super.setUp()
        suite = "LumaTests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    func testDraftAndFavoritesSurviveRelaunchWithoutPretendingToConnect() {
        let store = LumaStore(defaults: defaults)
        store.draft.message = "SALUT"
        store.toggleFavorite()
        store.draft.brightness = 75
        store.session = .ready(.rgb)
        let restored = LumaStore(defaults: defaults)
        XCTAssertEqual(restored.draft.message, "SALUT")
        XCTAssertEqual(restored.draft.brightness, 75)
        XCTAssertTrue(restored.draft.favorites.contains("SALUT"))
        XCTAssertEqual(restored.session, .selection)
    }

    func testClearPreservesDraftAndDisconnectPreservesSettings() {
        let store = LumaStore(defaults: defaults) { _, complete in complete(true) }
        store.session = .ready(.rgb)
        store.display()
        XCTAssertNotNil(store.displayedDraft)
        store.clear()
        XCTAssertNil(store.displayedDraft)
        XCTAssertEqual(store.draft.message, "MERCI")
        XCTAssertFalse(store.draft.isOn)
        store.disconnect()
        XCTAssertEqual(store.draft.favorites.count, 3)
        XCTAssertEqual(store.session, .selection)
    }

    func testInvalidOrOfflineMessageCannotBeSent() {
        let store = LumaStore(defaults: defaults) { _, complete in complete(true) }
        store.display()
        XCTAssertNil(store.displayedDraft)
        store.session = .ready(.rgb)
        store.draft.message = "🦊"
        store.display()
        XCTAssertNil(store.displayedDraft)
        store.tab = .icons
        store.display()
        XCTAssertNotNil(store.displayedDraft)
        XCTAssertTrue(store.displayedIcon)
    }

    func testCorruptStorageReportsFailure() {
        defaults.set(Data("broken".utf8), forKey: "luma.draft.v1")
        let store = LumaStore(defaults: defaults)
        XCTAssertNotNil(store.storageError)
        XCTAssertEqual(store.draft, Draft())
    }
    func testDrawingPersistsAndDisplayedContentIsIndependent() {
        let store = LumaStore(defaults: defaults) { _, complete in complete(true) }
        store.session = .ready(.rgb); store.tab = .icons; store.isDrawing = true
        store.drawing[63] = .coral
        store.display()
        XCTAssertEqual(store.displayedDrawing?[63], .coral)
        XCTAssertEqual(LumaStore(defaults: defaults).drawing[63], .coral)
        store.clearDrawing()
        XCTAssertFalse(store.hasDrawing)
        XCTAssertEqual(store.displayedDrawing?[63], .coral)
        store.disconnect()
        XCTAssertEqual(store.displayedDrawing?[63], .coral)
        XCTAssertEqual(store.session, .selection)
        store.session = .ready(.rgb)
        store.clear()
        XCTAssertNil(store.displayedDrawing)
    }

    func testInvalidDrawingStorageDoesNotLoseExistingDraft() {
        let store = LumaStore(defaults: defaults)
        store.draft.message = "SALUT"
        defaults.set([true], forKey: "luma.drawing.v1")
        let restored = LumaStore(defaults: defaults)
        XCTAssertEqual(restored.draft.message, "SALUT")
        XCTAssertEqual(restored.drawing.count, 256)
        XCTAssertFalse(restored.hasDrawing)
        XCTAssertNotNil(restored.storageError)
    }

    func testDrawingValidationFavoritesAndRecallPreserveSnapshots() {
        let store = LumaStore(defaults: defaults)
        store.isDrawing = true
        store.validateDrawing()
        XCTAssertTrue(store.isDrawing)
        XCTAssertNil(store.selectedDrawing)
        store.toggleDrawingFavorite()
        XCTAssertTrue(store.drawingFavorites.isEmpty)
        let color = LEDColor(red: 0, green: 127, blue: 255)
        store.drawing[0] = color
        store.drawing[255] = .lavender
        store.draft.color = color
        store.toggleDrawingFavorite()
        store.draft.color = .blue
        XCTAssertTrue(store.isDrawingFavorite)
        store.validateDrawing()
        XCTAssertFalse(store.isDrawing)
        XCTAssertEqual(store.selectedDrawing?.id, store.drawingFavorites.first?.id)
        store.drawing[0] = .black
        XCTAssertEqual(store.selectedDrawing?.pixels[0], color)
        let restored = LumaStore(defaults: defaults) { _, complete in complete(true) }
        XCTAssertEqual(restored.draft.color, .blue)
        let favorite = restored.drawingFavorites[0]
        XCTAssertEqual(favorite.pixels[0], color)
        XCTAssertEqual(favorite.pixels[255], .lavender)
        restored.selectDrawing(favorite)
        XCTAssertEqual(restored.drawing, favorite.pixels)
        XCTAssertEqual(restored.draft.color, .blue)
        restored.session = .ready(.rgb); restored.tab = .icons
        restored.display()
        XCTAssertEqual(restored.displayedDrawing, favorite.pixels)
        restored.toggleDrawingFavorite()
        XCTAssertTrue(LumaStore(defaults: defaults).drawingFavorites.isEmpty)
    }

    func testAllColorsSelectionDisplaysWithoutChangingDrawing() {
        let store = LumaStore(defaults: defaults) { _, complete in complete(true) }
        store.session = .ready(.rgb)
        store.tab = .icons
        store.drawing[0] = .coral
        store.validateDrawing()
        store.selectAllColors()
        XCTAssertTrue(store.isColorTestSelected)
        XCTAssertEqual(store.iconPixels, PixelRenderer.allColors)
        store.display()
        XCTAssertEqual(store.displayedDrawing, PixelRenderer.allColors)
        XCTAssertTrue(store.displayedColorTest)
        XCTAssertEqual(store.drawing[0], .coral)
        XCTAssertTrue(store.drawingFavorites.isEmpty)
        store.selectPictogram(.heart)
        XCTAssertNil(store.iconPixels)
        XCTAssertEqual(store.displayedDrawing, PixelRenderer.allColors)
        store.display()
        XCTAssertNil(store.displayedDrawing)
        XCTAssertFalse(store.displayedColorTest)
    }

    func testFailedRGBSendKeepsLastConfirmedFrameAndSettingsCanResendIt() {
        var sent = [[Data]]()
        var finish: ((Bool) -> Void)?
        let store = LumaStore(defaults: defaults) { packets, complete in
            sent.append(packets)
            finish = complete
        }
        store.session = .ready(.rgb)
        store.tab = .icons
        store.drawing[0] = .coral
        store.validateDrawing()
        let drawing = store.drawing
        store.display()
        XCTAssertTrue(store.isSendingDisplay)
        XCTAssertNil(store.displayedDrawing)
        XCTAssertEqual(Array(sent[0].dropFirst(2)), PixelRenderer.rgbFramePackets(drawing))
        store.selectAllColors()
        store.display()
        XCTAssertEqual(sent.count, 1)
        finish?(true)
        XCTAssertFalse(store.isSendingDisplay)
        XCTAssertEqual(store.displayedDrawing, drawing)
        store.sheet = nil
        store.display()
        XCTAssertEqual(Array(sent[1].dropFirst(2)), PixelRenderer.rgbFramePackets(PixelRenderer.allColors))
        finish?(false)
        XCTAssertNil(store.sheet)
        XCTAssertNotNil(store.storageError)
        XCTAssertEqual(store.displayedDrawing, drawing)

        store.draft.brightness = 75
        store.apply()
        XCTAssertEqual(Array(sent[2][0]).prefix(2), [0x0A, 75])
        XCTAssertEqual(Array(sent[2].dropFirst(2)), PixelRenderer.rgbFramePackets(drawing))
        finish?(true)
        XCTAssertEqual(store.displayedDraft?.brightness, 75)
    }

    func testDrawingFavoriteLimitAndCorruptData() {
        let store = LumaStore(defaults: defaults)
        for index in 0..<21 {
            store.drawing = Array(repeating: .black, count: 256)
            store.drawing[index] = .citron
            store.toggleDrawingFavorite()
        }
        XCTAssertEqual(store.drawingFavorites.count, 20)
        store.selectDrawing(store.drawingFavorites[0])
        store.toggleDrawingFavorite()
        XCTAssertEqual(store.drawingFavorites.count, 19)
        defaults.set(Data("broken".utf8), forKey: "luma.drawingFavorites.v3")
        let restored = LumaStore(defaults: defaults)
        XCTAssertTrue(restored.drawingFavorites.isEmpty)
        XCTAssertNotNil(restored.storageError)
        XCTAssertEqual(restored.drawing[0], .citron)
    }

    func testLegacyDrawingsRemainCenteredAndCanBeSavedWithoutOverwritingOriginal() throws {
        var old = Array(repeating: false, count: 64)
        old[0] = true; old[63] = true
        defaults.set(old, forKey: "luma.drawing.v1")
        let favorite: [String: Any] = ["id": UUID().uuidString, "pixels": old, "color": "Azur"]
        defaults.set(try JSONSerialization.data(withJSONObject: [favorite]), forKey: "luma.drawingFavorites.v1")
        let store = LumaStore(defaults: defaults)
        XCTAssertEqual(store.drawing[12], .citron)
        XCTAssertEqual(store.drawing[7 * 32 + 19], .citron)
        XCTAssertEqual(store.drawingFavorites[0].pixels[12], .blue)
        XCTAssertEqual(store.drawingFavorites[0].pixels[7 * 32 + 19], .blue)
        store.draft.color = .amber
        XCTAssertEqual(LumaStore(defaults: defaults).drawing[12], .citron)
        store.drawing[0] = .coral
        store.toggleDrawingFavorite()
        XCTAssertEqual(defaults.array(forKey: "luma.drawing.v1") as? [Bool], old)
        XCTAssertEqual(LumaStore(defaults: defaults).drawing[0], .coral)
        XCTAssertEqual(LumaStore(defaults: defaults).drawingFavorites.count, 2)
    }

    func testLegacyFullWidthBlackDrawingKeepsItsShape() throws {
        var old = Array(repeating: false, count: 256)
        old[255] = true
        var draft = Draft()
        draft.color = .black
        defaults.set(try JSONEncoder().encode(draft), forKey: "luma.draft.v1")
        defaults.set(old, forKey: "luma.drawing.v2")
        let favorite: [String: Any] = ["id": UUID().uuidString, "pixels": old, "color": [0, 0, 0]]
        let legacy = try JSONSerialization.data(withJSONObject: [favorite])
        defaults.set(legacy, forKey: "luma.drawingFavorites.v2")
        let store = LumaStore(defaults: defaults)
        XCTAssertEqual(store.drawing[255], .citron)
        XCTAssertEqual(store.drawingFavorites.first?.pixels, store.drawing)
        XCTAssertEqual(defaults.data(forKey: "luma.drawingFavorites.v2"), legacy)
    }

    func testWeatherMessageFromCurrentConditions() throws {
        let json = Data("{\"current\":{\"temperature_2m\":-1.6,\"weather_code\":71}}".utf8)
        let weather = try JSONDecoder().decode(WeatherResponse.self, from: json)
        XCTAssertEqual(weather.current.message, "NEIGE -2C")
        XCTAssertEqual(WeatherResponse.Current(temperature_2m: 20.2, weather_code: 0).message, "SOLEIL 20C")
        XCTAssertNil(WeatherResponse.Current(temperature_2m: 101, weather_code: 0).message)
    }

    func testOBDRPMDecoderHandlesEchoHeadersAndInvalidResponses() {
        XCTAssertEqual(OBDClient.parseRPM("41 0C 2E E0\r>"), 3000)
        XCTAssertEqual(OBDClient.parseRPM("010C\rSEARCHING...\r7E8 04 41 0C 0E 10\r>"), 900)
        XCTAssertEqual(OBDClient.parseRPM("410cffff"), 16383)
        XCTAssertNil(OBDClient.parseRPM("NO DATA\r>"))
        XCTAssertNil(OBDClient.parseRPM("41 0C 2E\r>"))
        XCTAssertNil(OBDClient.parseRPM("41 0D 2E E0\r>"))
    }

}
