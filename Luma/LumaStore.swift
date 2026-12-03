import Foundation
import AVFoundation
import Observation

@MainActor @Observable
final class LumaStore {
    var session: Session = .selection
    var tab: EditorTab = .message
    var sheet: LumaSheet?
    var draft: Draft { didSet { save() } }
    var storageError: String?
    let transcription = LiveTranscription()
    private(set) var obdActive = false
    private(set) var obdRPM: Int?
    private(set) var obdStatus = "Arrêté"
    @ObservationIgnored private let obd = OBDClient()
    @ObservationIgnored private var obdMaximum = 6000
    private(set) var visualizerActive = false
    private(set) var visualizerStarting = false
    private(set) var visualizerLevels = [UInt8](repeating: 0, count: 32)
    var isDrawing = false
    private enum IconSelection {
        case pictogram, drawing(DrawingFavorite), allColors
    }
    private var iconSelection: IconSelection = .pictogram
    var selectedDrawing: DrawingFavorite? {
        if case .drawing(let favorite) = iconSelection { return favorite }
        return nil
    }
    var isColorTestSelected: Bool {
        if case .allColors = iconSelection { return true }
        return false
    }
    var iconPixels: [LEDColor]? { isColorTestSelected ? PixelRenderer.allColors : selectedDrawing?.pixels }
    var drawingFavorites: [DrawingFavorite] = [] { didSet { saveDrawingFavorites() } }
    var drawing = Array(repeating: LEDColor.black, count: 256) {
        didSet {
            do { defaults.set(try JSONEncoder().encode(drawing), forKey: Self.drawingKey) }
            catch { storageError = "Le dessin n’a pas pu être enregistré." }
        }
    }
    var hasDrawing: Bool { drawing.contains { $0 != .black } }
    private struct DisplayContent {
        var draft: Draft
        var icon = false
        var pixels: [LEDColor]?
        var colorTest = false
    }
    private var displayed: DisplayContent?
    var displayedDrawing: [LEDColor]? { displayed?.pixels }
    var displayedColorTest: Bool { displayed?.colorTest ?? false }
    var displayedDraft: Draft? { displayed?.draft }
    var displayedIcon: Bool { displayed?.icon ?? false }
    private(set) var isSendingDisplay = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let bluetooth = LumaBluetooth()
    @ObservationIgnored private let sendDisplayPackets: (([Data], @escaping (Bool) -> Void) -> Void)?
    @ObservationIgnored private let audio = AudioVisualizer()
    @ObservationIgnored private var visualizerRequested = false
    private static let storageKey = "luma.draft.v1"
    private static let drawingKey = "luma.drawing.v3"
    private static let drawingFavoritesKey = "luma.drawingFavorites.v3"

    private struct LegacyDrawingFavorite: Decodable {
        let id: UUID
        let pixels: [Bool]
        let color: LEDColor
    }

