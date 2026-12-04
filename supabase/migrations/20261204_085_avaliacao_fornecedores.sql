-- Avaliação mensal dos prestadores de serviço (substitui o F.29 em Excel).
-- Engenharia e TST avaliam cada fornecedor em cada obra das suas obras; o Suprimentos avalia uma vez por fornecedor
-- no mês; um bloco é calculado pelo portal (documentos em dia, mensal no prazo, integração válida).
-- O Suprimentos é o dono do formulário: pesos, perguntas, escala, faixas, tolerância zero, calendário e regras ficam
-- numa configuração versionada (rascunho -> versão publicada). Nada roda antes do Suprimentos ativar.
-- O fornecedor vê o resultado depois do prazo e responde o plano de ação; o Suprimentos confere.

-- ------------------------------------------------------------------------------------------------ Tabelas
create table if not exists public.aval_situacao (
  id           integer primary key default 1 check (id = 1),
  ativa        boolean not null default false,
  inicio       date check (inicio is null or extract(day from inicio) = 1),   -- primeiro mês avaliado
  ativada_em   timestamptz,
  ativada_por  uuid references public.usuarios (id) on delete set null,
  pausada_em   timestamptz,
  pausada_por  uuid references public.usuarios (id) on delete set null
);
insert into public.aval_situacao (id) values (1) on conflict (id) do nothing;

create table if not exists public.aval_config_versoes (
  versao        integer primary key,
  dados         jsonb not null,
  vale_desde    date not null check (extract(day from vale_desde) = 1),       -- primeiro mês avaliado com esta versão
  observacao    text,
  publicada_em  timestamptz not null default now(),
  publicada_por uuid references public.usuarios (id) on delete set null
);

create table if not exists public.aval_config_rascunho (
  id             integer primary key default 1 check (id = 1),
  dados          jsonb not null,
  atualizado_em  timestamptz not null default now(),
  atualizado_por uuid references public.usuarios (id) on delete set null
);

-- Um mês aberto para avaliação. A versão da configuração fica presa ao mês.
create table if not exists public.aval_ciclos (
  competencia           date primary key check (extract(day from competencia) = 1),
  versao                integer not null references public.aval_config_versoes (versao),
  abertura              date not null,
  prazo                 date not null,
  aberto_em             timestamptz not null default now(),
  lembrete_enviado_em   timestamptz,
  resultado_enviado_em  timestamptz
);

-- Quem é avaliado no mês (fotografia tirada na abertura).
create table if not exists public.aval_participantes (
  competencia date not null references public.aval_ciclos (competencia) on delete cascade,
  empresa_id  uuid not null references public.empresas (id) on delete cascade,
  obra_id     uuid not null references public.obras (id) on delete cascade,
  primary key (competencia, empresa_id, obra_id)
);

-- Bloco calculado pelo portal, fotografado na abertura do mês.
create table if not exists public.aval_automatico (
  competencia date not null references public.aval_ciclos (competencia) on delete cascade,
  empresa_id  uuid not null references public.empresas (id) on delete cascade,
  obra_id     uuid not null references public.obras (id) on delete cascade,
  indicadores jsonb not null,
  nota        numeric(4, 2),
  primary key (competencia, empresa_id, obra_id)
);

-- Resposta de um bloco. obra_id nulo: bloco avaliado uma vez por fornecedor (Suprimentos).
create table if not exists public.aval_respostas (
  id              uuid primary key default gen_random_uuid(),
  competencia     date not null references public.aval_ciclos (competencia) on delete cascade,
  empresa_id      uuid not null references public.empresas (id) on delete cascade,
  obra_id         uuid references public.obras (id) on delete cascade,
  bloco           text not null,
  area            text not null check (area in ('engenharia', 'tst', 'suprimentos')),
  situacao        text not null default 'rascunho' check (situacao in ('rascunho', 'enviada')),
  respostas       jsonb not null default '{}'::jsonb,
  tolerancia      jsonb not null default '[]'::jsonb,
  observacao      text,
  nota            numeric(4, 2),
  iniciada_por    uuid references public.usuarios (id) on delete set null,
  atualizada_por  uuid references public.usuarios (id) on delete set null,
  atualizada_em   timestamptz not null default now(),
  enviada_por     uuid references public.usuarios (id) on delete set null,
  enviada_em      timestamptz
);
create unique index if not exists aval_respostas_unica
  on public.aval_respostas (competencia, empresa_id, coalesce(obra_id, '00000000-0000-0000-0000-000000000000'::uuid), bloco);

-- Avaliação vencida reaberta pelo Suprimentos.
create table if not exists public.aval_reaberturas (
  id          uuid primary key default gen_random_uuid(),
  competencia date not null references public.aval_ciclos (competencia) on delete cascade,
  empresa_id  uuid not null references public.empresas (id) on delete cascade,
  obra_id     uuid references public.obras (id) on delete cascade,
  bloco       text not null,
  ate         date not null,
  motivo      text not null,
  criada_por  uuid references public.usuarios (id) on delete set null,
  criada_em   timestamptz not null default now()
);

-- Plano de ação do fornecedor para o mês seguinte.
create table if not exists public.aval_planos (
  id                uuid primary key default gen_random_uuid(),
  empresa_id        uuid not null references public.empresas (id) on delete cascade,
  competencia       date not null references public.aval_ciclos (competencia) on delete cascade,
  situacao          text not null default 'rascunho' check (situacao in ('rascunho', 'enviado', 'aceito', 'devolvido')),
  itens             jsonb not null default '[]'::jsonb,
  melhorias         text,
  enviado_em        timestamptz,
  enviado_por       uuid references public.usuarios (id) on delete set null,
  conferido_em      timestamptz,
  conferido_por     uuid references public.usuarios (id) on delete set null,
  motivo_devolucao  text,
  atualizado_em     timestamptz not null default now(),
  unique (empresa_id, competencia)
);

-- Decisão do Suprimentos sobre o fornecedor crítico (meses seguidos na faixa crítica).
create table if not exists public.aval_decisoes (
  id            uuid primary key default gen_random_uuid(),
  empresa_id    uuid not null references public.empresas (id) on delete cascade,
  competencia   date not null references public.aval_ciclos (competencia) on delete cascade,
  decisao       text not null check (decisao in ('bloquear', 'manter', 'mais_um_mes')),
  justificativa text not null,
  decidida_por  uuid references public.usuarios (id) on delete set null,
  decidida_em   timestamptz not null default now(),
  unique (empresa_id, competencia)
);

-- Tudo pelas funções abaixo. Leitura direta só para o Suprimentos e o administrativo.
do $$
declare t text;
begin
  foreach t in array array['aval_situacao', 'aval_config_versoes', 'aval_config_rascunho', 'aval_ciclos', 'aval_participantes',
                           'aval_automatico', 'aval_respostas', 'aval_reaberturas', 'aval_planos', 'aval_decisoes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists gestao_le on public.%I', t);
    execute format('create policy gestao_le on public.%I for select to authenticated using ((select app.eh_gestao_fornecedor()))', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ Configuração inicial
insert into public.aval_config_versoes (versao, dados, vale_desde, observacao) values (1, $json$
{
  "blocos": [
    {"codigo": "execucao", "nome": "Execução e qualidade", "descricao": "Prazo, qualidade, retrabalho, limpeza, resíduos e desperdício", "area": "engenharia", "peso": 45,
     "perguntas": [
       {"codigo": "e1", "grupo": "Prazo e produtividade", "texto": "Serviços executados conforme o cronograma mensal da obra.", "ativa": true},
       {"codigo": "e2", "grupo": "Prazo e produtividade", "texto": "Equipe e equipamentos dimensionados para a frente de serviço.", "ativa": true},
       {"codigo": "e3", "grupo": "Qualidade", "texto": "Serviços executados conforme os procedimentos internos e o projeto.", "ativa": true},
       {"codigo": "e4", "grupo": "Qualidade", "texto": "Serviços entregues sem retrabalho.", "ativa": true},
       {"codigo": "e5", "grupo": "Qualidade", "texto": "Material aplicado conforme as especificações do pedido e as normas técnicas.", "ativa": true},
       {"codigo": "e6", "grupo": "Limpeza, organização e desperdício", "texto": "Local limpo e organizado após a realização dos serviços.", "ativa": true},
       {"codigo": "e7", "grupo": "Limpeza, organização e desperdício", "texto": "Resíduos segregados conforme a orientação da engenharia.", "ativa": true},
       {"codigo": "e8", "grupo": "Limpeza, organização e desperdício", "texto": "Material e equipamentos desmobilizados após a execução dos serviços.", "ativa": true},
       {"codigo": "e9", "grupo": "Limpeza, organização e desperdício", "texto": "Uso consciente do material, sem quebra ou perda acima do previsto.", "ativa": true}
     ]},
    {"codigo": "seguranca", "nome": "Segurança do trabalho", "descricao": "EPI, normas no canteiro, treinamentos, alojamento e máquinas", "area": "tst", "peso": 30,
     "perguntas": [
       {"codigo": "s1", "grupo": "Equipe", "texto": "EPIs e uniformes fornecidos e em boas condições de uso.", "ativa": true},
       {"codigo": "s2", "grupo": "Equipe", "texto": "Cumprimento das normas de segurança no canteiro de obras.", "ativa": true},
       {"codigo": "s3", "grupo": "Equipe", "texto": "Treinamentos e ordens de serviço de segurança aplicados à equipe.", "ativa": true},
       {"codigo": "s4", "grupo": "Equipe", "texto": "Participação da equipe no DDS e nas orientações de segurança.", "ativa": true},
       {"codigo": "s5", "grupo": "Instalações e equipamentos", "texto": "Alojamento em boas condições e correções atendidas no prazo.", "ativa": true},
       {"codigo": "s6", "grupo": "Instalações e equipamentos", "texto": "Máquinas e equipamentos em boas condições, com checklist em dia.", "ativa": true}
     ]},
    {"codigo": "documental", "nome": "Gestão documental e trabalhista", "descricao": "Calculado pelo portal, sem resposta manual", "area": "automatico", "peso": 15,
     "indicadores": [
       {"codigo": "documentos", "nome": "Colaboradores liberados sem documento pendente, devolvido ou vencido", "ativo": true},
       {"codigo": "mensal", "nome": "Mensal trabalhista do mês anterior enviada no prazo", "ativo": true},
       {"codigo": "integracao", "nome": "Colaboradores liberados com integração válida", "ativo": true}
     ]},
    {"codigo": "comercial", "nome": "Relacionamento comercial", "descricao": "Atendimento, contrato e faturamento", "area": "suprimentos", "peso": 10,
     "perguntas": [
       {"codigo": "c1", "grupo": "Contrato", "texto": "Cumprimento das condições do pedido e do contrato (escopo, preço e prazo).", "ativa": true},
       {"codigo": "c2", "grupo": "Atendimento", "texto": "Atendimento e retorno às solicitações da Emais.", "ativa": true},
       {"codigo": "c3", "grupo": "Faturamento", "texto": "Faturamento e documentação fiscal corretos e no prazo.", "ativa": true}
     ]}
  ],
  "escala": [
    {"valor": 10, "nome": "Atende plenamente", "comentario": false},
    {"valor": 7, "nome": "Atende com ressalvas pontuais", "comentario": false},
    {"valor": 4, "nome": "Não atende, com recorrência", "comentario": true},
    {"valor": 0, "nome": "Falha crítica", "comentario": true}
  ],
  "faixas": [
    {"codigo": "A", "nome": "Preferencial", "minimo": 8.5, "acao": "Prioridade em novas contratações.", "exige_plano": false, "critica": false},
    {"codigo": "B", "nome": "Aprovado", "minimo": 7, "acao": "Segue normalmente, com a devolutiva dos pontos fracos.", "exige_plano": false, "critica": false},
    {"codigo": "C", "nome": "Em atenção", "minimo": 5, "acao": "Plano de ação obrigatório.", "exige_plano": true, "critica": false},
    {"codigo": "D", "nome": "Crítico", "minimo": 0, "acao": "Advertência e plano de ação obrigatório. Meses seguidos nesta faixa: o Suprimentos decide sobre o bloqueio.", "exige_plano": true, "critica": true}
  ],
  "tolerancia_zero": {
    "bloco": "seguranca",
    "itens": [
      {"codigo": "t1", "texto": "Acidente grave ou fatal por falha do fornecedor"},
      {"codigo": "t2", "texto": "Trabalhador em campo sem registro ou sem liberação no portal"},
      {"codigo": "t3", "texto": "Alojamento em condição degradante"}
    ]
  },
  "calendario": {"abre_dia": 1, "lembrete_dia": 7, "prazo_dia": 10, "reabrir_dias": 5, "media_meses": 3},
  "plano": {"prazo_dias": 30, "lembrete_dias_antes": 7, "pontos_ate": 4},
  "critico": {"meses_seguidos": 2}
}
$json$::jsonb, date '2000-01-01', 'Versão inicial, a partir do F.29 R02')
on conflict (versao) do nothing;
insert into public.aval_config_rascunho (id, dados) select 1, dados from public.aval_config_versoes where versao = 1
on conflict (id) do nothing;

-- ------------------------------------------------------------------------------------------------ Apoio
create or replace function app.aval_hoje() returns date
language sql stable set search_path = '' as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;

-- Versão que vale para o mês: a do ciclo, se já abriu; senão a última publicada para ele.
create or replace function app.aval_versao(p_comp date) returns integer
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select c.versao from public.aval_ciclos c where c.competencia = p_comp),
    (select v.versao from public.aval_config_versoes v where v.vale_desde <= p_comp order by v.versao desc limit 1));
