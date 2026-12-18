#!/bin/zsh
# Compila o app nativo e instala em ~/Applications/Retrouve.app (só ferramentas de linha de comando, sem Xcode).
set -e
cd "$(dirname "$0")"

swift build -c release

STAGE=build/Retrouve.app
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources/Fonts"
cp .build/release/Retrouve "$STAGE/Contents/MacOS/Retrouve"
cp Info.plist "$STAGE/Contents/Info.plist"
cp Resources/Fonts/*.ttf "$STAGE/Contents/Resources/Fonts/"
cp Resources/ceu.jpg Resources/AppIcon.icns "$STAGE/Contents/Resources/"
codesign --force --sign - --timestamp=none "$STAGE"

DEST="$HOME/Applications/Retrouve.app"
mkdir -p "$HOME/Applications"
ditto "$STAGE" "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
echo "Instalado em $DEST"
