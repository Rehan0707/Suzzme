#if os(macOS)
import SwiftUI

struct MacPageSwitcher: View {
    let selection: AppDestination
    let choose: (AppDestination) -> Void
    @State private var pointed: AppDestination?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Namespace private var highlight

    private let pages: [AppDestination] = [.home, .today, .briefing, .memory, .sources, .history, .settings]
    private var active: AppDestination { pointed ?? selection }
    private var shape: RoundedRectangle { .init(cornerRadius: SuzzmeTheme.Radius.largeSurface, style: .continuous) }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(pages) { page in
                Button { choose(page) } label: {
                    HStack(spacing: SuzzmeTheme.Spacing.small) {
                        Image(systemName: page.symbol).frame(width: SuzzmeTheme.Layout.symbolColumn)
                        Text(page.title).fontWeight(.medium)
                        Spacer()
                        if page == selection {
                            Image(systemName: "checkmark").fontWeight(.semibold)
                        }
                    }
                    .font(.title3)
                    .padding(.horizontal, SuzzmeTheme.Spacing.small)
                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    .foregroundStyle(Color.primary.opacity(page == active || contrast == .increased ? 1 : 0.74))
                    .background {
                        let row = RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control, style: .continuous)
                        if selection == page { row.fill(SuzzmeTheme.controlFill) }
                        if active == page {
                            row.fill(scheme == .dark ? Color.white.opacity(0.16) : Color.white)
                                .overlay { if contrast == .increased { row.strokeBorder(Color.primary) } }
                                .matchedGeometryEffect(id: "highlight", in: highlight)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .onHover { inside in if inside { pointed = page } }
                .accessibilityIdentifier("suzzme-switch-\(page.rawValue)")
                .accessibilityAddTraits(page == selection ? .isSelected : [])
            }
        }
        .onHover { inside in if !inside { pointed = nil } }
        .animation(SuzzmeTheme.Motion.feedback(reduceMotion: reduceMotion), value: active)
        .padding(SuzzmeTheme.Spacing.xs)
        .frame(width: SuzzmeTheme.Layout.secondaryColumnMinimum)
        .background {
            if opaque || contrast == .increased {
                shape.fill(SuzzmeTheme.backgroundSecondary)
            } else {
                shape.fill(.regularMaterial)
                shape.fill(Color.cyan.opacity(scheme == .dark ? 0.07 : 0.06))
            }
        }
        .overlay { shape.strokeBorder(contrast == .increased ? Color.primary : Color.white.opacity(0.24)) }
        .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.16), radius: 22, y: 10)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.return) { choose(active); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Switch page")
        .accessibilityAddTraits(.isModal)
    }

    private func move(_ delta: Int) {
        let index = pages.firstIndex(of: active) ?? 0
        pointed = pages[(index + delta + pages.count) % pages.count]
    }
}
#endif
