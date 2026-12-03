import SwiftUI

struct FigmaIcon: View {
    let asset: String
    var body: some View { Image("Figma" + asset).renderingMode(.original) }
}

struct LumaTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title.weight(.heavy)).tracking(-0.7)
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle).font(.footnote).foregroundStyle(Color("muted"))
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.footnote.weight(.heavy))
            .frame(maxWidth: .infinity).frame(minHeight: 52)
            .foregroundStyle(Color("ink"))
            .background(Color("accent"), in: RoundedRectangle(cornerRadius: 16))
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.footnote.weight(.bold))
            .frame(maxWidth: .infinity).frame(minHeight: 44)
            .foregroundStyle(Color("muted"))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    func lumaCard(fill: String = "surface", stroke: String = "line", radius: CGFloat = 20) -> some View {
        background(Color(fill), in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color(stroke), lineWidth: 1))
    }
}

struct PanelIdentity: View {
    let panel: Panel
    var body: some View {
        HStack(spacing: 12) {
            FigmaIcon(asset: "ef422")
            VStack(alignment: .leading, spacing: 4) {
                Text(panel.name).font(.callout.bold())
                Text(panel.specification).font(.caption2).foregroundStyle(Color("muted"))
            }
            Spacer(minLength: 0)
        }
    }
}

extension LEDColor {
    var swiftUIColor: Color { Color(cgColor: cgColor) }

    fileprivate var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }
}

struct ColorPalette: View {
    @Binding var selection: LEDColor
    var title = "Couleur"
    @State private var isEditing = false

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.footnote.bold())
                    Text(selection.name).font(.caption.monospacedDigit()).foregroundStyle(Color("muted"))
                        .accessibilityIdentifier("selected-led-color")
                }
                Spacer()
                Button { isEditing = true } label: {
                    HStack(spacing: 8) {
                        Circle().fill(selection.swiftUIColor)
                            .overlay(Circle().strokeBorder(Color("muted"), lineWidth: 1))
                            .frame(width: 14, height: 14)
                            .accessibilityHidden(true)
                        Text("Personnaliser").font(.footnote.bold())
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("custom-color")
            }
            HStack(spacing: 0) {
                ForEach(LEDColor.presets, id: \.color) { preset in
                    if preset.color != .citron { Spacer(minLength: 0) }
                    Button { selection = preset.color } label: {
                        FigmaIcon(asset: preset.swatch)
                            .overlay {
                                if selection == preset.color {
                                    Circle().stroke(Color("text"), lineWidth: 1)
                                    Image(systemName: "checkmark").font(.caption.bold())
                                        .foregroundStyle(Color("ink"))
                                }
                            }.frame(width: 44, height: 44)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(preset.name)
                        .accessibilityAddTraits(selection == preset.color ? .isSelected : [])
                }
            }
        }.sheet(isPresented: $isEditing) {
            RGBColorEditor(color: selection) { selection = $0 }
        }
    }
}

private struct RGBColorEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var color: LEDColor
    let apply: (LEDColor) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    RoundedRectangle(cornerRadius: 12).fill(color.swiftUIColor)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color("line"), lineWidth: 1))
                        .frame(height: 60)
                        .accessibilityHidden(true)
                    HStack {
                        ColorPicker("Choisir visuellement", selection: visualColor, supportsOpacity: false)
                        Text(color.hex).font(.callout.monospaced()).foregroundStyle(Color("muted"))
                    }
                    Divider()
                    channel("Rouge", value: $color.red, identifier: "rgb-red")
                    channel("Vert", value: $color.green, identifier: "rgb-green")
                    channel("Bleu", value: $color.blue, identifier: "rgb-blue")
                }.padding(24)
            }.background(Color("bg"))
                .navigationTitle("Couleur RGB")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Annuler") { dismiss() }
                            .accessibilityIdentifier("cancel-custom-color")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Utiliser") {
                            apply(color)
                            dismiss()
                        }.accessibilityIdentifier("use-custom-color")
                    }
                }
        }
    }

    private var visualColor: Binding<CGColor> {
        Binding { color.cgColor } set: { chosen in
            guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
                  let components = chosen.converted(to: sRGB, intent: .relativeColorimetric, options: nil)?.components,
                  components.count >= 3 else { return }
            func byte(_ component: CGFloat) -> UInt8 {
                UInt8(clamping: Int((component * 255).rounded()))
            }
            color = LEDColor(red: byte(components[0]), green: byte(components[1]), blue: byte(components[2]))
        }
    }

    private func channel(_ title: String, value: Binding<UInt8>, identifier: String) -> some View {
        let integer = Binding { Int(value.wrappedValue) } set: { value.wrappedValue = UInt8(clamping: $0) }
        return VStack(spacing: 4) {
            Stepper(value: integer, in: 0...255) {
                Text("\(title) \(integer.wrappedValue)").monospacedDigit()
            }
            Slider(value: Binding { Double(integer.wrappedValue) } set: { integer.wrappedValue = Int($0.rounded()) },
                   in: 0...255, step: 1) {
                Text(title)
            }.accessibilityIdentifier(identifier)
        }
    }
}

