import SwiftUI
import SidetrackCore

enum SidetrackTheme {
    // MARK: - Color roles
    // Built from the pure `SidetrackPalette` so the `WCAGContrast` tests in SidetrackCore guard the
    // exact values the app ships. Views use these roles, never raw colors.
    private static func rgb(_ c: RGBColor) -> Color {
        Color(red: c.red, green: c.green, blue: c.blue)
    }

    static let background    = rgb(SidetrackPalette.nearBlack)
    static let surface       = rgb(SidetrackPalette.panel)
    static let textPrimary   = Color(white: SidetrackPalette.textPrimaryWhite)
    static let textSecondary = Color(white: SidetrackPalette.textSecondaryWhite)
    static let accent        = rgb(SidetrackPalette.mint)
    static let routeLine     = rgb(SidetrackPalette.mint)
    static let destructive   = rgb(SidetrackPalette.pink)
    static let warning       = rgb(SidetrackPalette.amber)
    static let onAccent      = rgb(SidetrackPalette.inkOnMint)
    static let onDestructive = rgb(SidetrackPalette.inkOnPink)
    static let onWarning     = rgb(SidetrackPalette.inkOnAmber)
    static let border        = Color.white.opacity(SidetrackPalette.borderWhite)

    // MARK: - Rider identity palette (ROH-72)
    /// Index-aligned with `SidetrackPalette.riderHues`; `PeerPalette.assign` returns the index.
    static let riderPalette: [Color] = SidetrackPalette.riderHues.map { rgb($0) }
    static func riderColor(_ index: Int) -> Color {
        guard !riderPalette.isEmpty else { return accent }
        return riderPalette[wrapped(index)]
    }

    /// The monogram ink for a rider hue: whichever of a dark or light ink has more contrast on
    /// that hue, so the (colour-independent, CVD-safe) monogram stays legible on the dark hues
    /// too — a fixed dark ink drops below AA on navy/rust. Gated by `RiderPaletteTests`.
    static let riderInkDark = SidetrackPalette.inkOnMint          // near-black
    static let riderInkLight = RGBColor.white(1.0)           // pure white (needed to clear AA on rust)
    static func riderInk(_ index: Int) -> Color {
        guard !SidetrackPalette.riderHues.isEmpty else { return onAccent }
        let hue = SidetrackPalette.riderHues[wrapped(index)]
        return WCAGContrast.ratio(riderInkLight, hue) > WCAGContrast.ratio(riderInkDark, hue)
            ? rgb(riderInkLight) : rgb(riderInkDark)
    }

    private static func wrapped(_ index: Int) -> Int {
        let n = SidetrackPalette.riderHues.count
        return ((index % n) + n) % n
    }

    // MARK: - Contrast-aware resolvers
    // Scoped to high-value over-map / sunlight spots. Named apart from the constants above
    // so a call site can't silently fall back to the standard value by omitting the argument.
    static func secondaryText(_ contrast: ColorSchemeContrast) -> Color {
        Color(white: contrast == .increased
              ? SidetrackPalette.textSecondaryWhiteHighContrast
              : SidetrackPalette.textSecondaryWhite)
    }

    static func hairline(_ contrast: ColorSchemeContrast) -> Color {
        Color.white.opacity(contrast == .increased
                            ? SidetrackPalette.borderWhiteHighContrast
                            : SidetrackPalette.borderWhite)
    }

    /// Whether a floating cockpit surface should drop transparency and render solid.
    static func prefersOpaqueSurface(reduceTransparency: Bool, _ contrast: ColorSchemeContrast) -> Bool {
        reduceTransparency || contrast == .increased
    }

    /// The scrim fill for a non-material cockpit surface over the map: solid when transparency
    /// is reduced or contrast increased, otherwise a high-opacity surface that holds secondary
    /// text even over a bright sunlit map.
    static func mapScrim(reduceTransparency: Bool, _ contrast: ColorSchemeContrast) -> Color {
        prefersOpaqueSurface(reduceTransparency: reduceTransparency, contrast)
        ? surface
        : surface.opacity(SidetrackPalette.mapScrimOpacity)
    }

