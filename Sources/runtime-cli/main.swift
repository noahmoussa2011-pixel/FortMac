import Foundation
import RuntimeCore

enum CLI {
    static func run(args: [String]) -> Int32 {
        guard args.count >= 2 else {
            printUsage()
            return 1
        }

        let command = args[1]
        do {
            switch command {
            case "inspect":
                guard args.count >= 3 else {
                    fputs("Error: inspect requires an <ipa-path>.\n", stderr)
                    return 1
                }
                let ipaURL = URL(fileURLWithPath: args[2])
                let report = try IPAPipeline.inspect(ipaURL: ipaURL)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(report)
                print(String(decoding: data, as: UTF8.self))
                return report.encryptedBinaries.isEmpty ? 0 : 2

            case "repack":
                guard args.count >= 3 else {
                    fputs("Error: repack requires an <ipa-path>.\n", stderr)
                    return 1
                }
                let ipaURL = URL(fileURLWithPath: args[2])
                let outPath = value(after: "--out", in: args) ?? "./dist/Fortnite.app"
                let shimPath = value(after: "--shim", in: args)
                let recipesPath = value(after: "--recipes", in: args)
                let skipSign = args.contains("--no-sign")

                let manifest = try IPAPipeline.repack(
                    ipaURL: ipaURL,
                    outputAppURL: URL(fileURLWithPath: outPath),
                    shimURL: shimPath.map { URL(fileURLWithPath: $0) },
                    recipesURL: recipesPath.map { URL(fileURLWithPath: $0) },
                    skipCodesign: skipSign
                )
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(manifest)
                print(String(decoding: data, as: UTF8.self))
                return 0

            case "diag":
                printDiagnostics()
                return 0

            case "-h", "--help", "help":
                printUsage()
                return 0

            default:
                fputs("Unknown command: \(command)\n", stderr)
                printUsage()
                return 1
            }
        } catch {
            fputs("FortMac Error: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func value(after flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else {
            return nil
        }
        return args[idx + 1]
    }

    private static func printDiagnostics() {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let ramGB = Double(ProcessInfo.processInfo.physicalMemory) / (1024 * 1024 * 1024)
        #if arch(arm64)
        let arch = "arm64"
        #elseif arch(x86_64)
        let arch = "x86_64"
        #else
        let arch = "unknown"
        #endif

        let payload: [String: Any] = [
            "tool": "FortMac runtime-cli",
            "milestone": 1,
            "hostArch": arch,
            "osVersion": os,
            "physicalMemoryGB": String(format: "%.1f", ramGB),
            "processorCount": ProcessInfo.processInfo.processorCount,
            "supportsNativeFortniteExec": (arch == "arm64")
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
        }
    }

    private static func printUsage() {
        print("""
        FortMac runtime-cli (Milestone 1)

        USAGE:
          runtime-cli inspect <path/to/app.ipa>
          runtime-cli repack <path/to/app.ipa> [--out <app.app>] [--shim <BootShim.dylib>] [--recipes <recipes.v1.json>] [--no-sign]
          runtime-cli diag

        NOTES:
          - Strictly local, user-supplied decrypted .ipa tooling (no assets redistributed).
          - Ad-hoc signs inside-out with sanitized entitlements so SIP stays enabled.
        """)
    }
}

exit(CLI.run(args: CommandLine.arguments))
