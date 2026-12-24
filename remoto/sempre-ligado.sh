#!/bin/zsh
# Deixa o motor do Retrouve sempre ligado no Mac (para abrir pelo iPhone ou por outro PC).
# Uso:  remoto/sempre-ligado.sh          liga (e volta sozinho depois de reiniciar o Mac)
#       remoto/sempre-ligado.sh desligar desliga e volta ao normal (o app liga e desliga o motor)
#
# O motor continua só em 127.0.0.1: quem leva até os outros aparelhos é o Tailscale (ver README).
# Enquanto o Mac estiver na tomada, ele não dorme sozinho (caffeinate -s); na bateria, dorme normal.
set -e
LABEL=com.retrouve.motor
PLIST=~/Library/LaunchAgents/$LABEL.plist
PROJ=${0:A:h:h}
LOGS=~/Library/Logs/Retrouve

if [[ "$1" == "desligar" ]]; then
  launchctl bootout gui/$UID/$LABEL 2>/dev/null || true
  rm -f $PLIST
  echo "Motor sempre ligado: desligado."
  exit 0
fi

mkdir -p $LOGS ~/Library/LaunchAgents
cat > $PLIST <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/caffeinate</string><string>-s</string>
    <string>$PROJ/.venv/bin/retrouve</string><string>serve</string>
  </array>
  <key>WorkingDirectory</key><string>$PROJ</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>HF_HUB_OFFLINE</key><string>1</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$LOGS/motor.log</string>
  <key>StandardErrorPath</key><string>$LOGS/motor.log</string>
</dict>
</plist>
PL
launchctl bootout gui/$UID/$LABEL 2>/dev/null || true
launchctl bootstrap gui/$UID $PLIST
echo "Motor sempre ligado. Teste: http://localhost:8790"
