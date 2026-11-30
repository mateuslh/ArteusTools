# Arteus Tools

Hub nativo de macOS (SwiftUI) para reunir várias ferramentas de sistema em um
único app, com navegação em sidebar estilo Ajustes do Sistema.

## Compilar e rodar

```bash
./build.sh                 # gera "Arteus Tools.app"
./build.sh --install       # gera, copia para /Applications e abre
open "Arteus Tools.app"
```

Requisitos: Xcode/Swift (macOS 13+).

## Importação do Instagram

O botão **Importar** abre um modal com duas origens: API, usando a sessão do
Instagram no app, ou arquivos ZIP, pastas e JSONs do export. É possível escolher
somente seguidores, somente seguindo ou as duas listas, configurar pausas,
paginação e novas tentativas, nomear a listagem e controlar duplicatas. Para
arquivos, o modal mostra uma prévia e permite definir a data antes de salvar.
As preferências de importação são lembradas para a próxima vez.

O modal estima o tempo via API a partir das quantidades informadas (preenchidas
com a última coleta, quando disponível), das páginas e das pausas configuradas.
A API só é recomendada quando toda a faixa estimada fica abaixo de 30 minutos;
para previsões maiores ou desconhecidas, a indicação é importar o export.
O progresso mostra o tempo decorrido e a previsão restante. Esperas adicionais
pedidas pelo Instagram podem prolongar a duração. O guia de exportação fica
somente no modal de importação.

Importações parciais preservam a última coleta da outra lista. Cada lista é
comparada com sua própria coleta anterior; relações entre contas só aparecem
depois que ambas tiverem sido importadas. Arrastar arquivos também abre o modal.

Execute `swift test` para verificar o parser, importações parciais, persistência
e duplicatas. O download real requer login no Instagram.

## Arquitetura

O app é um **hub de plugins**. Cada ferramenta é um módulo independente que
conforma ao protocolo `Tool`; o `ToolRegistry` é a única fonte da verdade sobre
quais tools existem, e a navegação (`RootView`) monta a sidebar e o detalhe a
partir dele.

```
Sources/ArteusTools/
├── App/            # ciclo de vida, estado e navegação
│   ├── ArteusToolsApp.swift   # @main, injeta Registry + AppState
│   ├── AppState.swift         # seleção da sidebar / busca
│   ├── RootView.swift         # NavigationSplitView (sidebar + detalhe)
│   └── HubHomeView.swift      # home em grade de cartões
├── Core/           # contratos e infraestrutura
│   ├── Tool.swift             # protocolo Tool
│   ├── ToolCategory.swift     # categorias (seções)
│   ├── ToolRegistry.swift     # catálogo de tools  ← registre aqui
│   └── Theme.swift            # cores, ToolIcon
├── Components/     # UI reutilizável entre tools
│   └── SharedComponents.swift # SectionHeader, InfoButton, ToolFooter…
└── Tools/          # uma pasta por ferramenta
    ├── PowerControl/
    ├── InstagramTracker/      # histórico de seguidores a partir dos exports do Instagram
    └── SystemInfo/            # modelo mínimo de tool
```

## Como criar uma nova tool

1. Crie uma pasta em `Sources/ArteusTools/Tools/MinhaTool/`.
2. Crie a interface (uma `View` SwiftUI). Use `.navigationTitle(...)`,
   `.navigationSubtitle(...)` e `.toolbar { ... }` para ficar nativo.
3. Crie o tipo da ferramenta conformando a `Tool`:

   ```swift
   struct MinhaTool: Tool {
       let id = "minha-tool"
       let title = "Minha Ferramenta"
       let summary = "O que ela faz, em uma linha."
       let systemImage = "sparkles"          // SF Symbols
       let tint = Color.pink
       let category = ToolCategory.utilities
       func makeView() -> AnyView { AnyView(MinhaToolView()) }
   }
   ```

4. Registre em `Core/ToolRegistry.swift`:

   ```swift
   static func makeDefault() -> ToolRegistry {
       ToolRegistry(tools: [
           PowerControlTool(),
           SystemInfoTool(),
           MinhaTool(),        // ← adicione aqui
       ])
   }
   ```

Pronto: ela aparece automaticamente na sidebar, na busca e na home.
`SystemInfoTool` é o exemplo mais simples para copiar.
