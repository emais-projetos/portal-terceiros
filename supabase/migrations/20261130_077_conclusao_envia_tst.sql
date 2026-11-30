-- Concluir a análise já envia ao TST: colaborador em análise sem documento obrigatório pendente vai para a validação
-- do TST da obra na mesma hora (antes era preciso abrir Colaboradores e clicar em "Aprovar e enviar ao TST").
-- Fica de fora quem é de fornecedor inativo ou bloqueado, de obra encerrada ou de obra em que o fornecedor está sem atuação.
-- Liberar com pendência (pedido da engenharia) continua manual em Colaboradores.

alter table public.analises_conclusoes add column if not exists enviados_tst integer not null default 0;

create or replace function app.alocacoes_prontas_tst(p_empresa uuid) returns setof uuid
language sql stable security definer set search_path = public as $$
  select a.alocacao_id
  from public.v_alocacoes_resumo a
  join public.empresas e on e.id = a.empresa_id
  join public.obras o on o.id = a.obra_id
  where a.empresa_id = p_empresa and a.status = 'em_analise' and a.impeditivos_pendentes = 0
    and e.situacao_fornecedor = 'ativo' and o.situacao is distinct from 'encerrada'
    and not exists (select 1 from public.pausas_obra pz where pz.empresa_id = a.empresa_id and pz.obra_id = a.obra_id and pz.reativada_em is null);
$$;
revoke all on function app.alocacoes_prontas_tst(uuid) from public, anon, authenticated;

create or replace function app.enviar_tst_na_conclusao(p_empresa uuid, p_conclusao uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  n integer := 0;
begin
  for v_id in select x from app.alocacoes_prontas_tst(p_empresa) x loop
    perform app.encerrar_pendencia_liberacao(v_id, 'regularizada');
    update public.alocacoes set status = 'aprovado_admin', aprovado_admin_por = auth.uid(), aprovado_admin_em = now()
     where id = v_id and status = 'em_analise';
    if found then
      perform app.registrar_evento('alocacoes', v_id, 'enviada_tst_na_conclusao', jsonb_build_object('conclusao', p_conclusao));
      n := n + 1;
    end if;
  end loop;
  if p_conclusao is not null then update public.analises_conclusoes set enviados_tst = n where id = p_conclusao; end if;
  return n;
end $$;
revoke all on function app.enviar_tst_na_conclusao(uuid, uuid) from public, anon, authenticated;

-- Prévia na janela de conclusão: quem vai para o TST e quem continua com pendência.
create or replace function public.previa_envio_tst(p_empresa uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not app.eh_admin() then raise exception 'Apenas o administrativo conclui a análise'; end if;
  return jsonb_build_object(
    'para_tst', coalesce((
      select jsonb_agg(jsonb_build_object('colaborador', a.colaborador, 'funcao', a.funcao, 'obra', a.obra) order by a.obra, a.colaborador)
      from public.v_alocacoes_resumo a where a.alocacao_id in (select app.alocacoes_prontas_tst(p_empresa))), '[]'::jsonb),
    'com_pendencia', coalesce((
      select jsonb_agg(jsonb_build_object('colaborador', a.colaborador, 'obra', a.obra,
        'documentos', (select coalesce(jsonb_agg(distinct p.documento), '[]'::jsonb) from public.v_pendencias p
                       where p.alocacao_id = a.alocacao_id and p.impeditivo and p.situacao in ('nao_enviado', 'em_analise', 'devolvido', 'vencido')))
        order by a.obra, a.colaborador)
      from public.v_alocacoes_resumo a where a.empresa_id = p_empresa and a.status = 'em_analise' and a.impeditivos_pendentes > 0), '[]'::jsonb));
end $$;
revoke all on function public.previa_envio_tst(uuid) from public, anon;
grant execute on function public.previa_envio_tst(uuid) to authenticated;

do $$
declare
  f text := pg_get_functiondef('public.concluir_analise(uuid, uuid[])'::regprocedure);
  antiga text := E'  return v_id;\nend';
begin
  if strpos(f, 'enviar_tst_na_conclusao') > 0 then return; end if;
  if strpos(f, antiga) = 0 then raise exception 'concluir_analise mudou: revise o envio ao TST'; end if;
  execute replace(f, antiga, E'  perform app.enviar_tst_na_conclusao(p_empresa, v_id);\n' || antiga);
end $$;

select app.travar_visualizacao_em_tudo();