    // MARK: - Mapbox bridge
    /// `routeLine` as a UIColor so Mapbox `StyleColor(_:)` accepts it; built from the same
    /// mint token as `accent`, so the route line and the accent never drift apart.
    static let routeUIColor = UIColor(red: SidetrackPalette.mint.red,
                                      green: SidetrackPalette.mint.green,
                                      blue: SidetrackPalette.mint.blue, alpha: 1)

    /// The share card's route casing as a UIColor: near-black stroked under the mint route
    /// line so the route stays legible on light basemaps. Built from the same token as
    /// `background`, so the casing and the app background never drift apart.
    static let routeCasingUIColor = UIColor(red: SidetrackPalette.nearBlack.red,
                                            green: SidetrackPalette.nearBlack.green,
                                            blue: SidetrackPalette.nearBlack.blue, alpha: 1)

    // MARK: - Spacing scale (pt)
    enum Spacing {
        static let xs: CGFloat = 4, sm: CGFloat = 8, md: CGFloat = 12, lg: CGFloat = 16
        static let xl: CGFloat = 20, xxl: CGFloat = 24, xxxl: CGFloat = 32
    }

    // MARK: - Radius scale (pt)
    enum Radius {
        static let xs: CGFloat = 4, sm: CGFloat = 8, md: CGFloat = 12, lg: CGFloat = 16, xl: CGFloat = 20
    }

    // MARK: - Cockpit font faces
    /// The bundled Saira Condensed faces, addressed by exact PostScript name.
    /// These are three separate static files; their legacy name-table entries are
    /// inconsistent across faces, so `.custom(family).weight()` can't reliably
    /// select one. Naming the PostScript face directly is deterministic.
    enum CockpitFace {
        case medium, semibold, bold
        var postScriptName: String {
            switch self {
            case .medium: "SairaCondensed-Medium"
            case .semibold: "SairaCondensed-SemiBold"
            case .bold: "SairaCondensed-Bold"
            }
        }
    }

    // MARK: - Typography roles
    enum Typography {
        /// Brand numerals (chrome): SF Pro Rounded. Pass a @ScaledMetric size for Dynamic Type.
        static func metricBrand(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
            .system(size: size, weight: weight, design: .rounded)
        }
        static let unit = Font.system(.caption2, design: .rounded).weight(.bold)
        static func title(_ style: Font.TextStyle = .title2) -> Font {
            .system(style, design: .rounded).weight(.semibold)
        }
        /// Cockpit numerals (Saira Condensed). Scales with Dynamic Type via `relativeTo:`,
        /// so pass a plain base point size — NOT a `@ScaledMetric` value (that scales twice).
        static func metricCockpit(_ size: CGFloat,
                                  face: CockpitFace = .bold,
                                  relativeTo style: Font.TextStyle = .body) -> Font {
            .custom(face.postScriptName, size: size, relativeTo: style)
        }

        /// The large cockpit speed readout (Saira Condensed Bold). Scales with Dynamic
        /// Type via `relativeTo:`; pass a plain base point size, not a `@ScaledMetric` value.
        static func speedHero(_ size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
            .custom(CockpitFace.bold.postScriptName, size: size, relativeTo: style)
        }
    }
}

extension SidetrackTheme {
    /// The cased route stroke the Mapbox line surfaces share (summary, route preview, replay).
    /// Mapbox draws `lineBorderWidth` INSIDE `lineWidth`: 8 − 2×1.5 = 5 pt of visible mint.
    /// The share card's Core Graphics stroke (`ShareCardLayout`, SidetrackKit) expresses the same 5 pt
    /// core as an 8 pt casing under a 5 pt line; the two are not one constant because they are
    /// different drawing models. Keep `width − 2 × casingWidth == ShareCardLayout.routeStrokeWidth`.
    enum RouteStroke {
        static let width: Double = 8
        static let casingWidth: Double = 1.5
    }

    /// The replay band's hold strip. Brighter than a hairline on purpose: it is the band's
    /// headline signal for a 45–119 s stop, and it draws ABOVE the silhouette's 18% fill.
    /// PO eyeball owed on the simulator pass (spec D6).
    static let replayHoldStrip = Color.white.opacity(0.28)
}
