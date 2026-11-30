import SwiftUI

/// Histórico de seguidores/seguindo a partir dos exports oficiais do Instagram.
struct InstagramTrackerTool: Tool {
    let id = "instagram-tracker"
    let title = "Seguidores do Instagram"
    let summary = "Importe os exports do Instagram e veja quem começou ou deixou de te seguir ao longo do tempo."
    let systemImage = "person.2.fill"
    let tint = Color.pink
    let category = ToolCategory.utilities

    func makeView() -> AnyView {
        AnyView(InstagramTrackerView())
    }
}