$$;

create or replace function app.aval_cfg(p_comp date) returns jsonb
language sql stable security definer set search_path = public as $$
  select v.dados from public.aval_config_versoes v where v.versao = app.aval_versao(p_comp);
$$;

create or replace function app.aval_dia(p_comp date, p_dia int) returns date
language sql immutable set search_path = '' as $$ select ((p_comp + interval '1 month')::date + (p_dia - 1)) $$;

create or replace function app.aval_bloco(p_cfg jsonb, p_bloco text) returns jsonb
language sql immutable set search_path = '' as $$
  select b from jsonb_array_elements(p_cfg -> 'blocos') b where b ->> 'codigo' = p_bloco;
$$;

-- Área do usuário logado (engenharia, tst, suprimentos, admin ou nulo).
create or replace function app.aval_area() returns text
language sql stable security definer set search_path = public as $$
  select u.perfil::text from public.usuarios u where u.id = auth.uid() and u.ativo and u.perfil in ('engenharia', 'tst', 'suprimentos', 'admin');
$$;

-- Pode responder o bloco da área, nesta obra (obra nula = bloco do Suprimentos)?
create or replace function app.aval_pode_responder(p_area text, p_obra uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select case p_area
    when 'suprimentos' then app.eh_suprimentos()
    when 'engenharia' then p_obra is not null and app.engenharia_da_obra(p_obra)
    when 'tst' then p_obra is not null and exists (
      select 1 from public.tst_obras t join public.usuarios u on u.id = t.usuario_id
      where t.usuario_id = auth.uid() and t.obra_id = p_obra and u.perfil = 'tst' and u.ativo)
    else false end;
$$;

-- Nota de um bloco respondido: média das respostas (sem o "não se aplica"); tolerância zero zera o bloco.
create or replace function app.aval_nota_bloco(p_respostas jsonb, p_tolerancia jsonb) returns numeric
language sql immutable set search_path = '' as $$
  select case when jsonb_array_length(coalesce(p_tolerancia, '[]'::jsonb)) > 0 then 0::numeric
    else round(avg((r.value ->> 'nota')::numeric), 2) end
  from jsonb_each(coalesce(p_respostas, '{}'::jsonb)) r
  where (r.value ->> 'nota') is not null or jsonb_array_length(coalesce(p_tolerancia, '[]'::jsonb)) > 0;
$$;

-- Faixa de uma média.
create or replace function app.aval_faixa(p_cfg jsonb, p_media numeric) returns jsonb
language sql immutable set search_path = '' as $$
  select f from jsonb_array_elements(p_cfg -> 'faixas') f
  where p_media is not null and p_media >= (f ->> 'minimo')::numeric
  order by (f ->> 'minimo')::numeric desc limit 1;
$$;

-- Bloco calculado pelo portal para a empresa na obra, com os dados de agora (chamado na abertura do mês).
create or replace function app.aval_calcular_automatico(p_comp date, p_empresa uuid, p_obra uuid, p_cfg jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ind jsonb := coalesce(app.aval_bloco(p_cfg, (select b ->> 'codigo' from jsonb_array_elements(p_cfg -> 'blocos') b where b ->> 'area' = 'automatico' limit 1)) -> 'indicadores', '[]'::jsonb);
  v_hoje date := app.aval_hoje();
  v_lib int; v_ok int; v_int int;
  m record;
  r jsonb := '{}'::jsonb;
  v_nota numeric;
  i jsonb;
begin
  select count(*), count(*) filter (where not exists (
           select 1 from public.v_pendencias p where p.alocacao_id = a.alocacao_id and p.impeditivo and p.situacao in ('nao_enviado', 'devolvido', 'vencido'))),
         count(*) filter (where a.vencimento_integracao is not null and a.vencimento_integracao >= v_hoje)
    into v_lib, v_ok, v_int
  from public.v_alocacoes_resumo a
  where a.empresa_id = p_empresa and a.obra_id = p_obra and a.status = 'liberado';

  for i in select * from jsonb_array_elements(v_ind) loop
    if not coalesce((i ->> 'ativo')::boolean, true) then continue; end if;
    v_nota := null;
    if i ->> 'codigo' = 'documentos' and v_lib > 0 then
      v_nota := round(10.0 * v_ok / v_lib, 2);
      r := r || jsonb_build_object('documentos', jsonb_build_object('nota', v_nota, 'detalhe', v_ok || ' de ' || v_lib || ' colaboradores liberados sem pendência'));
    elsif i ->> 'codigo' = 'integracao' and v_lib > 0 then
      v_nota := round(10.0 * v_int / v_lib, 2);
      r := r || jsonb_build_object('integracao', jsonb_build_object('nota', v_nota, 'detalhe', v_int || ' de ' || v_lib || ' com integração válida'));
    elsif i ->> 'codigo' = 'mensal' and coalesce((select e.exige_mensal from public.empresas e where e.id = p_empresa), true) then
      select x.prazo, x.tolerancia, x.primeiro_envio_em, x.dispensada_em into m
      from public.v_medicoes x
      where x.empresa_id = p_empresa and x.obra_id = p_obra and x.competencia = (p_comp - interval '1 month')::date
      limit 1;
      if found and m.dispensada_em is null then
        v_nota := case
          when m.primeiro_envio_em is not null and (m.primeiro_envio_em at time zone 'America/Sao_Paulo')::date <= m.prazo then 10
          when m.primeiro_envio_em is not null and (m.primeiro_envio_em at time zone 'America/Sao_Paulo')::date <= coalesce(m.tolerancia, m.prazo + 5) then 7
          when m.primeiro_envio_em is not null then 4
          else 0 end;
        r := r || jsonb_build_object('mensal', jsonb_build_object('nota', v_nota, 'detalhe', case v_nota::int
          when 10 then 'Enviada no prazo' when 7 then 'Enviada na tolerância' when 4 then 'Enviada depois da tolerância' else 'Não enviada' end));
      end if;
    end if;
  end loop;
  return r;
end $$;

-- Abre os meses que já chegaram (desde o mês inicial da ativação), com a lista de avaliados e o bloco automático.
create or replace function app.aval_abrir_ciclos() returns void
language plpgsql security definer set search_path = public as $$
declare
  s public.aval_situacao;
  v_hoje date := app.aval_hoje();
  v_comp date;
  v_cfg jsonb;
  v_versao int;
  v_abre date;
  r record;
  v_ind jsonb;
begin
  select * into s from public.aval_situacao where id = 1;
  if not coalesce(s.ativa, false) or s.inicio is null then return; end if;
  v_comp := greatest(s.inicio, coalesce((select (max(competencia) + interval '1 month')::date from public.aval_ciclos), s.inicio));
  loop
    v_versao := (select v.versao from public.aval_config_versoes v where v.vale_desde <= v_comp order by v.versao desc limit 1);
    select dados into v_cfg from public.aval_config_versoes where versao = v_versao;
    v_abre := app.aval_dia(v_comp, (v_cfg -> 'calendario' ->> 'abre_dia')::int);
    exit when v_abre > v_hoje;
    perform pg_advisory_xact_lock(hashtext('aval_ciclo'), (extract(epoch from v_comp))::int);
    if not exists (select 1 from public.aval_ciclos where competencia = v_comp) then
      insert into public.aval_ciclos (competencia, versao, abertura, prazo)
      values (v_comp, v_versao, v_abre, app.aval_dia(v_comp, (v_cfg -> 'calendario' ->> 'prazo_dia')::int));

      insert into public.aval_participantes (competencia, empresa_id, obra_id)
      select distinct v_comp, eo.empresa_id, eo.obra_id
      from public.empresas_obras eo
      join public.empresas e on e.id = eo.empresa_id
      where eo.ativo and e.situacao_fornecedor <> 'inativo' and e.exige_colaboradores
        and not exists (
          select 1 from public.pausas_obra p
          where p.empresa_id = eo.empresa_id and p.obra_id = eo.obra_id and p.inicio <= v_comp
            and (p.reativada_em is null or (p.reativada_em at time zone 'America/Sao_Paulo')::date > ((v_comp + interval '1 month')::date - 1)))
        and (
          exists (
            select 1 from public.alocacoes a join public.colaboradores c on c.id = a.colaborador_id
            where c.empresa_id = eo.empresa_id and a.obra_id = eo.obra_id and a.status = 'liberado'
              and coalesce(a.validado_tst_em, a.criado_em) < (v_comp + interval '1 month'))
          or exists (
            select 1 from public.medicoes m
            where m.empresa_id = eo.empresa_id and m.obra_id = eo.obra_id and m.competencia = v_comp and m.dispensada_em is null
              and exists (select 1 from public.medicoes_colaboradores mc where mc.medicao_id = m.id)));

      for r in select p.empresa_id, p.obra_id from public.aval_participantes p where p.competencia = v_comp loop
        v_ind := app.aval_calcular_automatico(v_comp, r.empresa_id, r.obra_id, v_cfg);
        insert into public.aval_automatico (competencia, empresa_id, obra_id, indicadores, nota)
        values (v_comp, r.empresa_id, r.obra_id, v_ind,
                (select round(avg((x.value ->> 'nota')::numeric), 2) from jsonb_each(v_ind) x where (x.value ->> 'nota') is not null));
      end loop;
    end if;
    v_comp := (v_comp + interval '1 month')::date;
  end loop;
end $$;

-- Prazo efetivo de um bloco (com reabertura).
create or replace function app.aval_ate(p_comp date, p_empresa uuid, p_obra uuid, p_bloco text) returns date
language sql stable security definer set search_path = public as $$
  select greatest(
    (select c.prazo from public.aval_ciclos c where c.competencia = p_comp),
    (select max(r.ate) from public.aval_reaberturas r
      where r.competencia = p_comp and r.empresa_id = p_empresa and r.bloco = p_bloco and r.obra_id is not distinct from p_obra));
$$;

-- Notas do mês: por empresa e obra, com a nota de cada bloco (pesos redistribuídos quando um bloco não tem nota).
create or replace function app.aval_notas_mes(p_comp date)
returns table (empresa_id uuid, obra_id uuid, blocos jsonb, nota numeric, tolerancia_zero boolean)
language sql stable security definer set search_path = public as $$
  with cfg as (select app.aval_cfg(p_comp) as d),
  bl as (
    select b ->> 'codigo' as codigo, b ->> 'area' as area, (b ->> 'peso')::numeric as peso
    from cfg, jsonb_array_elements(cfg.d -> 'blocos') b where (b ->> 'peso')::numeric > 0
  ),
  base as (
    select p.empresa_id, p.obra_id, bl.codigo, bl.peso,
      case bl.area
        when 'automatico' then (select a.nota from public.aval_automatico a where a.competencia = p_comp and a.empresa_id = p.empresa_id and a.obra_id = p.obra_id)
        when 'suprimentos' then (select r.nota from public.aval_respostas r where r.competencia = p_comp and r.empresa_id = p.empresa_id and r.obra_id is null and r.bloco = bl.codigo and r.situacao = 'enviada')
        else (select r.nota from public.aval_respostas r where r.competencia = p_comp and r.empresa_id = p.empresa_id and r.obra_id = p.obra_id and r.bloco = bl.codigo and r.situacao = 'enviada')
      end as nota,
      exists (select 1 from public.aval_respostas r where r.competencia = p_comp and r.empresa_id = p.empresa_id and r.bloco = bl.codigo and r.situacao = 'enviada'
                and (r.obra_id = p.obra_id or (bl.area = 'suprimentos' and r.obra_id is null)) and jsonb_array_length(r.tolerancia) > 0) as tz
    from public.aval_participantes p cross join bl
    where p.competencia = p_comp
  )
  select b.empresa_id, b.obra_id,
    jsonb_object_agg(b.codigo, b.nota),
    round(sum(b.nota * b.peso) filter (where b.nota is not null) / nullif(sum(b.peso) filter (where b.nota is not null), 0), 2),
    bool_or(b.tz)
  from base b group by b.empresa_id, b.obra_id;
$$;

-- Resultado de cada empresa no mês: nota do mês (média das obras), média dos últimos meses e faixa.
create or replace function app.aval_resultado(p_comp date)
returns table (empresa_id uuid, nota numeric, media numeric, meses_media int, faixa jsonb, tolerancia_zero boolean)
language sql stable security definer set search_path = public as $$
  with cfg as (select app.aval_cfg(p_comp) as d),
  meses as (
    select c.competencia from public.aval_ciclos c
    where c.competencia <= p_comp
    order by c.competencia desc limit (select greatest(1, coalesce((cfg.d -> 'calendario' ->> 'media_meses')::int, 3)) from cfg)
  ),
  por_mes as (
    select n.empresa_id, m.competencia, round(avg(n.nota), 2) as nota, bool_or(n.tolerancia_zero) as tz
    from meses m cross join lateral app.aval_notas_mes(m.competencia) n
    where n.nota is not null
    group by n.empresa_id, m.competencia
  ),
  atual as (select n.empresa_id from public.aval_participantes n where n.competencia = p_comp group by n.empresa_id)
  select a.empresa_id,
    (select x.nota from por_mes x where x.empresa_id = a.empresa_id and x.competencia = p_comp),
    (select round(avg(x.nota), 2) from por_mes x where x.empresa_id = a.empresa_id),
    (select count(*)::int from por_mes x where x.empresa_id = a.empresa_id),
    app.aval_faixa((select d from cfg), (select round(avg(x.nota), 2) from por_mes x where x.empresa_id = a.empresa_id)),
    coalesce((select x.tz from por_mes x where x.empresa_id = a.empresa_id and x.competencia = p_comp), false)
  from atual a;
$$;

-- Todos os fornecedores críticos do mês (cada mês calculado uma vez).
create or replace function app.aval_criticos(p_comp date) returns setof uuid
language plpgsql stable security definer set search_path = public as $$
declare
  v_n int := greatest(1, coalesce((app.aval_cfg(p_comp) -> 'critico' ->> 'meses_seguidos')::int, 2));
  v_ids uuid[];
  c date;
begin
  for i in 0 .. v_n - 1 loop
    c := (p_comp - (i || ' month')::interval)::date;
    if not exists (select 1 from public.aval_ciclos where competencia = c) then return; end if;
    if v_ids is null then
      v_ids := array(select r.empresa_id from app.aval_resultado(c) r where coalesce((r.faixa ->> 'critica')::boolean, false));
    else
      v_ids := array(select r.empresa_id from app.aval_resultado(c) r where coalesce((r.faixa ->> 'critica')::boolean, false) and r.empresa_id = any (v_ids));
    end if;
    if cardinality(v_ids) = 0 then return; end if;
  end loop;
  return query select unnest(v_ids);
end $$;

-- Pontos a corrigir (para o plano de ação): respostas com nota até o limite e itens de tolerância zero.
create or replace function app.aval_pontos(p_comp date, p_empresa uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  with cfg as (select app.aval_cfg(p_comp) as d)
  select coalesce(jsonb_agg(x order by x ->> 'obra', x ->> 'bloco_nome', x ->> 'chave'), '[]'::jsonb) from (
    select jsonb_build_object(
      'chave', r.bloco || ':' || q.key || ':' || coalesce(r.obra_id::text, '-'),
      'bloco', r.bloco, 'bloco_nome', b ->> 'nome', 'area', r.area,
      'obra', (select o.nome from public.obras o where o.id = r.obra_id),
      'pergunta', (select p ->> 'texto' from jsonb_array_elements(b -> 'perguntas') p where p ->> 'codigo' = q.key),
      'nota', (q.value ->> 'nota')::numeric, 'comentario', q.value ->> 'comentario') as x
    from public.aval_respostas r
    cross join cfg
    cross join lateral (select app.aval_bloco(cfg.d, r.bloco) as b) bb
    cross join lateral jsonb_each(r.respostas) q
    where r.competencia = p_comp and r.empresa_id = p_empresa and r.situacao = 'enviada'
      and (q.value ->> 'nota') is not null
      and (q.value ->> 'nota')::numeric <= coalesce((cfg.d -> 'plano' ->> 'pontos_ate')::numeric, 4)
    union all
    select jsonb_build_object(
      'chave', 'tz:' || t.cod || ':' || coalesce(r.obra_id::text, '-'),
      'bloco', r.bloco, 'bloco_nome', 'Tolerância zero', 'area', r.area,
      'obra', (select o.nome from public.obras o where o.id = r.obra_id),
      'pergunta', (select i ->> 'texto' from jsonb_array_elements(cfg.d -> 'tolerancia_zero' -> 'itens') i where i ->> 'codigo' = t.cod),
      'nota', 0, 'comentario', r.observacao)
    from public.aval_respostas r cross join cfg cross join lateral jsonb_array_elements_text(r.tolerancia) t(cod)
    where r.competencia = p_comp and r.empresa_id = p_empresa and r.situacao = 'enviada'
  ) y;
$$;

-- Validação e limpeza da configuração enviada pela tela.
create or replace function app.aval_validar_config(p jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare
  b jsonb; q jsonb; f jsonb; i jsonb;
  v_blocos jsonb := '[]'::jsonb;
  v_pergs jsonb;
  v_codigos text[] := '{}';
  v_pcod text[];
  v_soma int := 0;
  v_auto int := 0;
  v_faixas jsonb := '[]'::jsonb;
  v_fcod text[] := '{}';
  v_min numeric;
  v_ant numeric := null;
  v_itens jsonb := '[]'::jsonb;
  v_icod text[] := '{}';
  c jsonb := coalesce(p -> 'calendario', '{}'::jsonb);
  pl jsonb := coalesce(p -> 'plano', '{}'::jsonb);
  v_abre int; v_lemb int; v_prazo int; v_reab int; v_media int; v_pdias int; v_plemb int; v_pontos int; v_meses int;
  v_tzb text;
  v_peso int;
  v_esc jsonb := '[]'::jsonb;
  v_nome text;
begin
  if jsonb_typeof(p -> 'blocos') <> 'array' or jsonb_array_length(p -> 'blocos') = 0 then raise exception 'Inclua pelo menos um bloco'; end if;
  if jsonb_array_length(p -> 'blocos') > 8 then raise exception 'São no máximo 8 blocos'; end if;
  for b in select * from jsonb_array_elements(p -> 'blocos') loop
    if coalesce(b ->> 'codigo', '') !~ '^[a-z][a-z0-9_]{1,29}$' then raise exception 'Código de bloco inválido'; end if;
    if b ->> 'codigo' = any (v_codigos) then raise exception 'Há dois blocos com o mesmo código'; end if;
    v_codigos := v_codigos || (b ->> 'codigo');
    v_nome := btrim(coalesce(b ->> 'nome', ''));
    if length(v_nome) < 3 or length(v_nome) > 80 then raise exception 'Dê um nome ao bloco (3 a 80 letras)'; end if;
    if coalesce(b ->> 'area', '') not in ('engenharia', 'tst', 'suprimentos', 'automatico') then raise exception 'Escolha quem avalia o bloco %', v_nome; end if;
    if coalesce(b ->> 'peso', '') !~ '^\d{1,3}$' or (b ->> 'peso')::int > 100 then raise exception 'Peso do bloco % inválido (0 a 100)', v_nome; end if;
    v_peso := (b ->> 'peso')::int;
    v_soma := v_soma + v_peso;
    if b ->> 'area' = 'automatico' then
      v_auto := v_auto + 1;
      v_pergs := '[]'::jsonb;
      for q in select * from jsonb_array_elements(coalesce(b -> 'indicadores', '[]'::jsonb)) loop
        if q ->> 'codigo' not in ('documentos', 'mensal', 'integracao') then raise exception 'Indicador automático desconhecido'; end if;
        v_pergs := v_pergs || jsonb_build_object('codigo', q ->> 'codigo', 'nome', left(btrim(coalesce(q ->> 'nome', q ->> 'codigo')), 160), 'ativo', coalesce((q ->> 'ativo')::boolean, true));
      end loop;
      if v_peso > 0 and not exists (select 1 from jsonb_array_elements(v_pergs) x where (x ->> 'ativo')::boolean) then
        raise exception 'O bloco % precisa de pelo menos um indicador ligado (ou peso 0)', v_nome;
      end if;
      v_blocos := v_blocos || jsonb_build_object('codigo', b ->> 'codigo', 'nome', v_nome, 'descricao', left(btrim(coalesce(b ->> 'descricao', '')), 200),
        'area', 'automatico', 'peso', v_peso, 'indicadores', v_pergs);
    else
      v_pergs := '[]'::jsonb;
      v_pcod := '{}';
      for q in select * from jsonb_array_elements(coalesce(b -> 'perguntas', '[]'::jsonb)) loop
        if coalesce(q ->> 'codigo', '') !~ '^[a-z0-9_]{1,30}$' then raise exception 'Código de pergunta inválido no bloco %', v_nome; end if;
        if q ->> 'codigo' = any (v_pcod) then raise exception 'Há duas perguntas com o mesmo código no bloco %', v_nome; end if;
        v_pcod := v_pcod || (q ->> 'codigo');
        if length(btrim(coalesce(q ->> 'texto', ''))) < 5 or length(btrim(q ->> 'texto')) > 300 then raise exception 'Escreva o texto da pergunta (5 a 300 letras) no bloco %', v_nome; end if;
        v_pergs := v_pergs || jsonb_build_object('codigo', q ->> 'codigo', 'grupo', left(btrim(coalesce(q ->> 'grupo', '')), 80),
          'texto', btrim(q ->> 'texto'), 'ativa', coalesce((q ->> 'ativa')::boolean, true));
      end loop;
      if jsonb_array_length(v_pergs) > 30 then raise exception 'São no máximo 30 perguntas por bloco'; end if;
      if v_peso > 0 and not exists (select 1 from jsonb_array_elements(v_pergs) x where (x ->> 'ativa')::boolean) then
        raise exception 'O bloco % precisa de pelo menos uma pergunta ativa (ou peso 0)', v_nome;
      end if;
      v_blocos := v_blocos || jsonb_build_object('codigo', b ->> 'codigo', 'nome', v_nome, 'descricao', left(btrim(coalesce(b ->> 'descricao', '')), 200),
        'area', b ->> 'area', 'peso', v_peso, 'perguntas', v_pergs);
    end if;
  end loop;
  if v_auto > 1 then raise exception 'Só pode haver um bloco calculado pelo portal'; end if;
  if v_soma <> 100 then raise exception 'A soma dos pesos precisa dar 100%% (hoje dá %)', v_soma || '%'; end if;

  -- Escala: os valores 10, 7, 4 e 0 são fixos; nome e comentário obrigatório podem mudar.
  if jsonb_typeof(p -> 'escala') <> 'array' or jsonb_array_length(p -> 'escala') <> 4 then raise exception 'A escala tem as notas 10, 7, 4 e 0'; end if;
  for f in select * from jsonb_array_elements(p -> 'escala') loop
    if coalesce(f ->> 'valor', '') not in ('10', '7', '4', '0') then raise exception 'A escala tem as notas 10, 7, 4 e 0'; end if;
    if length(btrim(coalesce(f ->> 'nome', ''))) < 3 then raise exception 'Descreva a nota %', f ->> 'valor'; end if;
    v_esc := v_esc || jsonb_build_object('valor', (f ->> 'valor')::int, 'nome', left(btrim(f ->> 'nome'), 60), 'comentario', coalesce((f ->> 'comentario')::boolean, false));
  end loop;
  if (select count(distinct x ->> 'valor') from jsonb_array_elements(v_esc) x) <> 4 then raise exception 'A escala tem as notas 10, 7, 4 e 0'; end if;
  v_esc := (select jsonb_agg(x order by (x ->> 'valor')::int desc) from jsonb_array_elements(v_esc) x);

  -- Faixas: da maior nota mínima para a menor; a última começa em 0.
  if jsonb_typeof(p -> 'faixas') <> 'array' or jsonb_array_length(p -> 'faixas') < 2 or jsonb_array_length(p -> 'faixas') > 6 then
    raise exception 'Use de 2 a 6 faixas';
  end if;
  for f in select x from jsonb_array_elements(p -> 'faixas') x order by (x ->> 'minimo')::numeric desc loop
    if coalesce(f ->> 'codigo', '') !~ '^[A-Z]$' or (f ->> 'codigo') = any (v_fcod) then raise exception 'Cada faixa precisa de uma letra diferente'; end if;
    v_fcod := v_fcod || (f ->> 'codigo');
    if length(btrim(coalesce(f ->> 'nome', ''))) < 3 then raise exception 'Dê um nome à faixa %', f ->> 'codigo'; end if;
    v_min := (f ->> 'minimo')::numeric;
    if v_min is null or v_min < 0 or v_min > 10 then raise exception 'Nota mínima da faixa % inválida (0 a 10)', f ->> 'codigo'; end if;
    if v_ant is not null and v_min = v_ant then raise exception 'Duas faixas com a mesma nota mínima'; end if;
    v_ant := v_min;
    v_faixas := v_faixas || jsonb_build_object('codigo', f ->> 'codigo', 'nome', left(btrim(f ->> 'nome'), 40), 'minimo', round(v_min, 2),
      'acao', left(btrim(coalesce(f ->> 'acao', '')), 300), 'exige_plano', coalesce((f ->> 'exige_plano')::boolean, false),
      'critica', coalesce((f ->> 'critica')::boolean, false));
  end loop;
  if v_ant <> 0 then raise exception 'A última faixa precisa começar na nota 0'; end if;

  -- Tolerância zero: zera um bloco respondido.
  v_tzb := p -> 'tolerancia_zero' ->> 'bloco';
  if v_tzb is not null and not exists (select 1 from jsonb_array_elements(v_blocos) x where x ->> 'codigo' = v_tzb and x ->> 'area' <> 'automatico') then
    raise exception 'A tolerância zero precisa zerar um bloco respondido por uma área';
  end if;
  for i in select * from jsonb_array_elements(coalesce(p -> 'tolerancia_zero' -> 'itens', '[]'::jsonb)) loop
    if coalesce(i ->> 'codigo', '') !~ '^[a-z0-9_]{1,30}$' or (i ->> 'codigo') = any (v_icod) then raise exception 'Código de item de tolerância zero inválido'; end if;
    v_icod := v_icod || (i ->> 'codigo');
    if length(btrim(coalesce(i ->> 'texto', ''))) < 5 then raise exception 'Escreva o item de tolerância zero (pelo menos 5 letras)'; end if;
    v_itens := v_itens || jsonb_build_object('codigo', i ->> 'codigo', 'texto', left(btrim(i ->> 'texto'), 200));
  end loop;

  -- Calendário e regras.
  v_abre := (c ->> 'abre_dia')::int; v_lemb := (c ->> 'lembrete_dia')::int; v_prazo := (c ->> 'prazo_dia')::int;
  v_reab := (c ->> 'reabrir_dias')::int; v_media := (c ->> 'media_meses')::int;
  if v_abre is null or v_abre < 1 or v_prazo > 28 or v_lemb is null or v_prazo is null or not (v_abre <= v_lemb and v_lemb <= v_prazo) then
    raise exception 'Calendário: o dia de abertura, o do lembrete e o do prazo precisam estar em ordem, entre 1 e 28';
  end if;
  if v_reab is null or v_reab < 0 or v_reab > 15 then raise exception 'Reabertura: de 0 a 15 dias depois do prazo'; end if;
  if v_media is null or v_media < 1 or v_media > 12 then raise exception 'Média: de 1 a 12 meses'; end if;
  v_pdias := (pl ->> 'prazo_dias')::int; v_plemb := (pl ->> 'lembrete_dias_antes')::int; v_pontos := (pl ->> 'pontos_ate')::int;
  if v_pdias is null or v_pdias < 5 or v_pdias > 90 then raise exception 'Prazo do plano de ação: de 5 a 90 dias'; end if;
  if v_plemb is null or v_plemb < 0 or v_plemb >= v_pdias then raise exception 'O lembrete do plano precisa ser antes do prazo'; end if;
  if v_pontos is null or v_pontos not in (0, 4, 7) then raise exception 'Pontos do plano: notas até 0, 4 ou 7'; end if;
  v_meses := (p -> 'critico' ->> 'meses_seguidos')::int;
  if v_meses is null or v_meses < 1 or v_meses > 6 then raise exception 'Faixa crítica: de 1 a 6 meses seguidos'; end if;

  return jsonb_build_object('blocos', v_blocos, 'escala', v_esc, 'faixas', v_faixas,
    'tolerancia_zero', jsonb_build_object('bloco', v_tzb, 'itens', v_itens),
    'calendario', jsonb_build_object('abre_dia', v_abre, 'lembrete_dia', v_lemb, 'prazo_dia', v_prazo, 'reabrir_dias', v_reab, 'media_meses', v_media),
    'plano', jsonb_build_object('prazo_dias', v_pdias, 'lembrete_dias_antes', v_plemb, 'pontos_ate', v_pontos),
    'critico', jsonb_build_object('meses_seguidos', v_meses));
end $$;

revoke all on function app.aval_abrir_ciclos() from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ Configuração (Suprimentos)
create or replace function public.avaliacao_config() returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ult int;
  s public.aval_situacao;
begin
  if not app.eh_gestao_fornecedor() then raise exception 'Apenas o Suprimentos vê a configuração da avaliação'; end if;
  perform app.aval_abrir_ciclos();
  select max(versao) into v_ult from public.aval_config_versoes;
  select * into s from public.aval_situacao where id = 1;
  return jsonb_build_object(
    'pode_editar', app.eh_suprimentos(),
    'situacao', jsonb_build_object('ativa', s.ativa, 'inicio', s.inicio, 'ativada_em', s.ativada_em,
      'ativada_por', (select nome from public.usuarios where id = s.ativada_por), 'pausada_em', s.pausada_em,
      'pausada_por', (select nome from public.usuarios where id = s.pausada_por),
      'ultimo_mes', (select max(competencia) from public.aval_ciclos)),
    'rascunho', (select jsonb_build_object('dados', r.dados, 'atualizado_em', r.atualizado_em, 'atualizado_por', (select nome from public.usuarios where id = r.atualizado_por))
                 from public.aval_config_rascunho r where r.id = 1),
    'vigente', (select jsonb_build_object('versao', v.versao, 'dados', v.dados, 'vale_desde', v.vale_desde, 'publicada_em', v.publicada_em,
                  'publicada_por', (select nome from public.usuarios where id = v.publicada_por))
                from public.aval_config_versoes v where v.versao = v_ult),
    'versoes', (select coalesce(jsonb_agg(jsonb_build_object('versao', v.versao, 'vale_desde', v.vale_desde, 'observacao', v.observacao,
                  'publicada_em', v.publicada_em, 'publicada_por', (select nome from public.usuarios where id = v.publicada_por)) order by v.versao desc), '[]'::jsonb)
                from public.aval_config_versoes v),
    'proxima_vigencia', coalesce((select (max(competencia) + interval '1 month')::date from public.aval_ciclos), s.inicio));
end $$;

create or replace function public.salvar_config_avaliacao(p_dados jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if not app.eh_suprimentos() then raise exception 'Apenas o Suprimentos edita o formulário da avaliação'; end if;
  v := app.aval_validar_config(p_dados);
  update public.aval_config_rascunho set dados = v, atualizado_em = now(), atualizado_por = auth.uid() where id = 1;
  return v;
end $$;

create or replace function public.publicar_config_avaliacao(p_observacao text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_dados jsonb;
  v_versao int;
  v_desde date;
  v_obs text := nullif(btrim(coalesce(p_observacao, '')), '');
begin
  if not app.eh_suprimentos() then raise exception 'Apenas o Suprimentos publica o formulário da avaliação'; end if;
  perform app.aval_abrir_ciclos();
  select dados into v_dados from public.aval_config_rascunho where id = 1;
  v_dados := app.aval_validar_config(v_dados);
  if v_dados = (select dados from public.aval_config_versoes order by versao desc limit 1) then raise exception 'Nada mudou desde a última versão'; end if;
  if length(coalesce(v_obs, '')) < 5 then raise exception 'Escreva o que mudou (pelo menos 5 letras)'; end if;
  v_desde := coalesce((select (max(competencia) + interval '1 month')::date from public.aval_ciclos), date '2000-01-01');
  select coalesce(max(versao), 0) + 1 into v_versao from public.aval_config_versoes;
  insert into public.aval_config_versoes (versao, dados, vale_desde, observacao, publicada_por)
  values (v_versao, v_dados, v_desde, left(v_obs, 300), auth.uid());
  perform app.registrar_evento('aval_config_versoes', gen_random_uuid(), 'avaliacao_config_publicada',
    jsonb_build_object('versao', v_versao, 'vale_desde', v_desde, 'observacao', v_obs));
  return jsonb_build_object('versao', v_versao, 'vale_desde', case when v_desde = date '2000-01-01' then null else v_desde end);
end $$;

create or replace function public.ativar_avaliacao(p_ativa boolean, p_inicio date) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  s public.aval_situacao;
  v_inicio date := date_trunc('month', p_inicio)::date;
  v_mes_atual date := date_trunc('month', app.aval_hoje())::date;
  v_ultimo date := (select max(competencia) from public.aval_ciclos);
begin
  if not app.eh_suprimentos() then raise exception 'Apenas o Suprimentos ativa a avaliação'; end if;
  select * into s from public.aval_situacao where id = 1 for update;
  if p_ativa then
    if s.ativa then raise exception 'A avaliação já está ativa'; end if;
    if v_inicio is null then raise exception 'Escolha o primeiro mês a ser avaliado'; end if;
    if v_inicio < (v_mes_atual - interval '1 month')::date then raise exception 'O primeiro mês avaliado pode ser no máximo o mês passado'; end if;
    if v_inicio > (v_mes_atual + interval '12 months')::date then raise exception 'Escolha um mês nos próximos 12 meses'; end if;
    if v_ultimo is not null and v_inicio <= v_ultimo then raise exception 'Escolha um mês depois do último já avaliado (%)', to_char(v_ultimo, 'MM/YYYY'); end if;
    update public.aval_situacao set ativa = true, inicio = v_inicio, ativada_em = now(), ativada_por = auth.uid(), pausada_em = null, pausada_por = null where id = 1;
    perform app.registrar_evento('aval_situacao', gen_random_uuid(), 'avaliacao_ativada', jsonb_build_object('inicio', v_inicio));
    perform app.aval_abrir_ciclos();
  else
    if not s.ativa then raise exception 'A avaliação já está pausada'; end if;
    update public.aval_situacao set ativa = false, pausada_em = now(), pausada_por = auth.uid() where id = 1;
    perform app.registrar_evento('aval_situacao', gen_random_uuid(), 'avaliacao_pausada', '{}'::jsonb);
  end if;
  return (select to_jsonb(x) from public.aval_situacao x where id = 1);
end $$;

-- ------------------------------------------------------------------------------------------------ Avaliadores
-- Itens do mês para quem avalia (engenharia e TST: só as suas obras; Suprimentos: todos os fornecedores).
create or replace function app.aval_itens(p_comp date, p_area text)
returns table (empresa_id uuid, obra_id uuid, bloco text, bloco_nome text, peso numeric)
language sql stable security definer set search_path = public as $$
  with cfg as (select app.aval_cfg(p_comp) as d),
  bl as (select b ->> 'codigo' as codigo, b ->> 'nome' as nome, (b ->> 'peso')::numeric as peso
         from cfg, jsonb_array_elements(cfg.d -> 'blocos') b where b ->> 'area' = p_area and (b ->> 'peso')::numeric > 0)
  select distinct p.empresa_id, case when p_area = 'suprimentos' then null else p.obra_id end, bl.codigo, bl.nome, bl.peso
  from public.aval_participantes p cross join bl
  where p.competencia = p_comp
    and (p_area = 'suprimentos' or app.aval_pode_responder(p_area, p.obra_id));
$$;

create or replace function public.avaliacao_contador() returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_area text := app.aval_area();
  v_ativa boolean := coalesce((select ativa from public.aval_situacao where id = 1), false);
  v_pend int := 0;
  v_planos int := 0;
  v_hoje date := app.aval_hoje();
  cic record;
begin
  perform app.aval_abrir_ciclos();
  if v_area in ('engenharia', 'tst', 'suprimentos') then
    for cic in select * from public.aval_ciclos loop
      select v_pend + count(*) into v_pend
      from app.aval_itens(cic.competencia, v_area) i
      where app.aval_ate(cic.competencia, i.empresa_id, i.obra_id, i.bloco) >= v_hoje
        and not exists (select 1 from public.aval_respostas r where r.competencia = cic.competencia and r.empresa_id = i.empresa_id
                          and r.obra_id is not distinct from i.obra_id and r.bloco = i.bloco and r.situacao = 'enviada');
    end loop;
  end if;
  if v_area in ('suprimentos', 'admin') then
    select count(*) into v_planos from public.aval_planos where situacao = 'enviado';
  end if;
  if exists (select 1 from public.usuarios u where u.id = auth.uid() and u.perfil = 'fornecedor' and u.ativo) then
    v_area := 'fornecedor';
    v_ativa := v_ativa or exists (select 1 from public.aval_participantes p where p.empresa_id in (select app.minhas_empresas()));
    select count(*) into v_planos
    from public.aval_ciclos c
    cross join lateral (select e from unnest(array(select app.minhas_empresas())) e) me
    cross join lateral app.aval_resultado(c.competencia) r
    where c.prazo < v_hoje and r.empresa_id = me.e and coalesce((r.faixa ->> 'exige_plano')::boolean, false)
      and c.competencia = (select max(x.competencia) from public.aval_ciclos x where x.prazo < v_hoje)
      and not exists (select 1 from public.aval_planos p where p.empresa_id = me.e and p.competencia = c.competencia and p.situacao in ('enviado', 'aceito'));
  end if;
  return jsonb_build_object('ativa', v_ativa, 'area', v_area, 'pendentes', v_pend, 'planos', v_planos);
end $$;

-- Lista do mês para quem avalia.
create or replace function public.avaliacao_lista(p_competencia date default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_area text := app.aval_area();
  v_comp date;
  v_hoje date := app.aval_hoje();
  c public.aval_ciclos;
  v_prev date;
begin
  if v_area not in ('engenharia', 'tst', 'suprimentos') then raise exception 'A avaliação de fornecedores é feita pela engenharia, pelo TST e pelo Suprimentos'; end if;
  perform app.aval_abrir_ciclos();
  v_comp := coalesce(date_trunc('month', p_competencia)::date, (select max(competencia) from public.aval_ciclos));
  select * into c from public.aval_ciclos where competencia = v_comp;
  v_prev := (v_comp - interval '1 month')::date;
  return jsonb_build_object(
    'area', v_area,
    'ativa', coalesce((select ativa from public.aval_situacao where id = 1), false),
    'competencias', coalesce((select jsonb_agg(jsonb_build_object('competencia', x.competencia, 'prazo', x.prazo, 'aberta', x.prazo >= v_hoje) order by x.competencia desc)
                              from public.aval_ciclos x), '[]'::jsonb),
    'competencia', c.competencia, 'abertura', c.abertura, 'prazo', c.prazo, 'aberta', c.prazo >= v_hoje,
    'itens', case when c.competencia is null then '[]'::jsonb else coalesce((
      with prev as materialized (select * from app.aval_resultado(v_prev))
      select jsonb_agg(jsonb_build_object(
        'empresa_id', i.empresa_id, 'empresa', e.razao_social, 'obra_id', i.obra_id, 'obra', o.nome,
        'bloco', i.bloco, 'bloco_nome', i.bloco_nome, 'peso', i.peso,
        'situacao', case when r.situacao = 'enviada' then 'enviada'
                         when app.aval_ate(c.competencia, i.empresa_id, i.obra_id, i.bloco) < v_hoje then 'nao_respondida'
                         when r.situacao = 'rascunho' then 'rascunho' else 'pendente' end,
        'editavel', app.aval_ate(c.competencia, i.empresa_id, i.obra_id, i.bloco) >= v_hoje,
        'ate', app.aval_ate(c.competencia, i.empresa_id, i.obra_id, i.bloco),
        'nota', r.nota, 'atualizada_em', r.atualizada_em, 'enviada_em', r.enviada_em,
        'iniciada_por', (select nome from public.usuarios where id = r.iniciada_por),
        'enviada_por', (select nome from public.usuarios where id = r.enviada_por),
        'media', res.media, 'meses_media', res.meses_media, 'faixa', res.faixa ->> 'codigo',
        'tipos', to_jsonb(e.tipos)
      ) order by (r.situacao = 'enviada'), e.razao_social, o.nome)
      from app.aval_itens(c.competencia, v_area) i
      join public.empresas e on e.id = i.empresa_id
      left join public.obras o on o.id = i.obra_id
      left join public.aval_respostas r on r.competencia = c.competencia and r.empresa_id = i.empresa_id and r.obra_id is not distinct from i.obra_id and r.bloco = i.bloco
      left join prev res on res.empresa_id = i.empresa_id), '[]'::jsonb) end);
end $$;

-- Formulário de um bloco, com o contexto do fornecedor.
create or replace function public.avaliacao_formulario(p_competencia date, p_empresa uuid, p_obra uuid, p_bloco text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_area text := app.aval_area();
  c public.aval_ciclos;
  v_cfg jsonb;
  b jsonb;
  r public.aval_respostas;
  v_obra uuid;
  v_prev date := (p_competencia - interval '1 month')::date;
  v_hoje date := app.aval_hoje();
begin
  select * into c from public.aval_ciclos where competencia = p_competencia;
  if c.competencia is null then raise exception 'Mês sem avaliação aberta'; end if;
  v_cfg := app.aval_cfg(p_competencia);
  b := app.aval_bloco(v_cfg, p_bloco);
  if b is null or b ->> 'area' = 'automatico' then raise exception 'Bloco inválido'; end if;
  v_obra := case when b ->> 'area' = 'suprimentos' then null else p_obra end;
  if not (app.eh_gestao_fornecedor() or (v_area = b ->> 'area' and app.aval_pode_responder(v_area, v_obra))) then
    raise exception 'Este bloco não é da sua área ou obra';
  end if;
  if not exists (select 1 from public.aval_participantes p where p.competencia = p_competencia and p.empresa_id = p_empresa and (v_obra is null or p.obra_id = v_obra)) then
    raise exception 'Este fornecedor não está na avaliação do mês';
  end if;
  select * into r from public.aval_respostas x where x.competencia = p_competencia and x.empresa_id = p_empresa and x.obra_id is not distinct from v_obra and x.bloco = p_bloco;
  return jsonb_build_object(
    'competencia', c.competencia, 'prazo', app.aval_ate(p_competencia, p_empresa, v_obra, p_bloco),
    'editavel', v_area = b ->> 'area' and app.aval_pode_responder(v_area, v_obra) and app.aval_ate(p_competencia, p_empresa, v_obra, p_bloco) >= v_hoje,
    'empresa', (select razao_social from public.empresas where id = p_empresa), 'empresa_id', p_empresa,
    'obra', (select nome from public.obras where id = v_obra), 'obra_id', v_obra,
    'bloco', jsonb_build_object('codigo', b ->> 'codigo', 'nome', b ->> 'nome', 'descricao', b ->> 'descricao', 'area', b ->> 'area', 'peso', (b ->> 'peso')::numeric),
    'perguntas', coalesce((select jsonb_agg(q) from jsonb_array_elements(b -> 'perguntas') q where (q ->> 'ativa')::boolean), '[]'::jsonb),
    'escala', v_cfg -> 'escala',
    'tolerancia', case when v_cfg -> 'tolerancia_zero' ->> 'bloco' = p_bloco then v_cfg -> 'tolerancia_zero' -> 'itens' else '[]'::jsonb end,
    'resposta', case when r.id is null then null else jsonb_build_object(
      'situacao', r.situacao, 'respostas', r.respostas, 'tolerancia', r.tolerancia, 'observacao', r.observacao, 'nota', r.nota,
      'iniciada_por', (select nome from public.usuarios where id = r.iniciada_por),
      'atualizada_por', (select nome from public.usuarios where id = r.atualizada_por), 'atualizada_em', r.atualizada_em,
      'enviada_por', (select nome from public.usuarios where id = r.enviada_por), 'enviada_em', r.enviada_em) end,
    'contexto', jsonb_build_object(
      'resultado_anterior', (select jsonb_build_object('media', x.media, 'meses_media', x.meses_media, 'faixa', x.faixa ->> 'codigo', 'faixa_nome', x.faixa ->> 'nome')
                             from app.aval_resultado(v_prev) x where x.empresa_id = p_empresa and exists (select 1 from public.aval_ciclos where competencia = v_prev)),
      'nota_anterior', (select x.nota from public.aval_respostas x where x.competencia = v_prev and x.empresa_id = p_empresa and x.obra_id is not distinct from v_obra and x.bloco = p_bloco and x.situacao = 'enviada'),
      'pendencias_portal', (select count(distinct p.alocacao_id) from public.v_pendencias p
                            where p.empresa_id = p_empresa and (v_obra is null or p.obra_id = v_obra) and p.impeditivo and p.situacao in ('nao_enviado', 'devolvido', 'vencido')),
      'ncs_abertas', (select count(*) from public.seg_nao_conformidades n join public.seg_vistorias v on v.id = n.vistoria_id
                      where n.empresa_id = p_empresa and (v_obra is null or v.obra_id = v_obra) and n.situacao in ('aberta', 'respondida')),
      'automatico', (select a.indicadores from public.aval_automatico a where a.competencia = p_competencia and a.empresa_id = p_empresa and a.obra_id = v_obra),
      'plano', (select jsonb_build_object('situacao', pl.situacao, 'itens', pl.itens, 'melhorias', pl.melhorias, 'enviado_em', pl.enviado_em, 'competencia', pl.competencia)
                from public.aval_planos pl where pl.empresa_id = p_empresa and pl.competencia = v_prev and pl.situacao in ('enviado', 'aceito', 'devolvido'))));
end $$;

create or replace function public.salvar_avaliacao(p_competencia date, p_empresa uuid, p_obra uuid, p_bloco text,
                                                   p_respostas jsonb, p_tolerancia jsonb, p_observacao text, p_enviar boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_area text := app.aval_area();
  v_cfg jsonb;
  b jsonb;
  v_obra uuid;
  q jsonb;
  v_resp jsonb := '{}'::jsonb;
  v_r jsonb;
  v_nota text;
  v_com text;
  v_esc jsonb;
  v_tol jsonb := '[]'::jsonb;
  t text;
  v_obs text := nullif(btrim(coalesce(p_observacao, '')), '');
  v_final numeric;
  v_id uuid;
begin
  if not exists (select 1 from public.aval_ciclos where competencia = p_competencia) then raise exception 'Mês sem avaliação aberta'; end if;
  v_cfg := app.aval_cfg(p_competencia);
  b := app.aval_bloco(v_cfg, p_bloco);
  if b is null or b ->> 'area' = 'automatico' then raise exception 'Bloco inválido'; end if;
  v_obra := case when b ->> 'area' = 'suprimentos' then null else p_obra end;
  if v_area is distinct from b ->> 'area' or not app.aval_pode_responder(v_area, v_obra) then raise exception 'Este bloco não é da sua área ou obra'; end if;
  if not exists (select 1 from public.aval_participantes p where p.competencia = p_competencia and p.empresa_id = p_empresa and (v_obra is null or p.obra_id = v_obra)) then
    raise exception 'Este fornecedor não está na avaliação do mês';
  end if;
  if app.aval_ate(p_competencia, p_empresa, v_obra, p_bloco) < app.aval_hoje() then raise exception 'O prazo desta avaliação terminou. Peça a reabertura ao Suprimentos'; end if;
  if jsonb_typeof(coalesce(p_respostas, '{}'::jsonb)) <> 'object' then raise exception 'Respostas inválidas'; end if;

  for q in select x from jsonb_array_elements(b -> 'perguntas') x where (x ->> 'ativa')::boolean loop
    v_r := p_respostas -> (q ->> 'codigo');
    v_com := nullif(btrim(coalesce(v_r ->> 'comentario', '')), '');
    if v_r is null or (v_r ->> 'nota' is null and not coalesce((v_r ->> 'na')::boolean, false)) then
      if p_enviar then raise exception 'Responda todas as perguntas antes de enviar'; end if;
      if v_com is not null then v_resp := v_resp || jsonb_build_object(q ->> 'codigo', jsonb_build_object('comentario', left(v_com, 1000))); end if;
      continue;
    end if;
    if coalesce((v_r ->> 'na')::boolean, false) then
      v_resp := v_resp || jsonb_build_object(q ->> 'codigo', jsonb_strip_nulls(jsonb_build_object('na', true, 'nota', null, 'comentario', left(v_com, 1000))));
      continue;
    end if;
    v_nota := v_r ->> 'nota';
    v_esc := null;
    select e into v_esc from jsonb_array_elements(v_cfg -> 'escala') e where e ->> 'valor' = v_nota;
    if v_esc is null then raise exception 'Nota inválida na pergunta "%"', q ->> 'texto'; end if;
    if p_enviar and coalesce((v_esc ->> 'comentario')::boolean, false) and coalesce(length(v_com), 0) < 5 then
      raise exception 'Comente a nota % da pergunta "%"', v_nota, q ->> 'texto';
    end if;
    v_resp := v_resp || jsonb_build_object(q ->> 'codigo', jsonb_strip_nulls(jsonb_build_object('nota', v_nota::int, 'comentario', left(v_com, 1000))));
  end loop;

  for t in select jsonb_array_elements_text(coalesce(p_tolerancia, '[]'::jsonb)) loop
    if v_cfg -> 'tolerancia_zero' ->> 'bloco' is distinct from p_bloco
       or not exists (select 1 from jsonb_array_elements(v_cfg -> 'tolerancia_zero' -> 'itens') i where i ->> 'codigo' = t) then
      raise exception 'Item de tolerância zero inválido';
    end if;
    if not v_tol ? t then v_tol := v_tol || to_jsonb(t); end if;
  end loop;
  if p_enviar and jsonb_array_length(v_tol) > 0 and coalesce(length(v_obs), 0) < 10 then
    raise exception 'Descreva na observação o que aconteceu no item de tolerância zero (pelo menos 10 letras)';
  end if;
  if length(coalesce(v_obs, '')) > 2000 then raise exception 'A observação pode ter até 2000 letras'; end if;

  v_final := case when p_enviar then app.aval_nota_bloco(v_resp, v_tol) end;
  if not p_enviar and exists (select 1 from public.aval_respostas x where x.competencia = p_competencia and x.empresa_id = p_empresa
                                and x.obra_id is not distinct from v_obra and x.bloco = p_bloco and x.situacao = 'enviada') then
    raise exception 'Esta avaliação já foi enviada. Para mudar, use Enviar de novo';
  end if;

  insert into public.aval_respostas as x (competencia, empresa_id, obra_id, bloco, area, situacao, respostas, tolerancia, observacao, nota,
                                          iniciada_por, atualizada_por, atualizada_em, enviada_por, enviada_em)
  values (p_competencia, p_empresa, v_obra, p_bloco, b ->> 'area', case when p_enviar then 'enviada' else 'rascunho' end, v_resp, v_tol, v_obs, v_final,
          auth.uid(), auth.uid(), now(), case when p_enviar then auth.uid() end, case when p_enviar then now() end)
  on conflict (competencia, empresa_id, coalesce(obra_id, '00000000-0000-0000-0000-000000000000'::uuid), bloco) do update
    set respostas = excluded.respostas, tolerancia = excluded.tolerancia, observacao = excluded.observacao,
        situacao = case when p_enviar then 'enviada' else x.situacao end,
        nota = case when p_enviar then excluded.nota else x.nota end,
        atualizada_por = auth.uid(), atualizada_em = now(),
        enviada_por = case when p_enviar then auth.uid() else x.enviada_por end,
        enviada_em = case when p_enviar then now() else x.enviada_em end
  returning x.id into v_id;
  if p_enviar then
    perform app.registrar_evento('aval_respostas', v_id, 'avaliacao_enviada',
      jsonb_build_object('competencia', p_competencia, 'empresa_id', p_empresa, 'obra_id', v_obra, 'bloco', p_bloco, 'nota', v_final, 'tolerancia_zero', v_tol));
  end if;
  return jsonb_build_object('id', v_id, 'situacao', case when p_enviar then 'enviada' else (select situacao from public.aval_respostas where id = v_id) end, 'nota', v_final);
end $$;

-- ------------------------------------------------------------------------------------------------ Painel do Suprimentos
create or replace function public.avaliacao_painel(p_competencia date default null, p_obra uuid default null, p_tipo text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_comp date;
  c public.aval_ciclos;
  v_cfg jsonb;
  v_prev date;
  v_hoje date := app.aval_hoje();
begin
  if not app.eh_gestao_fornecedor() then raise exception 'Apenas o Suprimentos e o administrativo veem o painel da avaliação'; end if;
  perform app.aval_abrir_ciclos();
  v_comp := coalesce(date_trunc('month', p_competencia)::date, (select max(competencia) from public.aval_ciclos));
  select * into c from public.aval_ciclos where competencia = v_comp;
  v_cfg := app.aval_cfg(coalesce(v_comp, date_trunc('month', v_hoje)::date));
  v_prev := (v_comp - interval '1 month')::date;
  return jsonb_build_object(
    'ativa', coalesce((select ativa from public.aval_situacao where id = 1), false),
    'pode_decidir', app.eh_suprimentos(),
    'competencias', coalesce((select jsonb_agg(jsonb_build_object('competencia', x.competencia, 'prazo', x.prazo, 'aberta', x.prazo >= v_hoje) order by x.competencia desc)
                              from public.aval_ciclos x), '[]'::jsonb),
    'competencia', c.competencia, 'prazo', c.prazo, 'aberta', c.prazo >= v_hoje,
    'blocos', (select jsonb_agg(jsonb_build_object('codigo', b ->> 'codigo', 'nome', b ->> 'nome', 'area', b ->> 'area', 'peso', (b ->> 'peso')::numeric))
               from jsonb_array_elements(v_cfg -> 'blocos') b where (b ->> 'peso')::numeric > 0),
    'faixas', v_cfg -> 'faixas',
    'reabrir_dias', (v_cfg -> 'calendario' ->> 'reabrir_dias')::int,
    'ranking', case when c.competencia is null then '[]'::jsonb else coalesce((
      with prev as materialized (select x.empresa_id, x.nota, x.faixa from app.aval_resultado(v_prev) x where exists (select 1 from public.aval_ciclos where competencia = v_prev)),
           crit as materialized (select app.aval_criticos(c.competencia) as id),
           notas as materialized (select * from app.aval_notas_mes(c.competencia))
      select jsonb_agg(jsonb_build_object(
        'empresa_id', e.id, 'empresa', e.razao_social, 'tipos', to_jsonb(e.tipos), 'situacao_fornecedor', e.situacao_fornecedor,
        'obras', (select jsonb_agg(jsonb_build_object('obra_id', n.obra_id, 'obra', o.nome, 'nota', n.nota, 'blocos', n.blocos) order by o.nome)
                  from notas n join public.obras o on o.id = n.obra_id
                  where n.empresa_id = e.id and (p_obra is null or n.obra_id = p_obra)),
        'nota', r.nota, 'media', r.media, 'meses_media', r.meses_media, 'faixa', r.faixa, 'tolerancia_zero', r.tolerancia_zero,
        'nota_anterior', ant.nota, 'faixa_anterior', ant.faixa ->> 'codigo',
        'critico', c.prazo < v_hoje and e.id in (select id from crit),
        'decisao', (select jsonb_build_object('decisao', d.decisao, 'justificativa', d.justificativa, 'decidida_em', d.decidida_em,
                      'decidida_por', (select nome from public.usuarios where id = d.decidida_por))
                    from public.aval_decisoes d where d.empresa_id = e.id and d.competencia = c.competencia),
        'plano', (select jsonb_build_object('id', pl.id, 'situacao', pl.situacao, 'enviado_em', pl.enviado_em)
                  from public.aval_planos pl where pl.empresa_id = e.id and pl.competencia = c.competencia)
      ) order by r.media desc nulls last, e.razao_social)
      from app.aval_resultado(c.competencia) r
      join public.empresas e on e.id = r.empresa_id
      left join prev ant on ant.empresa_id = e.id
      where (p_tipo is null or p_tipo = any (e.tipos))
        and (p_obra is null or exists (select 1 from public.aval_participantes p where p.competencia = c.competencia and p.empresa_id = e.id and p.obra_id = p_obra))), '[]'::jsonb) end,
    'media_anterior', (select round(avg(x.nota), 2) from app.aval_resultado(v_prev) x where exists (select 1 from public.aval_ciclos where competencia = v_prev)),
    'pendencias', case when c.competencia is null then '[]'::jsonb else coalesce((
      select jsonb_agg(jsonb_build_object('area', a.area, 'respondidas', a.resp, 'pendentes', a.pend, 'nao_respondidas', a.nao) order by a.ordem)
      from (
        select x.area, x.ordem,
          count(*) filter (where r.situacao = 'enviada') as resp,
          count(*) filter (where r.situacao is distinct from 'enviada' and app.aval_ate(c.competencia, x.empresa_id, x.obra_id, x.bloco) >= v_hoje) as pend,
          count(*) filter (where r.situacao is distinct from 'enviada' and app.aval_ate(c.competencia, x.empresa_id, x.obra_id, x.bloco) < v_hoje) as nao
        from (
          select distinct p.empresa_id, case when b ->> 'area' = 'suprimentos' then null else p.obra_id end as obra_id, b ->> 'codigo' as bloco, b ->> 'area' as area,
                 case b ->> 'area' when 'engenharia' then 1 when 'tst' then 2 else 3 end as ordem
          from public.aval_participantes p cross join jsonb_array_elements(v_cfg -> 'blocos') b
          where p.competencia = c.competencia and b ->> 'area' <> 'automatico' and (b ->> 'peso')::numeric > 0
            and (p_obra is null or p.obra_id = p_obra)
        ) x
        left join public.aval_respostas r on r.competencia = c.competencia and r.empresa_id = x.empresa_id and r.obra_id is not distinct from x.obra_id and r.bloco = x.bloco
        group by x.area, x.ordem) a), '[]'::jsonb) end,
    'nao_respondidas', case when c.competencia is null then '[]'::jsonb else coalesce((
      select jsonb_agg(jsonb_build_object('empresa_id', x.empresa_id, 'empresa', e.razao_social, 'obra_id', x.obra_id, 'obra', o.nome,
               'bloco', x.bloco, 'bloco_nome', x.nome, 'area', x.area, 'pode_reabrir', app.aval_ate(c.competencia, x.empresa_id, x.obra_id, x.bloco) < v_hoje
                 and v_hoje <= c.prazo + (v_cfg -> 'calendario' ->> 'reabrir_dias')::int) order by e.razao_social, o.nome)
      from (
        select distinct p.empresa_id, case when b ->> 'area' = 'suprimentos' then null else p.obra_id end as obra_id, b ->> 'codigo' as bloco, b ->> 'nome' as nome, b ->> 'area' as area
        from public.aval_participantes p cross join jsonb_array_elements(v_cfg -> 'blocos') b
        where p.competencia = c.competencia and b ->> 'area' <> 'automatico' and (b ->> 'peso')::numeric > 0 and (p_obra is null or p.obra_id = p_obra)
      ) x
      join public.empresas e on e.id = x.empresa_id
      left join public.obras o on o.id = x.obra_id
      where app.aval_ate(c.competencia, x.empresa_id, x.obra_id, x.bloco) < v_hoje
        and not exists (select 1 from public.aval_respostas r where r.competencia = c.competencia and r.empresa_id = x.empresa_id
                          and r.obra_id is not distinct from x.obra_id and r.bloco = x.bloco and r.situacao = 'enviada')), '[]'::jsonb) end,
    'planos', coalesce((
      select jsonb_agg(jsonb_build_object('id', pl.id, 'empresa_id', pl.empresa_id, 'empresa', e.razao_social, 'competencia', pl.competencia,
               'situacao', pl.situacao, 'itens', pl.itens, 'melhorias', pl.melhorias, 'enviado_em', pl.enviado_em,
               'enviado_por', (select nome from public.usuarios where id = pl.enviado_por),
               'conferido_em', pl.conferido_em, 'motivo_devolucao', pl.motivo_devolucao,
               'pontos', app.aval_pontos(pl.competencia, pl.empresa_id)) order by pl.enviado_em)
      from public.aval_planos pl join public.empresas e on e.id = pl.empresa_id
      where pl.situacao = 'enviado'), '[]'::jsonb));
end $$;

-- Histórico de um fornecedor, mês a mês (aberto a partir do ranking).
create or replace function public.avaliacao_historico_fornecedor(p_empresa uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not app.eh_gestao_fornecedor() then raise exception 'Apenas o Suprimentos e o administrativo veem o histórico da avaliação'; end if;
  return jsonb_build_object(
    'empresa', (select razao_social from public.empresas where id = p_empresa),
    'situacao_fornecedor', (select situacao_fornecedor from public.empresas where id = p_empresa),
    'meses', coalesce((
      select jsonb_agg(jsonb_build_object(
        'competencia', c.competencia, 'prazo', c.prazo,
        'nota', r.nota, 'media', r.media, 'meses_media', r.meses_media, 'faixa', r.faixa, 'tolerancia_zero', r.tolerancia_zero,
        'obras', (select jsonb_agg(jsonb_build_object('obra', o.nome, 'nota', n.nota, 'blocos', n.blocos) order by o.nome)
                  from app.aval_notas_mes(c.competencia) n join public.obras o on o.id = n.obra_id where n.empresa_id = p_empresa),
        'respostas', (select jsonb_agg(jsonb_build_object('bloco', x.bloco, 'area', x.area, 'obra', (select o.nome from public.obras o where o.id = x.obra_id),
                        'situacao', x.situacao, 'nota', x.nota, 'observacao', x.observacao, 'tolerancia', x.tolerancia,
                        'comentarios', (select jsonb_agg(jsonb_build_object('pergunta', (select p ->> 'texto' from jsonb_array_elements(app.aval_bloco(app.aval_cfg(c.competencia), x.bloco) -> 'perguntas') p where p ->> 'codigo' = q.key),
                                          'nota', q.value -> 'nota', 'comentario', q.value ->> 'comentario'))
                                        from jsonb_each(x.respostas) q where q.value ? 'comentario'),
                        'enviada_por', (select nome from public.usuarios where id = x.enviada_por), 'enviada_em', x.enviada_em) order by x.bloco)
                      from public.aval_respostas x where x.competencia = c.competencia and x.empresa_id = p_empresa),
        'plano', (select jsonb_build_object('situacao', pl.situacao, 'itens', pl.itens, 'melhorias', pl.melhorias, 'enviado_em', pl.enviado_em,
                    'conferido_em', pl.conferido_em, 'motivo_devolucao', pl.motivo_devolucao)
                  from public.aval_planos pl where pl.empresa_id = p_empresa and pl.competencia = c.competencia),
        'decisao', (select jsonb_build_object('decisao', d.decisao, 'justificativa', d.justificativa, 'decidida_em', d.decidida_em,
                      'decidida_por', (select nome from public.usuarios where id = d.decidida_por))
                    from public.aval_decisoes d where d.empresa_id = p_empresa and d.competencia = c.competencia)
      ) order by c.competencia desc)
      from public.aval_ciclos c
      join lateral (select * from app.aval_resultado(c.competencia) x where x.empresa_id = p_empresa) r on true), '[]'::jsonb));
end $$;

create or replace function public.reabrir_avaliacao(p_competencia date, p_empresa uuid, p_obra uuid, p_bloco text, p_motivo text) returns date
language plpgsql security definer set search_path = public as $$
declare
  c public.aval_ciclos;
  v_cfg jsonb;
  b jsonb;
  v_obra uuid;
  v_ate date;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_hoje date := app.aval_hoje();
begin
  if not app.eh_suprimentos() then raise exception 'Apenas o Suprimentos reabre uma avaliação'; end if;
  select * into c from public.aval_ciclos where competencia = p_competencia;
  if c.competencia is null then raise exception 'Mês sem avaliação'; end if;
  v_cfg := app.aval_cfg(p_competencia);
  b := app.aval_bloco(v_cfg, p_bloco);
  if b is null or b ->> 'area' = 'automatico' then raise exception 'Bloco inválido'; end if;
  v_obra := case when b ->> 'area' = 'suprimentos' then null else p_obra end;
  if not exists (select 1 from public.aval_participantes p where p.competencia = p_competencia and p.empresa_id = p_empresa and (v_obra is null or p.obra_id = v_obra)) then
    raise exception 'Este fornecedor não está na avaliação do mês';
  end if;
  if app.aval_ate(p_competencia, p_empresa, v_obra, p_bloco) >= v_hoje then raise exception 'Esta avaliação ainda está no prazo'; end if;
  v_ate := c.prazo + (v_cfg -> 'calendario' ->> 'reabrir_dias')::int;
  if v_hoje > v_ate then raise exception 'Passou o limite para reabrir este mês (até %)', to_char(v_ate, 'DD/MM/YYYY'); end if;
  if length(coalesce(v_motivo, '')) < 5 then raise exception 'Escreva o motivo da reabertura (pelo menos 5 letras)'; end if;
  insert into public.aval_reaberturas (competencia, empresa_id, obra_id, bloco, ate, motivo, criada_por)
  values (p_competencia, p_empresa, v_obra, p_bloco, v_ate, left(v_motivo, 300), auth.uid());
  perform app.registrar_evento('empresas', p_empresa, 'avaliacao_reaberta',
    jsonb_build_object('competencia', p_competencia, 'obra_id', v_obra, 'bloco', p_bloco, 'ate', v_ate, 'motivo', v_motivo));
  return v_ate;
end $$;

create or replace function public.decidir_fornecedor_critico(p_empresa uuid, p_competencia date, p_decisao text, p_justificativa text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_just text := nullif(regexp_replace(btrim(coalesce(p_justificativa, '')), '\s+', ' ', 'g'), '');
  c public.aval_ciclos;
  r record;
begin
  if not app.eh_suprimentos() then raise exception 'Apenas o Suprimentos decide sobre o fornecedor crítico'; end if;
  select * into c from public.aval_ciclos where competencia = p_competencia;
  if c.competencia is null or c.prazo >= app.aval_hoje() then raise exception 'O mês ainda não terminou'; end if;
  if coalesce(p_decisao, '') not in ('bloquear', 'manter', 'mais_um_mes') then raise exception 'Decisão inválida'; end if;
  if p_empresa not in (select app.aval_criticos(p_competencia)) then raise exception 'Este fornecedor não está na faixa crítica pelos meses seguidos'; end if;
  if exists (select 1 from public.aval_decisoes where empresa_id = p_empresa and competencia = p_competencia) then raise exception 'A decisão deste mês já foi registrada'; end if;
  if length(coalesce(v_just, '')) < 10 then raise exception 'Escreva a justificativa (pelo menos 10 letras)'; end if;
  if p_decisao = 'mais_um_mes' and not exists (select 1 from public.aval_planos where empresa_id = p_empresa and competencia = p_competencia and situacao in ('enviado', 'aceito')) then
    raise exception 'Mais um mês só com o plano de ação do fornecedor enviado';
  end if;
  insert into public.aval_decisoes (empresa_id, competencia, decisao, justificativa, decidida_por)
  values (p_empresa, p_competencia, p_decisao, left(v_just, 500), auth.uid());
  if p_decisao = 'bloquear' and (select situacao_fornecedor from public.empresas where id = p_empresa) <> 'bloqueado' then
    select * into r from app.aval_resultado(p_competencia) x where x.empresa_id = p_empresa;
    perform public.mudar_situacao_fornecedor(p_empresa, 'bloqueado',
      left('Avaliação mensal: faixa ' || coalesce(r.faixa ->> 'codigo', '') || ' por meses seguidos (média ' || coalesce(replace(r.media::text, '.', ','), '-') || ' em '
           || to_char(p_competencia, 'MM/YYYY') || '). ' || v_just, 500));
  end if;
  perform app.registrar_evento('empresas', p_empresa, 'avaliacao_decisao_critico',
    jsonb_build_object('competencia', p_competencia, 'decisao', p_decisao, 'justificativa', v_just));
end $$;

-- ------------------------------------------------------------------------------------------------ Fornecedor
create or replace function public.avaliacao_meu_resultado(p_competencia date default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp uuid[] := array(select app.minhas_empresas());
  v_hoje date := app.aval_hoje();
  v_comp date;
  v_cfg jsonb;
  v_prev date;
begin
  if cardinality(v_emp) = 0 then raise exception 'Acesso só para fornecedores'; end if;
  perform app.aval_abrir_ciclos();
  v_comp := coalesce(date_trunc('month', p_competencia)::date,
    (select max(c.competencia) from public.aval_ciclos c where c.prazo < v_hoje
       and exists (select 1 from public.aval_participantes p where p.competencia = c.competencia and p.empresa_id = any (v_emp))));
  if v_comp is not null and not exists (select 1 from public.aval_ciclos c where c.competencia = v_comp and c.prazo < v_hoje) then
    raise exception 'O resultado deste mês ainda não foi fechado';
  end if;
  v_cfg := app.aval_cfg(v_comp);
  v_prev := (v_comp - interval '1 month')::date;
  return jsonb_build_object(
    'competencias', coalesce((select jsonb_agg(c.competencia order by c.competencia desc) from public.aval_ciclos c
                              where c.prazo < v_hoje and exists (select 1 from public.aval_participantes p where p.competencia = c.competencia and p.empresa_id = any (v_emp))), '[]'::jsonb),
    'competencia', v_comp,
    'empresas', case when v_comp is null then '[]'::jsonb else coalesce((
      with prev as materialized (select x.empresa_id, x.nota from app.aval_resultado(v_prev) x where exists (select 1 from public.aval_ciclos where competencia = v_prev))
      select jsonb_agg(jsonb_build_object(
        'empresa_id', e.id, 'empresa', e.razao_social,
        'nota', r.nota, 'media', r.media, 'meses_media', r.meses_media,
        'faixa', r.faixa, 'nota_anterior', (select x.nota from prev x where x.empresa_id = e.id),
        'obras', (select jsonb_agg(jsonb_build_object('obra', o.nome, 'nota', n.nota,
                    'blocos', (select jsonb_agg(jsonb_build_object('codigo', b ->> 'codigo', 'nome', b ->> 'nome', 'peso', (b ->> 'peso')::numeric,
                                 'area', case b ->> 'area' when 'engenharia' then 'Engenharia da obra' when 'tst' then 'Segurança do trabalho'
                                              when 'suprimentos' then 'Suprimentos' else 'Calculado pelo portal' end,
                                 'nota', n.blocos -> (b ->> 'codigo')))
                               from jsonb_array_elements(v_cfg -> 'blocos') b where (b ->> 'peso')::numeric > 0)) order by o.nome)
                  from app.aval_notas_mes(v_comp) n join public.obras o on o.id = n.obra_id where n.empresa_id = e.id),
        'observacoes', (select jsonb_agg(jsonb_build_object('obra', (select o.nome from public.obras o where o.id = x.obra_id),
                          'area', case x.area when 'engenharia' then 'Engenharia da obra' when 'tst' then 'Segurança do trabalho' else 'Suprimentos' end,
                          'texto', x.observacao))
                        from public.aval_respostas x where x.competencia = v_comp and x.empresa_id = e.id and x.situacao = 'enviada' and nullif(btrim(x.observacao), '') is not null),
        'pontos', app.aval_pontos(v_comp, e.id),
        'plano_obrigatorio', coalesce((r.faixa ->> 'exige_plano')::boolean, false),
        'plano_prazo', (select c.prazo + (v_cfg -> 'plano' ->> 'prazo_dias')::int from public.aval_ciclos c where c.competencia = v_comp),
        'plano', (select jsonb_build_object('id', pl.id, 'situacao', pl.situacao, 'itens', pl.itens, 'melhorias', pl.melhorias, 'enviado_em', pl.enviado_em,
                    'conferido_em', pl.conferido_em, 'motivo_devolucao', pl.motivo_devolucao)
                  from public.aval_planos pl where pl.empresa_id = e.id and pl.competencia = v_comp)
      ) order by e.razao_social)
      from app.aval_resultado(v_comp) r join public.empresas e on e.id = r.empresa_id
      where e.id = any (v_emp) and r.nota is not null), '[]'::jsonb) end);
end $$;

create or replace function public.salvar_plano_acao(p_empresa uuid, p_competencia date, p_itens jsonb, p_melhorias text, p_enviar boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  c public.aval_ciclos;
  v_pontos jsonb;
  v_itens jsonb := '[]'::jsonb;
  i jsonb;
  p jsonb;
  v_obr boolean;
  v_mel text := nullif(btrim(coalesce(p_melhorias, '')), '');
  pl public.aval_planos;
  v_prazo date;
begin
  if p_empresa is null or p_empresa not in (select app.minhas_empresas()) then raise exception 'Empresa fora do seu acesso'; end if;
  select * into c from public.aval_ciclos where competencia = p_competencia;
  if c.competencia is null or c.prazo >= app.aval_hoje() then raise exception 'O resultado deste mês ainda não foi fechado'; end if;
  if not exists (select 1 from app.aval_resultado(p_competencia) r where r.empresa_id = p_empresa and r.nota is not null) then raise exception 'Sem avaliação neste mês'; end if;
  select * into pl from public.aval_planos where empresa_id = p_empresa and competencia = p_competencia for update;
  if pl.situacao in ('enviado', 'aceito') then raise exception 'O plano de ação já foi enviado'; end if;
  v_pontos := app.aval_pontos(p_competencia, p_empresa);
  select coalesce((r.faixa ->> 'exige_plano')::boolean, false) into v_obr from app.aval_resultado(p_competencia) r where r.empresa_id = p_empresa;
  for p in select * from jsonb_array_elements(v_pontos) loop
    select x into i from jsonb_array_elements(coalesce(p_itens, '[]'::jsonb)) x where x ->> 'chave' = p ->> 'chave';
    if i is null or (nullif(btrim(coalesce(i ->> 'o_que', '')), '') is null and nullif(btrim(coalesce(i ->> 'responsavel', '')), '') is null and nullif(i ->> 'prazo', '') is null) then
      if p_enviar and v_obr then raise exception 'Preencha o plano de cada ponto: "%"', p ->> 'pergunta'; end if;
      continue;
    end if;
    if p_enviar and (length(btrim(coalesce(i ->> 'o_que', ''))) < 5 or length(btrim(coalesce(i ->> 'responsavel', ''))) < 2 or nullif(i ->> 'prazo', '') is null) then
      raise exception 'Informe o que será feito, o responsável e o prazo em: "%"', p ->> 'pergunta';
    end if;
    if nullif(i ->> 'prazo', '') is not null and (i ->> 'prazo')::date < c.prazo then raise exception 'O prazo do plano não pode ser antes de %', to_char(c.prazo, 'DD/MM/YYYY'); end if;
    v_itens := v_itens || jsonb_build_object('chave', p ->> 'chave', 'o_que', left(btrim(coalesce(i ->> 'o_que', '')), 1000),
      'responsavel', left(btrim(coalesce(i ->> 'responsavel', '')), 120), 'prazo', nullif(i ->> 'prazo', '')::date);
  end loop;
  if p_enviar and jsonb_array_length(v_itens) = 0 and v_mel is null then raise exception 'Preencha pelo menos um ponto ou uma melhoria'; end if;
  if length(coalesce(v_mel, '')) > 2000 then raise exception 'As melhorias podem ter até 2000 letras'; end if;
  insert into public.aval_planos as x (empresa_id, competencia, situacao, itens, melhorias, enviado_em, enviado_por, atualizado_em)
  values (p_empresa, p_competencia, case when p_enviar then 'enviado' else 'rascunho' end, v_itens, v_mel,
          case when p_enviar then now() end, case when p_enviar then auth.uid() end, now())
  on conflict (empresa_id, competencia) do update
    set itens = excluded.itens, melhorias = excluded.melhorias, atualizado_em = now(),
        situacao = case when p_enviar then 'enviado' else x.situacao end,
        enviado_em = case when p_enviar then now() else x.enviado_em end,
        enviado_por = case when p_enviar then auth.uid() else x.enviado_por end
  returning * into pl;
  if p_enviar then
    perform app.registrar_evento('aval_planos', pl.id, 'plano_acao_enviado', jsonb_build_object('competencia', p_competencia, 'itens', jsonb_array_length(v_itens)));
  end if;
  return jsonb_build_object('id', pl.id, 'situacao', pl.situacao);
end $$;

create or replace function public.conferir_plano_acao(p_plano uuid, p_aceitar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  pl public.aval_planos;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not app.eh_suprimentos() then raise exception 'Apenas o Suprimentos confere o plano de ação'; end if;
  select * into pl from public.aval_planos where id = p_plano for update;
  if pl.id is null then raise exception 'Plano não encontrado'; end if;
  if pl.situacao <> 'enviado' then raise exception 'Este plano não está esperando conferência'; end if;
  if not p_aceitar and length(coalesce(v_motivo, '')) < 10 then raise exception 'Escreva o que falta no plano (pelo menos 10 letras)'; end if;
  update public.aval_planos
     set situacao = case when p_aceitar then 'aceito' else 'devolvido' end, conferido_em = now(), conferido_por = auth.uid(),
         motivo_devolucao = case when p_aceitar then null else left(v_motivo, 1000) end
   where id = p_plano;
  perform app.registrar_evento('aval_planos', p_plano, case when p_aceitar then 'plano_acao_aceito' else 'plano_acao_devolvido' end,
    jsonb_build_object('motivo', v_motivo));
  if not p_aceitar then
    perform app.enfileirar_email('avaliacao_plano_devolvido', pl.empresa_id,
      jsonb_build_object('mes', to_char(pl.competencia, 'MM/YYYY'), 'motivo', v_motivo), 'aval-plano-devolvido|' || p_plano || '|' || extract(epoch from now())::bigint);
  end if;
end $$;

-- ------------------------------------------------------------------------------------------------ Rotina diária (envio automático)
create or replace function public.processar_avaliacoes() returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_hoje date := app.aval_hoje();
  c public.aval_ciclos;
  v_cfg jsonb;
  u record;
  r record;
  n_lemb int := 0; n_res int := 0; n_plano int := 0;
  v_mes text;
begin
  perform app.aval_abrir_ciclos();
  for c in select * from public.aval_ciclos order by competencia loop
    v_cfg := app.aval_cfg(c.competencia);
    v_mes := to_char(c.competencia, 'MM/YYYY');
    -- Lembrete a quem ainda não respondeu (uma vez por mês).
    if c.lembrete_enviado_em is null and v_hoje >= app.aval_dia(c.competencia, (v_cfg -> 'calendario' ->> 'lembrete_dia')::int) and v_hoje <= c.prazo then
      for u in
        select us.id, us.email, us.nome, count(*) as qtd
        from public.usuarios us
        cross join lateral (
          select distinct p.empresa_id, case when b ->> 'area' = 'suprimentos' then null else p.obra_id end as obra_id, b ->> 'codigo' as bloco
          from public.aval_participantes p cross join jsonb_array_elements(v_cfg -> 'blocos') b
          where p.competencia = c.competencia and b ->> 'area' = us.perfil::text and (b ->> 'peso')::numeric > 0
            and (us.perfil = 'suprimentos' or exists (select 1 from public.tst_obras t where t.usuario_id = us.id and t.obra_id = p.obra_id))) x
        where us.ativo and us.perfil in ('engenharia', 'tst', 'suprimentos')
          and not exists (select 1 from public.aval_respostas ar where ar.competencia = c.competencia and ar.empresa_id = x.empresa_id
                            and ar.obra_id is not distinct from x.obra_id and ar.bloco = x.bloco and ar.situacao = 'enviada')
        group by us.id, us.email, us.nome
      loop
        perform app.enfileirar_email('avaliacao_lembrete', null,
          jsonb_build_object('nome', split_part(u.nome, ' ', 1), 'quantidade', u.qtd, 'mes', v_mes, 'prazo', to_char(c.prazo, 'DD/MM/YYYY')),
          'aval-lembrete|' || c.competencia || '|' || u.id, u.email);
        n_lemb := n_lemb + 1;
      end loop;
      update public.aval_ciclos set lembrete_enviado_em = now() where competencia = c.competencia;
    end if;
    -- Resultado ao fornecedor, depois do prazo (uma vez por mês e empresa).
    if c.resultado_enviado_em is null and v_hoje > c.prazo then
      for r in select x.*, e.razao_social from app.aval_resultado(c.competencia) x join public.empresas e on e.id = x.empresa_id where x.nota is not null loop
        perform app.enfileirar_email('avaliacao_resultado', r.empresa_id,
          jsonb_build_object('mes', v_mes, 'nota', replace(to_char(r.nota, 'FM990.0'), '.', ','), 'media', replace(to_char(r.media, 'FM990.0'), '.', ','),
            'faixa', coalesce(r.faixa ->> 'codigo', '') || ' ' || coalesce(r.faixa ->> 'nome', ''),
            'plano', case when coalesce((r.faixa ->> 'exige_plano')::boolean, false)
                       then 'Pela faixa deste mês, o plano de ação é obrigatório. Envie pelo portal até ' || to_char(c.prazo + (v_cfg -> 'plano' ->> 'prazo_dias')::int, 'DD/MM/YYYY') || '.'
                       else 'O plano de ação é opcional neste mês, mas recomendamos responder os pontos de melhoria.' end),
          'aval-resultado|' || c.competencia || '|' || r.empresa_id);
        n_res := n_res + 1;
      end loop;
      update public.aval_ciclos set resultado_enviado_em = now() where competencia = c.competencia;
    end if;
    -- Lembrete do plano obrigatório que ainda não foi enviado.
    if v_hoje > c.prazo and v_hoje >= c.prazo + (v_cfg -> 'plano' ->> 'prazo_dias')::int - (v_cfg -> 'plano' ->> 'lembrete_dias_antes')::int
       and v_hoje <= c.prazo + (v_cfg -> 'plano' ->> 'prazo_dias')::int then
      for r in select x.* from app.aval_resultado(c.competencia) x
               where x.nota is not null and coalesce((x.faixa ->> 'exige_plano')::boolean, false)
                 and not exists (select 1 from public.aval_planos pl where pl.empresa_id = x.empresa_id and pl.competencia = c.competencia and pl.situacao in ('enviado', 'aceito')) loop
        if app.enfileirar_email('avaliacao_plano_lembrete', r.empresa_id,
             jsonb_build_object('mes', v_mes, 'prazo', to_char(c.prazo + (v_cfg -> 'plano' ->> 'prazo_dias')::int, 'DD/MM/YYYY')),
             'aval-plano-lembrete|' || c.competencia || '|' || r.empresa_id) is not null then
          n_plano := n_plano + 1;
        end if;
      end loop;
    end if;
  end loop;
  return jsonb_build_object('lembretes', n_lemb, 'resultados', n_res, 'planos', n_plano);
end $$;

-- ------------------------------------------------------------------------------------------------ Permissões
do $$
declare f text;
begin
  foreach f in array array[
    'avaliacao_config()', 'salvar_config_avaliacao(jsonb)', 'publicar_config_avaliacao(text)', 'ativar_avaliacao(boolean, date)',
    'avaliacao_contador()', 'avaliacao_lista(date)', 'avaliacao_formulario(date, uuid, uuid, text)',
    'salvar_avaliacao(date, uuid, uuid, text, jsonb, jsonb, text, boolean)', 'avaliacao_painel(date, uuid, text)',
    'avaliacao_historico_fornecedor(uuid)', 'reabrir_avaliacao(date, uuid, uuid, text, text)',
    'decidir_fornecedor_critico(uuid, date, text, text)', 'avaliacao_meu_resultado(date)',
    'salvar_plano_acao(uuid, date, jsonb, text, boolean)', 'conferir_plano_acao(uuid, boolean, text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
revoke all on function public.processar_avaliacoes() from public, anon, authenticated;
grant execute on function public.processar_avaliacoes() to service_role;

do $$
declare f text;
begin
  foreach f in array array['aval_hoje()', 'aval_versao(date)', 'aval_cfg(date)', 'aval_dia(date, integer)', 'aval_bloco(jsonb, text)', 'aval_area()',
    'aval_pode_responder(text, uuid)', 'aval_nota_bloco(jsonb, jsonb)', 'aval_faixa(jsonb, numeric)', 'aval_calcular_automatico(date, uuid, uuid, jsonb)',
    'aval_ate(date, uuid, uuid, text)', 'aval_notas_mes(date)', 'aval_resultado(date)', 'aval_pontos(date, uuid)',
    'aval_validar_config(jsonb)', 'aval_itens(date, text)', 'aval_criticos(date)'] loop
    execute format('revoke all on function app.%s from public, anon', f);
    execute format('grant execute on function app.%s to authenticated', f);
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ E-mails
insert into public.modelos_email (tipo, nome, quando, para, ordem, campos, observacao, assunto, corpo) values
('avaliacao_lembrete', 'Avaliação de fornecedores: lembrete', 'No dia do lembrete, para quem ainda tem avaliação a responder no mês', 'Engenharia, TST e Suprimentos', 210,
 array['{nome}', '{quantidade}', '{mes}', '{prazo}', '{endereco_portal}', '{assinatura}'], 'Texto inicial',
 'Avaliação de fornecedores de {mes}: {quantidade} pendente(s) até {prazo}',
 E'Olá, {nome},\n\nVocê tem {quantidade} avaliação(ões) de fornecedor de {mes} para responder no Portal de Terceiros até {prazo}.\n\nAcesse {endereco_portal} e abra o menu Avaliação de fornecedores.\n\nAvaliação não respondida até o prazo fica registrada como não respondida, e o peso do bloco é dividido entre os demais.\n\n{assinatura}'),
('avaliacao_resultado', 'Avaliação mensal: resultado ao fornecedor', 'Depois do prazo da avaliação do mês', 'Fornecedor', 211,
 array['{empresa}', '{mes}', '{nota}', '{media}', '{faixa}', '{plano}', '{endereco_portal}', '{assinatura}'], 'Texto inicial',
 'Avaliação mensal da Emais: resultado de {mes}',
 E'Olá, equipe da {empresa},\n\nO resultado da avaliação mensal de {mes} está disponível no Portal de Terceiros.\n\nNota do mês: {nota}\nMédia dos últimos meses: {media}\nFaixa: {faixa}\n\n{plano}\n\nAcesse {endereco_portal}, abra o menu Avaliação mensal e veja as notas por bloco, os comentários e os pontos a corrigir.\n\n{assinatura}'),
('avaliacao_plano_lembrete', 'Avaliação mensal: plano de ação pendente', 'Alguns dias antes do prazo do plano de ação obrigatório', 'Fornecedor', 212,
 array['{empresa}', '{mes}', '{prazo}', '{endereco_portal}', '{assinatura}'], 'Texto inicial',
 'Plano de ação da avaliação de {mes}: envio até {prazo}',
 E'Olá, equipe da {empresa},\n\nPelo resultado da avaliação mensal de {mes}, o plano de ação é obrigatório e ainda não foi enviado.\n\nAcesse {endereco_portal}, abra o menu Avaliação mensal e informe, para cada ponto, o que será feito, o responsável e o prazo. Envie até {prazo}.\n\n{assinatura}'),
('avaliacao_plano_devolvido', 'Avaliação mensal: plano de ação devolvido', 'Quando o Suprimentos devolve o plano de ação', 'Fornecedor', 213,
 array['{empresa}', '{mes}', '{motivo}', '{endereco_portal}', '{assinatura}'], 'Texto inicial',
 'Plano de ação da avaliação de {mes}: ajustes necessários',
 E'Olá, equipe da {empresa},\n\nConferimos o plano de ação da avaliação de {mes} e ele precisa de ajustes:\n\n{motivo}\n\nAcesse {endereco_portal}, abra o menu Avaliação mensal, ajuste o plano e envie novamente.\n\n{assinatura}')
on conflict (tipo) do nothing;

create or replace function app.email_do_suprimentos(p_tipo text) returns boolean
language sql immutable set search_path = '' as $$
  select p_tipo in ('convite_homologacao', 'homologacao_correcoes', 'homologacao_aprovada', 'homologacao_reprovada', 'certidao_vencida',
                    'avaliacao_lembrete', 'avaliacao_resultado', 'avaliacao_plano_lembrete', 'avaliacao_plano_devolvido');
$$;

-- ------------------------------------------------------------------------------------------------ Notificações
do $$
declare
  v_def text := pg_get_functiondef('public.minhas_notificacoes()'::regprocedure);
  v_ancora text := E'  if v_perfil = ''fornecedor'' then';
  v_bloco text := $b$
  if v_perfil in ('admin', 'suprimentos') then
    -- Plano de ação enviado pelo fornecedor: o Suprimentos confere.
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'aplano-' || pl.id, 'tipo', 'avaliacao_plano', 'vez', 'suprimentos', 'comigo', not v_admin,
        'titulo', 'Plano de ação da avaliação para conferir',
        'detalhe', 'Avaliação de ' || to_char(pl.competencia, 'MM/YYYY') || '.',
        'empresa_id', e.id, 'empresa', e.razao_social, 'obra', null, 'desde', pl.enviado_em, 'ref', pl.id,
        'extra', jsonb_build_object('competencia', pl.competencia)))
      from public.aval_planos pl join public.empresas e on e.id = pl.empresa_id
      where pl.situacao = 'enviado'), '[]'::jsonb);
    -- Fornecedor crítico por meses seguidos, sem decisão.
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'acrit-' || e.id || '-' || c.competencia, 'tipo', 'avaliacao_critico', 'vez', 'suprimentos', 'comigo', not v_admin,
        'titulo', 'Fornecedor na faixa crítica por meses seguidos',
        'detalhe', 'Decida no Painel do Suprimentos: bloquear, manter com justificativa ou dar mais um mês.',
        'empresa_id', e.id, 'empresa', e.razao_social, 'obra', null, 'desde', c.prazo, 'ref', e.id,
        'extra', jsonb_build_object('competencia', c.competencia)))
      from public.aval_ciclos c
      cross join lateral app.aval_criticos(c.competencia) x(empresa_id)
      join public.empresas e on e.id = x.empresa_id
      where c.competencia = (select max(y.competencia) from public.aval_ciclos y where y.prazo < app.aval_hoje())
        and not exists (select 1 from public.aval_decisoes d where d.empresa_id = e.id and d.competencia = c.competencia)), '[]'::jsonb);
  end if;

  if v_perfil = 'fornecedor' then
    -- Plano de ação obrigatório ainda não enviado, ou devolvido pelo Suprimentos.
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'aplano-' || e.id || '-' || c.competencia, 'tipo', 'avaliacao_plano', 'vez', 'voce', 'comigo', true,
        'titulo', case when pl.situacao = 'devolvido' then 'Plano de ação devolvido pelo Suprimentos' else 'Plano de ação da avaliação mensal' end,
        'detalhe', case when pl.situacao = 'devolvido' then pl.motivo_devolucao
                        else 'Avaliação de ' || to_char(c.competencia, 'MM/YYYY') || ': envie o plano de ação até ' || to_char(c.prazo + (app.aval_cfg(c.competencia) -> 'plano' ->> 'prazo_dias')::int, 'DD/MM/YYYY') || '.' end,
        'empresa_id', e.id, 'empresa', e.razao_social, 'obra', null, 'desde', c.prazo, 'ref', e.id,
        'extra', jsonb_build_object('competencia', c.competencia)))
      from public.aval_ciclos c
      cross join lateral app.aval_resultado(c.competencia) x
      join public.empresas e on e.id = x.empresa_id
      left join public.aval_planos pl on pl.empresa_id = e.id and pl.competencia = c.competencia
      where c.competencia = (select max(y.competencia) from public.aval_ciclos y where y.prazo < app.aval_hoje())
        and e.id in (select app.minhas_empresas()) and x.nota is not null
        and ((coalesce((x.faixa ->> 'exige_plano')::boolean, false) and coalesce(pl.situacao, 'rascunho') = 'rascunho') or pl.situacao = 'devolvido')), '[]'::jsonb);
  end if;

$b$;
begin
  if strpos(v_def, 'avaliacao_plano') > 0 then return; end if;
  if strpos(v_def, v_ancora) = 0 then raise exception 'minhas_notificacoes: trecho esperado não encontrado'; end if;
  execute replace(v_def, v_ancora, v_bloco || v_ancora);
end $$;

select app.travar_visualizacao_em_tudo();
