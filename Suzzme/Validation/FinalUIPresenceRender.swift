import AppKit
import SwiftUI
@main @MainActor struct FinalUIPresenceRender {
    static func main() throws {
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        if CommandLine.arguments.count > 2,
           let color = SuzzmeMascotColor(rawValue: CommandLine.arguments[2]) {
            SuzzmeMascotAppearance.shared.select(color)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for held in [false, true] {
            let size = MacAssistantSurfaceMetrics.size(state: .listening, signal: .none,
                notchWidth: 180, notchHeight: 32)
            let content = MacAssistantNotchSurface(state: .listening, theme: .suzzmePurple,
                animation: .minimal, signal: .none, hasNotch: true, notchWidth: 180,
                notchHeight: 32, audioLevel: 0.45, transcript: held ? "What should I prepare for tomorrow?" : "Summarize the important updates from my groups.", isPushToTalk: held,
                onCancel: {}, onInvoke: {})
                .frame(width: size.width, height: size.height)
                .padding(32).background(Color(white: 0.12))
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            if let image = renderer.nsImage, let data = image.tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) {
                try png.write(to: directory.appendingPathComponent("Voice-\(held ? "Hold" : "Tap").png"))
            }
        }
        let focus = MacFocusActivity(title: "Prepare the project review",
            targetTasks: ["Review the proposal", "Write down the next step"],
            startDate: .now.addingTimeInterval(-600), endDate: .now.addingTimeInterval(900))
        for attached in [true, false] {
            for expanded in [true, false] {
                for paused in [true, false] {
                    let activity = paused ? focus.paused() : focus
                    let size = MacAssistantSurfaceMetrics.size(state: .idle, signal: .none,
                        notchWidth: 180, notchHeight: attached ? 32 : 0,
                        focusActivity: activity, isHovered: expanded)
                    let content = MacAssistantNotchSurface(state: .idle, theme: .suzzmePurple,
                        animation: .minimal, signal: .none, hasNotch: attached,
                        notchWidth: 180, notchHeight: attached ? 32 : 0, isHovered: expanded,
                        focusActivity: activity, onFocusExtend: {}, onFocusStop: {},
                        onOpenFocusPlan: {}, onFocusTogglePause: {}, onCancel: {}, onInvoke: {})
                        .frame(width: size.width, height: size.height)
                        .padding(32).background(Color(white: 0.12))
                    let renderer = ImageRenderer(content: content)
                    renderer.scale = 2
                    if let image = renderer.nsImage, let data = image.tiffRepresentation,
                       let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) {
                        try png.write(to: directory.appendingPathComponent("Focus-\(attached ? "Notch" : "Fallback")-\(expanded ? "Expanded" : "Compact")-\(paused ? "Paused" : "Active").png"))
                    }
                }
            }
        }
        for state in SuzzmeAssistantState.allCases {
            for mode in ["Light", "Dark", "LargeType"] {
                let dark = mode != "Light"
                let review: SuzzmePresenceReview? = state == .awaitingConfirmation ? .init(id: UUID(), title: "Delete ‘Submit project report’ from Reminders?", confirmationLabel: "Delete Reminder", isDestructive: true) : nil
                let response: String? = switch state {
                case .speaking, .success: "Your next class is at 10:30.\n\nBring your design notes. You have two unfinished reminders to leave room for afterward."
                case .error: "I couldn’t access Reminders. You can review access in Sources and try again."
                default: nil
                }
                let size = MacAssistantSurfaceMetrics.size(state: state, signal: .none, notchWidth: 180, review: review, response: response, notchHeight: 32, contextLabels: state == .gatheringContext ? ["Xcode", "Screen"] : [])
                let content = VStack(spacing: 0) {
                    Text("Development simulation · physical alignment pending").font(.caption).foregroundStyle(.secondary).padding(.bottom, 24)
                    ZStack(alignment: .top) {
                        UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8)
                            .fill(.black)
                            .frame(width: 180, height: 32)
                        MacAssistantNotchSurface(state: state, theme: .suzzmePurple, animation: .minimal, signal: .none, hasNotch: true, notchWidth: 180, notchHeight: 32, review: review, response: response, audioLevel: state == .listening ? 0.55 : 0, contextLabels: state == .gatheringContext ? ["Xcode", "Screen"] : [], onConfirmation: { _ in }, onCancel: {}, onInvoke: {})
                            .frame(width: size.width, height: size.height)
                    }
                    .frame(height: size.height, alignment: .top)
                    Spacer()
                }.padding(.top, 28).frame(width: 540, height: 600).background(dark ? Color(white: 0.12) : Color.white).environment(\.colorScheme, dark ? .dark : .light).dynamicTypeSize(mode == "LargeType" ? .accessibility5 : .large)
                let renderer = ImageRenderer(content: content)
                renderer.scale = 2
                if let image = renderer.nsImage, let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) {
                    try png.write(to: directory.appendingPathComponent("\(mode)-\(state.rawValue).png"))
                }
            }
        }
        for mode in ["Light", "Dark"] {
            let size = MacAssistantSurfaceMetrics.size(state: .idle, signal: .none,
                notchWidth: 180, review: nil, response: nil, notchHeight: 32, isHovered: true)
            let canvas = CGSize(width: size.width + 64, height: size.height + 32)
            let content = MacAssistantNotchSurface(state: .idle, theme: .suzzmePurple,
                animation: .minimal, signal: .none, hasNotch: true,
                notchWidth: 180, notchHeight: 32, isHovered: true,
                onOpenDailySummary: {}, onPlayBriefing: {}, onAsk: { _ in true },
                onCancel: {}, onInvoke: {}, onPushToTalkPress: {}, onPushToTalkRelease: {})
            .frame(width: size.width, height: size.height)
            .frame(width: canvas.width, height: canvas.height, alignment: .top)
            .background(mode == "Light" ? Color.white : Color(white: 0.12))
            .environment(\.colorScheme, mode == "Light" ? .light : .dark)
            // ImageRenderer cannot draw the AppKit text field. Render the
            // same hosted SwiftUI view the production notch panel uses.
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: canvas),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            host.layoutSubtreeIfNeeded()
            if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                try png.write(to: directory.appendingPathComponent("\(mode)-hover.png"))
            }
        }
        for service in [IntegrationID.gmail, .slack, .github] {
        for hasNotch in [true, false] {
            for alreadyAllowed in [false, true] {
                for mode in ["Light", "Dark", "LargeType"] {
                    let request = MacGitHubConnectionRequest(service: service, repository: service == .github ? "long-owner-name/long-repository-name" : nil, id: UUID(), alreadyAllowed: alreadyAllowed && service == .github, isConnected: alreadyAllowed && service != .github)
                    let size = MacAssistantSurfaceMetrics.size(state: .idle, signal: .none, notchWidth: 180, review: nil, response: nil, connectionRequest: request, notchHeight: hasNotch ? 32 : 0)
                    let content = MacAssistantNotchSurface(state: .idle, theme: .suzzmePurple, animation: .minimal, signal: .none, hasNotch: hasNotch, notchWidth: 180, notchHeight: hasNotch ? 32 : 0, connectionRequest: request, onConnectionDecision: { _ in }, onCancel: {}, onInvoke: {})
                        .frame(width: size.width, height: size.height)
                        .padding(24)
                        .background(mode == "Light" ? Color.white : Color(white: 0.12))
                        .environment(\.colorScheme, mode == "Light" ? .light : .dark)
                        .dynamicTypeSize(mode == "LargeType" ? .accessibility5 : .large)
                    let renderer = ImageRenderer(content: content)
                    renderer.scale = 2
                    if let image = renderer.nsImage, let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) {
                        try png.write(to: directory.appendingPathComponent("\(service.rawValue)-\(hasNotch ? "Notch" : "Fallback")-\(alreadyAllowed ? "Allowed" : "Request")-\(mode).png"))
                    }
                }
            }
        }
        }
    }
}
