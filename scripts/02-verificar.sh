#!/bin/bash
# Confere se o piloto está saudável: Docker, containers, acesso local e
# público, energia do Mac, backup e espaço em disco. Não muda nada.
#
# Uso: scripts/02-verificar.sh
# Termina com código 0 se está tudo certo, 1 se há algum ERRO.
set -uo pipefail
source "$(dirname "$0")/lib.sh"

exigir_macos
erros=0; avisos=0
e()  { erro "$*"; erros=$((erros + 1)); }
a()  { aviso "$*"; avisos=$((avisos + 1)); }

titulo "Docker"
if ! command -v docker >/dev/null 2>&1; then
  e "Docker não instalado"
elif ! docker_rodando; then
  e "Docker Desktop não está aberto. Abra o app Docker (ou rode: open -a Docker)."
else
  ok "Docker rodando ($(docker version --format '{{.Server.Version}}' 2>/dev/null))"
fi

titulo "Zammad"
if [ ! -f "$ZAMMAD_DIR/docker-compose.yml" ]; then
  e "Zammad não instalado em $ZAMMAD_DIR (rode scripts/01-instalar.sh)"
elif docker_rodando; then
  ENV_FILE="$ZAMMAD_DIR/.env"
  esperados="zammad-elasticsearch zammad-memcached zammad-nginx zammad-postgresql zammad-railsserver zammad-redis zammad-scheduler zammad-websocket zammad-backup"
  if [ -n "$(ler_env "$ENV_FILE" CLOUDFLARE_TUNNEL_TOKEN)" ]; then esperados="$esperados cloudflare-tunnel"; fi
  rodando=$(dc ps --status running --services 2>/dev/null)
  for servico in $esperados; do
    if printf '%s\n' "$rodando" | grep -qx "$servico"; then
      estado=$(dc ps --format '{{.Service}} {{.Status}}' 2>/dev/null | awk -v s="$servico" '$1==s {$1=""; print}')
      case "$estado" in
        *unhealthy*) e "$servico rodando, mas com problema ($estado)" ;;
        *)           ok "$servico:$estado" ;;
      esac
    else
      e "$servico parado. Tente: cd $ZAMMAD_DIR && docker compose up -d"
    fi
  done
  init=$(dc ps -a --format '{{.Service}} {{.Status}}' 2>/dev/null | awk '$1=="zammad-init" {$1=""; print}')
  case "$init" in
    *"Exited (0)"*) ok "zammad-init terminou sem erro (normal ficar parado)" ;;
    *Up*)           a "zammad-init ainda está preparando o Zammad; espere alguns minutos" ;;
    *)              e "zammad-init com problema:$init. Veja: cd $ZAMMAD_DIR && docker compose logs zammad-init --tail 50" ;;
  esac

  porta=$(ler_env "$ENV_FILE" NGINX_EXPOSE_PORT); porta=${porta:-8080}
  codigo=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://localhost:$porta" || true)
  case "$codigo" in
    200|301|302) ok "Acesso no Mac: http://localhost:$porta" ;;
    *) e "http://localhost:$porta não respondeu (código '$codigo')" ;;
  esac

  fqdn=$(ler_env "$ENV_FILE" ZAMMAD_FQDN)
  if [ -n "$fqdn" ]; then
    codigo=$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "https://$fqdn" || true)
    case "$codigo" in
      200|301|302) ok "Acesso público: https://$fqdn" ;;
      *) e "https://$fqdn não respondeu (código '$codigo'). Veja: cd $ZAMMAD_DIR && docker compose logs cloudflare-tunnel --tail 30" ;;
    esac
  else
    a "Túnel HTTPS ainda não configurado (scripts/03-configurar-tunel.sh). Só funciona neste Mac."
  fi
fi

if eh_macos; then
  titulo "Energia do Mac"
  sono=$(pmset -g | awk '$1=="sleep" {print $2}')
  [ "$sono" = "0" ] && ok "Mac configurado para não dormir" || e "O Mac dorme após ${sono:-?} min. Rode scripts/00-preparar-energia.sh"
  reinicio=$(pmset -g | awk '$1=="autorestart" {print $2}')
  [ "$reinicio" = "1" ] && ok "Liga sozinho após queda de energia" || a "Não liga sozinho após queda de energia (scripts/00-preparar-energia.sh)"
  if pmset -g batt 2>/dev/null | grep -q "InternalBattery"; then
    pmset -g batt | grep -q "AC Power" && ok "Notebook na tomada" || e "Notebook está na BATERIA. Ligue na tomada."
  fi
  ajustes_docker="$HOME/Library/Group Containers/group.com.docker/settings-store.json"
  if [ -f "$ajustes_docker" ]; then
    grep -q '"AutoStart": *true' "$ajustes_docker" && ok "Docker abre sozinho ao iniciar a sessão" \
      || a "Docker não abre sozinho. Docker Desktop > Settings > General > 'Start Docker Desktop when you sign in'"
  fi
fi

titulo "Backup"
destino=$(ler_env "$MAXXLOG_ENV" BACKUP_DESTINO)
if [ -z "$destino" ]; then
  e "Destino do backup não definido (scripts/04-backup.sh --destino \"<pasta>\")"
else
  if [ -f "$MAXXLOG_DIR/ultimo-backup-ok" ]; then
    ultimo=$(cat "$MAXXLOG_DIR/ultimo-backup-ok")
    idade_h=$(( ( $(date +%s) - $(stat -f %m "$MAXXLOG_DIR/ultimo-backup-ok" 2>/dev/null || stat -c %Y "$MAXXLOG_DIR/ultimo-backup-ok") ) / 3600 ))
    if [ "$idade_h" -le 26 ]; then
      ok "Último backup copiado para fora em $ultimo (há ${idade_h}h)"
    else
      e "Último backup copiado para fora em $ultimo (há ${idade_h}h). Veja $LOG_DIR/backup.log"
    fi
  else
    e "Nenhum backup copiado para fora ainda. Rode scripts/04-backup.sh"
  fi
  [ -d "$destino" ] && ok "Destino acessível: $destino" || e "Destino inacessível: $destino (disco desconectado?)"
fi
if eh_macos; then
  if launchctl print "gui/$(id -u)/br.com.maxxlog.helpdesk.backup" >/dev/null 2>&1; then
    ok "Backup diário agendado (03:30)"
  else
    e "Backup diário NÃO agendado (scripts/04-backup.sh --agendar)"
  fi
fi

titulo "Disco"
if eh_macos; then livre_gb=$(df -g "$HOME" | awk 'NR==2 {print $4}'); else livre_gb=$(df -BG "$HOME" | awk 'NR==2 {gsub("G","",$4); print $4}'); fi
if [ "$livre_gb" -lt 10 ]; then e "Só ${livre_gb} GB livres no disco"; elif [ "$livre_gb" -lt 20 ]; then a "${livre_gb} GB livres no disco"; else ok "${livre_gb} GB livres no disco"; fi

titulo "Resumo"
if [ "$erros" -eq 0 ] && [ "$avisos" -eq 0 ]; then
  ok "Tudo certo."
elif [ "$erros" -eq 0 ]; then
  aviso "$avisos aviso(s), nenhum erro."
else
  erro "$erros erro(s) e $avisos aviso(s). Corrija os itens [ERRO] acima."
fi
[ "$erros" -eq 0 ]
