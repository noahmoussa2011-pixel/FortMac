import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var viewModel: LauncherViewModel
    @State private var listeningBindingKey: String?
    @State private var eventMonitor: Any?
    @State private var showJSON = false
    @State private var copiedBadge = false
    @State private var savedBadge = false
    @State private var rebindHint = "Click any key to rebind"

    private let buildBinds: [(key: String, label: String)] = [
        ("build_wall", "Wall"),
        ("build_floor", "Floor"),
        ("build_stair", "Stair"),
        ("build_roof", "Roof"),
        ("build_trap", "Trap")
    ]
    private let editBinds: [(key: String, label: String)] = [
        ("edit", "Edit")
    ]
    private let slotBinds: [(key: String, label: String)] = [
        ("slot_pickaxe", "Pickaxe"),
        ("slot_1", "Slot 1"),
        ("slot_2", "Slot 2"),
        ("slot_3", "Slot 3"),
        ("slot_4", "Slot 4"),
        ("slot_5", "Slot 5")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                aimSection
                displaySection
                keybindsSection
                jsonSection
            }
            .padding(22)
        }
        .onDisappear {
            stopListening()
        }
    }

    private var aimSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AIM & INPUT")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Sensitivity X")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text(String(format: "%.2f", viewModel.profile.mouseSensitivityX))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $viewModel.profile.mouseSensitivityX, in: 0.10...3.00, step: 0.05)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Sensitivity Y")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text(String(format: "%.2f", viewModel.profile.mouseSensitivityY))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $viewModel.profile.mouseSensitivityY, in: 0.10...3.00, step: 0.05)
                    }
                }
            }
            .padding(12)
            .background(cardBackground)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                compactToggle("Raw 1:1 Mouse", subtitle: "No smoothing or deadzone", isOn: $viewModel.profile.rawMouse1to1)
                compactToggle("Edit on Release", subtitle: "Confirm on LMB release", isOn: $viewModel.profile.editOnRelease)
                compactToggle("Hide Mobile Touch HUD", subtitle: "Suppress touch overlays", isOn: $viewModel.profile.hideTouchHUD)
                compactToggle("Prefer Native KBM", subtitle: "GCMouse / GCKeyboard first", isOn: $viewModel.profile.preferNativeKBM)
            }
        }
    }

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("DISPLAY & WINDOW")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                HStack {
                    Text("Notch Mode")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Picker("", selection: $viewModel.profile.notchMode) {
                        Text("Edge-to-Edge").tag("edgeToEdge")
                        Text("Below Notch").tag("belowNotch")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 195)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(cardBackground)

                HStack {
                    Text("Hz")
                        .font(.caption.weight(.medium))
                    Picker("", selection: $viewModel.profile.targetRefreshHz) {
                        Text("60").tag(60)
                        Text("120").tag(120)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 86)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(cardBackground)
            }

            compactToggle(
                "Borderless Fullscreen",
                subtitle: "Auto-hide Dock & menu bar on native MacBook resolution",
                isOn: $viewModel.profile.borderlessFullscreen
            )
        }
    }

    private var keybindsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("PC KEYBINDS")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(rebindHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                bindRow(title: "Build", items: buildBinds)
                Divider()
                bindRow(title: "Edit", items: editBinds)
                Divider()
                bindRow(title: "Weapon Slots", items: slotBinds)
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Menu Cursor Unlock")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(viewModel.profile.menuToggleKeyCodes, id: \.self) { code in
                            Text("\(InputProfile.keyLabel(for: code)) (\(code))")
                                .font(.system(.caption, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.secondary.opacity(0.14))
                                )
                        }
                    }
                }
            }
            .padding(12)
            .background(cardBackground)
        }
    }

    private func bindRow(title: String, items: [(key: String, label: String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(items, id: \.key) { item in
                    let isListening = (listeningBindingKey == item.key)
                    let code = viewModel.profile.bindings[item.key] ?? 0
                    Button {
                        toggleListening(for: item.key, label: item.label)
                    } label: {
                        HStack(spacing: 6) {
                            Text(item.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 2)
                            Text(isListening ? "Key…" : InputProfile.keyLabel(for: code))
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .foregroundStyle(isListening ? Color.accentColor : Color.primary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(Color(nsColor: .windowBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(isListening ? Color.accentColor : Color.secondary.opacity(0.25))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var jsonSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showJSON.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Live input-profile.json")
                            .font(.caption.weight(.medium))
                        Text(showJSON ? "▾" : "▸")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                Button("Defaults") {
                    stopListening()
                    viewModel.profile = InputProfile.defaultProfile
                    rebindHint = "Defaults restored"
                }
                .buttonStyle(.borderless)
                .controlSize(.small)

                Button(copiedBadge ? "Copied!" : "Copy JSON") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(viewModel.profile.prettyJSONString(), forType: .string)
                    copiedBadge = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        copiedBadge = false
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(savedBadge ? "Saved" : "Save") {
                    viewModel.saveProfile()
                    savedBadge = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        savedBadge = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            if showJSON {
                Divider()
                ScrollView {
                    Text(viewModel.profile.prettyJSONString())
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .frame(maxHeight: 150)
            }
        }
        .background(cardBackground)
    }

    private func compactToggle(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.secondary.opacity(0.2))
            )
    }

    private func toggleListening(for key: String, label: String) {
        if listeningBindingKey == key {
            stopListening()
            rebindHint = "Click any key to rebind"
            return
        }
        stopListening()
        listeningBindingKey = key
        rebindHint = "Press key for \(label) (Esc cancels)"
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = Int(event.keyCode)
            if code == 53 {
                rebindHint = "Cancelled"
            } else {
                viewModel.profile.bindings[key] = code
                rebindHint = "Bound \(label) → \(InputProfile.keyLabel(for: code)) (\(code))"
            }
            stopListening()
            return nil
        }
    }

    private func stopListening() {
        listeningBindingKey = nil
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}
