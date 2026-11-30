#!/bin/bash
# Instala o Zammad (helpdesk) no Mac usando o Docker Desktop e o
# zammad-docker-compose oficial. Pode ser rodado de novo sem estragar nada:
# o que já existe é mantido.
#
# Uso: scripts/01-instalar.sh
set -euo pipefail
source "$(dirname "$0")/lib.sh"

exigir_macos

titulo "1/6 Checando o Mac"
if eh_macos; then
  versao=$(sw_vers -productVersion)
  maior=${versao%%.*}
  [ "$maior" -ge 13 ] || falhar "macOS $versao é antigo demais. O Docker Desktop atual pede macOS 13 (Ventura) ou mais novo."
  ok "macOS $versao"

  arq=$(uname -m)
  case "$arq" in
    arm64)  ok "Processador Apple Silicon (arm64): a imagem oficial do Zammad tem versão arm64" ;;
    x86_64) ok "Processador Intel (x86_64)" ;;
    *)      falhar "Processador não reconhecido: $arq" ;;
  esac

  ram_gb=$(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))
  if [ "$ram_gb" -lt 8 ]; then
    falhar "O Mac tem ${ram_gb} GB de memória. O Zammad precisa de pelo menos 8 GB no Mac (o ideal são 16 GB)."
  elif [ "$ram_gb" -lt 16 ]; then
    aviso "O Mac tem ${ram_gb} GB de memória. Funciona para o piloto, mas evite deixar outros programas pesados abertos."
  else
    ok "Memória: ${ram_gb} GB"
  fi

  livre_gb=$(df -g "$HOME" | awk 'NR==2 {print $4}')
  [ "$livre_gb" -ge 30 ] || falhar "Só há ${livre_gb} GB livres no disco. Libere pelo menos 30 GB e rode de novo."
  ok "Disco livre: ${livre_gb} GB"

  if ! xcode-select -p >/dev/null 2>&1; then
    aviso "Faltam as Ferramentas de Linha de Comando da Apple (trazem o git)."
    xcode-select --install >/dev/null 2>&1 || true
    falhar "Uma janela da Apple foi aberta para instalar. Clique em Instalar, espere terminar e rode este script de novo."
  fi
fi
command -v git  >/dev/null 2>&1 || falhar "git não encontrado. Rode: xcode-select --install"
command -v curl >/dev/null 2>&1 || falhar "curl não encontrado."
ok "git e curl disponíveis"

titulo "2/6 Checando o Docker Desktop"
if ! command -v docker >/dev/null 2>&1 && [ ! -d /Applications/Docker.app ]; then
  erro "Docker Desktop não está instalado."
  echo "  1. Baixe em https://www.docker.com/products/docker-desktop/"
  if eh_macos && [ "$(uname -m)" = "arm64" ]; then
    echo "     Escolha 'Download for Mac - Apple Silicon'."
  else
    echo "     Escolha 'Download for Mac - Intel Chip'."
  fi
  echo "  2. Abra o arquivo .dmg, arraste o Docker para Aplicativos e abra o app."
  echo "  3. Aceite os termos (uso em empresa com mais de 250 pessoas ou receita acima de US\$10 mi exige assinatura paga do Docker)."
  echo "  4. Rode este script de novo."
  exit 1
fi
garantir_docker

compose_versao=$(docker compose version --short 2>/dev/null | sed 's/^v//')
[ -n "$compose_versao" ] || falhar "O 'docker compose' não respondeu. Atualize o Docker Desktop."
menor=$(printf '%s\n%s\n' "2.23.1" "$compose_versao" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)
[ "$menor" = "2.23.1" ] || falhar "Docker Compose $compose_versao é antigo. O Zammad pede 2.23.1 ou mais novo: atualize o Docker Desktop."
ok "Docker Compose $compose_versao"

mem_docker_gb=$(( $(docker info --format '{{.MemTotal}}') / 1024 / 1024 / 1024 ))
if [ "$mem_docker_gb" -lt 6 ]; then
  aviso "O Docker está limitado a ${mem_docker_gb} GB de memória. Recomendo pelo menos 6 GB:"
  echo "  Docker Desktop > Settings (engrenagem) > Resources > Memory limit > 6 GB ou mais > Apply & restart."
  confirmar "Continuar mesmo assim?" || exit 1
else
  ok "Memória disponível para o Docker: ${mem_docker_gb} GB"