    init(defaults: UserDefaults = .standard, sendDisplayPackets: (([Data], @escaping (Bool) -> Void) -> Void)? = nil) {
        self.defaults = defaults
        self.sendDisplayPackets = sendDisplayPackets
        if let data = defaults.data(forKey: Self.storageKey) {
            do {
                let saved = try JSONDecoder().decode(Draft.self, from: data)
                guard (0...100).contains(saved.brightness), saved.message.count <= 1024,
                      saved.favorites.count <= 20,
                      saved.favorites.allSatisfy({ PixelRenderer.validationError($0) == nil }) else {
                    throw CocoaError(.coderReadCorrupt)
                }
                draft = saved
            } catch {
                draft = Draft()
                storageError = "Les réglages enregistrés n’ont pas pu être restaurés."
            }
        } else {
            draft = Draft()
        }
        let rgbDrawing = defaults.object(forKey: Self.drawingKey)
        let storedDrawing = rgbDrawing
            ?? defaults.object(forKey: "luma.drawing.v2") ?? defaults.object(forKey: "luma.drawing.v1")
        if let storedDrawing {
            do {
                if rgbDrawing == nil {
                    guard let pixels = storedDrawing as? [Bool] else { throw CocoaError(.coderReadCorrupt) }
                    drawing = try Self.expandDrawing(pixels, color: draft.color)
                    defaults.set(try JSONEncoder().encode(drawing), forKey: Self.drawingKey)
                } else {
                    guard let data = storedDrawing as? Data else { throw CocoaError(.coderReadCorrupt) }
                    let pixels = try JSONDecoder().decode([LEDColor].self, from: data)
                    guard pixels.count == 256 else { throw CocoaError(.coderReadCorrupt) }
                    drawing = pixels
                }
            } catch {
                storageError = "Le dessin enregistré n’a pas pu être restauré."
            }
        }
        let storedFavorites = defaults.object(forKey: Self.drawingFavoritesKey)
            ?? defaults.object(forKey: "luma.drawingFavorites.v2") ?? defaults.object(forKey: "luma.drawingFavorites.v1")
        if let storedFavorites {
            do {
                guard let data = storedFavorites as? Data else { throw CocoaError(.coderReadCorrupt) }
                let decoder = JSONDecoder()
                let saved: [DrawingFavorite]
                if defaults.object(forKey: Self.drawingFavoritesKey) != nil {
                    saved = try decoder.decode([DrawingFavorite].self, from: data)
                } else {
                    saved = try decoder.decode([LegacyDrawingFavorite].self, from: data).map {
                        DrawingFavorite(id: $0.id, pixels: try Self.expandDrawing($0.pixels, color: $0.color))
                    }
                }
                guard saved.count <= 20, Set(saved.map(\.id)).count == saved.count,
                      saved.allSatisfy({ $0.pixels.count == 256 && $0.pixels.contains { $0 != .black } }) else {
                    throw CocoaError(.coderReadCorrupt)
                }
                drawingFavorites = saved
            } catch {
                storageError = "Tes dessins favoris n’ont pas pu être restaurés."
            }
        }
    }

    private static func expandDrawing(_ pixels: [Bool], color: LEDColor) throws -> [LEDColor] {
        // A legacy black drawing could still have an editable shape.
        let ink = color == .black ? .citron : color
        if pixels.count == 256 { return pixels.map { $0 ? ink : .black } }
        guard pixels.count == 64 else { throw CocoaError(.coderReadCorrupt) }
        var expanded = Array(repeating: LEDColor.black, count: 256)
        for index in pixels.indices where pixels[index] { expanded[(index / 8) * 32 + 12 + index % 8] = ink }
        return expanded
    }

    var panel: Panel {
        switch session {
        case .pairing(let panel), .ready(let panel), .offline(let panel): panel
        default: .rgb
        }
    }

    var isReady: Bool { if case .ready = session { true } else { false } }

    func connect(_ panel: Panel) {
        session = .pairing(panel)
        bluetooth.onReady = { [weak self] in
            guard let self else { return }
            self.session = .ready(panel)
            self.syncClock()
        }
        bluetooth.onError = { [weak self] message in
            guard let self, self.session != .selection else { return }
            self.stopVisualizer(sendCommand: false)
            self.stopOBD(sendCommand: false)
            self.stopTranscription(sendCommand: false)
            self.storageError = message
            self.session = .offline(panel)
        }
        bluetooth.connect()
    }

