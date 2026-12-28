#if os(macOS)
import SwiftUI

struct MacRootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @State private var showsAssistant = false
    @State private var columns: NavigationSplitViewVisibility = .detailOnly
    @State private var sourceColumns: NavigationSplitViewVisibility = .all
    @State private var switching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView(columnVisibility: router.selection == .sources ? $sourceColumns : $columns) {
            ScrollView {
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.large) {
                    HStack(spacing: SuzzmeTheme.Spacing.small) {
                        SuzzmeFace(color: SuzzmeTheme.textPrimary, lineWidth: 2.8)
                            .frame(width: SuzzmeTheme.Spacing.extraLarge, height: SuzzmeTheme.Spacing.extraLarge)
                        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                            Text("Suzzme").font(.headline)
                            Text("Your personal companion")
                                .font(.caption)
                                .foregroundStyle(SuzzmeTheme.textSecondary)
                        }
                    }
                    .padding(.vertical, SuzzmeTheme.Spacing.xs)
                    .padding(.horizontal, SuzzmeTheme.Spacing.small)
                    .accessibilityElement(children: .combine)

                    sidebarSection("Your day") {
                        row(.home)
                        row(.today)
                        row(.briefing)
                    }
                    sidebarSection("Your information") {
                        row(.memory)
                        row(.sources)
                        row(.history)
                    }
                    row(.settings)
                }
                .padding(.horizontal, SuzzmeTheme.Spacing.xs)
                .padding(.top, SuzzmeTheme.Spacing.hero)
                .padding(.bottom, SuzzmeTheme.Spacing.medium)
            }
            .background(SuzzmeTheme.sidebar)
            .navigationTitle("Suzzme")
            .navigationSplitViewColumnWidth(min: SuzzmeTheme.Layout.sidebarMin, ideal: SuzzmeTheme.Layout.sidebarIdeal, max: SuzzmeTheme.Layout.sidebarMax)
        } detail: {
            MacRootDetail(selection: router.selection, showsAssistant: $showsAssistant, switching: $switching)
                .overlay {
                    if switching {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { switching = false }
                            .accessibilityHidden(true)
                    }
                }
                .environment(\.suzzmeWorkspace, router.selection != .sources)
                .overlay(alignment: .top) {
                    if switching && router.selection != .sources {
                        MacPageSwitcher(selection: router.selection) { page in
                            switching = false
                            if page != router.selection { router.selection = page }
                        }
                        .padding(.top, SuzzmeTheme.Spacing.xs)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .top).combined(with: .opacity))
                    }
                }
                .animation(SuzzmeTheme.Motion.feedback(reduceMotion: reduceMotion), value: switching)
        }
        // The split view owns pushed view-based links. Rebuilding only the
        // detail leaves its previous page visible under the new sidebar item.
        .id(router.selection)
        .navigationSplitViewStyle(.balanced)
        .tint(SuzzmeTheme.controlAccent)
        .frame(minWidth: SuzzmeTheme.Layout.windowMinWidth, minHeight: SuzzmeTheme.Layout.windowMinHeight)
        .background(SuzzmeTheme.pageBackground)
        .onChange(of: router.selection) { switching = false }
        .onChange(of: showsAssistant) { switching = false }
        .background {
            MacWorkspaceEscapeBridge {
                if switching { switching = false; return true }
                guard !showsAssistant, let owner = environment.currentInteractionID else { return false }
                Task { await environment.dismissInteraction(owner) }
                return true
            }
        }
        .focusedSceneValue(\.assistantPresentation, $showsAssistant)
        .sheet(isPresented: $showsAssistant) {
            AskSuzzmeView(focusInput: true)
                .frame(minWidth: 440, idealWidth: SuzzmeTheme.Layout.readingWidth, minHeight: 560)
        }
    }

    private func row(_ destination: AppDestination) -> some View {
        MacGlassSidebarRow(
            title: destination.title,
            symbol: destination.symbol,
            isSelected: router.selection == destination,
            identifier: "suzzme-navigation-\(destination.rawValue)"
        ) { router.selection = destination }
    }

    private func sidebarSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
            Text(title)
                .font(SuzzmeTheme.Typography.metadata)
                .tracking(SuzzmeTheme.Typography.metadataTracking)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .padding(.horizontal, SuzzmeTheme.Spacing.small)
                .padding(.bottom, SuzzmeTheme.Spacing.xxs)
            content()
        }
    }
}

