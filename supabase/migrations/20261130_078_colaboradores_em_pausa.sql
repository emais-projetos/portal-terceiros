-- Colaboradores em pausa: os de fornecedor inativo e os de obra em que o fornecedor está sem atuação.
-- A situação real da alocação não muda (em análise, liberado...): quando a empresa ou a obra é reativada, volta como estava.
-- v_alocacoes_resumo ganha em_pausa (o motivo) e a fila da Análise de documentos deixa de fora os documentos de quem está em pausa.

-- Motivo da pausa da empresa nesta obra (nulo = em atividade). O motivo da inativação só vai para a Emais.
create or replace function app.motivo_pausa(p_empresa uuid, p_obra uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
    when e.situacao_fornecedor = 'inativo' then
      'Fornecedor inativo' || case when (app.eh_admin() or app.eh_gestao_fornecedor()) and e.situacao_motivo is not null then ': ' || e.situacao_motivo else '' end
    else (select 'Sem atuação na obra desde ' || to_char(pz.inicio, 'DD/MM/YYYY')
          from public.pausas_obra pz where pz.empresa_id = p_empresa and pz.obra_id = p_obra and pz.reativada_em is null)
  end
  from public.empresas e where e.id = p_empresa;
$$;
revoke all on function app.motivo_pausa(uuid, uuid) from public, anon;
grant execute on function app.motivo_pausa(uuid, uuid) to authenticated;

do $$
declare
  v text := pg_get_viewdef('public.v_alocacoes_resumo'::regclass, true);
  novo text;
begin
  if strpos(v, 'em_pausa') > 0 then return; end if;
  novo := regexp_replace(v, 'a\.pendencia_prazo\s+FROM alocacoes a',
    'a.pendencia_prazo, CASE WHEN a.status::text <> ''encerrado''::text THEN app.motivo_pausa(c.empresa_id, a.obra_id) ELSE NULL::text END AS em_pausa FROM alocacoes a');
  if novo = v then raise exception 'v_alocacoes_resumo mudou: revise a inclusão de em_pausa'; end if;
  execute 'create or replace view public.v_alocacoes_resumo with (security_invoker = true) as ' || novo;
end $$;

-- Documentos em análise de quem está em pausa: ficam fora da fila e do contador até a reativação.
-- Da empresa inativa, todos; do colaborador, quando todas as obras em aberto dele estão em pausa.
create or replace function public.documentos_em_pausa() returns uuid[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(d.id), '{}')
  from public.documentos d
  join public.empresas e on e.id = d.empresa_id
  where app.eh_admin() and d.status = 'em_analise'
    and (e.situacao_fornecedor = 'inativo'
         or (d.colaborador_id is not null
             and exists (select 1 from public.alocacoes a where a.colaborador_id = d.colaborador_id and a.status <> 'encerrado')
             and not exists (select 1 from public.alocacoes a where a.colaborador_id = d.colaborador_id and a.status <> 'encerrado'
                               and app.motivo_pausa(e.id, a.obra_id) is null)));
$$;
revoke all on function public.documentos_em_pausa() from public, anon;
grant execute on function public.documentos_em_pausa() to authenticated;
