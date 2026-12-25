import Foundation

struct InputProfile: Codable, Equatable {
    var schemaVersion: Int
    var mouseSensitivityX: Double
    var mouseSensitivityY: Double
    var rawMouse1to1: Bool
    var editOnRelease: Bool
    var hideTouchHUD: Bool
    var preferNativeKBM: Bool
    var notchMode: String
    var borderlessFullscreen: Bool
    var targetRefreshHz: Int
    var menuToggleKeyCodes: [Int]
    var bindings: [String: Int]

    static let defaultProfile = InputProfile(
        schemaVersion: 1,
        mouseSensitivityX: 1.0,
        mouseSensitivityY: 1.0,
        rawMouse1to1: true,
        editOnRelease: true,
        hideTouchHUD: true,
        preferNativeKBM: true,
        notchMode: "edgeToEdge",
        borderlessFullscreen: true,
        targetRefreshHz: 120,
        menuToggleKeyCodes: [53, 48, 46, 34],
        bindings: [
            "move_forward": 13,
            "move_left": 0,
            "move_backward": 1,
            "move_right": 2,
            "jump": 49,
            "crouch": 8,
            "sprint": 56,
            "reload": 15,
            "use": 14,
            "build_wall": 12,
            "build_floor": 7,
            "build_stair": 9,
            "build_roof": 3,
            "build_trap": 17,
            "edit": 5,
            "slot_pickaxe": 18,
            "slot_1": 19,
            "slot_2": 20,
            "slot_3": 21,
            "slot_4": 23,
            "slot_5": 22
        ]
    )

    static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("FortMac", isDirectory: true)
    }

    static var logsDirectory: URL {
        appSupportDirectory.appendingPathComponent("Logs", isDirectory: true)
    }

    static var userProfileURL: URL {
        appSupportDirectory.appendingPathComponent("input-profile.json")
    }

    static var bundledProfileURL: URL? {
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("default-input-profile.json"),
           FileManager.default.fileExists(atPath: resURL.path) {
            return resURL
        }
        let devURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Config/default-input-profile.json")
        if FileManager.default.fileExists(atPath: devURL.path) {
            return devURL
        }
        return nil
    }

    static func load() -> InputProfile {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: userProfileURL),
           let profile = try? decoder.decode(InputProfile.self, from: data) {
            return profile
        }
        if let url = bundledProfileURL,
           let data = try? Data(contentsOf: url),
           let profile = try? decoder.decode(InputProfile.self, from: data) {
            return profile
        }
        return defaultProfile
    }

    func save() throws {
        let dir = Self.appSupportDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try prettyJSONData()
        try data.write(to: Self.userProfileURL, options: .atomic)
    }

    func prettyJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    func prettyJSONString() -> String {
        guard let data = try? prettyJSONData() else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static func keyLabel(for keyCode: Int) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 37: return "L"
        case 38: return "J"
        case 40: return "K"
        case 45: return "N"
        case 46: return "M"
        case 48: return "Tab"
        case 49: return "Space"
        case 53: return "Esc"
        case 56: return "LShift"
        case 58: return "Opt"
        case 59: return "Ctrl"
        default: return "kc:\(keyCode)"
        }
    }
}
