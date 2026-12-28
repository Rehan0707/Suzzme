import SwiftUI
#if os(macOS) && canImport(SuzzmeLLMKit)
import SuzzmeLLMKit
#endif

struct LocalModelSettingsView: View {
    @State private var controller = LocalModelController.shared
    @State private var testPrompt = "Explain what Suzzme does in one short sentence."
    @State private var showsQuickTest = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Active model") {
                    #if os(macOS) && canImport(SuzzmeLLMKit)
                    Text(controller.selectedTier.shortName)
                    #else
                    Text("Unavailable")
                    #endif
                }
                LabeledContent("Memory") {
                    memoryStatusText
                }
                Toggle("Prefer over Apple Intelligence", isOn: $controller.preferLocalMLX)
                    .disabled(!controller.isLoaded && !controller.isCachedLocally)
                if controller.isDownloading {
                    ProgressView(value: controller.downloadProgress, total: 1.0) {
                        HStack {
                            Text("Downloading weights…")
                            Spacer()
                            Text(controller.downloadProgress, format: .percent.precision(.fractionLength(0)))
                        }
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                }
                if !controller.isLoaded {
                    Button {
                        Task { await controller.loadModel() }
                    } label: {
                        Label(controller.isCachedLocally ? "Load into Memory" : "Download & Load", systemImage: "arrow.down.circle")
                    }
                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    .disabled(controller.isDownloading)
                } else {
                    Button(role: .destructive) {
                        Task { await controller.unloadModel() }
                    } label: {
                        Label("Unload from Memory", systemImage: "xmark.circle")
                    }
                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                }
                if let status = controller.statusMessage {
                    Text(status).font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
                if let error = controller.errorMessage {
                    Text(error).font(.caption).foregroundStyle(SuzzmeTheme.destructive)
                }
            } header: {
                Text("On-Device Model")
            } footer: {
                Text("Runs locally on Apple Silicon via MLX. Prompts and weights stay on this Mac.")
            }

            Section {
                #if os(macOS) && canImport(SuzzmeLLMKit)
                ForEach(SmolModelTier.allCases) { tier in
                    Button {
                        Task { await controller.selectTier(tier) }
                    } label: {
                        HStack(spacing: SuzzmeTheme.Spacing.small) {
                            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                                HStack(spacing: SuzzmeTheme.Spacing.xs) {
                                    Text(tier.shortName)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(SuzzmeTheme.textPrimary)
                                    if tier == .smol17B {
                                        Text("Recommended")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, SuzzmeTheme.Spacing.xs)
                                            .padding(.vertical, 2)
                                            .background(SuzzmeTheme.intelligencePrimary.opacity(0.14), in: Capsule())
                                            .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                                    }
                                }
                                Text("\(tier.memoryFootprint) · \(conciseSummary(for: tier))")
                                    .font(.caption)
                                    .foregroundStyle(SuzzmeTheme.textSecondary)
                            }
                            Spacer()
                            if tier.isCachedLocally {
                                Text("Cached")
                                    .font(.caption2)
                                    .foregroundStyle(SuzzmeTheme.success)
                            }
                            if controller.selectedTier == tier {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                                    .font(.body.weight(.semibold))
                            }
                        }
                        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                #else
                Text("Local model execution is only supported on Apple Silicon macOS.")
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                #endif
            } header: {
                Text("Model Size")
            }

            Section {
                DisclosureGroup("Quick test", isExpanded: $showsQuickTest) {
                    TextField("Prompt", text: $testPrompt)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        Task { await controller.testInference(prompt: testPrompt) }
                    } label: {
                        HStack {
                            Label(controller.isTestingInference ? "Generating…" : "Run Test", systemImage: "play.fill")
                            if controller.isTestingInference {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(controller.isTestingInference || testPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let output = controller.lastGenerationOutput {
                        Text(output)
                            .font(.subheadline)
                            .textSelection(.enabled)
                            .padding(SuzzmeTheme.Spacing.xs)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SuzzmeTheme.controlFill, in: RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control))
                    }
                }
            }
        }
        .suzzmeSettingsForm()
        .navigationTitle("On-Device Model")
        .task { await controller.refreshStatus() }
    }

    @ViewBuilder private var memoryStatusText: some View {
        if controller.isLoaded {
            Text("Loaded in RAM").foregroundStyle(SuzzmeTheme.success)
        } else if controller.isDownloading {
            Text("Downloading…").foregroundStyle(SuzzmeTheme.accent)
        } else if controller.isCachedLocally {
            Text("Cached on disk").foregroundStyle(SuzzmeTheme.textSecondary)
        } else {
            Text("Not downloaded").foregroundStyle(SuzzmeTheme.textSecondary)
        }
    }

    #if os(macOS) && canImport(SuzzmeLLMKit)
    private func conciseSummary(for tier: SmolModelTier) -> String {
        switch tier {
        case .smol135M: "Lightest & fastest"
        case .smol360M: "Fast replies & drafts"
        case .smol17B:  "Best reasoning & summaries"
        }
    }
    #endif
}