fi

titulo "3/6 Baixando o zammad-docker-compose oficial"
mkdir -p "$MAXXLOG_DIR" "$LOG_DIR"
if [ -d "$ZAMMAD_DIR/.git" ]; then
  ok "Já existe em $ZAMMAD_DIR (mantido)"
else
  git clone --quiet "$ZAMMAD_COMPOSE_REPO" "$ZAMMAD_DIR"
  (cd "$ZAMMAD_DIR" && git -c advice.detachedHead=false checkout --quiet "$ZAMMAD_COMPOSE_COMMIT")
  ok "Baixado em $ZAMMAD_DIR (versão testada ${ZAMMAD_COMPOSE_COMMIT:0:7})"
fi

titulo "4/6 Criando a configuração (.env)"
ENV_FILE="$ZAMMAD_DIR/.env"
if [ -f "$ENV_FILE" ] && grep -q '^POSTGRES_PASS=' "$ENV_FILE"; then
  ok ".env já existe (mantido, a senha do banco não muda)"
else
  senha_db=$(openssl rand -hex 20)
  cat > "$ENV_FILE" <<ENV
# Gerado por scripts/01-instalar.sh em $(date '+%d/%m/%Y %H:%M').
# NÃO apague: a senha do banco abaixo vale para os dados já criados.
TZ=America/Sao_Paulo
RESTART=always
POSTGRES_PASS=$senha_db
NGINX_EXPOSE_PORT=8080
# Backup interno do Zammad: todo dia às 03:00, guardando 7 dias dentro do Docker.
# O scripts/04-backup.sh copia para fora do Mac (disco externo ou Drive).
BACKUP_TIME=03:00
HOLD_DAYS=7
ENV
  chmod 600 "$ENV_FILE"
  ok ".env criado com senha aleatória para o banco de dados"
fi

if [ ! -f "$MAXXLOG_ENV" ]; then
  cat > "$MAXXLOG_ENV" <<ENV
# Configuração dos scripts Maxxlog (não é do Zammad).
# Pasta para onde o backup diário é copiado. Defina com: scripts/04-backup.sh --destino "/Volumes/SEU-DISCO/zammad-backup"
BACKUP_DESTINO=
# Quantos dias de backup manter no destino.
BACKUP_RETENCAO_DIAS=30
ENV
  chmod 600 "$MAXXLOG_ENV"
fi

titulo "5/6 Baixando as imagens e subindo o Zammad"
porta=$(ler_env "$ENV_FILE" NGINX_EXPOSE_PORT); porta=${porta:-8080}
if ! dc ps --status running --quiet 2>/dev/null | grep -q . ; then
  if command -v lsof >/dev/null 2>&1 && lsof -nP -iTCP:"$porta" -sTCP:LISTEN >/dev/null 2>&1; then
    falhar "A porta $porta já está em uso por outro programa. Feche-o ou troque NGINX_EXPOSE_PORT em $ENV_FILE."
  fi
fi
info "Isso pode levar de 5 a 15 minutos na primeira vez (cerca de 3 GB de download)..."
dc pull --quiet
dc up --detach
ok "Containers iniciados"

titulo "6/6 Esperando o Zammad responder"
info "Na primeira vez o Zammad prepara o banco e a busca; leva de 3 a 10 minutos."
if esperar_http "http://localhost:$porta" 900; then
  ok "Zammad respondendo em http://localhost:$porta"
else
  erro "O Zammad não respondeu em 15 minutos."
  echo "  Veja o que está acontecendo com: scripts/02-verificar.sh"
  echo "  E os registros com: cd $ZAMMAD_DIR && docker compose logs --tail 50"
  exit 1
fi

titulo "Instalação concluída"
cat <<MSG
Próximos passos (detalhes no INSTALACAO.md):
  1. Abra http://localhost:$porta no navegador e crie a conta de administrador.
  2. Rode scripts/00-preparar-energia.sh para o Mac não dormir.
  3. Rode scripts/05-configurar-zammad.sh para criar o grupo EBA35, os status e os SLAs.
  4. Rode scripts/03-configurar-tunel.sh para ter o endereço HTTPS público.
  5. Rode scripts/04-backup.sh --destino "<pasta>" e depois scripts/04-backup.sh --agendar.
  6. Confira tudo com scripts/02-verificar.sh.
MSG
