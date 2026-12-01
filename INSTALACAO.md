# Instalação do piloto do helpdesk Maxxlog (Zammad no Mac)

Este guia instala o **Zammad**, o helpdesk escolhido para o tratamento de reclamações, num Mac que fica sempre ligado. A base piloto é a **EBA35**. Os scripts deste repositório fazem quase tudo sozinhos; o guia diz o que rodar e o que conferir.

Tempo total: cerca de 1 hora, a maior parte esperando downloads.

> **Usando o Claude neste Mac?** Peça: *"Siga o INSTALACAO.md deste repositório passo a passo, rode os scripts e me avise quando precisar de mim."* Os passos que exigem uma pessoa (senha do Mac, painel da Cloudflare, criar o administrador) estão marcados com 👤.

## Como fica o piloto

```
 Monitores / ADM / Qualidade                Mac sempre ligado (Docker Desktop)
 (navegador ou celular)                    ┌──────────────────────────────────┐
        │  https://helpdesk.SEU-DOMINIO     │ cloudflare-tunnel ─► zammad-nginx │
        └──────► Cloudflare (HTTPS) ◄───────┤ Zammad + PostgreSQL + busca      │
                                           │ backup diário ─► disco/Drive     │
                                           └──────────────────────────────────┘
```

- O Zammad roda em containers no **Docker Desktop**, com o `zammad-docker-compose` oficial (versão fixada e testada).
- O acesso de fora (outras bases, celular, WhatsApp Business) é por **Cloudflare Tunnel**: HTTPS de graça e sem abrir portas no roteador.
- O **backup diário** sai do Mac para um disco externo ou para o Google Drive.
- Quando o piloto for aprovado, o mesmo backup é restaurado num servidor na nuvem (seção [Migrar para a nuvem](#migrar-para-a-nuvem)).

## O que você precisa antes

| Item | Detalhe |
|---|---|
| Mac | macOS 13 (Ventura) ou mais novo. Apple Silicon (M1/M2/M3/M4) ou Intel. **8 GB de RAM no mínimo, 16 GB recomendado.** 30 GB livres em disco. |
| Conta de administrador do Mac | Para os ajustes de energia (pede a senha). |
| Internet estável | Cabo de rede é melhor que Wi‑Fi. |
| Domínio na Cloudflare | Um domínio da Maxxlog com o DNS gerenciado pela Cloudflare (plano gratuito serve). Fale com quem cuida do domínio `maxxlog...`. Sem isso o Zammad funciona só no próprio Mac. |
| Destino do backup | Um disco externo sempre conectado **ou** o app Google Drive para desktop instalado e logado. |
| E-mail da caixa de reclamações | Opcional no começo. Para abrir chamados por e-mail (ex.: `reclamacoes@SEU-DOMINIO`). |

## Passo 1. Baixar este repositório

Abra o **Terminal** (Cmd+Espaço, digite *Terminal*) e rode:

```bash
cd ~
git clone https://github.com/wr4ith/maxxloghelpdesk.git
cd maxxloghelpdesk
```

Se aparecer uma janela pedindo para instalar as *Ferramentas de Linha de Comando*, clique em **Instalar**, espere terminar e rode os comandos de novo. Se o repositório for privado, o `git` vai pedir usuário e um token do GitHub de quem tem acesso.

Todos os comandos dos próximos passos são rodados **dentro da pasta `~/maxxloghelpdesk`**.

## Passo 2. 👤 Instalar o Docker Desktop

1. Baixe em <https://www.docker.com/products/docker-desktop/>: **Download for Mac – Apple Silicon** (Macs M1 a M4) ou **Intel Chip**. Para saber qual é: menu  > Sobre Este Mac > *Chip*.
2. Abra o `.dmg`, arraste o Docker para **Aplicativos** e abra o app.
3. Aceite os termos. Atenção: o Docker Desktop é gratuito para empresas com menos de 250 funcionários **e** menos de US$ 10 milhões de receita anual; acima disso exige assinatura paga.
4. Em **Settings** (engrenagem):
   - **General**: marque *Start Docker Desktop when you sign in to your computer*.
   - **Resources > Memory limit**: pelo menos **6 GB** (8 GB se o Mac tiver 16 GB). Clique em *Apply & restart*.

## Passo 3. Instalar o Zammad

```bash
scripts/01-instalar.sh
```

O script confere o Mac (versão, memória, disco), o Docker e a porta 8080, baixa o `zammad-docker-compose` oficial para `~/maxxlog-helpdesk/`, cria a configuração com uma senha aleatória para o banco e sobe o Zammad. Na primeira vez leva de 10 a 25 minutos.

No fim deve aparecer `[OK] Zammad respondendo em http://localhost:8080`.

> A pasta `~/maxxlog-helpdesk/` (com hífen) guarda o Zammad instalado e a configuração. A pasta `~/maxxloghelpdesk/` (sem hífen) é este repositório com os scripts. Não apague nenhuma das duas.

## Passo 4. 👤 Criar o administrador

1. Abra <http://localhost:8080> no navegador do Mac.
2. Clique em **Configurar nova instalação**.
3. Crie a conta de administrador com um e-mail real e uma senha forte. **Guarde essa senha** no cofre de senhas da empresa.
4. Nome da organização: `Maxxlog`. Endereço do sistema: deixe como está por enquanto (o passo 6 acerta).
5. Na etapa de e-mail, clique em **Pular** (dá para configurar depois em *Canais > E-mail*).

## Passo 5. Deixar o Mac sempre ligado

```bash
scripts/00-preparar-energia.sh
```

Pede a senha do Mac e aplica: nunca dormir, não desligar o disco, ligar sozinho depois de queda de energia, acordar pela rede e reiniciar se travar. Depois mostra o que precisa ser feito à mão:

- 👤 **Login automático**: *Ajustes do Sistema > Usuários e Grupos > Iniciar sessão automaticamente*. Sem isso, depois de uma queda de energia o Zammad só volta quando alguém fizer login. Se o **FileVault** estiver ligado o login automático não é possível: combine quem digita a senha quando o Mac reiniciar.
- 👤 **Atualizações do macOS**: desative a instalação automática para o Mac não reiniciar sozinho de madrugada.
- Se for um **notebook**, deixe sempre na tomada.

Para desfazer tudo: `scripts/00-preparar-energia.sh --desfazer`.

## Passo 6. 👤 Acesso pela internet com HTTPS (Cloudflare Tunnel)

Primeiro, no painel da Cloudflare (alguém com acesso à conta onde está o domínio):

1. Entre em <https://one.dash.cloudflare.com> > **Networks > Tunnels** (ou *Connectors*) > **Create a tunnel**.
2. Tipo **Cloudflared**, nome `maxxlog-helpdesk`, **Save tunnel**.
3. Na tela *Install and run a connector*, escolha **Docker** e copie o **token**: é o texto longo que começa com `eyJ` no comando mostrado. Não rode o comando; o script faz isso.
4. Avance para **Public Hostname** (ou *Published application routes*) e preencha:
   - Subdomain: `helpdesk` · Domain: `SEU-DOMINIO.com.br`
   - Service: Type **HTTP**, URL **`zammad-nginx:8080`**
5. Salve.

Depois, no Mac:

```bash
scripts/03-configurar-tunel.sh
```

Cole o token (ele não aparece na tela) e o endereço (`helpdesk.SEU-DOMINIO.com.br`). O script grava tudo, liga o container do túnel, ajusta o Zammad para gerar links com `https://` e testa o acesso. O endereço `http://localhost:8080` continua funcionando, mas só no próprio Mac.

Teste num celular fora do Wi‑Fi da empresa: `https://helpdesk.SEU-DOMINIO.com.br` deve abrir a tela de login.

> **Segurança**: o Zammad fica acessível a qualquer pessoa na internet (como qualquer site), protegido por login e senha. Use senhas fortes e ative a autenticação em dois fatores em *Configurações > Segurança > Autenticação de dois fatores*. Se quiser limitar o acesso a e-mails da empresa, dá para colocar o **Cloudflare Access** na frente; mas isso bloqueia o webhook do WhatsApp, então teste antes.

Para voltar a funcionar só no Mac: `scripts/03-configurar-tunel.sh --desativar`.

## Passo 7. Backup diário fora do Mac

Escolha o destino e faça um backup de teste:

```bash
# Disco externo (troque NOME-DO-DISCO pelo nome que aparece no Finder):
scripts/04-backup.sh --destino "/Volumes/NOME-DO-DISCO/zammad-backup"

# ou Google Drive (o app Google Drive para desktop precisa estar logado):
scripts/04-backup.sh --destino "$HOME/Library/CloudStorage/GoogleDrive-SEU-EMAIL/Meu Drive/zammad-backup"

scripts/04-backup.sh
```

Cada backup vira uma pasta com a data (`20261201033000/`) contendo o banco de dados, os anexos e o arquivo `zammad.env`. **O `zammad.env` tem a senha do banco** (o token da Cloudflare fica de fora de propósito): o destino não pode ser compartilhado com quem não deve ver os dados. Backups com mais de 30 dias são apagados do destino (mude `BACKUP_RETENCAO_DIAS` em `~/maxxlog-helpdesk/maxxlog.env`, se quiser).

Agende para todo dia às 03:30:

```bash
scripts/04-backup.sh --agendar
```

O registro de cada execução fica em `~/maxxlog-helpdesk/logs/backup.log`. Se aparecer *Operation not permitted* ao gravar no disco externo ou no Drive, dê acesso: *Ajustes do Sistema > Privacidade e Segurança > Acesso Total ao Disco* > adicione `/bin/bash` (Cmd+Shift+G e digite o caminho).

Além disso, o próprio Zammad faz um backup interno às 03:00 e guarda 7 dias dentro do Docker. Ele ajuda, mas não substitui o backup fora do Mac.

## Passo 8. Configuração inicial do helpdesk (EBA35)

```bash
scripts/05-configurar-zammad.sh          # base piloto EBA35
```

Para outra base, passe o código: `scripts/05-configurar-zammad.sh EBA16`. Pode rodar de novo sem duplicar nada.

O script aplica as definições já levantadas no projeto ([documento de processos de monitoramento](https://claude.ai/artifact/MT7wtqoEKE5Zitqe6imVMH)):

**Grupos**: `EBA35` (a base piloto), `Qualidade` (recebe escalonamentos) e `ADM` (baixa no portal do cliente).

**Status do chamado: as 8 etapas do fluxo**

| Status | Quando |
|---|---|
| Novo | Reclamação importada do portal do cliente, ainda sem monitor |
| Atribuído | Com o monitor de plantão da base |
| Acionado | Motorista/supervisor acionado pelo WhatsApp |
| Aguardando | Esperando retorno e evidência |
| Escalado | Prazo vencido sem solução; com a Qualidade |
| Em validação | Monitor conferindo a evidência |
| Baixa no portal | Pronto para o ADM responder no portal do cliente |
| Concluído | Fechado com evidência e baixa confirmada |

Os status de fábrica do Zammad (novo, aberto, pendente, fechado) ficam desativados.

**Criticidade** (no campo *Prioridade*): `1 Baixa`, `2 Média` (padrão), `3 Alta`, `4 Crítica`.

**SLA por criticidade** no grupo EBA35, contando só no horário de monitoria (segunda a sábado, 9h às 22h):

| Criticidade | Acionar motorista/supervisor (1ª resposta) | Retorno do supervisor (atualização) | Escala para a Qualidade (solução) |
|---|---|---|---|
| Crítica | 15 min | 1 h | 2 h |
| Alta | 30 min | 4 h | 8 h |
| Média | 1 h | 24 h | 48 h |
| Baixa | 4 h | 48 h | prazo do portal (definir) |

> ⚠️ Esses prazos são a **proposta inicial ainda não validada** pela operação. Ajuste em *Configurações > SLAs* quando forem confirmados, assim como o horário em *Configurações > Calendários* (domingo e antes das 9h ainda estão em aberto).

**Campos extras do chamado**: Nº no portal do cliente, Cliente, Operação (Maxxlog/50+), Tipo de reclamação, Motorista, WhatsApp do motorista, Rota/pacote, Causa raiz, Plano de ação e Baixa no portal em.

**Regra de fechamento**: para mudar o status para *Concluído* a tela exige *Causa raiz* e *Baixa no portal em*.

**Idioma e fuso**: português do Brasil e `America/Sao_Paulo`.

### 👤 O que ainda é feito à mão no Zammad

1. **Monitores**: *Configurações > Usuários > Novo usuário* para cada monitor da EBA35, com o papel **Agente** e acesso total ao grupo `EBA35`. Gestão da Qualidade: grupo `Qualidade`. Escritório: grupo `ADM`. Diretoria: papel Agente só com leitura nos grupos.
2. **Prazo estourado vai para a Qualidade**: *Configurações > Gatilhos > Novo*: condição *Ação* é *escalonamento* e *Grupo* é `EBA35`; ações: *Status* = `Escalado`, *Grupo* = `Qualidade` e *Notificação por e-mail* para o responsável. Crie outro igual com *Ação* = *aviso de escalonamento* só para avisar o monitor antes de vencer.
3. **Aviso de chamado novo**: *Configurações > Gatilhos*: quando chamado for criado no grupo `EBA35`, notificar os agentes do grupo.
4. **WhatsApp** (depois que o número do WhatsApp Business for aprovado na Meta): *Configurações > Canais > WhatsApp*. Precisa do acesso HTTPS do passo 6 funcionando.
5. **E-mail** (opcional): *Configurações > Canais > E-mail* com a caixa de reclamações.

## Passo 9. Conferir tudo

```bash
scripts/02-verificar.sh
```

Confere Docker, cada container, o acesso local e público, a energia do Mac, o último backup e o espaço em disco. Deve terminar com `[OK] Tudo certo.` Rode sempre que algo parecer estranho e, no piloto, uma vez por semana.

## Dia a dia

| Situação | O que fazer |
|---|---|
| Zammad fora do ar | `scripts/02-verificar.sh` e siga o que ele disser. Se o Docker estiver fechado: `open -a Docker`. |
| Mac reiniciou | Espere 5 minutos depois do login: o Docker abre e o Zammad volta sozinho. |
| Ver registros | `cd ~/maxxlog-helpdesk/zammad-docker-compose && docker compose logs --tail 100` |
| Reiniciar o Zammad | `cd ~/maxxlog-helpdesk/zammad-docker-compose && docker compose restart` |
| Desligar o Mac de propósito | Avise os monitores. Ao religar, faça login e espere o Docker abrir. |
| Restaurar um backup | `scripts/06-restaurar-backup.sh "/Volumes/.../zammad-backup/20261201033000"` (apaga os dados atuais e coloca os do backup). |

**Atualizar o Zammad**: a versão está fixada (Zammad 7.3.0) para o piloto não mudar sozinho. Para atualizar, faça um backup, troque `ZAMMAD_COMPOSE_COMMIT` em `scripts/lib.sh` por uma versão nova testada e siga as notas em <https://github.com/zammad/zammad-docker-compose/releases>.

## Migrar para a nuvem

Quando o piloto for aprovado, o Zammad vai para um servidor na nuvem (VPS no Brasil, AWS ou Azure) com Linux, 4 vCPU, 8 GB de RAM e 100 GB de SSD. Os dados vão junto pelo backup:

1. No servidor: instale Docker e Docker Compose, clone o `zammad-docker-compose` no mesmo commit (`scripts/lib.sh`) e crie o `.env` (pode partir do `zammad.env` do backup, que não traz o `CLOUDFLARE_TUNNEL_TOKEN`; se for usar túnel lá, crie um token novo e não reaproveite o do Mac enquanto ele estiver ligado).
2. Suba o Zammad vazio: `docker compose up -d`.
3. No Mac: `scripts/04-backup.sh` (backup final) e pare o Mac: `cd ~/maxxlog-helpdesk/zammad-docker-compose && docker compose down`.
4. Copie a pasta do backup para o servidor e restaure (na pasta do `zammad-docker-compose`):
   ```bash
   docker compose down
   docker compose run --rm --no-deps -v /caminho/do/backup:/importar:ro zammad-backup \
     sh -c 'mkdir -p /var/tmp/zammad/restore && cp /importar/*_zammad_*.gz /var/tmp/zammad/restore/'
   docker compose up -d     # a restauração roda sozinha antes do Zammad abrir
   ```
5. Aponte o endereço público para o servidor novo (outro túnel da Cloudflare ou DNS + HTTPS direto).

Esse caminho (instalação nova com senha de banco diferente + restauração) foi testado com estes scripts.

## Problemas comuns

| Mensagem | Causa e solução |
|---|---|
| `A porta 8080 já está em uso` | Outro programa usa a porta. Feche-o, ou troque `NGINX_EXPOSE_PORT` em `~/maxxlog-helpdesk/zammad-docker-compose/.env`. Se trocar e usar o túnel, o Public Hostname continua `zammad-nginx:8080`. |
| `O Docker está limitado a X GB` | Docker Desktop > Settings > Resources > Memory limit > 6 GB ou mais. |
| `zammad-elasticsearch` reiniciando sem parar | Falta memória para o Docker. Aumente como acima. |
| Login falha com *CSRF token verification failed* pelo endereço público | Rode de novo `scripts/03-configurar-tunel.sh`. |
| `https://helpdesk...` não abre, mas o localhost abre | Veja `docker compose logs cloudflare-tunnel`. Confira o token e se o Public Hostname aponta para `HTTP zammad-nginx:8080`. |
| Backup: `O disco externo ... não está conectado` | Conecte o disco. Enquanto isso, o backup interno de 7 dias segue dentro do Docker. |
| Busca não acha chamados logo depois de restaurar | O Zammad reconstrói o índice de busca sozinho; espere alguns minutos. |

## Referência

- Scripts: veja o [README](README.md).
- Zammad com Docker: <https://docs.zammad.org/en/latest/install/docker-compose.html>
- Cloudflare Tunnel: <https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/>
