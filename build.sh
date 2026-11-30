#!/bin/bash
# Compila o Arteus Tools e monta o pacote Arteus Tools.app
set -euo pipefail

cd "$(dirname "$0")"

BUNDLE="Arteus Tools.app"

echo "==> Compilando (release)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)"

echo "==> Montando $BUNDLE..."
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS"
mkdir -p "$BUNDLE/Contents/Resources"

cp "$BIN_PATH/ArteusTools" "$BUNDLE/Contents/MacOS/ArteusTools"
cp Info.plist "$BUNDLE/Contents/Info.plist"

# Assinatura ad-hoc: evita avisos e permite os dialogos de administrador.
codesign --force --deep --sign - "$BUNDLE" 2>/dev/null || true

echo "==> Pronto: $(pwd)/$BUNDLE"
echo "    Abra com: open \"$(pwd)/$BUNDLE\""

# ./build.sh --install  → copia para /Applications e abre
if [[ "${1:-}" == "--install" ]]; then
    echo "==> Instalando em /Applications..."
    osascript -e 'tell application id "com.arteus.tools" to quit' 2>/dev/null || true
    sleep 1
    pkill -f "$BUNDLE/Contents/MacOS/ArteusTools" 2>/dev/null || true
    sleep 1
    rm -rf "/Applications/$BUNDLE"
    cp -R "$BUNDLE" "/Applications/$BUNDLE"
    open "/Applications/$BUNDLE"
    echo "==> Instalado: /Applications/$BUNDLE"
fi
