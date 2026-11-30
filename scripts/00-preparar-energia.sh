#!/bin/bash
# Ajusta a energia do macOS para o Mac funcionar como servidor do piloto:
# não dormir, voltar sozinho depois de queda de energia e acordar pela rede.
# Pede a senha de administrador do Mac (sudo).
#
# Uso: scripts/00-preparar-energia.sh            aplica os ajustes
#      scripts/00-preparar-energia.sh --desfazer volta ao padrão de fábrica da Apple
set -uo pipefail
source "$(dirname "$0")/lib.sh"

if ! eh_macos; then
  falhar "Este script é só para macOS."
fi

if [ "${1:-}" = "--desfazer" ]; then
  titulo "Voltando a energia ao padrão de fábrica"
  sudo pmset restoredefaults && ok "Ajustes de energia restaurados" || falhar "Não consegui restaurar."
  exit 0
fi

titulo "Ajustes de energia para o Mac ficar sempre ligado"
info "O macOS vai pedir a senha de administrador deste Mac."
sudo -v || falhar "Sem permissão de administrador. Peça a quem administra este Mac para rodar o script."

# Cada ajuste é aplicado separado: alguns não existem em todos os modelos.
aplicar() {
  local descricao="$1"; shift
  if sudo pmset -a "$@" >/dev/null 2>&1; then
    ok "$descricao"
  else
    aviso "$descricao: não suportado neste modelo (ignorado)"
  fi
}
aplicar "Nunca dormir (sistema)"              sleep 0
aplicar "Nunca desligar o disco"              disksleep 0
aplicar "Tela apaga após 10 min (pode)"       displaysleep 10
aplicar "Sem modo de espera profundo"         standby 0
aplicar "Sem desligamento automático"         autopoweroff 0
aplicar "Sem Power Nap"                       powernap 0
aplicar "Acordar com acesso pela rede"        womp 1
aplicar "Ligar sozinho após queda de energia" autorestart 1

if sudo systemsetup -setrestartfreeze on >/dev/null 2>&1; then
  ok "Reiniciar sozinho se o sistema travar"
else
  aviso "Não consegui ativar 'reiniciar se travar' (o macOS às vezes bloqueia; não é essencial)"
fi

titulo "Checagens que precisam ser feitas à mão"
if pmset -g batt 2>/dev/null | grep -q "InternalBattery"; then
  aviso "Este Mac é um notebook: deixe-o SEMPRE na tomada. Com a tampa fechada ele dorme, a não ser que tenha monitor externo ligado."
fi

if fdesetup status 2>/dev/null | grep -q "On"; then
  aviso "O FileVault está ligado. Depois de uma queda de energia o Mac religa, mas fica parado na tela de senha"
  echo "      até alguém digitar a senha; só então o Docker e o Zammad voltam. Combine quem faz isso."
else
  echo "  - Ative o login automático: Ajustes do Sistema > Usuários e Grupos > 'Iniciar sessão automaticamente como'."
  echo "    Sem isso, depois de uma queda de energia o Zammad só volta quando alguém fizer login."
fi

ajustes_docker="$HOME/Library/Group Containers/group.com.docker/settings-store.json"
if [ -f "$ajustes_docker" ] && grep -q '"AutoStart": *true' "$ajustes_docker"; then
  ok "Docker Desktop abre sozinho ao iniciar a sessão"
else
  echo "  - No Docker Desktop: Settings > General > marque 'Start Docker Desktop when you sign in to your computer'."
fi
echo "  - Desative atualizações automáticas que reiniciam o Mac de madrugada sem aviso:"
echo "    Ajustes do Sistema > Geral > Atualização de Software > (i) > desmarque 'Instalar atualizações do macOS'."

titulo "Situação atual"
pmset -g | grep -E "^ (sleep|disksleep|displaysleep|womp|autorestart|standby|powernap) " || pmset -g
