import Foundation
import IOKit

/// Minimal read-only client for the Apple System Management Controller (AppleSMC).
///
/// On Apple silicon Macs the SMC exposes calibrated power telemetry as 32-bit floats.
/// Reading keys does NOT require root. Keys used by StudioWatt (verified on Mac17,14 / M5 Max):
///   PDTR – DC In Total: power delivered by the internal PSU to the logic board (W)
///   PSTR – System Total: power consumed by the system rails (W)
final class SMC {
    // Layout mirrors the kernel's SMCParamStruct (80 bytes). The explicit `padding`
    // compensates for Swift packing KeyInfo to 9 bytes where C pads it to 12.
    private struct Vers { var major: UInt8 = 0; var minor: UInt8 = 0; var build: UInt8 = 0; var reserved: UInt8 = 0; var release: UInt16 = 0 }
    private struct PLimit { var version: UInt16 = 0; var length: UInt16 = 0; var cpuPLimit: UInt32 = 0; var gpuPLimit: UInt32 = 0; var memPLimit: UInt32 = 0 }
    private struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0 }
    private typealias Bytes32 = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                                 UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                                 UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                                 UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)
    private struct Param {
        var key: UInt32 = 0
        var vers = Vers()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: Bytes32 = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                              0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private static let kernelIndexSMC: UInt32 = 2
    private static let cmdReadBytes: UInt8 = 5
    private static let cmdReadIndex: UInt8 = 8
    private static let cmdReadKeyInfo: UInt8 = 9

    private static let typeFloat = fourCC("flt ")
    private static let typeUInt8 = fourCC("ui8 ")
    private static let typeUInt16 = fourCC("ui16")
    private static let typeUInt32 = fourCC("ui32")
    private static let typeSP78 = fourCC("sp78")   // Intel: signed 7.8 fixed point (temps)
    private static let typeFPE2 = fourCC("fpe2")   // Intel: unsigned 14.2 fixed point (fans)

    private var connection: io_connect_t = 0
    private var infoCache: [UInt32: KeyInfo] = [:]

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    static func fourCC(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    static func string(fromFourCC v: UInt32) -> String {
        let bytes = [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }

    /// Total number of keys the SMC exposes.
    func keyCount() -> Int {
        Int(readDouble("#KEY") ?? 0)
    }

    /// The four-character key name at `index` (0..<keyCount()).
    func key(at index: Int) -> String? {
        var input = Param()
        input.data8 = SMC.cmdReadIndex
        input.data32 = UInt32(index)
        guard let out = call(&input) else { return nil }
        return SMC.string(fromFourCC: out.key)
    }

    /// All keys whose name starts with one of `prefixes` and that currently read a value in `range`.
    func discoverKeys(prefixes: [String], range: ClosedRange<Double>) -> [String] {
        let count = keyCount()
        guard count > 0 else { return [] }
        var found: [String] = []
        for i in 0..<count {
            guard let name = key(at: i), prefixes.contains(where: { name.hasPrefix($0) }),
                  let v = readDouble(name), range.contains(v) else { continue }
            found.append(name)
        }
        return found
    }

    private func call(_ input: inout Param) -> Param? {
        var output = Param()
        var outputSize = MemoryLayout<Param>.stride
        let kr = IOConnectCallStructMethod(connection, SMC.kernelIndexSMC,
                                           &input, MemoryLayout<Param>.stride,
                                           &output, &outputSize)
        guard kr == kIOReturnSuccess, output.result == 0 else { return nil }
        return output
    }

    private func info(for key: UInt32) -> KeyInfo? {
        if let cached = infoCache[key] { return cached }
        var input = Param()
        input.key = key
        input.data8 = SMC.cmdReadKeyInfo
        guard let out = call(&input) else { return nil }
        infoCache[key] = out.keyInfo
        return out.keyInfo
    }

    /// Reads a numeric SMC key. Returns nil if the key is absent or of an unsupported type.
    func readDouble(_ name: String) -> Double? {
        let key = SMC.fourCC(name)
        guard let info = info(for: key), info.dataSize > 0, info.dataSize <= 32 else { return nil }
        var input = Param()
        input.key = key
        input.keyInfo.dataSize = info.dataSize
        input.data8 = SMC.cmdReadBytes
        guard var out = call(&input) else { return nil }
        let bytes: [UInt8] = withUnsafeBytes(of: &out.bytes) { Array($0.prefix(Int(info.dataSize))) }

        switch info.dataType {
        case SMC.typeFloat where bytes.count == 4:
            // Apple silicon SMC floats are little-endian IEEE-754.
            return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case SMC.typeUInt8 where bytes.count >= 1:
            return Double(bytes[0])
        case SMC.typeUInt16 where bytes.count >= 2:
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case SMC.typeUInt32 where bytes.count >= 4:
            return Double(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        case SMC.typeSP78 where bytes.count >= 2:
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        case SMC.typeFPE2 where bytes.count >= 2:
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        default:
            return nil
        }
    }
}
