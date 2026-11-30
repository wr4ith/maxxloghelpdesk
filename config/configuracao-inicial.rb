# frozen_string_literal: true
#
# Configuração inicial do Zammad para o piloto do helpdesk de reclamações Maxxlog.
#
# Roda DENTRO do container zammad-railsserver (o script 05-configurar-zammad.sh faz isso).
# Pode ser executado mais de uma vez: o que já existe é atualizado, nada é duplicado.
#
# Variáveis de ambiente aceitas:
#   BASE_PILOTO   código da base piloto (padrão: EBA35)
#   FUSO_HORARIO  fuso do calendário de atendimento (padrão: America/Sao_Paulo)

UserInfo.current_user_id = 1

BASE  = ENV.fetch('BASE_PILOTO', 'EBA35').strip.upcase
FUSO  = ENV.fetch('FUSO_HORARIO', 'America/Sao_Paulo').strip

def ok(msg)
  puts "  [OK] #{msg}"
end

def aviso(msg)
  puts "  [AVISO] #{msg}"
end

def secao(titulo)
  puts
  puts "== #{titulo}"
end

def upsert(klass, name, attrs = {})
  record = klass.find_by(name: name)
  if record
    record.update!(attrs)
    ok "#{klass.name} '#{name}' atualizado"
  else
    record = klass.create!(attrs.merge(name: name))
    ok "#{klass.name} '#{name}' criado"
  end
  record
end

# ---------------------------------------------------------------------------
secao 'Grupos (cada base vira um grupo; Qualidade e ADM recebem escalonamentos e baixas)'
# ---------------------------------------------------------------------------
grupos = {}
[
  [BASE,        "Base piloto #{BASE} — reclamações de clientes"],
  ['Qualidade', 'Gestão da Qualidade — recebe chamados escalados'],
  ['ADM',       'Escritório — baixa no portal do cliente e exceções'],
].each do |nome, nota|
  grupos[nome] = upsert(Group, nome, active: true, note: nota, follow_up_possible: 'yes')
end

# ---------------------------------------------------------------------------
secao 'Status do chamado (as 8 etapas do fluxo de monitoramento)'
# ---------------------------------------------------------------------------
tipo = ->(nome) { Ticket::StateType.find_by!(name: nome) }

# Ordem do fluxo: Novo -> Atribuído -> Acionado -> Aguardando -> (Escalado) ->
# Em validação -> Baixa no portal -> Concluído.
etapas = [
  ['Novo',            'new',    'Reclamação importada do portal do cliente, ainda sem monitor'],
  ['Atribuído',       'open',   'Com o monitor de plantão da base'],
  ['Acionado',        'open',   'Motorista/supervisor acionado pelo WhatsApp'],
  ['Aguardando',      'open',   'Aguardando retorno e evidência do motorista/supervisor'],
  ['Escalado',        'open',   'Prazo vencido sem solução — com a Qualidade'],
  ['Em validação',    'open',   'Monitor conferindo a evidência'],
  ['Baixa no portal', 'open',   'Pronto para o ADM responder/baixar no portal do cliente'],
  ['Concluído',       'closed', 'Fechado com evidência e baixa confirmada no portal'],
]

estados = {}
etapas.each do |nome, tipo_nome, nota|
  estados[nome] = upsert(Ticket::State, nome,
                         state_type: tipo.call(tipo_nome),
                         active: true,
                         ignore_escalation: tipo_nome == 'closed',
                         note: nota)
end

# Define os padrões: chamado novo nasce em "Novo", resposta em chamado fechado
# reabre em "Atribuído" e o fechamento padrão é "Concluído".
estados['Novo'].update!(default_create: true)
estados['Atribuído'].update!(default_follow_up: true)
estados['Concluído'].update!(default_close: true) if Ticket::State.column_names.include?('default_close')
ok 'Padrões: criar = Novo, reabrir = Atribuído, fechar = Concluído'

# Desativa os status de fábrica que não fazem parte do fluxo (não apaga nada).
%w[new open closed].push('pending reminder', 'pending close').each do |nome|
  estado = Ticket::State.find_by(name: nome)
  next if estado.nil? || !estado.active

  begin
    estado.update!(active: false)
    ok "Status de fábrica '#{nome}' desativado"
  rescue => e
    aviso "Não foi possível desativar '#{nome}' (#{e.message}). Pode ser feito à mão em Configurações > Status."
  end
end

