# Helpdesk de reclamações Maxxlog

Piloto do sistema de tratamento de reclamações da Maxxlog usando o **[Zammad](https://zammad.org)** (helpdesk open source), começando pela base **EBA35**.

Nesta fase o Zammad roda num Mac sempre ligado, com Docker Desktop, acesso HTTPS pela Cloudflare e backup diário. Depois do piloto, ele vai para um servidor na nuvem restaurando o mesmo backup.

**👉 Para instalar, siga o [INSTALACAO.md](INSTALACAO.md).**

## Scripts

Rode sempre de dentro da pasta deste repositório. Todos explicam o que fazem e param com uma mensagem clara se faltar algo.

| Script | O que faz |
|---|---|
| `scripts/01-instalar.sh` | Confere o Mac e o Docker, baixa o `zammad-docker-compose` oficial (versão testada), gera a senha do banco e sobe o Zammad. |
| `scripts/00-preparar-energia.sh` | Mac sem suspensão, liga sozinho após queda de energia. `--desfazer` volta ao padrão. |
| `scripts/05-configurar-zammad.sh [BASE]` | Cria grupo da base, Qualidade e ADM, os 8 status do fluxo, a criticidade, os SLAs, os campos extras e a regra de fechamento. |
| `scripts/03-configurar-tunel.sh` | Liga o Cloudflare Tunnel (HTTPS público). `--desativar` desliga. |
| `scripts/04-backup.sh` | Backup agora. `--destino <pasta>` define onde guardar, `--agendar` agenda todo dia às 03:30. |
| `scripts/06-restaurar-backup.sh <pasta>` | Restaura um backup (recuperação ou migração). |
| `scripts/02-verificar.sh` | Confere a saúde de tudo, sem mudar nada. |

A configuração do Zammad aplicada pelo `05` está em [`config/configuracao-inicial.rb`](config/configuracao-inicial.rb).

## Onde as coisas ficam no Mac

| Caminho | Conteúdo |
|---|---|
| `~/maxxloghelpdesk/` | Este repositório (scripts e guia). |
| `~/maxxlog-helpdesk/zammad-docker-compose/` | Zammad instalado. O `.env` tem a senha do banco e o token do túnel: **não compartilhe e não apague**. |
| `~/maxxlog-helpdesk/maxxlog.env` | Destino e retenção do backup. |
| `~/maxxlog-helpdesk/logs/backup.log` | Registro dos backups agendados. |

## Testado

Os scripts foram testados contra o Zammad 7.3.0 rodando de verdade: instalação do zero, configuração inicial (duas vezes seguidas, sem duplicar), criação de chamado com SLA aplicado, backup com retenção e restauração numa instalação nova com senha de banco diferente (o caminho da migração para a nuvem). As partes exclusivas do macOS (`pmset`, `launchctl`, Docker Desktop) foram checadas só na sintaxe; o primeiro uso no Mac deve ser acompanhado.
