#!/bin/bash
# Restaura um backup feito pelo scripts/04-backup.sh. Serve para:
#   - recuperar o piloto depois de um problema no Mac;
#   - migrar para outro computador ou para um servidor na nuvem
#     (instale com 01-instalar.sh lá e rode este script com a pasta do backup).
#
# ATENÇÃO: substitui TODOS os dados atuais do Zammad pelos do backup.
#
# Uso: scripts/06-restaurar-backup.sh "/Volumes/BACKUP/zammad-backup/20261201033000"
set -euo pipefail
source "$(dirname "$0")/lib.sh"

exigir_macos
exigir_instalacao
garantir_docker

pasta="${1:-}"
[ -n "$pasta" ] && [ -d "$pasta" ] || falhar "Informe a pasta de um backup. Ex.: scripts/06-restaurar-backup.sh \"/Volumes/BACKUP/zammad-backup/20261201033000\""
pasta="$(cd "$pasta" && pwd)"
db=$(ls -1 "$pasta"/*_zammad_db.psql.gz 2>/dev/null | sort | tail -n 1 || true)
arquivos=$(ls -1 "$pasta"/*_zammad_files.tar.gz 2>/dev/null | sort | tail -n 1 || true)
[ -n "$db" ] || falhar "Não achei o arquivo *_zammad_db.psql.gz em $pasta"
gzip -t "$db" || falhar "O arquivo do banco está corrompido: $db"
[ -n "$arquivos" ] || aviso "Não achei o arquivo de anexos (*_zammad_files.tar.gz); só o banco será restaurado."

titulo "Restaurar backup"
echo "Backup: $pasta"
echo "Isto APAGA os dados atuais deste Zammad e coloca os do backup no lugar."
confirmar "Tem certeza?" || { echo "Cancelado."; exit 1; }

info "Parando o Zammad..."
dc down

info "Preparando os arquivos para a restauração..."
dc run --rm --no-deps -T -v "$pasta":/importar:ro zammad-backup \
  sh -c 'rm -rf /var/tmp/zammad/restore && mkdir -p /var/tmp/zammad/restore && cp /importar/*_zammad_*.gz /var/tmp/zammad/restore/'

info "Subindo o Zammad; a restauração roda automaticamente antes de ele abrir..."
dc up --detach
porta=$(ler_env "$ZAMMAD_DIR/.env" NGINX_EXPOSE_PORT); porta=${porta:-8080}
if esperar_http "http://localhost:$porta" 1200; then
  ok "Restauração concluída. Zammad respondendo em http://localhost:$porta"
  echo "Os usuários e senhas agora são os do backup."
else
  erro "O Zammad não voltou em 20 minutos. Veja: cd $ZAMMAD_DIR && docker compose logs zammad-backup --tail 50"
  exit 1
fi
