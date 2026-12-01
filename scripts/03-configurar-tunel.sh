#!/bin/bash
# Publica o Zammad na internet com HTTPS pelo Cloudflare Tunnel, sem abrir portas
# no roteador. Usa o cenário oficial scenarios/add-cloudflare-tunnel.yml do
# zammad-docker-compose: o túnel roda como mais um container.
#
# Antes de rodar, crie o túnel no painel da Cloudflare (passo 6 do INSTALACAO.md)
# e tenha em mãos o TOKEN do túnel e o ENDEREÇO (ex.: helpdesk.seudominio.com.br).
#
# Uso: scripts/03-configurar-tunel.sh               pergunta token e endereço
#      scripts/03-configurar-tunel.sh --desativar   volta a funcionar só no Mac
set -euo pipefail
source "$(dirname "$0")/lib.sh"

exigir_macos
exigir_instalacao
garantir_docker
ENV_FILE="$ZAMMAD_DIR/.env"
LOCAL_YML="$ZAMMAD_DIR/local/maxxlog-acesso-local.yml"

if [ "${1:-}" = "--desativar" ]; then
  titulo "Desativando o túnel"
  for chave in COMPOSE_FILE CLOUDFLARE_TUNNEL_TOKEN ZAMMAD_FQDN ZAMMAD_HTTP_TYPE; do
    tmp=$(mktemp); grep -v -E "^$chave=" "$ENV_FILE" > "$tmp" || true; cat "$tmp" > "$ENV_FILE"; rm -f "$tmp"
  done
  dc up --detach --remove-orphans
  porta=$(ler_env "$ENV_FILE" NGINX_EXPOSE_PORT); porta=${porta:-8080}
  if esperar_http "http://localhost:$porta" 600 \
     && dc exec -T -e MAXXLOG_FQDN="localhost:$porta" zammad-railsserver bundle exec rails r \
          "Setting.set('fqdn', ENV.fetch('MAXXLOG_FQDN')); Setting.set('http_type', 'http')" >/dev/null 2>&1; then
    ok "Zammad voltou a gerar links com http://localhost:$porta"
  else
    aviso "Não consegui ajustar os links do Zammad. Faça à mão: Configurações > Sistema > Base > FQDN = localhost:$porta e Tipo HTTP = http"
  fi
  ok "Túnel desativado. O Zammad segue em http://localhost:$porta (só neste Mac)"
  exit 0
fi

titulo "Dados do túnel"
cat <<MSG
Você precisa de duas coisas do painel da Cloudflare (Zero Trust > Networks > Tunnels):
  1. O TOKEN do túnel: o texto longo depois de 'cloudflared service install' (começa com eyJ).
  2. O ENDEREÇO público configurado em 'Public Hostname' (ex.: helpdesk.seudominio.com.br),
     apontando para o serviço  HTTP  zammad-nginx:8080
MSG
echo
printf 'Cole o TOKEN (não aparece na tela) e tecle Enter: '
read -rs token; echo
token=$(printf '%s' "$token" | tr -d '[:space:]')
case "$token" in
  *"service install"*) falhar "Cole só o token, sem 'cloudflared service install'." ;;
  eyJ*) ;;
  "") falhar "Token vazio." ;;
  *) aviso "O token normalmente começa com 'eyJ'. Confira se colou o texto certo."; confirmar "Continuar?" || exit 1 ;;
esac

printf 'Endereço público (ex.: helpdesk.seudominio.com.br): '
read -r fqdn
# sed -E: o sed do macOS não entende "\?" sem ele.
fqdn=$(printf '%s' "$fqdn" | tr -d '[:space:]' | sed -E -e 's#^https?://##' -e 's#/.*$##')
case "$fqdn" in
  *.*) ;;
  *) falhar "Endereço inválido: '$fqdn'." ;;
esac

titulo "Gravando a configuração"
gravar_env "$ENV_FILE" CLOUDFLARE_TUNNEL_TOKEN "$token"
gravar_env "$ENV_FILE" ZAMMAD_FQDN "$fqdn"
gravar_env "$ENV_FILE" ZAMMAD_HTTP_TYPE "https"
# O cenário do túnel tira a porta 8080 do Mac; o arquivo local devolve, só para
# este Mac (127.0.0.1), para os scripts de verificação e para emergências.
mkdir -p "$ZAMMAD_DIR/local"
cat > "$LOCAL_YML" <<'YML'
# Criado por scripts/03-configurar-tunel.sh: mantém http://localhost:8080
# funcionando no próprio Mac mesmo com o túnel ligado (não fica exposto na rede).
services:
  zammad-nginx:
    ports:
      - "127.0.0.1:${NGINX_EXPOSE_PORT:-8080}:${NGINX_PORT:-8080}"
YML
gravar_env "$ENV_FILE" COMPOSE_FILE "docker-compose.yml:scenarios/add-cloudflare-tunnel.yml:local/maxxlog-acesso-local.yml"
ok "Token, endereço e cenário do túnel gravados em $ENV_FILE"

titulo "Reiniciando o Zammad com o túnel"
dc pull --quiet cloudflare-tunnel
dc up --detach --remove-orphans
ok "Containers atualizados"

titulo "Testando"
porta=$(ler_env "$ENV_FILE" NGINX_EXPOSE_PORT); porta=${porta:-8080}
if esperar_http "http://localhost:$porta" 600; then
  ok "Zammad respondendo no Mac"
else
  aviso "O Zammad ainda não respondeu no Mac. Rode scripts/02-verificar.sh em alguns minutos."
fi
sleep 5
# ZAMMAD_FQDN só vale na primeira instalação; para uma instalação já feita,
# grava o endereço direto nas configurações do Zammad (usado nos links).
if dc exec -T -e MAXXLOG_FQDN="$fqdn" zammad-railsserver bundle exec rails r \
     "Setting.set('fqdn', ENV.fetch('MAXXLOG_FQDN')); Setting.set('http_type', 'https')" >/dev/null 2>&1; then
  ok "Zammad configurado para gerar links com https://$fqdn"
else
  aviso "Não consegui gravar o endereço no Zammad. Faça à mão: Configurações > Sistema > Base > FQDN = $fqdn e Tipo HTTP = https"
fi
if dc logs --tail 30 cloudflare-tunnel 2>&1 | grep -qi "Registered tunnel connection"; then
  ok "Túnel conectado à Cloudflare"
else
  aviso "Ainda não vi o túnel conectar. Confira o token e veja: cd $ZAMMAD_DIR && docker compose logs cloudflare-tunnel"
fi
if esperar_http "https://$fqdn" 120; then
  ok "Acesso público funcionando: https://$fqdn"
else
  aviso "https://$fqdn ainda não respondeu. Pode levar alguns minutos para o DNS propagar."
  echo "  Confira no painel da Cloudflare se o Public Hostname aponta para HTTP zammad-nginx:8080."
fi
