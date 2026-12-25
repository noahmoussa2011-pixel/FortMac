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
                // Step 1: Inspect
                stepStates[0] = .active
                appendLog("[inspect] Inspecting \(ipaURL.lastPathComponent)…")
                let report = try await Task.detached(priority: .userInitiated) {
                    try IPAPipeline.inspect(ipaURL: ipaURL)
                }.value

                if !report.encryptedBinaries.isEmpty {
                    let list = report.encryptedBinaries.joined(separator: ", ")
                    throw PipelineError.encryptedBinary(path: list, cryptID: report.machO.cryptID ?? 1)
                }

                ipaSummary = "\(report.bundleID) · v\(report.bundleVersion) · cryptid=0"
                stepStates[0] = .done
                appendLog("[inspect] Verified arm64 decrypted binary (\(report.frameworksChecked) frameworks checked)")

                // Step 2: Repack
                stepStates[1] = .active
                appendLog("[repack] Rewriting LC_BUILD_VERSION → macCatalyst (6) and adapting Info.plist…")

                let manifest = try await Task.detached(priority: .userInitiated) {
                    try IPAPipeline.repack(
                        ipaURL: ipaURL,
                        outputAppURL: outputAppURL,
                        shimURL: bootShimURL,
                        recipesURL: recipesURL,
                        skipCodesign: false
                    )
                }.value
                stepStates[1] = .done
                appendLog("[repack] Rewrote \(manifest.platformRewrittenCount) Mach-O platform header(s)")

                // Step 3: Inject Shims (BootShim injected via repack; bundle InputBridge if present)
                stepStates[2] = .active
                var copiedInputBridge = false
                if let inputShimURL = inputShimURL {
                    try await Task.detached(priority: .userInitiated) {
                        let fm = FileManager.default
                        let fwDir = outputAppURL.appendingPathComponent("Frameworks", isDirectory: true)
                        try fm.createDirectory(at: fwDir, withIntermediateDirectories: true)
                        let dest = fwDir.appendingPathComponent(inputShimURL.lastPathComponent)
                        if fm.fileExists(atPath: dest.path) {
                            try fm.removeItem(at: dest)
                        }
                        try fm.copyItem(at: inputShimURL, to: dest)
                        copiedInputBridge = true
                    }.value
                }
                stepStates[2] = .done
                let shimSummary = manifest.shimInjected
                    ? (copiedInputBridge ? "BootShim injected + InputBridge staged" : "BootShim injected")
                    : "No BootShim resource found"
                appendLog("[inject] \(shimSummary)")

                // Step 4: Sign & Verify
                stepStates[3] = .active
                appendLog("[sign] Ad-hoc signing (SIP enabled) and verifying bundle…")
                try await Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    let inputDest = outputAppURL.appendingPathComponent("Frameworks/InputBridge.dylib")
                    if fm.fileExists(atPath: inputDest.path) {
                        try IPAPipeline.runProcess("/usr/bin/codesign", ["--force", "--sign", "-", inputDest.path])
                        let entURL = fm.temporaryDirectory.appendingPathComponent("fortmac-ent-\(UUID().uuidString).plist")
                        defer { try? fm.removeItem(at: entURL) }
                        let entData = try PlistSanitizer.sanitizedAdHocEntitlements()
                        try entData.write(to: entURL)
                        try IPAPipeline.runProcess("/usr/bin/codesign", [
                            "--force", "--sign", "-",
                            "--entitlements", entURL.path,
                            outputAppURL.path
                        ])
                    }
                    try IPAPipeline.runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", outputAppURL.path])
                }.value
                stepStates[3] = .done
                appendLog("[sign] codesign --verify --deep --strict OK (ad-hoc, SIP enabled)")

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

    func launchApp() {
        guard let appURL = repackedAppURL else { return }
        saveProfile()

        let config = NSWorkspace.OpenConfiguration()
        config.environment = [
            "FORTMAC_INPUT_CONFIG": InputProfile.userProfileURL.path
        ]
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { [weak self] _, error in
            Task { @MainActor in
                if let error = error {
                    self?.errorMessage = "Launch failed: \(error.localizedDescription)"
                    self?.appendLog("[error] Launch failed: \(error.localizedDescription)")
                } else {
                    self?.launchMessage = "Launched \(appURL.lastPathComponent) with active input profile."
                    self?.appendLog("[launch] Opened \(appURL.path)")
                }
            }
        }
    }
}
