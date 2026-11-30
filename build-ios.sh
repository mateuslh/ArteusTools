#!/bin/bash
# Compila o Arteus Tools para iOS.
#   ./build-ios.sh            → compila para o simulador (sem assinatura)
#   ./build-ios.sh --device   → compila, assina e instala no iPhone conectado
#                               (requer conta Apple em Xcode ▸ Ajustes ▸ Contas)
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null || { echo "Instale o xcodegen: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

if [[ "${1:-}" == "--device" ]]; then
    TEAM="${ARTEUS_TEAM_ID:-$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null | grep -oE 'teamID = [A-Z0-9]+' | head -1 | awk '{print $3}')}"
    if [[ -z "$TEAM" ]]; then
        echo "Nenhum time de desenvolvimento encontrado."
        echo "Abra o Xcode ▸ Ajustes ▸ Contas, entre com seu Apple ID e rode de novo"
        echo "(ou defina ARTEUS_TEAM_ID=XXXXXXXXXX)."
        exit 1
    fi
    DEVICE="$(xcrun devicectl list devices 2>/dev/null | awk '/available \(paired\)/ {print $(NF-2); exit}')"
    [[ -n "$DEVICE" ]] || { echo "Nenhum iPhone pareado/conectado."; exit 1; }

    echo "==> Compilando para o aparelho (time $TEAM)..."
    xcodebuild -project ArteusTools.xcodeproj -scheme ArteusToolsiOS \
        -configuration Release -destination "generic/platform=iOS" \
        -derivedDataPath .build/ios -allowProvisioningUpdates \
        DEVELOPMENT_TEAM="$TEAM" build | grep -E 'error:|BUILD' || true
    APP=".build/ios/Build/Products/Release-iphoneos/Arteus Tools.app"
    echo "==> Instalando no iPhone ($DEVICE)..."
    xcrun devicectl device install app --device "$DEVICE" "$APP"
    xcrun devicectl device process launch --device "$DEVICE" com.arteus.tools.ios || true
else
    echo "==> Compilando para o simulador..."
    xcodebuild -project ArteusTools.xcodeproj -scheme ArteusToolsiOS \
        -sdk iphonesimulator -configuration Debug -derivedDataPath .build/ios \
        CODE_SIGNING_ALLOWED=NO build | grep -E 'error:|BUILD'
    echo "==> App: .build/ios/Build/Products/Debug-iphonesimulator/Arteus Tools.app"
fi
