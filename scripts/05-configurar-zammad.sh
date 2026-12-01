#!/bin/bash
# Aplica a configuração inicial do piloto no Zammad: grupos (base piloto,
# Qualidade, ADM), os status das 8 etapas, a criticidade, o calendário de
# atendimento, os SLAs por criticidade, os campos extras do chamado e a regra
# que exige causa raiz e data da baixa para concluir.
#
# Pode ser rodado de novo: atualiza o que já existe e não duplica nada.
#
# Uso: scripts/05-configurar-zammad.sh            base piloto EBA35
#      scripts/05-configurar-zammad.sh EBA16      outra base
set -euo pipefail
source "$(dirname "$0")/lib.sh"

exigir_macos
exigir_instalacao
garantir_docker

# Em maiúsculas, como o config/configuracao-inicial.rb grava o nome do grupo.
base=$(printf '%s' "${1:-EBA35}" | tr '[:lower:]' '[:upper:]')
case "$base" in
  *[!A-Za-z0-9_-]*|"") falhar "Código de base inválido: '$base'" ;;
esac

titulo "Configurando o Zammad para a base $base"
dc ps --status running --services 2>/dev/null | grep -qx zammad-railsserver \
  || falhar "O Zammad não está rodando. Rode scripts/01-instalar.sh (ou abra o Docker Desktop) e tente de novo."

info "Aplicando config/configuracao-inicial.rb (leva cerca de 1 minuto)..."
saida=$(mktemp)
status=0
dc exec -T -e BASE_PILOTO="$base" -e FUSO_HORARIO="America/Sao_Paulo" zammad-railsserver \
  bash -c 'cat > /tmp/maxxlog-configuracao.rb && bundle exec rails r /tmp/maxxlog-configuracao.rb' \
  < "$REPO_DIR/config/configuracao-inicial.rb" > "$saida" 2>&1 || status=$?
grep -v -E '^(I|W|D), \[|^-- add_column|^   -> ' "$saida" || true
rm -f "$saida"
[ "$status" -eq 0 ] || falhar "A configuração parou com erro (código $status). Veja as mensagens acima."

# Criar campos extras faz o Zammad reiniciar o railsserver; a checagem tenta
# por até 3 minutos para não acusar erro enquanto ele volta.
confirmado=0
for _ in $(seq 1 18); do
  if dc exec -T zammad-railsserver bundle exec rails r "exit(Group.exists?(name: '$base') ? 0 : 1)" >/dev/null 2>&1; then
    confirmado=1; break
  fi
  sleep 10
done
[ "$confirmado" -eq 1 ] || falhar "A configuração não foi aplicada (o grupo $base não existe). Veja as mensagens acima."
ok "Configuração aplicada. Recarregue o Zammad no navegador (Cmd+R) para ver os campos novos."
echo
echo "Falta fazer à mão (passo 8 do INSTALACAO.md): adicionar os monitores ao grupo $base,"
echo "os gatilhos de aviso e o escalonamento para a Qualidade."
