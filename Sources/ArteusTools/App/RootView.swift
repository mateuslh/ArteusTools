import SwiftUI

/// Janela principal: sidebar de ferramentas + área de detalhe.
struct RootView: View {
    @EnvironmentObject private var registry: ToolRegistry
    @EnvironmentObject private var app: AppState

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 240, ideal: 264, max: 320)
        } detail: {
            DetailView()
        }
        .navigationSplitViewStyle(.balanced)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject private var registry: ToolRegistry
    @EnvironmentObject private var app: AppState

    var body: some View {
        List(selection: $app.selection) {
            Label("Início", systemImage: "square.grid.2x2.fill")
                .tag(AppState.homeID)

            ForEach(registry.populatedCategories) { category in
                let tools = registry.tools(matching: app.search, in: category)
                if !tools.isEmpty {
                    Section(category.label) {
                        ForEach(tools, id: \.id) { tool in
                            SidebarRow(tool: tool).tag(tool.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $app.search, placement: .sidebar, prompt: "Buscar ferramenta")
        .safeAreaInset(edge: .top) { sidebarHeader }
        #if os(macOS)
        .safeAreaInset(edge: .bottom) { sidebarFooter }
        #endif
    }

    #if os(macOS)
    private var sidebarFooter: some View {
        SettingsLink {
            Label("Widgets & barra de menus", systemImage: "menubar.rectangle")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
    #endif

    private var sidebarHeader: some View {
        HStack(spacing: 10) {
            ArteusMark(size: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text("Arteus Tools").font(.headline)
                Text("Central de ferramentas").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct SidebarRow: View {
    let tool: any Tool
    var body: some View {
        Label {
            Text(tool.title)
        } icon: {
            ToolIcon(systemImage: tool.systemImage, tint: tool.tint, size: 20)
        }
    }
}

// MARK: - Detalhe

struct DetailView: View {
    @EnvironmentObject private var registry: ToolRegistry
    @EnvironmentObject private var app: AppState

    var body: some View {
        Group {
            if app.isHome {
                HubHomeView()
            } else if let tool = registry.tool(id: app.selection) {
                tool.makeView()
                    .id(tool.id)
            } else {
                HubHomeView()
            }
        }
        .frame(minWidth: Platform.isMac ? 380 : nil, maxWidth: .infinity, maxHeight: .infinity)
    }
}
