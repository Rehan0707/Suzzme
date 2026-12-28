import SwiftUI

/// Frosted glass for focus surfaces, with an opaque, high-contrast fallback.
struct SuzzmeGlassControlSurface: ViewModifier {
    let cornerRadius: CGFloat
    var tint: Color? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(SuzzmeTheme.backgroundSecondary, in: shape)
                .overlay {
                    shape.strokeBorder(
                        contrast == .increased ? SuzzmeTheme.textSecondary : SuzzmeTheme.separator,
                        lineWidth: 1
                    )
                }
        } else {
            content
                .background {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(SuzzmeTheme.backgroundSecondary.opacity(colorScheme == .dark ? 0.76 : 0.55))
                    shape.fill((tint ?? .clear).opacity(0.5))
                }
                .overlay {
                    shape.strokeBorder(SuzzmeTheme.separator, lineWidth: SuzzmeTheme.hairline)
                        .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    func suzzmeGlassControlSurface(cornerRadius: CGFloat = SuzzmeTheme.Radius.largeSurface,
                                   tint: Color? = nil) -> some View {
        modifier(SuzzmeGlassControlSurface(cornerRadius: cornerRadius, tint: tint))
    }

    /// Opaque content-layer surface. Liquid Glass is reserved for controls and
    /// navigation; cards and information stay on a quiet, readable plane.
    func suzzmeContentSurface(cornerRadius: CGFloat = SuzzmeTheme.Radius.card,
                              tint: Color? = nil) -> some View {
        modifier(SuzzmeContentSurface(cornerRadius: cornerRadius, tint: tint))
    }
}

private struct SuzzmeContentSurface: ViewModifier {
    let cornerRadius: CGFloat
    var tint: Color? = nil

    @Environment(\.colorSchemeContrast) private var contrast

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .background(SuzzmeTheme.backgroundSecondary, in: shape)
            .overlay {
                if let tint {
                    shape.fill(tint.opacity(0.06)).allowsHitTesting(false)
                }
            }
            .overlay {
                shape.strokeBorder(
                    contrast == .increased ? SuzzmeTheme.textSecondary : SuzzmeTheme.separator,
                    lineWidth: contrast == .increased ? 2 : SuzzmeTheme.hairline
                )
            }
    }
}

/// Edge lighting for assistant and welcome surfaces. The light responds to an
/// interaction phase, so there is no continuously running background animation.
struct SuzzmePresenceBackdrop: View {
    var active = false
    var animation: SuzzmePresenceAnimation = .gentle
    var palette: SuzzmeMascotColor? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        SuzzmeTheme.pageBackground
            .overlay {
                if !reduceTransparency && contrast != .increased {
                    GeometryReader { geometry in
                        let radius = min(geometry.size.width * 0.72, 540)
                        ZStack {
                            RadialGradient(
                                colors: [(palette?.secondaryAccent ?? SuzzmeTheme.intelligenceSecondary).opacity(colorScheme == .dark ? 0.27 : 0.15), .clear],
                                center: UnitPoint(x: 0.24, y: 0),
                                startRadius: 0, endRadius: radius
                            )
                            RadialGradient(
                                colors: [(palette?.accent ?? SuzzmeTheme.intelligencePrimary).opacity(colorScheme == .dark ? 0.22 : 0.12), .clear],
                                center: UnitPoint(x: 0.76, y: 0.04),
                                startRadius: 0, endRadius: radius * 0.75
                            )
                        }
                        .opacity(active ? 1 : 0.64)
                        .animation(animation == .minimal ? nil : SuzzmeTheme.Motion.transition(reduceMotion: reduceMotion),
                                   value: active)
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
