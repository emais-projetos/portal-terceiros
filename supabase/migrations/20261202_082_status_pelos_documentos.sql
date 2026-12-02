-- Status do colaborador antes da liberação calculado sempre pelos documentos obrigatórios, qualquer que seja a tela
-- usada para anexar (cadastro do colaborador, "O que falta", correção ou dispensa da Emais):
--   Em cadastro       : nunca ficou completo (vai para análise quando não falta nada, como já era);
--   Com o fornecedor  : falta documento obrigatório (não enviado, devolvido ou vencido);
--   Em análise        : nada faltando (enviados, aprovados ou dispensados).
-- Antes "Com o fornecedor" só voltava para análise pela correção ou dispensa da Emais (o botão do fornecedor saiu)
-- e "Em análise" só ia para o fornecedor na devolução de documento: anexo pelo portal, vencimento ou documento
-- novo exigido deixavam o status parado. Com o TST, Liberado e Encerrado continuam mudando só por decisão de alguém.
-- A conferência roda em cada mudança de documento, alocação ou colaborador e na rotina diária (vencimentos).

create or replace function app.avancar_para_analise(p_empresa uuid, p_colaborador uuid, p_alocacao uuid default null)
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  faltando text;
  n integer := 0;
begin
  for r in
    select a.id, a.status, c.situacao, coalesce(c.bloqueado, false) as bloqueado
    from public.alocacoes a
    join public.colaboradores c on c.id = a.colaborador_id
    where a.status in ('em_cadastro', 'pendente_fornecedor', 'em_analise')
      and (a.id = p_alocacao
           or (p_alocacao is null and (a.colaborador_id = p_colaborador or (p_colaborador is null and c.empresa_id = p_empresa))))
    for update of a
  loop
    select string_agg(distinct p.documento || case p.situacao when 'vencido' then ' (vencido)' when 'devolvido' then ' (devolvido)' else ' (não enviado)' end, ', ')
      into faltando
      from public.v_pendencias p
     where p.alocacao_id = r.id and p.impeditivo and p.situacao in ('nao_enviado', 'devolvido', 'vencido');

    if faltando is null and r.status = 'em_cadastro' and r.situacao = 'ativo' and not r.bloqueado then
      update public.alocacoes set status = 'em_analise', inicio_conferencia = coalesce(inicio_conferencia, now())
       where id = r.id and status = 'em_cadastro';
      perform app.registrar_evento('alocacoes', r.id, 'enviada_analise_automatica',
        jsonb_build_object('motivo', 'documentos obrigatórios em dia'));
      n := n + 1;
    elsif faltando is null and r.status = 'pendente_fornecedor' then
      update public.alocacoes set status = 'em_analise', inicio_conferencia = coalesce(inicio_conferencia, now())
       where id = r.id and status = 'pendente_fornecedor';
      perform app.registrar_evento('alocacoes', r.id, 'status_automatico',
        jsonb_build_object('para', 'em_analise', 'motivo', 'documentos obrigatórios em dia'));
      n := n + 1;
    elsif faltando is not null and r.status = 'em_analise' then
      update public.alocacoes set status = 'pendente_fornecedor'
       where id = r.id and status = 'em_analise';
      perform app.registrar_evento('alocacoes', r.id, 'status_automatico',
        jsonb_build_object('para', 'pendente_fornecedor', 'motivo', 'Falta: ' || faltando));
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke all on function app.avancar_para_analise(uuid, uuid, uuid) from public, anon, authenticated;

-- Chamado pela correção e pela dispensa: agora é a mesma conferência.
create or replace function app.reavaliar_pendente_fornecedor(p_empresa uuid, p_colaborador uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform app.avancar_para_analise(p_empresa, p_colaborador);
end $$;
revoke all on function app.reavaliar_pendente_fornecedor(uuid, uuid) from public, anon, authenticated;

-- Documento: também quando a correção muda a emissão ou o vencimento (o documento pode deixar de estar vencido).
drop trigger if exists z_documentos_avancar_analise on public.documentos;
create trigger z_documentos_avancar_analise after insert or update of status, dispensado, data_emissao, data_vencimento_informada
  on public.documentos for each row execute function app.avancar_analise_documento();

-- Alocação: na criação e quando o status volta para a análise ou para o fornecedor (devolução do TST, prazo da
-- liberação com pendência vencido), confere de novo pelos documentos.
create or replace function app.avancar_analise_alocacao() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('em_cadastro', 'pendente_fornecedor', 'em_analise') then
    perform app.avancar_para_analise(null, null, new.id);
  end if;
  return null;
end $$;
revoke all on function app.avancar_analise_alocacao() from public, anon, authenticated;

drop trigger if exists z_alocacoes_conferir_status on public.alocacoes;
create trigger z_alocacoes_conferir_status after update of status on public.alocacoes
  for each row when (old.status is distinct from new.status and new.status in ('pendente_fornecedor', 'em_analise'))
  execute function app.avancar_analise_alocacao();

-- Rotina diária (vencimentos e documentos que passaram a ser exigidos): todas as alocações antes da liberação.
create or replace function app.conferir_status_alocacoes() returns integer
language plpgsql security definer set search_path = public as $$
declare
  v uuid;
  n integer := 0;
begin
  for v in select a.id from public.alocacoes a where a.status in ('em_cadastro', 'pendente_fornecedor', 'em_analise') loop
    n := n + app.avancar_para_analise(null, null, v);
  end loop;
  return n;
end $$;
revoke all on function app.conferir_status_alocacoes() from public, anon, authenticated;

do $$
declare
  f text := pg_get_functiondef('public.processar_pendencias_liberacao()'::regprocedure);
  antiga text := E'  return jsonb_build_object(''regularizadas'', regularizadas, ''vencidas'', vencidas);';
begin
  if strpos(f, 'conferir_status_alocacoes') > 0 then return; end if;
  if strpos(f, antiga) = 0 then raise exception 'processar_pendencias_liberacao mudou: revise a conferência diária'; end if;
  execute replace(f, antiga, E'  perform app.conferir_status_alocacoes();\n' || antiga);
end $$;

-- Acerto de quem ficou parado.
select app.conferir_status_alocacoes();

select app.travar_visualizacao_em_tudo();
