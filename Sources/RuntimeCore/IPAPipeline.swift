import Foundation

public enum PipelineError: LocalizedError {
    case encryptedBinary(path: String, cryptID: UInt32)
    case missingPayloadApp
    case missingInfoPlist
    case missingExecutable(name: String)
    case commandFailed(cmd: String, code: Int32, stderr: String)
    case missingShim(path: String)

    public var errorDescription: String? {
        switch self {
        case .encryptedBinary(let path, let id):
            return "Encrypted binary detected (cryptid=\(id)) at \(path). FortMac requires a user-supplied decrypted .ipa."
        case .missingPayloadApp:
            return "No Payload/*.app bundle found inside the .ipa."
        case .missingInfoPlist:
            return "Bundle is missing Info.plist."
        case .missingExecutable(let name):
            return "Bundle executable not found: \(name)"
        case .commandFailed(let cmd, let code, let stderr):
            return "Command failed (\(cmd), exit \(code)): \(stderr)"
        case .missingShim(let path):
            return "BootShim dylib not found at \(path). Run `make shim` first."
        }
    }
}

public struct InspectionReport: Codable {
    public let ipaPath: String
    public let appName: String
    public let bundleID: String
    public let bundleVersion: String
    public let executableName: String
    public let binarySHA256: String
    public let machO: MachOInfo
    public let frameworksChecked: Int
    public let encryptedBinaries: [String]
}

public enum IPAPipeline {
    private static let fm = FileManager.default

