#!/bin/bash
# Funções comuns aos scripts do piloto do helpdesk Maxxlog (Zammad no macOS).
# shellcheck disable=SC2034  # variáveis usadas pelos scripts que carregam este arquivo
# Compatível com o bash 3.2 que vem no macOS: nada de arrays associativos.
#
# Este arquivo é carregado pelos outros scripts com "source"; não rode direto.

# Pasta onde tudo é instalado. Pode ser trocada exportando MAXXLOG_DIR antes.
MAXXLOG_DIR="${MAXXLOG_DIR:-$HOME/maxxlog-helpdesk}"
ZAMMAD_DIR="$MAXXLOG_DIR/zammad-docker-compose"
MAXXLOG_ENV="$MAXXLOG_DIR/maxxlog.env"
LOG_DIR="$MAXXLOG_DIR/logs"

# Versão do zammad-docker-compose oficial que foi testada com estes scripts
# (commit de 30/11/2026, Zammad 7.3.0-0011). Trocar só depois de testar.
ZAMMAD_COMPOSE_REPO="https://github.com/zammad/zammad-docker-compose.git"
ZAMMAD_COMPOSE_COMMIT="67141451b6239190f7a616231bff20b8b0ccbd8a"

# Pasta deste repositório (onde estão scripts/ e config/).
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# O launchd e o Terminal nem sempre têm o Docker no PATH.
export PATH="$PATH:/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin"

if [ -t 1 ]; then
  C_VERDE=$'\033[32m'; C_AMARELO=$'\033[33m'; C_VERMELHO=$'\033[31m'; C_AZUL=$'\033[34m'; C_NEGRITO=$'\033[1m'; C_FIM=$'\033[0m'
else
  C_VERDE=""; C_AMARELO=""; C_VERMELHO=""; C_AZUL=""; C_NEGRITO=""; C_FIM=""
fi

titulo() { printf '\n%s== %s%s\n' "$C_NEGRITO" "$*" "$C_FIM"; }
info()   { printf '%s[..]%s %s\n' "$C_AZUL" "$C_FIM" "$*"; }
ok()     { printf '%s[OK]%s %s\n' "$C_VERDE" "$C_FIM" "$*"; }
aviso()  { printf '%s[AVISO]%s %s\n' "$C_AMARELO" "$C_FIM" "$*"; }
erro()   { printf '%s[ERRO]%s %s\n' "$C_VERMELHO" "$C_FIM" "$*" >&2; }
falhar() { erro "$*"; exit 1; }

# Pergunta sim/não. Uso: confirmar "Pergunta?" && fazer_algo
confirmar() {
  local resposta
  printf '%s [s/N] ' "$1"
  read -r resposta
  case "$resposta" in s|S|sim|SIM|Sim|y|Y) return 0 ;; *) return 1 ;; esac
}

# Os scripts são para macOS. MAXXLOG_TESTE_LINUX=1 só existe para testar em Linux.
exigir_macos() {
  if [ "$(uname -s)" != "Darwin" ] && [ "${MAXXLOG_TESTE_LINUX:-0}" != "1" ]; then
    falhar "Este script é para macOS. Sistema detectado: $(uname -s)."
  fi
}

eh_macos() { [ "$(uname -s)" = "Darwin" ]; }

# Lê uma variável de um arquivo .env (formato CHAVE=valor). Uso: ler_env arquivo CHAVE
ler_env() {
  [ -f "$1" ] || return 0
  { grep -E "^$2=" "$1" || true; } | tail -n 1 | cut -d= -f2-
}

# Grava/atualiza CHAVE=valor num arquivo .env sem depender do "sed -i" (que muda entre macOS e Linux).
gravar_env() {
  local arquivo="$1" chave="$2" valor="$3" tmp
  touch "$arquivo"
  tmp="$(mktemp)"
  grep -v -E "^$chave=" "$arquivo" > "$tmp" || true
  printf '%s=%s\n' "$chave" "$valor" >> "$tmp"
  cat "$tmp" > "$arquivo"
  rm -f "$tmp"
  chmod 600 "$arquivo"
}

docker_rodando() { docker info >/dev/null 2>&1; }

# Abre o Docker Desktop (se preciso) e espera até 3 minutos ele ficar pronto.
garantir_docker() {
  command -v docker >/dev/null 2>&1 || falhar "Docker não encontrado. Instale o Docker Desktop (veja o INSTALACAO.md, passo 2)."
  if docker_rodando; then return 0; fi
  if eh_macos; then
    info "Abrindo o Docker Desktop..."
    open -a Docker >/dev/null 2>&1 || falhar "Não consegui abrir o Docker Desktop. Abra o app Docker manualmente e rode de novo."
  fi
  local i=0
  while ! docker_rodando; do
    i=$((i + 1))
    [ "$i" -gt 90 ] && falhar "O Docker não ficou pronto em 3 minutos. Abra o Docker Desktop, espere a baleia parar de piscar e rode de novo."
    sleep 2
  done
  ok "Docker pronto"
}

exigir_instalacao() {
  [ -f "$ZAMMAD_DIR/docker-compose.yml" ] || falhar "Zammad não está instalado em $ZAMMAD_DIR. Rode antes: scripts/01-instalar.sh"
}

# docker compose sempre a partir da pasta do Zammad (o .env de lá define tudo).
dc() { (cd "$ZAMMAD_DIR" && docker compose "$@"); }

# Espera a URL responder (HTTP 200/302). Uso: esperar_http URL segundos
esperar_http() {
  local url="$1" limite="$2" inicio codigo
  inicio=$(date +%s)
  while true; do
    codigo=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url" || true)
    case "$codigo" in 200|301|302) return 0 ;; esac
    [ $(( $(date +%s) - inicio )) -ge "$limite" ] && return 1
    sleep 5
  done
}
