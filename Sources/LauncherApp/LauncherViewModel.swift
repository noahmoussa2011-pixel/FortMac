import Foundation
import AppKit
import RuntimeCore

enum PipelineStepState: Equatable {
    case idle
    case active
    case done
    case failed
}

@MainActor
final class LauncherViewModel: ObservableObject {
    @Published var selectedIPAURL: URL?
    @Published var ipaSummary: String = ""
    @Published var stepStates: [PipelineStepState] = [.idle, .idle, .idle, .idle]
    @Published var isRunning: Bool = false
    @Published var isReadyToLaunch: Bool = false
    @Published var repackedAppURL: URL?
    @Published var fallbackDyldShims: [String] = []
    @Published var logs: [String] = []
    @Published var errorMessage: String?
    @Published var launchMessage: String?
    @Published var profile: InputProfile

    static let stepTitles: [(title: String, subtitle: String)] = [
        ("Inspect", "cryptid == 0 · arm64"),
        ("Repack", "LC_BUILD_VERSION → 6"),
        ("Inject Shims", "BootShim + InputBridge"),
        ("Sign", "codesign --verify --strict")
    ]

    init() {
        self.profile = InputProfile.load()
    }

    var completedCount: Int {
        stepStates.filter { $0 == .done }.count
    }

    var progressFraction: Double {
        var total = 0.0
        for state in stepStates {
            switch state {
            case .done: total += 1.0
            case .active: total += 0.45
            default: break
            }
        }
        return total / 4.0
    }

    var statusText: String {
        if let err = errorMessage, !err.isEmpty {
            return "Failed · \(completedCount)/4"
        }
        if isReadyToLaunch {
            return "Ready · 4/4"
        }
        if let activeIndex = stepStates.firstIndex(of: .active) {
            return "\(Self.stepTitles[activeIndex].title) · \(completedCount)/4"
        }
        return "Idle · \(completedCount)/4"
    }

    func selectIPA(_ url: URL) {
        selectedIPAURL = url
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mb = Double(bytes) / (1024.0 * 1024.0)
        ipaSummary = String(format: "%.1f MB · local file selected", mb)
        resetPipelineState(keepIPA: true)
        appendLog("[input] Selected \(url.lastPathComponent) (\(String(format: "%.1f", mb)) MB)")
    }

    func clearIPA() {
        selectedIPAURL = nil
        ipaSummary = ""
        resetPipelineState(keepIPA: false)
    }

    private func resetPipelineState(keepIPA: Bool) {
        stepStates = [.idle, .idle, .idle, .idle]
        isRunning = false
        isReadyToLaunch = false
        repackedAppURL = nil
        fallbackDyldShims = []
        errorMessage = nil
        launchMessage = nil
        if !keepIPA {
            logs = []
        }
    }

    func appendLog(_ line: String) {
        logs.append(line)
    }

    private static func resolveResource(named name: String, devRelativePath: String) -> URL? {
        if let url = Bundle.main.resourceURL?.appendingPathComponent(name),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let devURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(devRelativePath)
        if FileManager.default.fileExists(atPath: devURL.path) {
            return devURL
        }
        return nil
    }