private struct MacRootDetail: View {
    let selection: AppDestination
    @Binding var showsAssistant: Bool
    @Binding var switching: Bool

    var body: some View {
        Group {
            if selection == .settings {
                // Separate stacks discard a pushed Settings page when the
                // sidebar switches to another destination.
                NavigationStack {
                    SettingsView(usesDesktopSidebar: false)
                        .modifier(MacAskToolbar(selection: selection, showsAssistant: $showsAssistant, switching: $switching))
                }
            } else {
                NavigationStack {
                    DestinationView(destination: selection)
                        .modifier(MacAskToolbar(selection: selection, showsAssistant: $showsAssistant, switching: $switching))
                }
            }
        }
        .tint(SuzzmeTheme.controlAccent)
    }
}

private struct MacAskToolbar: ViewModifier {
    let selection: AppDestination
    @Binding var showsAssistant: Bool
    @Binding var switching: Bool
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder func body(content: Content) -> some View {
        if selection == .sources {
            content.toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showsAssistant = true } label: { Label("Ask Suzzme", systemImage: "text.bubble") }
                        .labelStyle(.titleAndIcon)
                        .help("Ask Suzzme (⌘K)")
                        .accessibilityIdentifier("suzzme-ask-open")
                }
            }
        } else {
            workspace(content)
                .toolbarBackground(.hidden, for: .windowToolbar)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Button { switching.toggle() } label: {
                            HStack(spacing: SuzzmeTheme.Spacing.xs) {
                                Text(selection.title).font(.headline)
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .rotationEffect(.degrees(switching ? 180 : 0))
                                    .animation(SuzzmeTheme.Motion.feedback(reduceMotion: reduceMotion), value: switching)
                            }
                            .padding(.horizontal, SuzzmeTheme.Spacing.small)
                            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("p", modifiers: [.command, .shift])
                        .accessibilityLabel("Switch page")
                        .accessibilityValue(selection.title)
                        .accessibilityIdentifier("suzzme-page-switcher")
                        .help("Switch page (⇧⌘P)")
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { showsAssistant = true } label: { Label("Ask Suzzme", systemImage: "text.bubble") }
                            .labelStyle(.iconOnly)
                            .help("Ask Suzzme (⌘K)")
                            .accessibilityIdentifier("suzzme-ask-open")
                        if selection != .settings {
                            Button { router.selection = .settings } label: { Label("Settings", systemImage: "gearshape") }
                                .labelStyle(.iconOnly)
                                .help("Settings")
                        }
                    }
                }
        }
    }

    @ViewBuilder private func workspace(_ content: Content) -> some View {
        if #available(macOS 15, *) { content.toolbar(removing: .title) }
        else { content.navigationTitle("") }
    }
}

/// Graphite sidebar rows share hover, press, and selection feedback.
struct MacGlassSidebarRow: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: SuzzmeTheme.Spacing.small) {
                Image(systemName: symbol)
                    .frame(width: SuzzmeTheme.Layout.symbolColumn)
                    .foregroundStyle(isSelected ? SuzzmeTheme.textPrimary : SuzzmeTheme.textSecondary)
                Text(title)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(SuzzmeTheme.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SuzzmeTheme.Spacing.small)
            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control, style: .continuous)
                        .fill(SuzzmeTheme.controlFill)
                        .overlay {
                            RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control)
                                .strokeBorder(contrast == .increased ? SuzzmeTheme.textSecondary : SuzzmeTheme.separator,
                                              lineWidth: SuzzmeTheme.hairline)
                        }
                } else if isHovered {
                    RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control, style: .continuous)
                        .fill(SuzzmeTheme.controlFill)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
        .listRowBackground(Color.clear)
        .animation(SuzzmeTheme.Motion.feedback(reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
#endif
