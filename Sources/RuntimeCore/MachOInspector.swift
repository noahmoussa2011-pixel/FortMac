import Foundation
import MachO

public enum MachOError: LocalizedError, Equatable {
    case fileTooSmall
    case unsupportedMagic(UInt32)
    case missingArm64Slice
    case truncatedLoadCommand(index: Int)
    case insufficientHeaderPadding(needed: Int, available: Int)
    case missingBuildVersion

    public var errorDescription: String? {
        switch self {
        case .fileTooSmall:
            return "File is too small to be a valid Mach-O binary."
        case .unsupportedMagic(let magic):
            return String(format: "Unsupported Mach-O magic: 0x%08X", magic)
        case .missingArm64Slice:
            return "Universal (fat) binary does not contain an arm64 slice."
        case .truncatedLoadCommand(let idx):
            return "Truncated load command at index \(idx)."
        case .insufficientHeaderPadding(let needed, let available):
            return "Insufficient Mach-O header padding to inject LC_LOAD_DYLIB (need \(needed) bytes, have \(available))."
        case .missingBuildVersion:
            return "Mach-O binary does not contain LC_BUILD_VERSION."
        }
    }
}

public struct BuildVersionInfo: Codable, Equatable {
    public let platform: UInt32
    public let minOS: UInt32
    public let sdk: UInt32

    public var platformName: String {
        switch platform {
        case 1: return "macOS"
        case 2: return "iOS"
        case 3: return "tvOS"
        case 4: return "watchOS"
        case 5: return "bridgeOS"
        case 6: return "macCatalyst"
        case 7: return "iOSSimulator"
        default: return "unknown(\(platform))"
        }
    }

    public static func formatVersion(_ v: UInt32) -> String {
        let major = (v >> 16) & 0xFFFF
        let minor = (v >> 8) & 0xFF
        let patch = v & 0xFF
        return patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }

    public static func encodeVersion(major: UInt32, minor: UInt32, patch: UInt32 = 0) -> UInt32 {
        return ((major & 0xFFFF) << 16) | ((minor & 0xFF) << 8) | (patch & 0xFF)
    }
}

public struct MachOInfo: Codable, Equatable {
    public let sliceOffset: Int
    public let sliceSize: Int
    public let cpuType: Int32
    public let fileType: UInt32
    public let isEncrypted: Bool
    public let cryptID: UInt32?
    public let buildVersions: [BuildVersionInfo]
    public let hasLegacyMinIPhoneOS: Bool
    public let hasCodeSignature: Bool
    public let linkedDylibs: [String]
    public let rpaths: [String]
    public let headerPaddingBytes: Int
}

public enum MachOInspector {
    public static let platformMacOS: UInt32 = 1
    public static let platformIOS: UInt32 = 2
    public static let platformMacCatalyst: UInt32 = 6

    private static let cpuTypeArm64: Int32 = 0x0100000C
    private static let lcSize = MemoryLayout<load_command>.size
    private static let header64Size = MemoryLayout<mach_header_64>.size

