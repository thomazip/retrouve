#!/bin/zsh
# Compila o app nativo e instala em ~/Applications/Retrouve.app (só ferramentas de linha de comando, sem Xcode).
set -e
cd "$(dirname "$0")"

swift build -c release

STAGE=build/Retrouve.app
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources/Fonts"
cp .build/release/Retrouve "$STAGE/Contents/MacOS/Retrouve"
cp Info.plist "$STAGE/Contents/Info.plist"
cp Resources/Fonts/*.ttf "$STAGE/Contents/Resources/Fonts/"
cp Resources/AppIcon.icns "$STAGE/Contents/Resources/"
# pinturas de fundo: as mesmas da versão web (ferramentas/fundos.py)
UI=../src/retrouve/ui/img
rm -rf "$STAGE/Contents/Resources/Fundos"; mkdir -p "$STAGE/Contents/Resources/Fundos"
cp $UI/fundos.json $UI/ceu-constable.jpg $UI/fundo-*.jpg "$STAGE/Contents/Resources/Fundos/"
codesign --force --sign - --timestamp=none "$STAGE"

DEST="$HOME/Applications/Retrouve.app"
mkdir -p "$HOME/Applications"
# troca o pacote inteiro (com o app aberto, a versão nova vale na próxima vez que abrir)
rm -rf "$DEST"
ditto "$STAGE" "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
echo "Instalado em $DEST"
