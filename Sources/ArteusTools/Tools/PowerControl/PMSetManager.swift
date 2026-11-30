import Foundation

/// Camada que lê e escreve as configurações de energia usando `pmset`.
enum PMSetManager {

    enum PMError: LocalizedError {
        case readFailed(String)
        case applyFailed(String)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .readFailed(let m): return "Falha ao ler as configurações: \(m)"
            case .applyFailed(let m): return "Falha ao aplicar as configurações: \(m)"
            case .cancelled: return "Operação cancelada."
            }
        }
    }

    // MARK: - Leitura

    static func readCurrent() throws -> (battery: PowerProfile, ac: PowerProfile) {
        let output = try runPmset(["-g", "custom"])
        return parse(output)
    }

    static func parse(_ output: String) -> (battery: PowerProfile, ac: PowerProfile) {
        var battery = PowerProfile()
        var ac = PowerProfile()

        enum Section { case none, battery, ac }
        var section: Section = .none

        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Battery Power") { section = .battery; continue }
            if line.hasPrefix("AC Power") { section = .ac; continue }
            if line.isEmpty { continue }

            let tokens = line.split(separator: " ").map(String.init)
            guard tokens.count >= 2, let value = tokens.last else { continue }
            let key = tokens.dropLast().joined(separator: " ")

            switch section {
            case .battery: apply(key: key, value: value, to: &battery)
            case .ac: apply(key: key, value: value, to: &ac)
            case .none: break
            }
        }
        return (battery, ac)
    }

    private static func apply(key: String, value: String, to profile: inout PowerProfile) {
        let intValue = Int(value) ?? 0
        let boolValue = intValue != 0
        switch key {
        case "sleep": profile.sleep = intValue
        case "displaysleep": profile.displaySleep = intValue
        case "disksleep": profile.diskSleep = intValue
        case "powernap": profile.powerNap = boolValue
        case "lowpowermode": profile.lowPowerMode = boolValue
        case "tcpkeepalive": profile.tcpKeepAlive = boolValue
        case "womp": profile.wakeOnNetwork = boolValue
        case "ttyskeepawake": profile.ttysKeepAwake = boolValue
        case "standby": profile.standby = boolValue
        case "lessbright": profile.reduceBrightness = boolValue
        case "hibernatemode": profile.hibernateMode = intValue
        default: break
        }
    }

    // MARK: - Escrita

    static let sudoersPath = "/etc/sudoers.d/arteus-powercontrol"

    /// Aplica os dois perfis. Tenta `sudo -n` (sem senha); se não, usa o diálogo
    /// nativo de administrador (uma única autenticação para os dois perfis).
    static func apply(battery: PowerProfile, ac: PowerProfile) throws {
        let batteryArgs = arguments(prefix: "-b", profile: battery, isAC: false)
        let acArgs = arguments(prefix: "-c", profile: ac, isAC: true)

        if runSudoNoPrompt(batteryArgs) && runSudoNoPrompt(acArgs) {
            return
        }

        let shellCommand =
            "/usr/bin/pmset " + batteryArgs.joined(separator: " ") +
            " ; /usr/bin/pmset " + acArgs.joined(separator: " ")
        try runWithAdminPrivileges(shellCommand)
    }

    private static func arguments(prefix: String, profile: PowerProfile, isAC: Bool) -> [String] {
        var parts = [
            prefix,
            "sleep", "\(profile.sleep)",
            "displaysleep", "\(profile.displaySleep)",
            "disksleep", "\(profile.diskSleep)",
            "powernap", profile.powerNap ? "1" : "0",
            "lowpowermode", profile.lowPowerMode ? "1" : "0",
            "tcpkeepalive", profile.tcpKeepAlive ? "1" : "0",
            "ttyskeepawake", profile.ttysKeepAwake ? "1" : "0",
            "standby", profile.standby ? "1" : "0",
            "hibernatemode", "\(profile.hibernateMode)",
        ]
        if isAC {
            parts += ["womp", profile.wakeOnNetwork ? "1" : "0"]
        } else {
            parts += ["lessbright", profile.reduceBrightness ? "1" : "0"]
        }
        return parts
    }

    // MARK: - Dispensar senha (sudoers)

    static func isPasswordlessEnabled() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", "/usr/bin/pmset", "-g"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    static func enablePasswordless() throws {
        let user = NSUserName()
        let line = "\(user) ALL=(ALL) NOPASSWD: /usr/bin/pmset"
        let cmd =
            "/bin/echo '\(line)' > \(sudoersPath) && " +
            "/usr/sbin/chown root:wheel \(sudoersPath) && " +
            "/bin/chmod 440 \(sudoersPath) && " +
            "( /usr/sbin/visudo -cf \(sudoersPath) >/dev/null 2>&1 || /bin/rm -f \(sudoersPath) )"
        try runWithAdminPrivileges(cmd)
    }

    static func disablePasswordless() throws {
        try runWithAdminPrivileges("/bin/rm -f \(sudoersPath)")
    }

    private static func runSudoNoPrompt(_ pmsetArgs: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", "/usr/bin/pmset"] + pmsetArgs
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // MARK: - Execução

    private static func runPmset(_ args: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw PMError.readFailed(error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 {
            throw PMError.readFailed(text)
        }
        return text
    }

    /// Executa um comando de shell como administrador (diálogo nativo de senha).
    /// Todos os tokens são gerados internamente (identificadores e inteiros).
    private static func runWithAdminPrivileges(_ shellCommand: String) throws {
        let script = "do shell script \"\(shellCommand)\" with administrator privileges"
        guard let appleScript = NSAppleScript(source: script) else {
            throw PMError.applyFailed("Não foi possível construir o script.")
        }
        var errorDict: NSDictionary?
        appleScript.executeAndReturnError(&errorDict)
        if let errorDict = errorDict {
            let code = errorDict[NSAppleScript.errorNumber] as? Int
            if code == -128 { throw PMError.cancelled }
            let message = errorDict[NSAppleScript.errorMessage] as? String ?? "Erro desconhecido."
            throw PMError.applyFailed(message)
        }
    }
}