    /// Inspects a Mach-O binary buffer (thin 64-bit or fat containing arm64).
    public static func inspect(data: Data) throws -> MachOInfo {
        let (sliceOffset, sliceSize) = try locateArm64OrThin64Slice(in: data)
        guard sliceSize >= header64Size, sliceOffset + sliceSize <= data.count else {
            throw MachOError.fileTooSmall
        }

        let header = data.readStruct(mach_header_64.self, at: sliceOffset)
        guard header.magic == MH_MAGIC_64 else {
            throw MachOError.unsupportedMagic(header.magic)
        }

        var cursor = sliceOffset + header64Size
        let cmdsEnd = cursor + Int(header.sizeofcmds)
        guard cmdsEnd <= sliceOffset + sliceSize else {
            throw MachOError.fileTooSmall
        }

        var cryptID: UInt32?
        var buildVersions: [BuildVersionInfo] = []
        var hasLegacyMinIPhoneOS = false
        var hasCodeSignature = false
        var linkedDylibs: [String] = []
        var rpaths: [String] = []
        var firstSectionOffset: Int = sliceSize

        for i in 0..<Int(header.ncmds) {
            guard cursor + lcSize <= cmdsEnd else {
                throw MachOError.truncatedLoadCommand(index: i)
            }
            let lc = data.readStruct(load_command.self, at: cursor)
            let cmdSize = Int(lc.cmdsize)
            guard cmdSize >= lcSize, cursor + cmdSize <= cmdsEnd else {
                throw MachOError.truncatedLoadCommand(index: i)
            }

            switch lc.cmd {
            case UInt32(LC_ENCRYPTION_INFO_64):
                if cmdSize >= MemoryLayout<encryption_info_command_64>.size {
                    let enc = data.readStruct(encryption_info_command_64.self, at: cursor)
                    cryptID = enc.cryptid
                }
            case UInt32(LC_BUILD_VERSION):
                if cmdSize >= MemoryLayout<build_version_command>.size {
                    let bv = data.readStruct(build_version_command.self, at: cursor)
                    buildVersions.append(
                        BuildVersionInfo(platform: bv.platform, minOS: bv.minos, sdk: bv.sdk)
                    )
                }
            case UInt32(LC_VERSION_MIN_IPHONEOS):
                hasLegacyMinIPhoneOS = true
            case UInt32(LC_CODE_SIGNATURE):
                hasCodeSignature = true
            case UInt32(LC_LOAD_DYLIB), UInt32(LC_LOAD_WEAK_DYLIB), UInt32(LC_REEXPORT_DYLIB):
                if cmdSize >= MemoryLayout<dylib_command>.size {
                    let dc = data.readStruct(dylib_command.self, at: cursor)
                    if let name = data.readCString(at: cursor + Int(dc.dylib.name.offset), limit: cursor + cmdSize) {
                        linkedDylibs.append(name)
                    }
                }
            case UInt32(LC_RPATH):
                if cmdSize >= MemoryLayout<rpath_command>.size {
                    let rc = data.readStruct(rpath_command.self, at: cursor)
                    if let path = data.readCString(at: cursor + Int(rc.path.offset), limit: cursor + cmdSize) {
                        rpaths.append(path)
                    }
                }
            case UInt32(LC_SEGMENT_64):
                if cmdSize >= MemoryLayout<segment_command_64>.size {
                    let seg = data.readStruct(segment_command_64.self, at: cursor)
                    let nsects = Int(seg.nsects)
                    var sectCursor = cursor + MemoryLayout<segment_command_64>.size
                    for _ in 0..<nsects {
                        if sectCursor + MemoryLayout<section_64>.size <= cursor + cmdSize {
                            let sect = data.readStruct(section_64.self, at: sectCursor)
                            if sect.offset > 0 && Int(sect.offset) < firstSectionOffset {
                                firstSectionOffset = Int(sect.offset)
                            }
                        }
                        sectCursor += MemoryLayout<section_64>.size
                    }
                }
            default:
                break
            }
            cursor += cmdSize
        }

        let headerEndOffset = header64Size + Int(header.sizeofcmds)
        let padding = max(0, firstSectionOffset - headerEndOffset)

        return MachOInfo(
            sliceOffset: sliceOffset,
            sliceSize: sliceSize,
            cpuType: header.cputype,
            fileType: header.filetype,
            isEncrypted: (cryptID ?? 0) != 0,
            cryptID: cryptID,
            buildVersions: buildVersions,
            hasLegacyMinIPhoneOS: hasLegacyMinIPhoneOS,
            hasCodeSignature: hasCodeSignature,
            linkedDylibs: linkedDylibs,
            rpaths: rpaths,
            headerPaddingBytes: padding
        )
    }

    /// Rewrites LC_BUILD_VERSION entries from iOS (2) to Mac Catalyst (6).
    /// Returns the number of load commands updated.
    @discardableResult
    public static func rewritePlatformToCatalyst(
        data: inout Data,
        minOS: UInt32 = BuildVersionInfo.encodeVersion(major: 14, minor: 0),
        sdk: UInt32 = BuildVersionInfo.encodeVersion(major: 14, minor: 0)
    ) throws -> Int {
        let info = try inspect(data: data)
        let sliceOffset = info.sliceOffset
        let header = data.readStruct(mach_header_64.self, at: sliceOffset)
        var cursor = sliceOffset + header64Size
        let cmdsEnd = cursor + Int(header.sizeofcmds)
        var updated = 0

        for i in 0..<Int(header.ncmds) {
            guard cursor + lcSize <= cmdsEnd else {
                throw MachOError.truncatedLoadCommand(index: i)
            }
            let lc = data.readStruct(load_command.self, at: cursor)
            let cmdSize = Int(lc.cmdsize)
            if lc.cmd == UInt32(LC_BUILD_VERSION), cmdSize >= MemoryLayout<build_version_command>.size {
                var bv = data.readStruct(build_version_command.self, at: cursor)
                if bv.platform == platformIOS {
                    bv.platform = platformMacCatalyst
                    if bv.minos < minOS { bv.minos = minOS }
                    if bv.sdk < sdk { bv.sdk = sdk }
                    data.writeStruct(bv, at: cursor)
                    updated += 1
                }
            }
            cursor += cmdSize
        }

        if info.buildVersions.isEmpty {
            throw MachOError.missingBuildVersion
        }
        return updated
    }

