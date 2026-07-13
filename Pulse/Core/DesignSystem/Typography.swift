import SwiftUI
import UIKit

/// Font resolution + concrete text styles for the Pulse design system.
/// Use `Text(...).pulseStyle(.heroNumeral)` etc.; never call `.font(.system(...))`
/// directly in feature code.
enum PulseFont {
    /// Where the hero numeral font resolves to.
    enum HeroFace: Equatable {
        case custom(String)     // a registered PostScript name (Oswald)
        case systemCondensed    // condensed system fallback (AC4)
    }

    static let bodyFontName = "HankenGrotesk-Bold"
    private static let oswaldBold = "Oswald-Bold"

    /// Pure resolver, injectable for tests. AC4: if Oswald is missing, fall back
    /// to a condensed system face so the condensed look is preserved.
    static func resolvedHeroFontName(
        isRegistered: (String) -> Bool = PulseFont.isFontRegistered
    ) -> HeroFace {
        isRegistered(oswaldBold) ? .custom(oswaldBold) : .systemCondensed
    }

    static func isFontRegistered(_ postScriptName: String) -> Bool {
        UIFont(name: postScriptName, size: 12) != nil
    }

    /// Build the hero numeral SwiftUI Font at a fixed poster size (no Dynamic
    /// Type scaling per product decision — `fixedSize: true`).
    static func hero(size: CGFloat) -> Font {
        switch resolvedHeroFontName() {
        case .custom(let name):
            return .custom(name, fixedSize: size)
        case .systemCondensed:
            return .system(size: size, weight: .bold).width(.condensed)
        }
    }

    static func oswald(_ name: String, size: CGFloat) -> Font {
        isFontRegistered(name)
            ? .custom(name, fixedSize: size)
            : .system(size: size, weight: .bold).width(.condensed)
    }

    static func hanken(_ name: String, size: CGFloat) -> Font {
        isFontRegistered(name) ? .custom(name, size: size) : .system(size: size, weight: .bold)
    }

    static func mono(_ name: String, size: CGFloat) -> Font {
        isFontRegistered(name) ? .custom(name, size: size) : .system(size: size, design: .monospaced)
    }
}

/// The concrete named styles from the spec (BAK-215 extended the scale so
/// feature code never needs `.font(.system(...))`).
enum PulseTextStyle {
    // Titles — Hanken Grotesk 800, tracking -.025em.
    case h1            // 30pt — tab-root / stack-screen titles
    case h2            // 28pt — detail titles, hero-card names, builder name fields
    case h3            // 24pt — sheet / wizard step titles

    // Text — Hanken Grotesk.
    case sectionTitle     // Hanken 700, 18pt — section headers, empty-state titles
    case rowTitle         // Hanken 700, 16pt — list/picker row names, prominent values
    case rowName          // Hanken 700, 14pt, tracking -.005em
    case body             // Hanken 400, 15pt — sentences, empty/error copy
    case bodyEmphasis     // Hanken 600, 15pt
    case sub              // Hanken 400, 14pt — secondary copy
    case caption          // Hanken 400, 13pt — row sublines
    case captionEmphasis  // Hanken 600, 13pt — chips, small buttons
    case footnote         // Hanken 400, 12pt
    case footnoteEmphasis // Hanken 600, 12pt
    case micro            // Hanken 600, 11pt — smallest text
    case microEmphasis    // Hanken 800, 11pt — tiny badges / unit suffixes

    // Mono labels — Geist Mono (uppercase transforms only where noted).
    case eyebrow           // Mono 500, 10pt, uppercase, tracking .16em
    case rowSub            // Mono 500, 10pt, uppercase, tracking .1em
    case monoBadge         // Mono 600, 9pt, tracking 1 — PR/NEW pills, index badges
    case monoLabel         // Mono 500, 11pt — timers' captions, schedule/detail labels
    case monoLabelEmphasis // Mono 600, 11pt — emphasized mono labels
    case monoBody          // Mono 500, 12pt — mono body lines, sheet eyebrow rows
    case monoChip          // Mono 600, 12pt — tag/filter chips, letter badges
    case monoValue         // Mono 600, 14pt — compact numeric read-outs
    case monoValueLG       // Mono 600, 15pt — larger numeric read-outs
    case monoNumeral       // Mono 600, 20pt — numeric inputs / steppers

    // Numerals — Oswald 700 (fixed size, no Dynamic Type, like heroNumeral).
    case numeralMD     // 24pt — grid-card stat values
    case statNumeral   // 26pt, tracking -.01em
    case numeralLG     // 32pt — stat-box values
    case numeralXL     // 64pt — hero stats, rest countdown
    case heroNumeral   // 116pt, lineHeight .82

    // SF Symbol sizing — the one legitimate `.system` use (symbols are system
    // glyphs); lives here so feature code stays free of `.font(.system(...))`.
    case iconSmall     // 12pt semibold — chevrons
    case iconMedium    // 16pt bold — row/tile glyphs, "+" buttons
    case iconLarge     // 22pt regular — stepper circle buttons
}

