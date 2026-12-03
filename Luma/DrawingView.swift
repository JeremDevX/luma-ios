import SwiftUI

struct DrawingView: View {
    @Bindable var store: LumaStore
    @State private var stroke = DrawingStroke()
    @State private var square = 0
    @State private var erasing = false
    private var brush: LEDColor {
        if erasing { return .black }
        return store.draft.color == .black ? .citron : store.draft.color
    }

    var body: some View {
        EditorPage(title: "Ton dessin", subtitle: "Touche, puis glisse pour ajouter ou effacer les pixels.") {
            PreviewPanel(draft: store.draft, panel: store.panel, icon: true, drawing: store.drawing)
            HStack {
                Text("Carré \(square + 1) sur 4").font(.footnote.bold())
                Spacer()
                Text(stroke.color.map { $0 == .black ? "Effacement" : "Couleur appliquée" } ?? "Glisse pour dessiner")
                    .font(.caption).foregroundStyle(Color("muted"))
            }
            Picker("Carré à dessiner", selection: $square) {
                ForEach(0..<4) { Text("\($0 + 1)").tag($0) }
            }.pickerStyle(.segmented)
                .onChange(of: square) { stroke = DrawingStroke() }
            GeometryReader { geometry in
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 8), spacing: 3) {
                    ForEach(0..<64) { localIndex in
                        let index = (localIndex / 8) * 32 + square * 8 + localIndex % 8
                        let pixel = store.drawing[index]
                        Button { store.drawing[index] = DrawingStroke.paintColor(on: pixel, brush: brush) } label: {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(pixel == .black ? Color("raised") : pixel.swiftUIColor)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color("line")))
                                .aspectRatio(1, contentMode: .fit)
                        }.buttonStyle(.plain)
                            .accessibilityIdentifier("pixel-\(index)")
                            .accessibilityLabel("Ligne \(index / 32 + 1), colonne \(index % 32 + 1)")
                            .accessibilityValue(pixel == .black ? "Éteint" : pixel.name)
                    }
                }.contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            var pixels = store.drawing
                            stroke.paint(at: value.location, size: geometry.size, pixels: &pixels,
                                         brush: brush, columnOffset: square * 8)
                            if pixels != store.drawing { store.drawing = pixels }
                        }
                        .onEnded { _ in stroke = DrawingStroke() })
            }.aspectRatio(1, contentMode: .fit).padding(12).lumaCard(radius: 16)
            Toggle("Gomme", isOn: $erasing)
            ColorPalette(selection: Binding(get: { brush }, set: {
                erasing = $0 == .black
                if !erasing { store.draft.color = $0 }
            }), title: "Couleur du pinceau")
            if store.drawingFavorites.count == 20 && !store.isDrawingFavorite {
                Text("20 dessins favoris maximum. Retire un favori pour en ajouter un nouveau.")
                    .font(.caption).foregroundStyle(Color("muted"))
            }
        }.onDisappear { stroke = DrawingStroke() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 4) {
                    Button("Valider le dessin") { store.validateDrawing() }
                        .buttonStyle(PrimaryButton()).disabled(!store.hasDrawing)
                        .accessibilityIdentifier("validate-drawing")
                    HStack {
                        Button { store.toggleDrawingFavorite() } label: {
                            Label(store.isDrawingFavorite ? "Retirer des favoris" : "Ajouter aux favoris",
                                  systemImage: store.isDrawingFavorite ? "star.fill" : "star")
                        }.buttonStyle(QuietButton())
                            .disabled(!store.hasDrawing ||
                                      (!store.isDrawingFavorite && store.drawingFavorites.count >= 20))
                            .accessibilityIdentifier("favorite-drawing")
                        Button("Retour aux icônes") { store.isDrawing = false }.buttonStyle(QuietButton())
                    }
                    Button("Effacer le dessin") { store.sheet = .clearDrawing }.buttonStyle(QuietButton())
                }.padding(.horizontal, 24).padding(.top, 8)
                    .frame(maxWidth: 560).frame(maxWidth: .infinity).background(Color("bg"))
            }
    }
}

struct DrawingFavoritesView: View {
    @Bindable var store: LumaStore
    var body: some View {
        if !store.drawingFavorites.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Dessins favoris").font(.footnote.bold())
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(store.drawingFavorites.enumerated()), id: \.element.id) { index, favorite in
                            Button { store.selectDrawing(favorite) } label: {
                                VStack(spacing: 8) {
                                    PixelGrid(pixels: favorite.pixels).frame(width: 96, height: 24)
                                    Text("Dessin \(index + 1)").font(.caption)
                                }.padding(12).frame(minWidth: 92)
                                    .lumaCard(stroke: store.selectedDrawing?.id == favorite.id ? "accent" : "line")
                            }.buttonStyle(.plain)
                                .accessibilityLabel("Dessin favori \(index + 1)")
                                .accessibilityAddTraits(store.selectedDrawing?.id == favorite.id ? .isSelected : [])
                                .contextMenu {
                                    Button("Retirer des favoris", systemImage: "star.slash") {
                                        store.drawingFavorites.removeAll { $0.id == favorite.id }
                                    }
                                }
                        }
                    }.padding(1)
                }
            }
        }
    }
}

struct DrawingStroke {
    private(set) var color: LEDColor?
    private var previous: CGPoint?

    static func paintColor(on pixel: LEDColor, brush: LEDColor) -> LEDColor {
        pixel == brush ? .black : brush
    }

    mutating func paint(at point: CGPoint, size: CGSize, pixels: inout [LEDColor], brush: LEDColor, columnOffset: Int = 0) {
        guard pixels.count == 256, (0...24).contains(columnOffset), size.width > 0, size.height > 0,
              point.x >= 0, point.y >= 0, point.x < size.width, point.y < size.height else {
            previous = nil
            return
        }
        let index = Int(point.y / size.height * 8) * 32 + columnOffset + Int(point.x / size.width * 8)
        let color = self.color ?? Self.paintColor(on: pixels[index], brush: brush)
        self.color = color
        let start = previous ?? point
        let distance = max(abs(point.x - start.x) / size.width, abs(point.y - start.y) / size.height)
        let steps = max(1, Int(ceil(distance * 32)))
        for step in 0...steps {
            let fraction = CGFloat(step) / CGFloat(steps)
            let x = start.x + (point.x - start.x) * fraction
            let y = start.y + (point.y - start.y) * fraction
            let column = min(7, max(0, Int(x / size.width * 8)))
            let row = min(7, max(0, Int(y / size.height * 8)))
            pixels[row * 32 + columnOffset + column] = color
        }
        previous = point
    }
}