# ---------------------------------------------------------------------------
secao 'Criticidade (usa o campo Prioridade do Zammad)'
# ---------------------------------------------------------------------------
criticidades = {}
[
  ['1 Baixa',   'low-priority',  'Dúvida, informação'],
  ['2 Média',   nil,             'Atraso, avaria leve'],
  ['3 Alta',    'high-priority', 'Não entregue, reincidência na base'],
  ['4 Crítica', 'high-priority', 'Extravio, risco à segurança, cliente estratégico'],
].each do |nome, cor, nota|
  attrs = { active: true, note: nota }
  attrs[:ui_color] = cor if Ticket::Priority.column_names.include?('ui_color')
  attrs[:ui_icon]  = (nome.start_with?('4') ? 'important' : nil) if Ticket::Priority.column_names.include?('ui_icon')
  criticidades[nome] = upsert(Ticket::Priority, nome, attrs)
end
criticidades['2 Média'].update!(default_create: true)
ok "Padrão: '2 Média'"

['1 low', '2 normal', '3 high'].each do |nome|
  prioridade = Ticket::Priority.find_by(name: nome)
  next if prioridade.nil? || !prioridade.active

  begin
    prioridade.update!(active: false)
    ok "Prioridade de fábrica '#{nome}' desativada"
  rescue => e
    aviso "Não foi possível desativar '#{nome}' (#{e.message})."
  end
end

# ---------------------------------------------------------------------------
secao 'Calendário de atendimento (os prazos de SLA só correm nesse horário)'
# ---------------------------------------------------------------------------
# Escala atual: monitoria de segunda a sábado, 9h às 22h. Domingo sem monitoria
# (ponto ainda em aberto com a operação). Ajuste em Configurações > Calendários.
dia_util = { 'active' => true, 'timeframes' => [%w[09:00 22:00]] }
horario = {
  'mon' => dia_util, 'tue' => dia_util, 'wed' => dia_util, 'thu' => dia_util,
  'fri' => dia_util, 'sat' => dia_util,
  'sun' => { 'active' => false, 'timeframes' => [%w[09:00 22:00]] },
}
calendario = upsert(Calendar, 'Monitoramento seg–sáb 9h–22h',
                    timezone: FUSO,
                    business_hours: horario,
                    public_holidays: {},
                    default: Calendar.where(default: true).where.not(name: 'Monitoramento seg–sáb 9h–22h').none?)

# ---------------------------------------------------------------------------
secao "SLA por criticidade para o grupo #{BASE} (proposta ainda a validar)"
# ---------------------------------------------------------------------------
# Tradução da tabela de criticidade do projeto para os campos do Zammad:
#   Primeira resposta = prazo para acionar motorista/supervisor
#   Atualização       = prazo para retorno do supervisor
#   Solução           = prazo para escalar à Qualidade (sem solução)
# Os tempos estão em minutos de horário de atendimento.
slas = [
  ['4 Crítica', 15,  60,    120],
  ['3 Alta',    30,  240,   480],
  ['2 Média',   60,  1440,  2880],
  ['1 Baixa',   240, 2880,  nil], # solução = prazo do portal do cliente (ajustar)
]

slas.each do |criticidade, primeira, atualizacao, solucao|
  condicao = {
    'ticket.group_id'    => { 'operator' => 'is', 'value' => [grupos[BASE].id.to_s] },
    'ticket.priority_id' => { 'operator' => 'is', 'value' => [criticidades[criticidade].id.to_s] },
  }
  upsert(Sla, "#{BASE} — #{criticidade.sub(/^\d /, '')}",
         calendar_id: calendario.id,
         condition: condicao,
         first_response_time: primeira,
         update_time: atualizacao,
         solution_time: solucao)
end

# ---------------------------------------------------------------------------
secao 'Campos extras do chamado'
# ---------------------------------------------------------------------------
tela_agente = {
  'create_middle' => { 'ticket.agent' => { 'shown' => true, 'required' => false, 'item_class' => 'column' } },
  'edit'          => { 'ticket.agent' => { 'shown' => true, 'required' => false } },
}

