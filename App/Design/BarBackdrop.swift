import SwiftUI
import UniBarCore

extension EnvironmentValues {
    /// Sizes and style for everything inside a bar.
    @Entry var metrics = Metrics()
}

/// The color and light that lie on the glass of the bar and its popovers. Glass draws its own edge, so only a floating bar gets
/// a second one. Everything here is a still picture: it costs nothing while the bar rests.
struct BarBackdrop: View {
    let settings: UniBarSettings
    let corner: CGFloat
    var isPopover = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous), light = BarStyle.light(depth: settings.depth)
        ZStack(alignment: .top) {
            let fill = BarStyle.fill(background: settings.background, material: settings.material, isPopover: isPopover)
            shape.fill(Color(nsColor: .windowBackgroundColor).opacity(reduceTransparency ? 1 : fill))
            if settings.tint == .accent { shape.fill(Color.accentColor.opacity(0.16)) }
            if light.gloss > 0 {
                shape.fill(LinearGradient(stops: [.init(color: .white.opacity(light.gloss), location: 0), .init(color: .white.opacity(0), location: 0.5),
                                                  .init(color: .black.opacity(0), location: 0.6), .init(color: .black.opacity(isPopover ? 0 : light.shade), location: 1)],
                                          startPoint: .top, endPoint: .bottom))
                if !isPopover, settings.touchesEdges {
                    Rectangle().fill(.white.opacity(light.edge)).frame(height: 1)
                } else if !isPopover {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(light.edge), .white.opacity(light.edge * 0.15), .black.opacity(light.shade * 0.6)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
            }
            // The sheet ends in one hair-thin line. Glass draws its own edge around everything else.
            if light.gloss == 0, !isPopover, settings.touchesEdges {
                Rectangle().fill(scheme == .dark ? .white.opacity(0.1) : .black.opacity(0.07)).frame(height: 1 / scale)
            }
            if contrast == .increased { shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// How the shape behind a button is painted. The bar and the lens both ask here, so they always look the same.
struct ItemPaint {
    let fill: NSColor
    /// Clear when the shape needs no edge.
    let line: NSColor

    init(_ state: ItemState, isDark: Bool, onSolid: Bool, moreContrast: Bool) {
        let shade = BarStyle.shade(state, isDark: isDark, onSolid: onSolid), isMarked = state == .front || state == .open
        fill = NSColor(white: shade.isWhite ? 1 : 0, alpha: shade.opacity)
        // On a white wallpaper a white shape needs a hint of an edge.
        line = moreContrast && isMarked ? NSColor(white: isDark ? 1 : 0, alpha: 0.6)
            : state == .front && !isDark && shade.isWhite ? NSColor(white: 0, alpha: 0.06) : .clear
    }
}

/// The shape behind a button of the bar.
struct ItemShade: View {
    let state: ItemState
    let isApp: Bool
    @Environment(\.metrics) private var metrics
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    var body: some View {
        let look = metrics.shape(isApp: isApp), shape = RoundedRectangle(cornerRadius: look.corner, style: .continuous)
        let paint = ItemPaint(state, isDark: scheme == .dark, onSolid: metrics.isSolid || isOpaque, moreContrast: contrast == .increased)
        shape.fill(Color(nsColor: paint.fill)).overlay { shape.strokeBorder(Color(nsColor: paint.line), lineWidth: 1) }
            .frame(height: look.height).padding(.horizontal, look.inset)
    }
}

/// The ring of the keyboard. It runs along the shape of the button it belongs to.
struct FocusRing: View {
    let isApp: Bool
    @Environment(\.metrics) private var metrics

    var body: some View {
        let look = metrics.shape(isApp: isApp)
        RoundedRectangle(cornerRadius: look.corner, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2)
            .frame(height: look.height).padding(.horizontal, look.inset)
    }
}

/// The shade behind a line, a tile or a card in a popover. Chosen is what Return would open.
struct RowShade: View {
    var isChosen = false
    var isHovered = false
    /// Tiles and fields have a light shade at rest, too.
    var rest = 0.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.rowCorner, style: .continuous), isDark = scheme == .dark
        let chosen = BarStyle.shade(.open, isDark: isDark, onSolid: true).opacity, hover = BarStyle.shade(.hover, isDark: isDark, onSolid: true).opacity
        shape.fill(Color(white: isDark ? 1 : 0).opacity(isChosen ? chosen * 0.65 : isHovered ? max(hover, rest + 0.03) : rest))
            .overlay {
                if isChosen {
                    shape.fill(Color.accentColor.opacity(isDark ? 0.18 : 0.12))
                    shape.strokeBorder(contrast == .increased ? Color.primary : Color.accentColor.opacity(0.25), lineWidth: 1)
                }
            }
            .animation(.hover, value: isHovered).animation(.hover, value: isChosen)
    }
}