    public static func inspect(ipaURL: URL) throws -> InspectionReport {
        let tempDir = fm.temporaryDirectory.appendingPathComponent("FortMac-inspect-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        try runProcess("/usr/bin/unzip", ["-q", ipaURL.path, "-d", tempDir.path])
        let appURL = try locatePayloadApp(in: tempDir)
        let plist = try readInfoPlist(appURL: appURL)
        let execName = (plist["CFBundleExecutable"] as? String) ?? appURL.deletingPathExtension().lastPathComponent
        let execURL = appURL.appendingPathComponent(execName)

        guard fm.fileExists(atPath: execURL.path) else {
            throw PipelineError.missingExecutable(name: execName)
        }

        let execData = try Data(contentsOf: execURL)
        let mainInfo = try MachOInspector.inspect(data: execData)

        var encrypted: [String] = []
        if mainInfo.isEncrypted {
            encrypted.append(execName)
        }

        let frameworkBinaries = discoverEmbeddedMachOBinaries(in: appURL)
        for url in frameworkBinaries {
            if let data = try? Data(contentsOf: url),
               let info = try? MachOInspector.inspect(data: data),
               info.isEncrypted {
                encrypted.append(url.path.replacingOccurrences(of: appURL.path + "/", with: ""))
            }
        }

        return InspectionReport(
            ipaPath: ipaURL.path,
            appName: appURL.lastPathComponent,
            bundleID: (plist["CFBundleIdentifier"] as? String) ?? "unknown",
            bundleVersion: (plist["CFBundleShortVersionString"] as? String) ?? "unknown",
            executableName: execName,
            binarySHA256: RecipeEngine.sha256Hex(of: execData),
            machO: mainInfo,
            frameworksChecked: frameworkBinaries.count,
            encryptedBinaries: encrypted
        )
    }

    /// Repacks a user-supplied decrypted .ipa into a SIP-enabled ad-hoc signed Catalyst .app.
    /// Uses atomic staging swap so a failure never corrupts an existing output bundle.
    @discardableResult
    public static func repack(
        ipaURL: URL,
        outputAppURL: URL,
        shimURL: URL?,
        extraShimURLs: [URL] = [],
        recipesURL: URL? = nil,
        skipCodesign: Bool = false
    ) throws -> FortMacManifest {
        let allShims = ([shimURL].compactMap { $0 }) + extraShimURLs
        for shim in allShims {
            if !fm.fileExists(atPath: shim.path) {
                throw PipelineError.missingShim(path: shim.path)
            }
        }

        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("FortMac-repack-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: stagingRoot) }
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        try runProcess("/usr/bin/unzip", ["-q", ipaURL.path, "-d", stagingRoot.path])
        let stagedApp = try locatePayloadApp(in: stagingRoot)
        let plistURL = stagedApp.appendingPathComponent("Info.plist")
        let plist = try readInfoPlist(appURL: stagedApp)

        let bundleID = (plist["CFBundleIdentifier"] as? String) ?? "unknown"
        let bundleVersion = (plist["CFBundleShortVersionString"] as? String) ?? "unknown"
        let execName = (plist["CFBundleExecutable"] as? String) ?? stagedApp.deletingPathExtension().lastPathComponent
        let execURL = stagedApp.appendingPathComponent(execName)

        guard fm.fileExists(atPath: execURL.path) else {
            throw PipelineError.missingExecutable(name: execName)
        }

        var execData = try Data(contentsOf: execURL)
        let mainInfo = try MachOInspector.inspect(data: execData)
        if mainInfo.isEncrypted {
            throw PipelineError.encryptedBinary(path: execName, cryptID: mainInfo.cryptID ?? 1)
        }

        // Rewrite main executable platform -> MACCATALYST
        var totalRewrites = try MachOInspector.rewritePlatformToCatalyst(data: &execData)

        // Evaluate optional fallback recipe book
        var recipeReports: [RecipeMatchReport] = []
        if let recipesURL = recipesURL, fm.fileExists(atPath: recipesURL.path) {
            let book = try RecipeEngine.load(from: recipesURL)
            recipeReports = RecipeEngine.evaluate(book: book, binaryData: execData)
        }

        // Ensure Frameworks dir and inject all requested shims.
        // If Mach-O header padding runs out, stage the dylib and record it for DYLD_INSERT_LIBRARIES fallback.
        let frameworksDir = stagedApp.appendingPathComponent("Frameworks")
        var injectedShims: [String] = []
        var fallbackDyldShims: [String] = []
        var rpathEnsured = false

        if !allShims.isEmpty {
            try fm.createDirectory(at: frameworksDir, withIntermediateDirectories: true)
        }
        for shim in allShims {
            let destShim = frameworksDir.appendingPathComponent(shim.lastPathComponent)
            if fm.fileExists(atPath: destShim.path) {
                try fm.removeItem(at: destShim)
            }
            try fm.copyItem(at: shim, to: destShim)

            let loadPath = "@rpath/\(shim.lastPathComponent)"
            do {
                if !rpathEnsured {
                    try MachOInspector.injectRPath(data: &execData, rpath: "@executable_path/Frameworks")
                    rpathEnsured = true
                }
                try MachOInspector.injectLoadDylib(data: &execData, dylibPath: loadPath)
                injectedShims.append(loadPath)
            } catch MachOError.insufficientHeaderPadding {
                fallbackDyldShims.append("Frameworks/\(shim.lastPathComponent)")
            }
        }
        let shimInjected = !injectedShims.isEmpty
        let injectedShimName = injectedShims.first

        try execData.write(to: execURL, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        // Rewrite embedded framework/dylib Mach-O platform headers
        for binaryURL in discoverEmbeddedMachOBinaries(in: stagedApp) {
            if var data = try? Data(contentsOf: binaryURL),
               let info = try? MachOInspector.inspect(data: data) {
                if info.isEncrypted {
                    throw PipelineError.encryptedBinary(
                        path: binaryURL.lastPathComponent,
                        cryptID: info.cryptID ?? 1
                    )
                }
                if let count = try? MachOInspector.rewritePlatformToCatalyst(data: &data), count > 0 {
                    try data.write(to: binaryURL, options: .atomic)
                    totalRewrites += count
                }
            }
        }

        // Adapt Info.plist for Mac Catalyst landscape fullscreen
        let adaptedPlist = try PlistSanitizer.adaptInfoPlistForCatalyst(data: Data(contentsOf: plistURL))
        try adaptedPlist.write(to: plistURL, options: .atomic)

        // Strip old App Store provisioning profile if present
        let mobileProv = stagedApp.appendingPathComponent("embedded.mobileprovision")
        if fm.fileExists(atPath: mobileProv.path) {
            try? fm.removeItem(at: mobileProv)
        }

        // Package into macOS iOS-on-Mac Wrapper/<AppName>.app layout + WrappedBundle symlink
        let wrapperRoot = stagingRoot.appendingPathComponent("OutputWrapper")
        let wrapperDir = wrapperRoot.appendingPathComponent("Wrapper")
        try fm.createDirectory(at: wrapperDir, withIntermediateDirectories: true)
        let innerAppURL = wrapperDir.appendingPathComponent(stagedApp.lastPathComponent)
        try fm.moveItem(at: stagedApp, to: innerAppURL)
        let wrappedSymlink = wrapperRoot.appendingPathComponent("WrappedBundle")
        try fm.createSymbolicLink(
            atPath: wrappedSymlink.path,
            withDestinationPath: "Wrapper/\(stagedApp.lastPathComponent)"
        )

        // Inside-out ad-hoc signing (SIP enabled)
        let entitlementsURL = stagingRoot.appendingPathComponent("fortmac-entitlements.plist")
        let entitlementsData = try PlistSanitizer.sanitizedAdHocEntitlements()
        try entitlementsData.write(to: entitlementsURL)

        if !skipCodesign {
            for dylib in discoverEmbeddedMachOBinaries(in: innerAppURL) {
                try runProcess("/usr/bin/codesign", ["--force", "--sign", "-", dylib.path])
            }
            try runProcess("/usr/bin/codesign", [
                "--force", "--sign", "-",
                "--entitlements", entitlementsURL.path,
                innerAppURL.path
            ])
        }

        // Write manifest inside bundle root (non-executable metadata)
        let manifest = FortMacManifest(
            schemaVersion: 1,
            generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
            bundleID: bundleID,
            bundleVersion: bundleVersion,
            executableName: execName,
            binarySHA256: RecipeEngine.sha256Hex(of: execData),
            platformRewrittenCount: totalRewrites,
            shimInjected: shimInjected,
            shimPath: injectedShimName,
            injectedShims: injectedShims,
            fallbackDyldShims: fallbackDyldShims,
            signingMode: skipCodesign ? "skipped" : "ad-hoc-sip-enabled",
            recipeReports: recipeReports
        )

        // Atomic move into destination
        let parent = outputAppURL.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        if fm.fileExists(atPath: outputAppURL.path) {
            try fm.removeItem(at: outputAppURL)
        }
        try fm.moveItem(at: wrapperRoot, to: outputAppURL)

        let manifestURL = outputAppURL.deletingLastPathComponent().appendingPathComponent("\(outputAppURL.deletingPathExtension().lastPathComponent).fortmac-manifest.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)

        return manifest
    }

    private static func locatePayloadApp(in root: URL) throws -> URL {
        let payload = root.appendingPathComponent("Payload")
        guard fm.fileExists(atPath: payload.path),
              let items = try? fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil),
              let app = items.first(where: { $0.pathExtension == "app" }) else {
            throw PipelineError.missingPayloadApp
        }
        return app
    }

    private static func readInfoPlist(appURL: URL) throws -> [String: Any] {
        let plistURL = appURL.appendingPathComponent("Info.plist")
        guard fm.fileExists(atPath: plistURL.path) else {
            throw PipelineError.missingInfoPlist
        }
        let data = try Data(contentsOf: plistURL)
        guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw PipelineError.missingInfoPlist
        }
        return dict
    }

    private static func discoverEmbeddedMachOBinaries(in appURL: URL) -> [URL] {
        let frameworksDir = appURL.appendingPathComponent("Frameworks")
        guard fm.fileExists(atPath: frameworksDir.path),
              let enumerator = fm.enumerator(at: frameworksDir, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        var results: [URL] = []
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            let ext = url.pathExtension.lowercased()
            let parentExt = url.deletingLastPathComponent().pathExtension.lowercased()
            if ext == "dylib" || (parentExt == "framework" && url.lastPathComponent == url.deletingLastPathComponent().deletingPathExtension().lastPathComponent) {
                results.append(url)
            }
        }
        return results
    }

    @discardableResult
    public static func runProcess(_ executable: String, _ arguments: [String]) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        try proc.run()
        proc.waitUntilExit()

        let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if proc.terminationStatus != 0 {
            throw PipelineError.commandFailed(
                cmd: ([executable] + arguments).joined(separator: " "),
                code: proc.terminationStatus,
                stderr: stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return stdout
    }
}
