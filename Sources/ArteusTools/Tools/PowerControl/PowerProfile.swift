import Foundation

/// Representa as configurações de energia de uma fonte (bateria ou carregador).
/// Os campos numéricos são em minutos, onde `0` significa "nunca".
struct PowerProfile: Equatable {
    var sleep: Int = 0              // pmset: sleep         (dormir do sistema)
    var displaySleep: Int = 0       // pmset: displaysleep  (desligar a tela)
    var diskSleep: Int = 0          // pmset: disksleep     (dormir do disco)

    var powerNap: Bool = false      // pmset: powernap
    var lowPowerMode: Bool = false  // pmset: lowpowermode
    var tcpKeepAlive: Bool = true   // pmset: tcpkeepalive
    var wakeOnNetwork: Bool = false // pmset: womp          (só no carregador)
    var ttysKeepAwake: Bool = true  // pmset: ttyskeepawake
    var standby: Bool = false       // pmset: standby
    var reduceBrightness: Bool = false // pmset: lessbright (só na bateria)

    var hibernateMode: Int = 3      // pmset: hibernatemode (0 / 3 / 25)

    /// Resumo curto para o topo do cartão.
    var summary: String {
        if sleep == 0 { return "Nunca dorme" }
        return "Dorme após \(sleep) min de inatividade"
    }

    // MARK: - Presets

    static let neverSleep = PowerProfile(
        sleep: 0, displaySleep: 0, diskSleep: 0,
        powerNap: false, lowPowerMode: false, tcpKeepAlive: true,
        wakeOnNetwork: false, ttysKeepAwake: true, standby: false,
        reduceBrightness: false, hibernateMode: 3
    )

    static let appleDefaultBattery = PowerProfile(
        sleep: 5, displaySleep: 2, diskSleep: 10,
        powerNap: false, lowPowerMode: false, tcpKeepAlive: true,
        wakeOnNetwork: false, ttysKeepAwake: true, standby: true,
        reduceBrightness: true, hibernateMode: 3
    )

    static let appleDefaultAC = PowerProfile(
        sleep: 10, displaySleep: 10, diskSleep: 10,
        powerNap: true, lowPowerMode: false, tcpKeepAlive: true,
        wakeOnNetwork: true, ttysKeepAwake: true, standby: true,
        reduceBrightness: false, hibernateMode: 3
    )
}