campos = [
  ['numero_portal', 'Nº no portal do cliente', 'input',
   { 'type' => 'text', 'maxlength' => 60, 'null' => true, 'default' => '' }, 1510],
  ['cliente_operacao', 'Cliente', 'select',
   { 'options' => { 'Shopee' => 'Shopee', 'Amazon' => 'Amazon', 'Mercado Livre' => 'Mercado Livre', 'Outro' => 'Outro' },
     'null' => true, 'default' => '', 'translate' => false, 'nulloption' => true }, 1520],
  ['operacao', 'Operação', 'select',
   { 'options' => { 'Maxxlog' => 'Maxxlog', '50+' => '50+' },
     'null' => true, 'default' => '', 'translate' => false, 'nulloption' => true }, 1530],
  ['tipo_reclamacao', 'Tipo de reclamação', 'select',
   { 'options' => { 'nao_entregue' => 'Não entregue', 'avaria' => 'Avaria', 'atraso' => 'Atraso',
                    'conduta_motorista' => 'Conduta do motorista', 'extravio' => 'Extravio', 'outro' => 'Outro' },
     'null' => true, 'default' => '', 'translate' => false, 'nulloption' => true }, 1540],
  ['motorista', 'Motorista', 'input',
   { 'type' => 'text', 'maxlength' => 120, 'null' => true, 'default' => '' }, 1550],
  ['telefone_motorista', 'WhatsApp do motorista', 'input',
   { 'type' => 'tel', 'maxlength' => 30, 'null' => true, 'default' => '' }, 1560],
  ['rota_pacote', 'Rota / pacote', 'input',
   { 'type' => 'text', 'maxlength' => 120, 'null' => true, 'default' => '' }, 1570],
  ['causa_raiz', 'Causa raiz', 'textarea',
   { 'maxlength' => 2000, 'rows' => 3, 'null' => true, 'default' => '' }, 1580],
  ['plano_acao', 'Plano de ação', 'textarea',
   { 'maxlength' => 2000, 'rows' => 3, 'null' => true, 'default' => '' }, 1590],
  ['baixa_portal_em', 'Baixa no portal em', 'date',
   { 'diff' => nil, 'null' => true, 'default' => nil }, 1600],
]

alterou_campos = false
campos.each do |nome, rotulo, tipo_dado, opcoes, posicao|
  existente = ObjectManager::Attribute.get(object: 'Ticket', name: nome)
  if existente
    ok "Campo '#{rotulo}' já existe"
    next
  end

  ObjectManager::Attribute.add(
    object:        'Ticket',
    name:          nome,
    display:       rotulo,
    data_type:     tipo_dado,
    data_option:   opcoes,
    active:        true,
    screens:       tela_agente,
    position:      posicao,
    editable:      true,
    created_by_id: 1,
    updated_by_id: 1,
  )
  alterou_campos = true
  ok "Campo '#{rotulo}' criado"
end

if alterou_campos || ObjectManager::Attribute.where(to_migrate: true).exists?
  ObjectManager::Attribute.migration_execute
  ok 'Campos aplicados no banco de dados'
end

# ---------------------------------------------------------------------------
secao 'Regra de fechamento: só conclui com causa raiz e data da baixa no portal'
# ---------------------------------------------------------------------------
begin
  regra = CoreWorkflow.find_by(name: 'Maxxlog — exigir evidência para concluir')
  dados = {
    object:             'Ticket',
    condition_saved:    {},
    condition_selected: { 'ticket.state_id' => { 'operator' => 'is', 'value' => [estados['Concluído'].id.to_s] } },
    perform:            {
      'ticket.causa_raiz'      => { 'operator' => 'set_mandatory', 'set_mandatory' => 'true' },
      'ticket.baixa_portal_em' => { 'operator' => 'set_mandatory', 'set_mandatory' => 'true' },
    },
    active:             true,
    stop_after_match:   false,
    priority:           500,
  }
  if regra
    regra.update!(dados)
    ok 'Regra de fechamento atualizada'
  else
    CoreWorkflow.create!(dados.merge(name: 'Maxxlog — exigir evidência para concluir'))
    ok 'Regra de fechamento criada'
  end
rescue => e
  aviso "Regra de fechamento não criada (#{e.message}). Crie à mão em Configurações > Fluxos de trabalho principais."
end

# ---------------------------------------------------------------------------
secao 'Idioma e fuso'
# ---------------------------------------------------------------------------
Setting.set('locale_default', 'pt-br')
Setting.set('timezone_default', FUSO) if Setting.find_by(name: 'timezone_default')
ok "Idioma padrão pt-BR, fuso #{FUSO}"

puts
puts "Pronto. Configuração inicial aplicada para a base #{BASE}."