struct PreviewPanel: View {
    let draft: Draft
    let panel: Panel
    var icon = false
    var drawing: [LEDColor]? = nil
    var drawingName = "Dessin personnalisé"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var paused = false
    @State private var offset = 0
    @State private var visibleColumns = 32
    private var moving: Bool {
        !icon && draft.isOn && PixelRenderer.shouldScroll(draft.message, panel: panel, mode: draft.scrollMode)
    }

    private var showingPages: Bool { !icon && draft.isOn && draft.scrollMode == .appearance }

    var body: some View {
        VStack(spacing: drawing == nil ? 12 : 4) {
            HStack {
                Text("APERÇU")
                Spacer()
                Text("\(panel.columns) × \(panel.rows)")
            }.font(.caption2.bold()).foregroundStyle(Color("muted"))
            Group {
                if let drawing {
                    PixelGrid(pixels: drawing, columns: panel.columns, brightness: draft.isOn ? draft.brightness : 0)
                } else {
                    PixelGrid(grid: PixelRenderer.grid(draft: draft, panel: panel, icon: icon,
                                                       offset: reduceMotion ? (showingPages ? 0 : moving ? panel.columns : offset) : offset),
                              color: draft.color,
                              brightness: draft.brightness,
                              visibleColumns: showingPages && !reduceMotion ? visibleColumns : nil)
                }
            }
                .aspectRatio(CGFloat(panel.columns) / CGFloat(panel.rows), contentMode: .fit)
                .frame(maxWidth: .infinity)
                .padding(drawing == nil ? 8 : 4).frame(maxWidth: .infinity)
                .background(Color("black"), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(drawing != nil ? drawingName : icon ? draft.pictogram.rawValue : draft.message)
                .accessibilityValue(draft.isOn && draft.brightness > 0 && (drawing?.contains { $0 != .black } ?? (draft.color != .black))
                                    ? "Aperçu allumé" : "Aperçu éteint")
            if drawing == nil {
            HStack {
                Text(draft.scrollMode.rawValue).font(.caption2)
                Spacer()
                Button { paused.toggle() } label: {
                    Group {
                        if paused { Image(systemName: "play.fill").font(.caption2) }
                        else { FigmaIcon(asset: "16b09") }
                    }.frame(width: 44, height: 28)
                }.buttonStyle(.plain)
                    .accessibilityLabel(paused ? "Reprendre l’aperçu" : "Mettre l’aperçu en pause")
            }.foregroundStyle(Color("muted"))
            }
        }.padding(.horizontal, 16).padding(.vertical, drawing == nil ? 16 : 8)
            .lumaCard(fill: drawing == nil ? "panel" : "surface",
                      stroke: drawing == nil ? "panelLine" : "line", radius: 24)
            .task(id: AnimationKey(draft: draft, icon: icon, panel: panel, paused: paused,
                                  reduceMotion: reduceMotion, active: scenePhase == .active)) {
                guard (moving || showingPages), !paused, !reduceMotion, scenePhase == .active else { return }
                if showingPages {
                    while !Task.isCancelled {
                        for step in 0..<8 {
                            visibleColumns = step * 4
                            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                        }
                        visibleColumns = 32
                        do { try await Task.sleep(for: .seconds(draft.speed.appearanceInterval - 1.6)) } catch { return }
                        for step in (1...8).reversed() {
                            visibleColumns = step * 4
                            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                        }
                        visibleColumns = 0
                        offset += 1
                    }
                } else {
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(draft.speed.interval)) } catch { return }
                        offset += 1
                    }
                }
            }
            .onChange(of: draft.message) { offset = 0 }
            .onChange(of: draft.scrollMode) { offset = 0; visibleColumns = 32 }
            .onChange(of: panel) { offset = 0 }
    }

    private struct AnimationKey: Equatable {
        let draft: Draft
        let icon: Bool
        let panel: Panel
        let paused: Bool
        let reduceMotion: Bool
        let active: Bool
    }
}

struct PixelGrid: View {
    let pixels: [LEDColor]
    let columns: Int
    let brightness: Double
    var visibleColumns: Int?

    init(pixels: [LEDColor], columns: Int = 32, brightness: Double = 100, visibleColumns: Int? = nil) {
        self.pixels = pixels
        self.columns = columns
        self.brightness = brightness
        self.visibleColumns = visibleColumns
    }

    init(grid: [[Bool]], color: LEDColor, brightness: Double = 100, visibleColumns: Int? = nil) {
        self.init(pixels: grid.joined().map { $0 ? color : .black }, columns: grid.first?.count ?? 0,
                  brightness: brightness, visibleColumns: visibleColumns)
    }

    var body: some View {
        Canvas { context, size in
            guard columns > 0, pixels.count >= columns else { return }
            let step = min(size.width / CGFloat(columns), size.height / CGFloat(pixels.count / columns))
            let unlitColor = Color("pixelOff")
            for (index, color) in pixels.enumerated() {
                let x = index % columns, y = index / columns
                let rect = CGRect(x: CGFloat(x) * step + step * 0.19,
                                  y: CGFloat(y) * step + step * 0.19,
                                  width: step * 0.62, height: step * 0.62)
                let lit = color != .black && brightness > 0 && x < (visibleColumns ?? columns)
                let fill = lit ? color.swiftUIColor.opacity(0.4 + brightness * 0.006) : unlitColor
                context.fill(Path(roundedRect: rect, cornerRadius: step * 0.06), with: .color(fill))
            }
        }.accessibilityHidden(true)
    }
}
