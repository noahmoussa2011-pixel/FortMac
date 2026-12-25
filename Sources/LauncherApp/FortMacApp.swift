import SwiftUI

enum LauncherTab: String, CaseIterable, Identifiable {
    case setup = "Setup"
    case settings = "Settings"

    var id: String { rawValue }
}

@main
struct FortMacApp: App {
    var body: some Scene {
        WindowGroup("FortMac") {
            ContentView()
                .frame(minWidth: 640, idealWidth: 680, maxWidth: 780, minHeight: 540, idealHeight: 620)
        }
        .windowResizability(.contentSize)
    }
}

struct ContentView: View {
    @StateObject private var viewModel = LauncherViewModel()
    @State private var selectedTab: LauncherTab = .setup

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            Group {
                switch selectedTab {
                case .setup:
                    SetupView(viewModel: viewModel)
                case .settings:
                    SettingsView(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            footerBar
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.accentColor)
                    .frame(width: 28, height: 28)
                Text("F")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("FortMac")
                    .font(.headline)
                Text("Apple Silicon Native Runtime")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                Text("SIP Enabled · Ad-Hoc")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.secondary.opacity(0.2))
            )

            Picker("", selection: $selectedTab) {
                ForEach(LauncherTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var footerBar: some View {
        HStack {
            Text("Local user-supplied .ipa only · No Epic assets redistributed")
            Spacer()
            Text("FortMac v0.1.1-alpha")
                .font(.system(.caption, design: .monospaced))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