    /// Injects an `LC_LOAD_DYLIB` entry (e.g. `@rpath/BootShim.dylib`) into a 64-bit Mach-O
    /// if there is sufficient header padding. Idempotent: returns `false` if already present.
    @discardableResult
    public static func injectLoadDylib(
        data: inout Data,
        dylibPath: String,
        weak: Bool = false
    ) throws -> Bool {
        let info = try inspect(data: data)
        if info.linkedDylibs.contains(dylibPath) {
            return false
        }

        let nameOffset = MemoryLayout<dylib_command>.size
        let pathBytes = Array(dylibPath.utf8) + [0]
        let rawSize = nameOffset + pathBytes.count
        // 8-byte alignment for 64-bit Mach-O load commands
        let alignedSize = (rawSize + 7) & ~7

        guard info.headerPaddingBytes >= alignedSize else {
            throw MachOError.insufficientHeaderPadding(needed: alignedSize, available: info.headerPaddingBytes)
        }

        let sliceOffset = info.sliceOffset
        var header = data.readStruct(mach_header_64.self, at: sliceOffset)
        let insertOffset = sliceOffset + header64Size + Int(header.sizeofcmds)

        var cmd = dylib_command(
            cmd: weak ? UInt32(LC_LOAD_WEAK_DYLIB) : UInt32(LC_LOAD_DYLIB),
            cmdsize: UInt32(alignedSize),
            dylib: dylib(
                name: lc_str(offset: UInt32(nameOffset)),
                timestamp: 2,
                current_version: 0x00010000,
                compatibility_version: 0x00010000
            )
        )

        // Zero-fill aligned region then write header + path
        data.replaceSubrange(insertOffset..<(insertOffset + alignedSize), with: Data(repeating: 0, count: alignedSize))
        data.writeStruct(cmd, at: insertOffset)
        data.replaceSubrange((insertOffset + nameOffset)..<(insertOffset + nameOffset + pathBytes.count), with: pathBytes)

        header.ncmds += 1
        header.sizeofcmds += UInt32(alignedSize)
        data.writeStruct(header, at: sliceOffset)
        return true
    }

    /// Ensures `@executable_path/Frameworks` or custom rpath exists in the Mach-O header.
    @discardableResult
    public static func injectRPath(data: inout Data, rpath: String) throws -> Bool {
        let info = try inspect(data: data)
        if info.rpaths.contains(rpath) {
            return false
        }

        let pathOffset = MemoryLayout<rpath_command>.size
        let pathBytes = Array(rpath.utf8) + [0]
        let alignedSize = ((pathOffset + pathBytes.count) + 7) & ~7

        guard info.headerPaddingBytes >= alignedSize else {
            throw MachOError.insufficientHeaderPadding(needed: alignedSize, available: info.headerPaddingBytes)
        }

        let sliceOffset = info.sliceOffset
        var header = data.readStruct(mach_header_64.self, at: sliceOffset)
        let insertOffset = sliceOffset + header64Size + Int(header.sizeofcmds)

        let cmd = rpath_command(
            cmd: UInt32(LC_RPATH),
            cmdsize: UInt32(alignedSize),
            path: lc_str(offset: UInt32(pathOffset))
        )

        data.replaceSubrange(insertOffset..<(insertOffset + alignedSize), with: Data(repeating: 0, count: alignedSize))
        data.writeStruct(cmd, at: insertOffset)
        data.replaceSubrange((insertOffset + pathOffset)..<(insertOffset + pathOffset + pathBytes.count), with: pathBytes)

        header.ncmds += 1
        header.sizeofcmds += UInt32(alignedSize)
        data.writeStruct(header, at: sliceOffset)
        return true
    }

    private static func locateArm64OrThin64Slice(in data: Data) throws -> (offset: Int, size: Int) {
        guard data.count >= 8 else { throw MachOError.fileTooSmall }
        let magic = data.readStruct(UInt32.self, at: 0)

        if magic == MH_MAGIC_64 {
            return (0, data.count)
        }

        if magic == FAT_MAGIC || magic == FAT_CIGAM {
            let needsSwap = (magic == FAT_CIGAM)
            let fatHeader = data.readStruct(fat_header.self, at: 0)
            let nfat = needsSwap ? Int(UInt32(bigEndian: fatHeader.nfat_arch)) : Int(fatHeader.nfat_arch)
            var cursor = MemoryLayout<fat_header>.size
            for _ in 0..<nfat {
                guard cursor + MemoryLayout<fat_arch>.size <= data.count else {
                    throw MachOError.fileTooSmall
                }
                let arch = data.readStruct(fat_arch.self, at: cursor)
                let cputype = needsSwap ? Int32(bitPattern: UInt32(bigEndian: UInt32(bitPattern: arch.cputype))) : arch.cputype
                let offset = needsSwap ? Int(UInt32(bigEndian: arch.offset)) : Int(arch.offset)
                let size = needsSwap ? Int(UInt32(bigEndian: arch.size)) : Int(arch.size)
                if cputype == cpuTypeArm64 {
                    return (offset, size)
                }
                cursor += MemoryLayout<fat_arch>.size
            }
            throw MachOError.missingArm64Slice
        }

        throw MachOError.unsupportedMagic(magic)
    }
}

extension Data {
    func readStruct<T>(_ type: T.Type, at offset: Int) -> T {
        return withUnsafeBytes { raw in
            raw.loadUnaligned(fromByteOffset: offset, as: T.self)
        }
    }

    mutating func writeStruct<T>(_ value: T, at offset: Int) {
        var copy = value
        Swift.withUnsafeBytes(of: &copy) { bytes in
            replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        }
    }

    func readCString(at offset: Int, limit: Int) -> String? {
        guard offset >= 0, offset < limit, limit <= count else { return nil }
        let slice = self[offset..<limit]
        if let zero = slice.firstIndex(of: 0) {
            return String(decoding: self[offset..<zero], as: UTF8.self)
        }
        return String(decoding: slice, as: UTF8.self)
    }
}