private struct PulseTextModifier: ViewModifier {
    let style: PulseTextStyle

    func body(content: Content) -> some View {
        switch style {
        case .h1:
            content.font(PulseFont.hanken("HankenGrotesk-ExtraBold", size: 30))
                .tracking(-0.025 * 30)
        case .h2:
            content.font(PulseFont.hanken("HankenGrotesk-ExtraBold", size: 28))
                .tracking(-0.025 * 28)
        case .h3:
            content.font(PulseFont.hanken("HankenGrotesk-ExtraBold", size: 24))
                .tracking(-0.025 * 24)
        case .sectionTitle:
            content.font(PulseFont.hanken("HankenGrotesk-Bold", size: 18))
        case .rowTitle:
            content.font(PulseFont.hanken("HankenGrotesk-Bold", size: 16))
        case .rowName:
            content.font(PulseFont.hanken("HankenGrotesk-Bold", size: 14))
                .tracking(-0.005 * 14)
        case .body:
            content.font(PulseFont.hanken("HankenGrotesk-Regular", size: 15))
        case .bodyEmphasis:
            content.font(PulseFont.hanken("HankenGrotesk-SemiBold", size: 15))
        case .sub:
            content.font(PulseFont.hanken("HankenGrotesk-Regular", size: 14))
        case .caption:
            content.font(PulseFont.hanken("HankenGrotesk-Regular", size: 13))
        case .captionEmphasis:
            content.font(PulseFont.hanken("HankenGrotesk-SemiBold", size: 13))
        case .footnote:
            content.font(PulseFont.hanken("HankenGrotesk-Regular", size: 12))
        case .footnoteEmphasis:
            content.font(PulseFont.hanken("HankenGrotesk-SemiBold", size: 12))
        case .micro:
            content.font(PulseFont.hanken("HankenGrotesk-SemiBold", size: 11))
        case .microEmphasis:
            content.font(PulseFont.hanken("HankenGrotesk-ExtraBold", size: 11))
        case .eyebrow:
            content.font(PulseFont.mono("GeistMono-Medium", size: 10))
                .tracking(0.16 * 10).textCase(.uppercase)
        case .rowSub:
            content.font(PulseFont.mono("GeistMono-Medium", size: 10))
                .tracking(0.10 * 10).textCase(.uppercase)
        case .monoBadge:
            content.font(PulseFont.mono("GeistMono-SemiBold", size: 9))
                .tracking(1)
        case .monoLabel:
            content.font(PulseFont.mono("GeistMono-Medium", size: 11))
        case .monoLabelEmphasis:
            content.font(PulseFont.mono("GeistMono-SemiBold", size: 11))
        case .monoBody:
            content.font(PulseFont.mono("GeistMono-Medium", size: 12))
        case .monoChip:
            content.font(PulseFont.mono("GeistMono-SemiBold", size: 12))
        case .monoValue:
            content.font(PulseFont.mono("GeistMono-SemiBold", size: 14))
        case .monoValueLG:
            content.font(PulseFont.mono("GeistMono-SemiBold", size: 15))
        case .monoNumeral:
            content.font(PulseFont.mono("GeistMono-SemiBold", size: 20))
        case .numeralMD:
            content.font(PulseFont.oswald("Oswald-Bold", size: 24))
        case .statNumeral:
            content.font(PulseFont.oswald("Oswald-Bold", size: 26))
                .tracking(-0.01 * 26)
        case .numeralLG:
            content.font(PulseFont.oswald("Oswald-Bold", size: 32))
        case .numeralXL:
            content.font(PulseFont.oswald("Oswald-Bold", size: 64))
        case .heroNumeral:
            content.font(PulseFont.hero(size: 116))
        case .iconSmall:
            content.font(.system(size: 12, weight: .semibold))
        case .iconMedium:
            content.font(.system(size: 16, weight: .bold))
        case .iconLarge:
            content.font(.system(size: 22))
        }
    }
}

extension View {
    /// Apply a named Pulse text style. Color is the caller's responsibility
    /// (use Theme tokens — e.g. `.foregroundStyle(theme.inkSoft)` for eyebrows).
    func pulseStyle(_ style: PulseTextStyle) -> some View {
        modifier(PulseTextModifier(style: style))
    }
}

#Preview("Typography") {
    let theme = Theme()
    return VStack(alignment: .leading, spacing: 16) {
        Text("Hey, Alex.").pulseStyle(.h1).foregroundStyle(theme.ink)
        Text("WED · MAY 28").pulseStyle(.eyebrow).foregroundStyle(theme.inkSoft)
        Text("Incline DB Press").pulseStyle(.rowName).foregroundStyle(theme.ink)
        Text("3 SETS · 12 REPS").pulseStyle(.rowSub).foregroundStyle(theme.inkSoft)
        Text("1240").pulseStyle(.statNumeral).foregroundStyle(theme.accent)
        Text("7").pulseStyle(.heroNumeral).foregroundStyle(theme.accent)
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(theme.bg)
    .environment(theme)
}
