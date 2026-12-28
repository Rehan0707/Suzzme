import SwiftUI

/// One readable rhythm for native lists and forms, including secondary screens.
private struct SuzzmeNativeCollection: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .environment(\.defaultMinListRowHeight, SuzzmeTheme.Layout.touchTarget)
            .padding(.top, SuzzmeTheme.Spacing.extraLarge)
            .scrollContentBackground(.hidden)
            .tint(SuzzmeTheme.controlAccent)
            .frame(maxWidth: SuzzmeTheme.Layout.readingWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background { SuzzmePageBackground() }
        #else
        content
            .environment(\.defaultMinListRowHeight, SuzzmeTheme.Layout.rowMinimum)
            .scrollContentBackground(.hidden)
            .background { SuzzmePageBackground() }
        #endif
    }

}

struct SuzzmePage<Content: View>: View {
    var contentWidth = SuzzmeTheme.Layout.readingWidth
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.extraLarge) {
                content
            }
            .padding(.horizontal, SuzzmeTheme.Layout.compactInset)
            .padding(.top, SuzzmeTheme.Spacing.extraLarge)
            .padding(.bottom, SuzzmeTheme.Spacing.hero)
            .frame(maxWidth: contentWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background { SuzzmePageBackground() }
    }
}

extension View {
    func suzzmeSettingsForm() -> some View {
        formStyle(.grouped).modifier(SuzzmeNativeCollection())
    }

    /// Keep native list behavior while giving desktop content a readable measure.
    @ViewBuilder func suzzmeReadableList() -> some View {
        modifier(SuzzmeNativeCollection())
    }
}

#if os(macOS)
private struct WorkspaceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var suzzmeWorkspace: Bool {
        get { self[WorkspaceKey.self] }
        set { self[WorkspaceKey.self] = newValue }
    }
}

/// Opt in at the root of the main Mac destinations. Sources keeps its own canvas.
struct MacWorkspaceCanvas: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            SuzzmeTheme.backgroundSecondary
            if !opaque && contrast != .increased {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [.cyan.opacity(scheme == .dark ? 0.15 : 0.17),
                                        .blue.opacity(scheme == .dark ? 0.08 : 0.06),
                                        .cyan.opacity(0.04)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [.cyan.opacity(0.09), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 600)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif

private struct SuzzmePageBackground: View {
    #if os(macOS)
    @Environment(\.suzzmeWorkspace) private var workspace
    #endif

    var body: some View {
        #if os(macOS)
        if workspace { MacWorkspaceCanvas() }
        else { SuzzmeTheme.pageBackground }
        #else
        SuzzmeTheme.pageBackground
        #endif
    }
}
