import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SetupView: View {
    @ObservedObject var viewModel: LauncherViewModel
    @State private var isDropTargeted = false
    @State private var showLogDrawer = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            dropZone
            pipelineSection

            if let error = viewModel.errorMessage {
                statusBanner(text: error, isError: true)
            } else if let launch = viewModel.launchMessage {
                statusBanner(text: launch, isError: false)
            }

            Spacer(minLength: 4)
            actionFooter
        }
        .padding(22)
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            if let url = viewModel.selectedIPAURL {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(.green)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(viewModel.ipaSummary.isEmpty ? "Local .ipa ready" : viewModel.ipaSummary)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Change") {
                        pickIPAFile()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 6)
            } else {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.accentColor)

                VStack(spacing: 3) {
                    Text("Drop decrypted .ipa here")
                        .font(.subheadline.weight(.semibold))
                    Text("Processed locally on your Mac — nothing is uploaded or bundled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button("Choose File…") {
                    pickIPAFile()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.5, dash: [6, 4])
                )
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private var pipelineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pipeline Progress")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(viewModel.statusText)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: viewModel.progressFraction)
                .tint(viewModel.errorMessage != nil ? .red : .accentColor)

            LazyVGrid(columns: gridColumns, spacing: 10) {
                ForEach(0..<4, id: \.self) { idx in
                    stepCard(index: idx)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showLogDrawer.toggle()
                    }
                } label: {
                    HStack {
                        Text(viewModel.logs.last ?? "Ready for decrypted .ipa input.")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        Text(showLogDrawer ? "Log ▴" : "Log ▾")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.plain)

                if showLogDrawer {
                    Divider()
                    ScrollView {
                        Text(viewModel.logs.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(10)
                    }
                    .frame(maxHeight: 110)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.secondary.opacity(0.2))
            )
        }
    }

    private func stepCard(index: Int) -> some View {
        let info = LauncherViewModel.stepTitles[index]
        let state = viewModel.stepStates[index]
        let borderColor: Color = {
            switch state {
            case .active: return .accentColor
            case .done: return .green
            case .failed: return .red
            case .idle: return Color.secondary.opacity(0.22)
            }
        }()

        return HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill(badgeFill(for: state))
                    .frame(width: 20, height: 20)
                Text(badgeText(for: state, index: index))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(state == .idle ? Color.secondary : Color.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.caption.weight(.semibold))
                Text(info.subtitle)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(borderColor, lineWidth: state == .idle ? 1 : 1.5)
        )
    }

    private func badgeFill(for state: PipelineStepState) -> Color {
        switch state {
        case .idle: return Color.secondary.opacity(0.18)
        case .active: return .accentColor
        case .done: return .green
        case .failed: return .red
        }
    }

    private func badgeText(for state: PipelineStepState, index: Int) -> String {
        switch state {
        case .idle: return "\(index + 1)"
        case .active: return "…"
        case .done: return "✓"
        case .failed: return "!"
        }
    }

    private func statusBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text)
                .font(.caption)
                .foregroundStyle(isError ? .red : .primary)
                .lineLimit(2)
            Spacer()
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill((isError ? Color.red : Color.green).opacity(0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder((isError ? Color.red : Color.green).opacity(0.35))
        )
    }

    private var actionFooter: some View {
        HStack {
            Button("Run Pipeline") {
                viewModel.runPipeline()
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.selectedIPAURL == nil || viewModel.isRunning)

            Button("Reset") {
                viewModel.clearIPA()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(viewModel.isRunning)

            Button("Open Logs Folder") {
                viewModel.openLogsFolder()
            }
            .buttonStyle(.bordered)

            Spacer()

            Button("Launch Fortnite") {
                viewModel.launchApp()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!viewModel.isReadyToLaunch || viewModel.isRunning)
        }
    }

    private func pickIPAFile() {
        let panel = NSOpenPanel()
        panel.title = "Select Decrypted .ipa"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let ipaType = UTType(filenameExtension: "ipa") {
            panel.allowedContentTypes = [ipaType]
        }
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.selectIPA(url)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else {
                url = item as? URL
            }
            if let url = url, url.pathExtension.lowercased() == "ipa" {
                Task { @MainActor in
                    viewModel.selectIPA(url)
                }
            }
        }
        return true
    }
}
