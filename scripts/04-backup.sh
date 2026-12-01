#!/bin/bash
# Backup do Zammad para fora do Mac (disco externo ou pasta do Google Drive).
#
# Faz um backup novo (banco de dados + anexos) com o serviço oficial
# zammad-backup e copia os arquivos para a pasta de destino, junto com o .env
# (que tem a senha do banco; o token da Cloudflare fica de fora). Apaga do destino os
# backups com mais de BACKUP_RETENCAO_DIAS dias.
#
# Uso:
#   scripts/04-backup.sh --destino "/Volumes/BACKUP/zammad-backup"   define o destino (uma vez)
#   scripts/04-backup.sh                                              faz um backup agora
#   scripts/04-backup.sh --agendar                                    agenda todo dia às 03:30
#   scripts/04-backup.sh --desagendar                                 remove o agendamento
#
# Exemplos de destino:
#   Disco externo:  /Volumes/NOME-DO-DISCO/zammad-backup
#   Google Drive:   "$HOME/Library/CloudStorage/GoogleDrive-SEU-EMAIL/Meu Drive/zammad-backup"
#                   (o app Google Drive para desktop precisa estar instalado e logado)
set -euo pipefail
source "$(dirname "$0")/lib.sh"

exigir_macos
ROTULO="br.com.maxxlog.helpdesk.backup"
PLIST="$HOME/Library/LaunchAgents/$ROTULO.plist"
SCRIPT="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

case "${1:-}" in
  --destino)
    destino="${2:-}"
    [ -n "$destino" ] || falhar "Informe a pasta. Ex.: scripts/04-backup.sh --destino \"/Volumes/BACKUP/zammad-backup\""
    mkdir -p "$destino" 2>/dev/null || falhar "Não consegui criar '$destino'. O disco está conectado? O caminho está certo?"
    [ -w "$destino" ] || falhar "Sem permissão de escrita em '$destino'."
    mkdir -p "$MAXXLOG_DIR"
    gravar_env "$MAXXLOG_ENV" BACKUP_DESTINO "$destino"
    ok "Destino do backup: $destino"
    echo "Agora rode um backup de teste: scripts/04-backup.sh"
    exit 0
    ;;
  --agendar)
    eh_macos || falhar "O agendamento usa o launchd do macOS."
    mkdir -p "$HOME/Library/LaunchAgents" "$LOG_DIR"
    cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$ROTULO</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$SCRIPT</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>MAXXLOG_DIR</key><string>$MAXXLOG_DIR</string>
    <key>PATH</key><string>/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>30</integer></dict>
  <key>StandardOutPath</key><string>$LOG_DIR/backup.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/backup.log</string>
</dict>
</plist>
PLIST
    launchctl bootout "gui/$(id -u)/$ROTULO" >/dev/null 2>&1 || true
    launchctl bootstrap "gui/$(id -u)" "$PLIST" || falhar "Não consegui registrar o agendamento no launchd."
    ok "Backup agendado para todo dia às 03:30 (registro em $LOG_DIR/backup.log)"
    echo "Se o Mac estiver desligado nesse horário, o backup roda quando ele voltar."
    exit 0
    ;;
  --desagendar)
    launchctl bootout "gui/$(id -u)/$ROTULO" >/dev/null 2>&1 || true
    rm -f "$PLIST"
    ok "Agendamento removido"
    exit 0
    ;;
  "") ;;
  *) falhar "Opção desconhecida: $1 (use --destino, --agendar ou --desagendar)" ;;
esac

# ---- Backup agora ----------------------------------------------------------
echo "=== Backup iniciado em $(date '+%d/%m/%Y %H:%M:%S')"
exigir_instalacao
destino=$(ler_env "$MAXXLOG_ENV" BACKUP_DESTINO)
retencao=$(ler_env "$MAXXLOG_ENV" BACKUP_RETENCAO_DIAS); retencao=${retencao:-30}
[ -n "$destino" ] || falhar "Destino não definido. Rode antes: scripts/04-backup.sh --destino \"<pasta>\""
case "$destino" in
  /Volumes/*)
    disco="/Volumes/$(printf '%s' "${destino#/Volumes/}" | cut -d/ -f1)"
    [ -d "$disco" ] || falhar "O disco externo $disco não está conectado. Conecte-o; o backup ficou só dentro do Docker hoje."
    ;;
esac
mkdir -p "$destino" || falhar "Não consegui acessar '$destino'."
garantir_docker

info "Gerando backup novo (banco de dados + anexos)..."
dc run --rm -T -e BACKUP_ONCE=true zammad-backup >/dev/null 2>&1 \
  || falhar "O serviço zammad-backup falhou. Veja: cd $ZAMMAD_DIR && docker compose run --rm -e BACKUP_ONCE=true zammad-backup"

# Pega o par de arquivos mais recente (mesmo carimbo de data/hora).
ultimo=$(dc exec -T zammad-backup sh -c 'ls -1 /var/tmp/zammad/ | grep "_zammad_db.psql.gz$" | sort | tail -n 1' | tr -d '\r')
[ -n "$ultimo" ] || falhar "Nenhum arquivo de backup encontrado dentro do Docker."
carimbo=${ultimo%%_zammad_db.psql.gz}

pasta="$destino/$carimbo"
mkdir -p "$pasta"
for arquivo in "${carimbo}_zammad_db.psql.gz" "${carimbo}_zammad_files.tar.gz"; do
  dc cp "zammad-backup:/var/tmp/zammad/$arquivo" "$pasta/$arquivo" >/dev/null 2>&1 \
    || falhar "Não consegui copiar $arquivo para $pasta."
done
# Copia o .env sem o token da Cloudflare: o token não é preciso para restaurar
# e não deve ir parar no disco externo ou no Drive.
grep -v -E '^CLOUDFLARE_TUNNEL_TOKEN=' "$ZAMMAD_DIR/.env" > "$pasta/zammad.env" || true
chmod 600 "$pasta/zammad.env"

# Confere se os arquivos copiados não estão vazios nem corrompidos.
tamanho_db=$(wc -c < "$pasta/${carimbo}_zammad_db.psql.gz" | tr -d ' ')
[ "$tamanho_db" -gt 1000 ] || falhar "O arquivo do banco ficou pequeno demais ($tamanho_db bytes). Backup suspeito."
gzip -t "$pasta/${carimbo}_zammad_db.psql.gz" || falhar "O arquivo do banco está corrompido."
gzip -t "$pasta/${carimbo}_zammad_files.tar.gz" || falhar "O arquivo de anexos está corrompido."
ok "Backup copiado para $pasta ($(du -sh "$pasta" | cut -f1))"

# Apaga do destino as pastas de backup antigas (formato AAAAMMDDHHMMSS).
apagados=$(find "$destino" -mindepth 1 -maxdepth 1 -type d -name '20[0-9][0-9]*' -mtime +"$retencao" \
  -print -exec rm -rf {} + 2>/dev/null | wc -l | tr -d ' ')
[ "$apagados" -gt 0 ] && info "$apagados backup(s) com mais de $retencao dias apagado(s) do destino"
date '+%Y-%m-%d %H:%M:%S' > "$MAXXLOG_DIR/ultimo-backup-ok"
echo "=== Backup concluído em $(date '+%d/%m/%Y %H:%M:%S')"
