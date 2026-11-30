import Foundation
#if os(iOS)
import UIKit
#endif

/// Coleta informações somente-leitura do sistema.
struct SystemSnapshot {
    var osVersion: String = "—"
    var hostName: String = "—"
    var model: String = "—"
    var chip: String = "—"
    var cores: String = "—"
    var memory: String = "—"
    var uptime: String = "—"
    var batteryLevel: String = "—"
    var batteryState: String = "—"
}

enum SystemInfoService {

    #if os(iOS)
    @MainActor
    static func snapshot() -> SystemSnapshot {
        var s = SystemSnapshot()
        let info = ProcessInfo.processInfo
        let device = UIDevice.current
        s.osVersion = "\(device.systemName) \(device.systemVersion)"
        s.hostName = device.name
        s.model = sysctlString("hw.machine")
        s.chip = device.model
        s.cores = "\(info.processorCount) núcleos"
        s.memory = formatBytes(info.physicalMemory)
        s.uptime = formatUptime(info.systemUptime)

        device.isBatteryMonitoringEnabled = true
        let level = device.batteryLevel
        s.batteryLevel = level < 0 ? "—" : "\(Int((level * 100).rounded()))%"
        switch device.batteryState {
        case .charging: s.batteryState = "Carregando"
        case .full: s.batteryState = "Carregada"
        case .unplugged: s.batteryState = "Na bateria"
        default: s.batteryState = "—"
        }
        return s
    }

    private static func sysctlString(_ key: String) -> String {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return "—" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return "—" }
        return String(cString: buf)
    }
    #else
    static func snapshot() -> SystemSnapshot {
        var s = SystemSnapshot()
        let info = ProcessInfo.processInfo

        s.osVersion = "macOS " + info.operatingSystemVersionString
            .replacingOccurrences(of: "Version ", with: "")
        s.hostName = Host.current().localizedName ?? info.hostName
        s.model = sysctl("hw.model")
        s.chip = firstNonEmpty(sysctl("machdep.cpu.brand_string"), sysctl("hw.model"))
        s.cores = "\(info.processorCount) núcleos"
        s.memory = formatBytes(info.physicalMemory)
        s.uptime = formatUptime(info.systemUptime)

        let battery = batteryInfo()
        s.batteryLevel = battery.level
        s.batteryState = battery.state
        return s
    }
    #endif

    // MARK: - Helpers

    private static func firstNonEmpty(_ values: String...) -> String {
        values.first { !$0.isEmpty && $0 != "—" } ?? "—"
    }

#if os(macOS)
    private static func sysctl(_ key: String) -> String {
        run("/usr/sbin/sysctl", ["-n", key])
    }
    #endif

    private static func formatBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        return String(format: "%.0f GB", gb.rounded())
    }

    private static func formatUptime(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        var parts: [String] = []
        if days > 0 { parts.append("\(days)d") }
        if hours > 0 { parts.append("\(hours)h") }
        parts.append("\(minutes)min")
        return parts.joined(separator: " ")
    }

    #if os(macOS)
    private static func batteryInfo() -> (level: String, state: String) {
        let output = run("/usr/bin/pmset", ["-g", "batt"])
        guard output.contains("InternalBattery") else {
            return ("Sem bateria", "Alimentado pela tomada")
        }
        // Ex.: "...  100%; charged; 0:00 remaining present: true"
        var level = "—"
        if let range = output.range(of: #"\d+%"#, options: .regularExpression) {
            level = String(output[range])
        }
        var state = "—"
        let lower = output.lowercased()
        if lower.contains("charged") { state = "Carregada" }
        else if lower.contains("charging") { state = "Carregando" }
        else if lower.contains("discharging") { state = "Na bateria" }
        else if lower.contains("ac attached") { state = "Ligada à tomada" }
        return (level, state)
    }

    private static func run(_ path: String, _ args: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "—" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "—" : text
    }
    #endif
}
