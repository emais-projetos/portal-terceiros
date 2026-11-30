-- Sem atuação na obra: o fornecedor entra só em certas etapas e fica meses sem colaboradores numa obra.
-- Enquanto a obra está pausada para ele, não saem lembrete, notificação e cobrança de medição, aviso de documento
-- vencendo nem cobrança da integração dessa obra (o envio automático lê pausas_obra).
-- Pausar: Suprimentos ou administrativo, com motivo, data de início e previsão de volta (opcional). Na mesma hora
-- podem ser dispensadas as medições em aberto dessas obras (motivo "Sem atuação na obra").
-- Reativar: sempre manual, com um contrato desta obra que comece depois do início da pausa.
-- Quando a previsão de volta chega, aparece em Notificações para o Suprimentos e o administrativo.

create table if not exists public.pausas_obra (
  id             uuid primary key default gen_random_uuid(),
  empresa_id     uuid not null references public.empresas (id) on delete cascade,
  obra_id        uuid not null references public.obras (id) on delete cascade,
  inicio         date not null,
  volta_prevista date,
  motivo         text not null,
  criada_por     uuid references public.usuarios (id) on delete set null,
  criada_em      timestamptz not null default now(),
  reativada_em   timestamptz,
  reativada_por  uuid references public.usuarios (id) on delete set null,
  contrato_id    uuid references public.contratos_fornecedor (id) on delete set null,
  check (volta_prevista is null or volta_prevista > inicio)
);
create unique index if not exists pausas_obra_ativa on public.pausas_obra (empresa_id, obra_id) where reativada_em is null;
create index if not exists pausas_obra_empresa on public.pausas_obra (empresa_id);
alter table public.pausas_obra enable row level security;
drop policy if exists leitura on public.pausas_obra;
create policy leitura on public.pausas_obra for select to authenticated
  using ((select app.eh_gestao_fornecedor()) or empresa_id in (select app.minhas_empresas()));
grant select on public.pausas_obra to authenticated;
-- Só as funções gravam (o fornecedor lê a própria pausa, mas não muda).
revoke insert, update, delete, truncate on public.pausas_obra from anon, authenticated;
revoke insert, update, delete, truncate on public.etiquetas_fornecedor, public.empresas_etiquetas from anon, authenticated;

-- Medições em aberto do fornecedor (o Suprimentos não lê a tabela de medições), para escolher o que dispensar.
create or replace function public.medicoes_em_aberto_fornecedor(p_empresa uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'obra_id', m.obra_id, 'obra', o.nome, 'competencia', m.competencia,
    'status', m.status, 'em_atraso', m.prazo < current_date) order by m.competencia, o.nome), '[]'::jsonb)
  from public.medicoes m join public.obras o on o.id = m.obra_id
  where app.eh_gestao_fornecedor() and m.empresa_id = p_empresa and m.status <> 'aprovada' and m.dispensada_em is null;
$$;

create or replace function public.pausar_atuacao_obra(p_empresa uuid, p_obras uuid[], p_inicio date, p_volta_prevista date, p_motivo text, p_dispensar uuid[])
returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_motivo text := regexp_replace(btrim(coalesce(p_motivo, '')), '\s+', ' ', 'g');
  v_obra uuid;
  v_pausa uuid;
  m public.medicoes;
  n integer := 0;