    func startOBD(host: String, maximum: Int) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        guard isReady, !obdActive else { return }
        guard !host.isEmpty, host.count <= 253, host.unicodeScalars.allSatisfy(allowed.contains),
              (1000...12000).contains(maximum) else { storageError = "Adresse ou régime maximal invalide."; return }
        guard bluetooth.supportsLive else { storageError = "Mets le programme du panneau à jour."; return }
        stopVisualizer()
        stopTranscription()
        obdActive = true; obdRPM = nil; obdMaximum = maximum; obdStatus = "Préparation…"
        obd.onStatus = { [weak self] status in self?.obdStatus = status }
        obd.onRPM = { [weak self] rpm in
            guard let self, self.obdActive else { return }
            self.obdRPM = rpm; self.obdStatus = "Données simulées"
            self.transmitRPM(rpm)
        }
        obd.onStale = { [weak self] in
            guard let self, self.obdActive else { return }
            self.obdRPM = nil; self.obdStatus = "Données en attente…"
        }
        obd.onFailure = { [weak self] message in
            guard let self, self.obdActive else { return }
            self.stopOBD(); self.obdStatus = message
        }
        bluetooth.send([PixelRenderer.displaySettingsPacket(draft), Data([0x61, 1])]) { [weak self] success in
            guard let self, self.obdActive else { return }
            if success { self.obd.connect(host: host) }
            else { self.stopOBD(sendCommand: false); self.obdStatus = "Activation Bluetooth impossible." }
        }
    }

    func setOBDMaximum(_ value: Int) {
        guard (1000...12000).contains(value) else { return }
        obdMaximum = value
        if obdActive, let obdRPM { transmitRPM(obdRPM) }
    }

    private func transmitRPM(_ rpm: Int) {
        guard (0...16383).contains(rpm) else { return }
        _ = bluetooth.sendLive(Data([0x60, UInt8(rpm & 255), UInt8((rpm >> 8) & 255),
                                     UInt8(obdMaximum & 255), UInt8((obdMaximum >> 8) & 255)]))
    }

    func stopOBD(sendCommand: Bool = true) {
        guard obdActive else { return }
        obdActive = false; obdRPM = nil; obdStatus = "Arrêté"
        obd.stop()
        if sendCommand && isReady { bluetooth.send([Data([0x61, 0])]) { _ in } }
    }

    func startVisualizer() async {
        guard isReady, !visualizerRequested else { return }
        guard bluetooth.supportsLive else {
            storageError = "Le panneau ne prend pas en charge le visualiseur audio. Mets son programme à jour."
            return
        }
        stopOBD()
        stopTranscription()
        visualizerRequested = true
        visualizerStarting = true
        let granted = await AVAudioApplication.requestRecordPermission()
        guard visualizerRequested, isReady else { visualizerStarting = false; return }
        guard granted else {
            visualizerRequested = false; visualizerStarting = false
            storageError = "Autorise le microphone dans Réglages pour utiliser le visualiseur."
            return
        }
        bluetooth.send([PixelRenderer.displaySettingsPacket(draft), Data([0x51, 1])]) { [weak self] success in
            guard let self, self.visualizerRequested else { return }
            self.visualizerStarting = false
            guard success else {
                self.visualizerRequested = false
                self.storageError = "Impossible d’activer le visualiseur Bluetooth."
                return
            }
            do {
                try self.audio.start { [weak self] levels in
                    guard let self, self.visualizerActive else { return }
                    self.visualizerLevels = levels
                    var packet: [UInt8] = [0x50]
                    for index in stride(from: 0, to: 32, by: 2) {
                        packet.append((levels[index] << 4) | levels[index + 1])
                    }
                    _ = self.bluetooth.sendLive(Data(packet))
                }
                self.visualizerActive = true
            } catch {
                self.audio.stop()
                self.visualizerRequested = false
                self.bluetooth.send([Data([0x51, 0])]) { _ in }
                self.storageError = "Impossible d’utiliser le microphone. Vérifie les réglages audio."
            }
        }
    }

    func stopVisualizer(sendCommand: Bool = true) {
        guard visualizerRequested || visualizerActive || visualizerStarting else { return }
        visualizerRequested = false; visualizerStarting = false; visualizerActive = false
        audio.stop()
        visualizerLevels = Array(repeating: 0, count: 32)
        if sendCommand && isReady { bluetooth.send([Data([0x51, 0])]) { _ in } }
    }

    func startTranscription() async {
        guard isReady, !transcription.isRunning else { return }
        stopVisualizer()
        stopOBD()
        await transcription.start { [weak self] message, completion in
            guard let self, self.isReady else { completion(false); return }
            let packets = [PixelRenderer.displaySettingsPacket(self.draft), Data([0x46, 0]), Data([0x47, 0])]
                + PixelRenderer.scrollPackets(message, speed: .fast)
            self.bluetooth.send(packets, completion: completion)
        } onClear: { [weak self] in
            guard let self, self.isReady else { return }
            let empty = Array(repeating: Array(repeating: false, count: 32), count: 8)
            self.bluetooth.send(PixelRenderer.framePackets(empty)) { _ in }
        }
    }

    func stopTranscription(sendCommand: Bool = true) {
        transcription.stop(clearPanel: sendCommand && isReady)
    }

    private func syncClock() {
        let now = Date()
        let seconds = Int64(now.timeIntervalSince1970) + Int64(TimeZone.current.secondsFromGMT(for: now))
        guard seconds >= 0, seconds <= Int64(UInt32.max) else { storageError = "Impossible de synchroniser l’heure."; return }
        let value = UInt32(seconds)
        bluetooth.send([Data([0x41, UInt8(value & 255), UInt8((value >> 8) & 255),
                              UInt8((value >> 16) & 255), UInt8((value >> 24) & 255)])]) { [weak self] success in
            if !success { self?.storageError = "Synchronisation de l’heure impossible." }
        }
    }

    func sendMode(_ mode: Int, seconds: Int = 0) {
        guard (1...9).contains(mode), (0...5999).contains(seconds), mode != 3 || seconds > 0 else { return }
        stopVisualizer()
        stopOBD()
        stopTranscription()
        let value = UInt32(seconds)
        sendFeature([
            PixelRenderer.displaySettingsPacket(draft),
            Data([0x40, UInt8(mode), UInt8(value & 255), UInt8((value >> 8) & 255),
                  UInt8((value >> 16) & 255), UInt8((value >> 24) & 255)])
        ])
    }

    func controlMode(_ action: UInt8) { sendFeature([Data([0x42, action])]) }

    func scheduleMessage(index: Int, hour: Int, minute: Int, text: String) {
        let normalized = PixelRenderer.normalize(text)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 :/")
        guard (0...1).contains(index), (0...23).contains(hour), (0...59).contains(minute),
              normalized.utf8.count <= 16, normalized.unicodeScalars.allSatisfy(allowed.contains) else {
            storageError = "Utilise 16 lettres sans accents, chiffres ou espaces maximum."
            return
        }
        var data = Data([0x44, UInt8(index), UInt8(hour), UInt8(minute)])
        data.append(contentsOf: normalized.utf8)
        sendFeature([data])
    }

    private func sendFeature(_ packets: [Data]) {
        guard isReady else { storageError = "Connecte le panneau avant d’envoyer la commande."; return }
        bluetooth.send(packets) { [weak self] success in
            if success { self?.sheet = .feature }
            else { self?.storageError = "Envoi Bluetooth impossible." }
        }
    }

    private func sendContent(_ content: DisplayContent, completion: @escaping (Bool) -> Void) {
        let draft = content.draft
        var packets = [PixelRenderer.displaySettingsPacket(draft), Data([0x46, 0])]
        let validMessage = draft.isOn && !content.icon && PixelRenderer.validationError(draft.message) == nil
        if draft.isOn, let pixels = content.pixels {
            packets.append(contentsOf: PixelRenderer.rgbFramePackets(pixels))
        } else if validMessage && draft.scrollMode == .appearance {
            packets.append(contentsOf: PixelRenderer.appearancePackets(draft.message, panel: panel, speed: draft.speed))
        } else if validMessage && PixelRenderer.shouldScroll(draft.message, panel: panel, mode: draft.scrollMode) {
            packets.append(Data([0x47, 0]))
            packets.append(contentsOf: PixelRenderer.scrollPackets(draft.message, speed: draft.speed))
        } else {
            packets.append(Data([0x47, 0]))
            let grid = PixelRenderer.grid(draft: draft, panel: panel, icon: content.icon)
            packets.append(contentsOf: PixelRenderer.framePackets(grid))
        }
        isSendingDisplay = true
        let finish: (Bool) -> Void = { [weak self] success in
            self?.isSendingDisplay = false
            completion(success)
        }
        if let sendDisplayPackets { sendDisplayPackets(packets, finish) }
        else { bluetooth.send(packets, completion: finish) }
    }

    func toggleFavorite() {
        let text = PixelRenderer.normalize(draft.message)
        guard PixelRenderer.validationError(text) == nil else { return }
        if let index = draft.favorites.firstIndex(of: text) { draft.favorites.remove(at: index) }
        else {
            guard draft.favorites.count < 20 else { return }
            draft.favorites.append(text)
        }
    }

    func display() {
        guard isReady, !isSendingDisplay, tab == .icons || PixelRenderer.validationError(draft.message) == nil else { return }
        let pixels = tab == .icons ? (isDrawing ? drawing : iconPixels) : nil
        guard canDisplay(pixels) else { return }
        stopVisualizer()
        stopOBD()
        stopTranscription()
        var content = DisplayContent(draft: draft, icon: tab == .icons, pixels: pixels,
                                     colorTest: tab == .icons && !isDrawing && isColorTestSelected)
        content.draft.isOn = true
        sendContent(content) { [weak self] success in
            guard let self else { return }
            if success {
                draft.isOn = true
                displayed = content
                sheet = .sent
            } else { storageError = "Envoi Bluetooth impossible." }
        }
    }

    func apply() {
        guard isReady, !isSendingDisplay, canDisplay(draft.isOn ? displayedDrawing : nil) else { return }
        stopVisualizer()
        stopOBD()
        stopTranscription()
        var content = displayed ?? DisplayContent(draft: draft)
        content.draft.brightness = draft.brightness
        content.draft.scrollMode = draft.scrollMode
        content.draft.speed = draft.speed
        content.draft.isOn = draft.isOn
        sendContent(content) { [weak self] success in
            if success { self?.displayed = content; self?.sheet = .applied }
            else { self?.storageError = "Envoi Bluetooth impossible." }
        }
    }

    private func canDisplay(_ pixels: [LEDColor]?) -> Bool {
        if pixels != nil && bluetooth.requiresRGBUpdate {
            storageError = "Mets le programme du panneau à jour pour afficher les couleurs par LED."
            return false
        }
        return true
    }

    func clear() {
        guard isReady, !isSendingDisplay else { return }
        stopVisualizer()
        stopOBD()
        stopTranscription()
        sheet = nil
        var blank = draft
        blank.isOn = false
        sendContent(DisplayContent(draft: blank)) { [weak self] success in
            if success { self?.draft.isOn = false; self?.displayed = nil }
            else { self?.storageError = "Effacement Bluetooth impossible." }
        }
    }

    func disconnect() {
        stopVisualizer()
        stopOBD()
        stopTranscription()
        session = .selection
        bluetooth.stop()
        tab = .message
        sheet = nil
    }

    func clearDrawing() {
        drawing = Array(repeating: .black, count: 256)
        sheet = nil
    }

    var isDrawingFavorite: Bool {
        drawingFavorites.contains { $0.pixels == drawing }
    }

    func validateDrawing() {
        guard hasDrawing else { return }
        let favorite = drawingFavorites.first { $0.pixels == drawing }
            ?? DrawingFavorite(pixels: drawing)
        iconSelection = .drawing(favorite)
        isDrawing = false
    }

    func toggleDrawingFavorite() {
        if let index = drawingFavorites.firstIndex(where: { $0.pixels == drawing }) {
            drawingFavorites.remove(at: index)
        } else {
            guard hasDrawing, drawingFavorites.count < 20 else { return }
            drawingFavorites.append(DrawingFavorite(pixels: drawing))
        }
    }

    func selectDrawing(_ favorite: DrawingFavorite) {
        drawing = favorite.pixels
        iconSelection = .drawing(favorite)
        isDrawing = false
    }

    func selectPictogram(_ icon: Pictogram) {
        iconSelection = .pictogram
        draft.pictogram = icon
    }

    func selectAllColors() { iconSelection = .allColors }

    private func saveDrawingFavorites() {
        do { defaults.set(try JSONEncoder().encode(drawingFavorites), forKey: Self.drawingFavoritesKey) }
        catch { storageError = "Tes dessins favoris n’ont pas pu être enregistrés." }
    }

    private func save() {
        do { defaults.set(try JSONEncoder().encode(draft), forKey: Self.storageKey) }
        catch { storageError = "Tes réglages n’ont pas pu être enregistrés." }
    }
}
