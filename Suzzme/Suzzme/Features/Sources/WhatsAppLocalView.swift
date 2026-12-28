#if os(macOS)
import SwiftUI
import AppKit

struct WhatsAppLocalView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var confirmsDisconnect = false
    @State private var selection: Set<String> = []
    @State private var isSaving = false
    @State private var isLoadingChats = true
    @State private var saveFailed = false
    @State private var isRefreshingChats = false
    @State private var search = ""

    private let onDone: (() -> Void)?
    private let selectionLimit = 20

    init(onDone: (() -> Void)? = nil) {
        self.onDone = onDone
    }

    private var unavailableSelection: Set<String> {
        selection.subtracting(environment.whatsAppChats.map(\.id))
    }

    private var hasSelectionChanges: Bool {
        selection != environment.selectedWhatsAppChats || saveFailed
    }

    private var isBusy: Bool {
        isLoadingChats || isSaving || isRefreshingChats
    }

    var body: some View {
        GeometryReader { window in
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                header
                if isLoadingChats {
                    ProgressView("Loading WhatsApp chats…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if environment.whatsAppFolderConnected {
                    searchControls
                    chatList
                    footer
                } else {
                    ScrollView { folderSetup }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let onDone {
                        Button("Close", action: onDone)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .padding(.horizontal, SuzzmeTheme.Layout.compactInset)
            .padding(.top, SuzzmeTheme.Spacing.large)
            .padding(.bottom, SuzzmeTheme.Spacing.medium)
            .frame(maxWidth: SuzzmeTheme.Layout.readingWidth)
            .frame(width: window.size.width, height: window.size.height, alignment: .top)
        }
        .background(SuzzmeTheme.pageBackground)
        .navigationTitle("WhatsApp")
        .interactiveDismissDisabled(isSaving)
        .task {
            await environment.loadWhatsAppChats()
            selection = environment.selectedWhatsAppChats
            isLoadingChats = false
            await environment.inspectInformation()
        }
        .confirmationDialog("Disconnect WhatsApp and remove its local summaries?", isPresented: $confirmsDisconnect) {
            Button("Disconnect and remove summaries", role: .destructive) {
                updateFolder {
                    await environment.disconnectWhatsApp()
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
            Text(environment.whatsAppFolderConnected ? "Choose chats & groups" : "Connect WhatsApp")
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if environment.whatsAppFolderConnected {
                Text("WhatsApp · \(selection.count) selected · \(environment.whatsAppChats.count) chats available")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            } else {
                Text("Choose which chats Suzzme can use for your Daily Summary.")
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
        }
    }

    private var searchControls: some View {
        HStack(spacing: SuzzmeTheme.Spacing.xs) {
            SourceChatSearch(search: $search)
                .accessibilityIdentifier("suzzme-whatsapp-search")
            Button("Refresh Chats", systemImage: "arrow.clockwise", action: refreshChats)
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .help("Refresh WhatsApp chats")
                .disabled(isBusy || environment.isPreparingBriefing)
            Menu("Manage WhatsApp", systemImage: "ellipsis.circle") {
                Button("Change WhatsApp Folder", action: chooseFolder)
                Button("Open WhatsApp for Mac", action: openWhatsApp)
                Button("Open Full Disk Access Settings", action: openFullDiskAccess)
                Divider()
                Button("Disconnect WhatsApp…", role: .destructive) { confirmsDisconnect = true }
            }
            .labelStyle(.iconOnly)
            .help("Manage WhatsApp connection")
            .disabled(isBusy)
        }
    }

    @ViewBuilder private var chatList: some View {
        if let error = environment.whatsAppError, !saveFailed {
            errorMessage(error)
            if environment.whatsAppChats.isEmpty {
                Button("Reconnect WhatsApp Folder", action: chooseFolder)
                    .disabled(isBusy)
            }
        }
        SourceChatList(chats: environment.whatsAppChats.map {
            .init(id: $0.id, name: $0.name, isGroup: $0.isGroup, count: $0.messageCount, lastMessage: $0.lastMessage)
        }, query: search, selection: $selection, limit: selectionLimit)
        .disabled(isBusy)
        .accessibilityIdentifier("suzzme-whatsapp-chat-list")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
            if saveFailed, let error = environment.whatsAppError {
                errorMessage(error)
            }
            if environment.whatsAppError == nil, !unavailableSelection.isEmpty {
                Button("Remove unavailable chats (\(unavailableSelection.count))") {
                    selection.subtract(unavailableSelection)
                }
                .disabled(isBusy)
            }
            Divider()
            HStack(spacing: SuzzmeTheme.Spacing.xs) {
                Text("\(selection.count) of \(selectionLimit) selected")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                    .accessibilityIdentifier("suzzme-whatsapp-selection-status")
                if isRefreshingChats {
                    ProgressView().controlSize(.small).accessibilityLabel("Refreshing WhatsApp chats")
                }
                Spacer()
                if let onDone {
                    Button("Cancel", action: onDone)
                        .keyboardShortcut(.cancelAction)
                        .disabled(isBusy)
                }
                Button(isSaving ? "Saving…" : onDone == nil ? "Save Selected Chats" : "Done") {
                    if hasSelectionChanges { saveSelection() }
                    else { onDone?() }
                }
                .buttonStyle(SourceChatDoneStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(isBusy || (onDone == nil && !hasSelectionChanges) || (hasSelectionChanges && !unavailableSelection.isEmpty))
                .accessibilityIdentifier("suzzme-whatsapp-done")
            }
        }
    }

    private var folderSetup: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            Text("Choose WhatsApp’s shared folder on this Mac. After WhatsApp syncs, refresh to find recent chats.")
                .font(.subheadline)
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = environment.whatsAppError { errorMessage(error) }
            Button("Connect WhatsApp Folder", action: chooseFolder)
                .buttonStyle(.borderedProminent)
                .suzzmeProminentContrast()
                .disabled(isBusy)
            Button("Open WhatsApp for Mac", action: openWhatsApp)
            Button("Open Full Disk Access Settings", action: openFullDiskAccess)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorMessage(_ error: String) -> some View {
        Label(error, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(SuzzmeTheme.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func refreshChats() {
        isRefreshingChats = true
        Task {
            defer { isRefreshingChats = false }
            await environment.loadWhatsAppChats()
            if environment.whatsAppError == nil, !environment.selectedWhatsAppChats.isEmpty {
                await environment.prepareProactiveBriefing(showActivity: true, refreshSources: [.whatsapp])
            }
        }
    }

    private func saveSelection() {
        isSaving = true
        let savedSelection = selection
        Task {
            let saved = await environment.setWhatsAppChats(savedSelection)
            saveFailed = !saved
            isSaving = false
            guard saved else { return }
            onDone?()
            await environment.prepareProactiveBriefing(showActivity: !savedSelection.isEmpty, refreshSources: [.whatsapp])
        }
    }

    private func updateFolder(_ operation: @escaping @MainActor () async -> Void) {
        isRefreshingChats = true
        Task {
            defer { isRefreshingChats = false }
            await operation()
            selection = environment.selectedWhatsAppChats
            saveFailed = false
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared", isDirectory: true)
        panel.message = "Choose WhatsApp’s shared folder to select the chats Suzzme can read."
        panel.prompt = "Connect folder"
        panel.begin { response in
            guard response == .OK, let folder = panel.url else { return }
            Task { @MainActor in
                updateFolder { await environment.connectWhatsApp(folder: folder) }
            }
        }
    }

    private func openWhatsApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else {
            NSWorkspace.shared.open(URL(string: "https://www.whatsapp.com/download")!)
        }
    }

    private func openFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct SourceChatSearch: View {
    @Binding var search: String
    var body: some View {
        HStack(spacing: SuzzmeTheme.Spacing.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(SuzzmeTheme.textSecondary)
            TextField("Search chats", text: $search).textFieldStyle(.plain)
            if !search.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
            }
        }
        .padding(.horizontal, SuzzmeTheme.Spacing.small)
        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
        .background(SuzzmeTheme.controlFill, in: RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control))
    }
}

struct SourceChatList: View {
    struct Chat: Identifiable {
        let id: String
        let name: String
        let isGroup: Bool
        let count: Int
        let lastMessage: Date
    }
    let chats: [Chat]
    let query: String
    @Binding var selection: Set<String>
    var limit: Int = .max
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = chats.filter { term.isEmpty || $0.name.localizedStandardContains(term) }
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
            HStack(spacing: SuzzmeTheme.Spacing.xs) {
                selectButton("DM", chats: visible.filter { !$0.isGroup })
                selectButton("group", chats: visible.filter(\.isGroup))
                Button("Clear") { selection.removeAll() }.disabled(selection.isEmpty)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            Divider()
            ScrollView {
                LazyVStack(spacing: SuzzmeTheme.Spacing.xxs) {
                    if visible.isEmpty {
                        Text(chats.isEmpty ? "No recent conversations found." : "No matching conversations.")
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                            .padding(.vertical, SuzzmeTheme.Spacing.large)
                    }
                    ForEach(visible) { chat in
                        row(chat, selected: selection.contains(chat.id))
                    }
                }
                .padding(.vertical, SuzzmeTheme.Spacing.xxs)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func selectButton(_ kind: String, chats: [Chat]) -> some View {
        let remaining = max(0, limit - selection.count)
        let available = chats.map(\.id).filter { !selection.contains($0) }
        let title = available.count > remaining && remaining > 0
            ? (remaining == 1 ? "First \(kind)" : "First \(remaining) \(kind)s")
            : "All \(kind)s"
        return Button(title) {
            selection.formUnion(available.prefix(remaining))
        }
        .disabled(available.isEmpty || remaining == 0)
    }

    private func row(_ chat: Chat, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control, style: .continuous)
        return Button {
            if selected { selection.remove(chat.id) }
            else if selection.count < limit { selection.insert(chat.id) }
        } label: {
            HStack(spacing: SuzzmeTheme.Spacing.small) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? SuzzmeTheme.controlAccent : SuzzmeTheme.textSecondary)
                Image(systemName: chat.isGroup ? "person.3.fill" : "person.fill")
                    .frame(width: SuzzmeTheme.Layout.symbolColumn)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text("\(chat.isGroup ? "Group" : "DM") · \(chat.count) \(chat.count == 1 ? "message" : "messages") · \(chat.lastMessage.formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            .padding(.horizontal, SuzzmeTheme.Spacing.small)
            .padding(.vertical, SuzzmeTheme.Spacing.xs)
            .frame(maxWidth: .infinity, minHeight: SuzzmeTheme.Layout.touchTarget, alignment: .leading)
            .background(selected ? SuzzmeTheme.controlAccent.opacity(0.12) : SuzzmeTheme.textPrimary.opacity(0.03), in: shape)
            .overlay(shape.strokeBorder(selected ? SuzzmeTheme.controlAccent.opacity(0.65) :
                (contrast == .increased ? SuzzmeTheme.textSecondary : SuzzmeTheme.separator)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!selected && selection.count >= limit)
        .accessibilityLabel(chat.name)
        .accessibilityValue("\(chat.isGroup ? "Group" : "Direct message"), \(chat.count) messages")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SourceChatDoneStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(SuzzmeTheme.backgroundPrimary)
            .padding(.horizontal, SuzzmeTheme.Spacing.medium)
            .frame(minWidth: 132, minHeight: SuzzmeTheme.Layout.touchTarget)
            .background(SuzzmeTheme.textPrimary, in: RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}
#endif