begin
  if not app.eh_gestao_fornecedor() then raise exception 'Apenas o Suprimentos e o administrativo marcam o fornecedor sem atuação'; end if;
  if coalesce(cardinality(p_obras), 0) = 0 then raise exception 'Escolha pelo menos uma obra'; end if;
  if p_inicio is null then raise exception 'Informe desde quando o fornecedor está sem atuação'; end if;
  if p_inicio > current_date + 60 then raise exception 'A data de início pode ser no máximo 60 dias à frente'; end if;
  if p_volta_prevista is not null and p_volta_prevista <= p_inicio then raise exception 'A previsão de volta precisa ser depois do início'; end if;
  if length(v_motivo) < 5 then raise exception 'Escreva o motivo (pelo menos 5 letras)'; end if;
  if length(v_motivo) > 500 then raise exception 'O motivo pode ter até 500 letras'; end if;
  perform 1 from public.empresas where id = p_empresa for update;
  if not found then raise exception 'Fornecedor não encontrado'; end if;

  foreach v_obra in array array(select distinct x from unnest(p_obras) x) loop
    if not exists (select 1 from public.empresas_obras where empresa_id = p_empresa and obra_id = v_obra and ativo) then
      raise exception 'O fornecedor não está ativo em uma das obras escolhidas';
    end if;
    if exists (select 1 from public.pausas_obra where empresa_id = p_empresa and obra_id = v_obra and reativada_em is null) then
      raise exception 'O fornecedor já está sem atuação em %', (select nome from public.obras where id = v_obra);
    end if;
    insert into public.pausas_obra (empresa_id, obra_id, inicio, volta_prevista, motivo, criada_por)
    values (p_empresa, v_obra, p_inicio, p_volta_prevista, v_motivo, auth.uid()) returning id into v_pausa;
    perform app.registrar_evento('empresas', p_empresa, 'atuacao_pausada', jsonb_build_object(
      'pausa', v_pausa, 'obra_id', v_obra, 'obra', (select nome from public.obras where id = v_obra),
      'inicio', p_inicio, 'volta_prevista', p_volta_prevista, 'motivo', v_motivo));
  end loop;

  -- Medições escolhidas: dispensadas como na tela da medição (ficam aprovadas e saem da cobrança).
  for m in select * from public.medicoes where id = any (coalesce(p_dispensar, '{}')) for update loop
    if m.empresa_id <> p_empresa or m.obra_id is null or not (m.obra_id = any (p_obras)) then raise exception 'Medição de outra empresa ou obra'; end if;
    if m.dispensada_em is not null or m.status = 'aprovada' then continue; end if;
    update public.medicoes
       set status_antes_dispensa = status, status = 'aprovada', dispensada_em = now(), dispensada_por = auth.uid(), motivo_dispensa = 'Sem atuação na obra'
     where id = m.id;
    perform app.registrar_evento('medicoes', m.id, 'medicao_dispensada',
      jsonb_build_object('competencia', m.competencia, 'empresa_id', m.empresa_id, 'obra_id', m.obra_id, 'motivo', 'Sem atuação na obra'));
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.reativar_atuacao_obra(p_pausa uuid, p_contrato uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  pz public.pausas_obra;
  c public.contratos_fornecedor;
begin
  if not app.eh_gestao_fornecedor() then raise exception 'Apenas o Suprimentos e o administrativo reativam o fornecedor na obra'; end if;
  select * into pz from public.pausas_obra where id = p_pausa for update;
  if pz.id is null or pz.reativada_em is not null then raise exception 'O fornecedor não está sem atuação nesta obra'; end if;
  select * into c from public.contratos_fornecedor where id = p_contrato;
  if c.id is null or c.empresa_id <> pz.empresa_id or c.situacao <> 'ativo'
     or not exists (select 1 from public.contratos_obras co where co.contrato_id = c.id and co.obra_id = pz.obra_id) then
    raise exception 'Registre o contrato novo desta obra antes de reativar';
  end if;
  if c.inicio < pz.inicio then raise exception 'O contrato precisa começar depois de % (início da pausa)', to_char(pz.inicio, 'DD/MM/YYYY'); end if;
  update public.pausas_obra set reativada_em = now(), reativada_por = auth.uid(), contrato_id = c.id where id = pz.id;
  perform app.registrar_evento('empresas', pz.empresa_id, 'atuacao_reativada', jsonb_build_object(
    'pausa', pz.id, 'obra_id', pz.obra_id, 'obra', (select nome from public.obras where id = pz.obra_id), 'inicio', pz.inicio, 'contrato', c.numero));
end $$;

-- Ficha do fornecedor: cada obra ativa leva a pausa em aberto.
do $$
declare
  f text := pg_get_functiondef('public.detalhe_homologacao(uuid)'::regprocedure);
  antiga text := $x$jsonb_build_object('id', o.id, 'nome', o.nome, 'numero_contrato', eo.numero_contrato)$x$;
  nova text := $x$jsonb_build_object('id', o.id, 'nome', o.nome, 'numero_contrato', eo.numero_contrato,
        'pausa', (select jsonb_build_object('id', pz.id, 'inicio', pz.inicio, 'volta_prevista', pz.volta_prevista, 'motivo', pz.motivo, 'em', pz.criada_em,
                    'por', (select u.nome from public.usuarios u where u.id = pz.criada_por))
                  from public.pausas_obra pz where pz.empresa_id = e.id and pz.obra_id = o.id and pz.reativada_em is null))$x$;
begin
  if strpos(f, 'pausas_obra') > 0 then return; end if;
  if strpos(f, antiga) = 0 then raise exception 'detalhe_homologacao mudou: revise a inclusão da pausa'; end if;
  execute replace(f, antiga, nova);
end $$;

-- Painel da obra (Emais e fornecedor): colaborador de empresa sem atuação na obra traz a data.
do $$
declare
  f text := pg_get_functiondef('public.painel_obra(uuid)'::regprocedure);
  antiga text := $x$'mensal', coalesce((select x.exige_mensal from public.empresas x where x.id = a.empresa_id), true),$x$;
begin
  if strpos(f, 'pausas_obra') > 0 then return; end if;
  if strpos(f, antiga) = 0 then raise exception 'painel_obra mudou: revise a inclusão da pausa'; end if;
  execute replace(f, antiga, antiga || $x$
        'sem_atuacao_desde', (select pz.inicio from public.pausas_obra pz where pz.empresa_id = a.empresa_id and pz.obra_id = p_obra and pz.reativada_em is null),$x$);
end $$;

-- Notificações: previsão de volta chegou, para o Suprimentos e o administrativo.
do $$
declare
  v_def text := pg_get_functiondef('public.minhas_notificacoes()'::regprocedure);
  v_ancora text := E'  if v_perfil = ''fornecedor'' then';
  v_bloco text := $b$
  if v_perfil in ('admin', 'suprimentos') then
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'volta-' || pz.id, 'tipo', 'volta_prevista', 'vez', 'suprimentos', 'comigo', true,
        'titulo', 'Previsão de volta chegou: confirme se o fornecedor voltou à obra',
        'detalhe', 'Sem atuação desde ' || to_char(pz.inicio, 'DD/MM/YYYY') || '. Para reativar: cadastro revisado e contrato novo da obra.',
        'empresa_id', pz.empresa_id, 'empresa', e.razao_social, 'obra', o.nome, 'desde', pz.volta_prevista, 'ref', pz.id,
        'extra', jsonb_build_object('obra_id', pz.obra_id)))
      from public.pausas_obra pz
      join public.empresas e on e.id = pz.empresa_id
      join public.obras o on o.id = pz.obra_id
      where pz.reativada_em is null and pz.volta_prevista <= current_date and e.ativa), '[]'::jsonb);
  end if;

$b$;
begin
  if strpos(v_def, 'volta_prevista') > 0 then return; end if;
  if strpos(v_def, v_ancora) = 0 then raise exception 'minhas_notificacoes: trecho esperado não encontrado'; end if;
  execute replace(v_def, v_ancora, v_bloco || v_ancora);
end $$;

revoke all on function public.medicoes_em_aberto_fornecedor(uuid) from public, anon;
revoke all on function public.pausar_atuacao_obra(uuid, uuid[], date, date, text, uuid[]) from public, anon;
revoke all on function public.reativar_atuacao_obra(uuid, uuid) from public, anon;
grant execute on function public.medicoes_em_aberto_fornecedor(uuid), public.pausar_atuacao_obra(uuid, uuid[], date, date, text, uuid[]),
  public.reativar_atuacao_obra(uuid, uuid) to authenticated;

select app.travar_visualizacao_em_tudo();
