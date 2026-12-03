import Foundation

enum Panel: String, Codable, CaseIterable, Identifiable {
    case rgb
    var id: Self { self }
    var name: String { "Luma" }
    var columns: Int { 32 }
    var rows: Int { 8 }
    var capacity: Int { 5 }
    var specification: String { "32 × 8 · 256 LED" }
}

enum ScrollMode: String, Codable, CaseIterable, Identifiable {
    case auto = "Auto", fixed = "Fixe", always = "Toujours", appearance = "Apparition"
    var id: Self { self }
}

enum Speed: String, Codable, CaseIterable, Identifiable {
    case slow = "Lente", normal = "Normale", fast = "Rapide"
    var id: Self { self }
    var appearanceInterval: Double {
        switch self { case .slow: 4; case .normal: 3; case .fast: 2.4 }
    }
    var interval: Double {
        switch self { case .slow: 0.10; case .normal: 0.05; case .fast: 0.02 }
    }
}

struct LEDColor: Codable, Hashable {
    var red: UInt8
    var green: UInt8
    var blue: UInt8

    static let black = Self(red: 0, green: 0, blue: 0)
    static let citron = Self(red: 217, green: 255, blue: 133)
    static let white = Self(red: 240, green: 245, blue: 237)
    static let amber = Self(red: 255, green: 198, blue: 133)
    static let coral = Self(red: 255, green: 118, blue: 105)
    static let blue = Self(red: 130, green: 200, blue: 255)
    static let lavender = Self(red: 186, green: 172, blue: 255)

    static let presets: [(color: Self, name: String, swatch: String)] = [
        (.citron, "Citron", "53a51"),
        (.white, "Blanc", "f6520"),
        (.amber, "Ambre", "e47a4"),
        (.coral, "Corail", "e1918"),
        (.blue, "Azur", "b189e"),
        (.lavender, "Lavande", "1f333"),
    ]

    var name: String { presetName ?? hex }
    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }

    private var presetName: String? { Self.presets.first { $0.color == self }?.name }

    init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        // Existing drafts and drawing favorites store presets by name.
        if let name = try? container.decode(String.self) {
            guard let preset = Self.presets.first(where: { $0.name == name }) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown LED color preset")
            }
            self = preset.color
        } else {
            let channels = try container.decode([UInt8].self)
            guard channels.count == 3 else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected three RGB channels")
            }
            self.init(red: channels[0], green: channels[1], blue: channels[2])
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let presetName {
            try container.encode(presetName)
        } else {
            try container.encode([red, green, blue])
        }
    }
}

enum Pictogram: String, Codable, CaseIterable, Identifiable {
    case smile = "Sourire", heart = "Cœur", arrow = "Flèche"
    case sun = "Soleil", wink = "Clin d’œil", pause = "Pause"
    var id: Self { self }
    var bits: String {
        switch self {
        case .smile: "00111100/01000010/10100101/10000001/10100101/10011001/01000010/00111100"
        case .heart: "00000000/01100110/11111111/11111111/01111110/00111100/00011000/00000000"
        case .arrow: "00010000/00011000/11111100/11111110/11111100/00011000/00010000/00000000"
        case .sun: "00011000/01011010/00111100/11111111/11111111/00111100/01011010/00011000"
        case .wink: "00111100/01000010/10101101/10000001/10100101/10011001/01000010/00111100"
        case .pause: "01100110/01100110/01100110/01100110/01100110/01100110/01100110/00000000"
        }
    }
    var asset: String {
        switch self {
        case .smile: "ba891"
        case .heart: "e8a74"
        case .arrow: "ebb46"
        case .sun: "f955a"
        case .wink: "05874"
        case .pause: "fbe81"
        }
    }
}

struct Draft: Codable, Equatable {
    var message = "MERCI"
    var color: LEDColor = .citron
    var pictogram: Pictogram = .smile
    var brightness = 40.0
    var scrollMode: ScrollMode = .auto
    var speed: Speed = .normal
    var isOn = true
    var favorites = ["MERCI", "BONJOUR", "À BIENTÔT"]
}

struct DrawingFavorite: Codable, Equatable, Identifiable {
    var id = UUID()
    let pixels: [LEDColor]
}

enum EditorTab: String, Hashable { case message, icons, tools, settings }
enum Session: Equatable { case selection, pairing(Panel), ready(Panel), offline(Panel) }
enum LumaSheet: String, Identifiable {
    case help, clear, clearDrawing, disconnect, sent, applied, feature
    var id: String { rawValue }
}
