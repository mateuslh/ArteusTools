import SwiftUI

@MainActor
final class PowerViewModel: ObservableObject {
    @Published var battery = PowerProfile()
    @Published var ac = PowerProfile()

    @Published var statusMessage: String = ""
    @Published var isError: Bool = false
    @Published var isBusy: Bool = false
    @Published var passwordless: Bool = false

    private var savedBattery = PowerProfile()
    private var savedAC = PowerProfile()

    var hasUnsavedChanges: Bool {
        battery != savedBattery || ac != savedAC
    }

    func load() {
        passwordless = PMSetManager.isPasswordlessEnabled()
        do {
            let current = try PMSetManager.readCurrent()
            battery = current.battery
            ac = current.ac
            savedBattery = current.battery
            savedAC = current.ac
            isError = false
            statusMessage = "Configurações atuais carregadas."
        } catch {
            isError = true
            statusMessage = error.localizedDescription
        }
    }

    func apply() {
        isBusy = true
        statusMessage = "Aguardando autenticação…"
        isError = false

        let batterySnapshot = battery
        let acSnapshot = ac

        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try PMSetManager.apply(battery: batterySnapshot, ac: acSnapshot)
                }.value
                savedBattery = batterySnapshot
                savedAC = acSnapshot
                isError = false
                statusMessage = "Configurações aplicadas com sucesso."
            } catch let error as PMSetManager.PMError {
                isError = true
                statusMessage = error.localizedDescription
            } catch {
                isError = true
                statusMessage = error.localizedDescription
            }
            isBusy = false
        }
    }

    func revert() {
        battery = savedBattery
        ac = savedAC
        statusMessage = "Alterações descartadas."
        isError = false
    }

    func applyNeverSleep() {
        battery = .neverSleep
        ac = .neverSleep
    }

    func applyAppleDefaults() {
        battery = .appleDefaultBattery
        ac = .appleDefaultAC
    }

    func togglePasswordless() {
        isBusy = true
        isError = false
        let enabling = !passwordless
        statusMessage = enabling ? "Aguardando autenticação…" : "Removendo dispensa de senha…"

        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    if enabling {
                        try PMSetManager.enablePasswordless()
                    } else {
                        try PMSetManager.disablePasswordless()
                    }
                }.value
                passwordless = PMSetManager.isPasswordlessEnabled()
                if enabling && passwordless {
                    statusMessage = "Senha dispensada. As próximas alterações serão aplicadas sem senha."
                } else if !enabling {
                    statusMessage = "Dispensa de senha removida. Voltará a pedir senha ao aplicar."
                } else {
                    isError = true
                    statusMessage = "Não foi possível ativar a dispensa de senha."
                }
            } catch let error as PMSetManager.PMError {
                isError = true
                statusMessage = error.localizedDescription
                passwordless = PMSetManager.isPasswordlessEnabled()
            } catch {
                isError = true
                statusMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}