    func runPipeline() {
        guard let ipaURL = selectedIPAURL, !isRunning else { return }

        resetPipelineState(keepIPA: true)
        isRunning = true

        let bootShimURL = Self.resolveResource(named: "BootShim.dylib", devRelativePath: "build/BootShim.dylib")
        let inputShimURL = Self.resolveResource(named: "InputBridge.dylib", devRelativePath: "build/InputBridge.dylib")
        let recipesURL = Self.resolveResource(named: "recipes.v1.json", devRelativePath: "Recipes/recipes.v1.json")
        let outputAppURL = InputProfile.appSupportDirectory
            .appendingPathComponent("Apps", isDirectory: true)
            .appendingPathComponent("Fortnite.app", isDirectory: true)

        Task {
            do {
                // Step 1: Validate selected .ipa path/extension (single unzip happens in repack below)
                stepStates[0] = .active
                appendLog("[inspect] Checking \(ipaURL.lastPathComponent)…")
                guard FileManager.default.fileExists(atPath: ipaURL.path) else {
                    throw PipelineError.missingPayloadApp
                }
                guard ipaURL.pathExtension.lowercased() == "ipa" else {
                    throw PipelineError.missingPayloadApp
                }
                stepStates[0] = .done
                appendLog("[inspect] Local .ipa validated (decryption check runs inside single-pass repack)")

                // Step 2 & 3: Single-pass Repack + Inject BootShim & InputBridge (with DYLD_INSERT_LIBRARIES fallback)
                stepStates[1] = .active
                appendLog("[repack] Unzipping once, rewriting LC_BUILD_VERSION → macCatalyst (6), and building Wrapper/*.app…")

                let extraShims = inputShimURL.map { [$0] } ?? []
                let manifest = try await Task.detached(priority: .userInitiated) {
                    try IPAPipeline.repack(
                        ipaURL: ipaURL,
                        outputAppURL: outputAppURL,
                        shimURL: bootShimURL,
                        extraShimURLs: extraShims,
                        recipesURL: recipesURL,
                        skipCodesign: false
                    )
                }.value

                ipaSummary = "\(manifest.bundleID) · v\(manifest.bundleVersion) · cryptid=0"
                stepStates[1] = .done
                appendLog("[repack] Rewrote \(manifest.platformRewrittenCount) Mach-O platform header(s)")

                stepStates[2] = .active
                fallbackDyldShims = manifest.fallbackDyldShims
                if !manifest.injectedShims.isEmpty {
                    appendLog("[inject] LC_LOAD_DYLIB injected: \(manifest.injectedShims.joined(separator: ", "))")
                }
                if !manifest.fallbackDyldShims.isEmpty {
                    appendLog("[inject] Header padding full — DYLD_INSERT_LIBRARIES fallback for: \(manifest.fallbackDyldShims.joined(separator: ", "))")
                }
                if manifest.injectedShims.isEmpty && manifest.fallbackDyldShims.isEmpty {
                    appendLog("[inject] No shim dylibs found to inject")
                }
                stepStates[2] = .done

                // Step 4: Verify ad-hoc signature on WrappedBundle
                stepStates[3] = .active
                appendLog("[sign] Verifying inside-out ad-hoc signature (SIP enabled)…")
                let wrappedBundleURL = outputAppURL.appendingPathComponent("WrappedBundle")
                try await Task.detached(priority: .userInitiated) {
                    try IPAPipeline.runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", wrappedBundleURL.path])
                }.value
                stepStates[3] = .done
                appendLog("[sign] codesign --verify --deep --strict OK (Wrapper/*.app, SIP enabled)")

                repackedAppURL = outputAppURL
                isReadyToLaunch = true
                isRunning = false
                appendLog("[done] Ready to launch: \(outputAppURL.path)")
            } catch {
                if let activeIdx = stepStates.firstIndex(of: .active) {
                    stepStates[activeIdx] = .failed
                }
                errorMessage = error.localizedDescription
                isRunning = false
                appendLog("[error] \(error.localizedDescription)")
            }
        }
    }

    func saveProfile() {
        do {
            try profile.save()
            appendLog("[config] Saved \(InputProfile.userProfileURL.path)")
        } catch {
            errorMessage = "Failed to save profile: \(error.localizedDescription)"
            appendLog("[error] \(error.localizedDescription)")
        }
    }

    func openLogsFolder() {
        let dir = InputProfile.logsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func launchApp() {
        guard let appURL = repackedAppURL else { return }
        saveProfile()

        let logsDir = InputProfile.logsDirectory
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let bootLog = logsDir.appendingPathComponent("boot-telemetry.jsonl")
        let inputLog = logsDir.appendingPathComponent("input-telemetry.jsonl")

        var env: [String: String] = [
            "FORTMAC_INPUT_CONFIG": InputProfile.userProfileURL.path,
            "FORTMAC_TELEMETRY_LOG": bootLog.path,
            "FORTMAC_INPUT_TELEMETRY_LOG": inputLog.path
        ]

        if !fallbackDyldShims.isEmpty {
            let wrappedBase = appURL.appendingPathComponent("WrappedBundle")
            let insertPaths = fallbackDyldShims.map { wrappedBase.appendingPathComponent($0).path }
            env["DYLD_INSERT_LIBRARIES"] = insertPaths.joined(separator: ":")
        }

        let launchTarget = appURL.appendingPathComponent("WrappedBundle")
        let resolvedTarget = FileManager.default.fileExists(atPath: launchTarget.path) ? launchTarget : appURL

        let config = NSWorkspace.OpenConfiguration()
        config.environment = env
        NSWorkspace.shared.openApplication(at: resolvedTarget, configuration: config) { [weak self] _, error in
            Task { @MainActor in
                if let error = error {
                    self?.errorMessage = "Launch failed: \(error.localizedDescription)"
                    self?.appendLog("[error] Launch failed: \(error.localizedDescription)")
                } else {
                    self?.launchMessage = "Launched \(appURL.lastPathComponent). Telemetry logs: ~/Library/Application Support/FortMac/Logs/"
                    self?.appendLog("[launch] Opened \(resolvedTarget.path)")
                }
            }
        }
    }
}
