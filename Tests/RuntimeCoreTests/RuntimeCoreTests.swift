import XCTest
import MachO
@testable import RuntimeCore

final class RuntimeCoreTests: XCTestCase {

    /// Builds a minimal valid 64-bit ARM64 Mach-O binary in memory with generous header padding.
    private func makeSyntheticIOSMachO(cryptID: UInt32 = 0, platform: UInt32 = 2) -> Data {
        let headerSize = MemoryLayout<mach_header_64>.size
        let segSize = MemoryLayout<segment_command_64>.size + MemoryLayout<section_64>.size
        let bvSize = MemoryLayout<build_version_command>.size
        let encSize = MemoryLayout<encryption_info_command_64>.size
        let sizeofcmds = UInt32(segSize + bvSize + encSize)
        let firstSectOffset: UInt32 = 1024

        var data = Data(repeating: 0, count: 2048)

        let header = mach_header_64(
            magic: MH_MAGIC_64,
            cputype: 0x0100000C, // CPU_TYPE_ARM64
            cpusubtype: 0,
            filetype: UInt32(MH_EXECUTE),
            ncmds: 3,
            sizeofcmds: sizeofcmds,
            flags: 0,
            reserved: 0
        )
        data.writeStruct(header, at: 0)

        var offset = headerSize

        // LC_SEGMENT_64 + 1 section starting at offset 1024
        var seg = segment_command_64()
        seg.cmd = UInt32(LC_SEGMENT_64)
        seg.cmdsize = UInt32(segSize)
        seg.nsects = 1
        data.writeStruct(seg, at: offset)
        offset += MemoryLayout<segment_command_64>.size

        var sect = section_64()
        sect.offset = firstSectOffset
        sect.size = 64
        data.writeStruct(sect, at: offset)
        offset += MemoryLayout<section_64>.size

        // LC_BUILD_VERSION
        let bv = build_version_command(
            cmd: UInt32(LC_BUILD_VERSION),
            cmdsize: UInt32(bvSize),
            platform: platform,
            minos: BuildVersionInfo.encodeVersion(major: 13, minor: 0),
            sdk: BuildVersionInfo.encodeVersion(major: 13, minor: 0),
            ntools: 0
        )
        data.writeStruct(bv, at: offset)
        offset += bvSize

        // LC_ENCRYPTION_INFO_64
        let enc = encryption_info_command_64(
            cmd: UInt32(LC_ENCRYPTION_INFO_64),
            cmdsize: UInt32(encSize),
            cryptoff: 1024,
            cryptsize: 64,
            cryptid: cryptID,
            pad: 0
        )
        data.writeStruct(enc, at: offset)

        return data
    }

    func testInspectDecryptedIOSBinary() throws {
        let bin = makeSyntheticIOSMachO(cryptID: 0, platform: MachOInspector.platformIOS)
        let info = try MachOInspector.inspect(data: bin)

        XCTAssertFalse(info.isEncrypted)
        XCTAssertEqual(info.cryptID, 0)
        XCTAssertEqual(info.buildVersions.count, 1)
        XCTAssertEqual(info.buildVersions[0].platformName, "iOS")
        XCTAssertGreaterThan(info.headerPaddingBytes, 128)
    }

    func testInspectDetectsEncryptedBinary() throws {
        let bin = makeSyntheticIOSMachO(cryptID: 1, platform: MachOInspector.platformIOS)
        let info = try MachOInspector.inspect(data: bin)
        XCTAssertTrue(info.isEncrypted)
        XCTAssertEqual(info.cryptID, 1)
    }

    func testRewritePlatformToCatalyst() throws {
        var bin = makeSyntheticIOSMachO(cryptID: 0, platform: MachOInspector.platformIOS)
        let count = try MachOInspector.rewritePlatformToCatalyst(data: &bin)
        XCTAssertEqual(count, 1)

        let info = try MachOInspector.inspect(data: bin)
        XCTAssertEqual(info.buildVersions[0].platform, MachOInspector.platformMacCatalyst)
        XCTAssertEqual(info.buildVersions[0].platformName, "macCatalyst")
        XCTAssertEqual(BuildVersionInfo.formatVersion(info.buildVersions[0].minOS), "14.0")
    }

    func testInjectRPathAndLoadDylibIdempotent() throws {
        var bin = makeSyntheticIOSMachO()
        XCTAssertTrue(try MachOInspector.injectRPath(data: &bin, rpath: "@executable_path/Frameworks"))
        XCTAssertFalse(try MachOInspector.injectRPath(data: &bin, rpath: "@executable_path/Frameworks"))

        XCTAssertTrue(try MachOInspector.injectLoadDylib(data: &bin, dylibPath: "@rpath/BootShim.dylib"))
        XCTAssertFalse(try MachOInspector.injectLoadDylib(data: &bin, dylibPath: "@rpath/BootShim.dylib"))

        let info = try MachOInspector.inspect(data: bin)
        XCTAssertTrue(info.rpaths.contains("@executable_path/Frameworks"))
        XCTAssertTrue(info.linkedDylibs.contains("@rpath/BootShim.dylib"))
    }

    func testPlistSanitizerAndEntitlements() throws {
        let rawPlist: [String: Any] = [
            "CFBundleIdentifier": "com.example.test",
            "CFBundleName": "Fortnite",
            "LSRequiresIPhoneOS": true
        ]
        let rawData = try PropertyListSerialization.data(fromPropertyList: rawPlist, format: .xml, options: 0)
        let adaptedData = try PlistSanitizer.adaptInfoPlistForCatalyst(data: rawData)
        let adapted = try PropertyListSerialization.propertyList(from: adaptedData, format: nil) as! [String: Any]

        XCTAssertEqual(adapted["LSRequiresIPhoneOS"] as? Bool, false)
        XCTAssertEqual(adapted["UISupportsTrueScreenSizeOnMac"] as? Bool, true)
        XCTAssertEqual(adapted["LSSupportsGameMode"] as? Bool, true)

        let entData = try PlistSanitizer.sanitizedAdHocEntitlements()
        let ent = try PropertyListSerialization.propertyList(from: entData, format: nil) as! [String: Any]
        XCTAssertEqual(ent["com.apple.security.cs.disable-library-validation"] as? Bool, true)
        XCTAssertNil(ent["com.apple.developer.associated-domains"])
        XCTAssertNil(ent["com.apple.security.application-groups"])
    }

    func testRecipeEngineMatchStatuses() {
        let book = RecipeBook(
            schemaVersion: 1,
            description: "test",
            recipes: [
                PatchRecipe(id: "unique", subsystem: "mem", description: "", anchorType: "cstring", anchor: "os_proc_available_memory", expectedMatches: 1, preferredStrategy: "interpose", enabledByDefault: false),
                PatchRecipe(id: "missing", subsystem: "mem", description: "", anchorType: "cstring", anchor: "not_here", expectedMatches: 1, preferredStrategy: "interpose", enabledByDefault: false),
                PatchRecipe(id: "ambig", subsystem: "mem", description: "", anchorType: "cstring", anchor: "dup", expectedMatches: 1, preferredStrategy: "interpose", enabledByDefault: false)
            ]
        )
        let blob = Data("abc os_proc_available_memory xyz dup 123 dup end".utf8)
        let reports = RecipeEngine.evaluate(book: book, binaryData: blob)
        XCTAssertEqual(reports[0].status, "ok")
        XCTAssertEqual(reports[1].status, "missing")
        XCTAssertEqual(reports[2].status, "ambiguous")
        XCTAssertEqual(reports[2].matchCount, 2)
    }
}
