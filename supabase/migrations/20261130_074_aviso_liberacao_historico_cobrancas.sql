-- Aviso de liberação nas Notificações e histórico das cobranças automáticas.
-- 1) minhas_notificacoes: para o administrativo, uma linha por obra e fornecedor com colaboradores liberados pelo TST
--    ainda sem aviso. Só conta quem foi liberado a partir de parametros.aviso_liberacao_desde (data desta mudança),
--    para não trazer os liberados antigos que foram avisados fora do portal.
-- 2) historico_cobrancas(): o que o envio automático mandou (e as cobranças antigas abertas no Outlook), só leitura.

insert into public.parametros (chave, valor, tipo, descricao) values ('aviso_liberacao_desde', '2026-11-30', 'texto', 'Notificações: só pedem aviso de liberação os colaboradores liberados pelo TST a partir desta data (AAAA-MM-DD).') on conflict (chave) do nothing;

do $$
declare
  v_def text := pg_get_functiondef('public.minhas_notificacoes()'::regprocedure);
  v_ancora text := E'  if v_perfil = ''fornecedor'' then';
  v_bloco text := $b$
  if v_admin then
    -- Liberados pelo TST ainda sem aviso de liberação, por obra e fornecedor.
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'av-' || g.obra_id || '-' || g.empresa_id, 'tipo', 'aviso_liberacao', 'vez', 'admin', 'comigo', true,
        'titulo', g.qtd || case when g.qtd = 1 then ' colaborador liberado pelo TST ainda sem aviso' else ' colaboradores liberados pelo TST ainda sem aviso' end,
        'detalhe', 'O e-mail de liberação vai ao fornecedor e ao TST da obra.',
        'empresa_id', g.empresa_id, 'empresa', e.razao_social, 'obra', o.nome, 'desde', g.desde, 'ref', null,
        'extra', jsonb_build_object('obra_id', g.obra_id, 'colaboradores', g.qtd)))
      from (
        select a.obra_id, c.empresa_id, count(*) as qtd, min(a.validado_tst_em) as desde
        from public.alocacoes a
        join public.colaboradores c on c.id = a.colaborador_id
        where a.status = 'liberado'
          and a.validado_tst_em >= coalesce((select nullif(p.valor, '')::date from public.parametros p where p.chave = 'aviso_liberacao_desde'), current_date)
          and not exists (select 1 from public.avisos_liberacao av where a.id = any (av.alocacoes))
        group by a.obra_id, c.empresa_id) g
      join public.empresas e on e.id = g.empresa_id
      join public.obras o on o.id = g.obra_id), '[]'::jsonb);
  end if;

$b$;
begin
  if strpos(v_def, 'aviso_liberacao') > 0 then return; end if;
  if strpos(v_def, v_ancora) = 0 then raise exception 'minhas_notificacoes: trecho esperado não encontrado'; end if;
  execute replace(v_def, v_ancora, v_bloco || v_ancora);
end $$;

create or replace function public.historico_cobrancas(p_dias integer default 90) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x->>'em' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', 'a' || ce.id, 'em', ce.enviado_em, 'tipo', ce.tipo, 'titulo', ce.titulo, 'para', coalesce(ce.para, ce.para_original),
      'assunto', ce.assunto, 'corpo', ce.corpo, 'situacao', ce.situacao, 'erro', ce.erro, 'teste', ce.teste, 'canal', 'automatico') as x
    from public.cobrancas_envios ce
    where app.eh_admin() and ce.tipo <> 'codigo_acesso' and ce.enviado_em >= now() - make_interval(days => greatest(coalesce(p_dias, 90), 1))
    union all
    -- Cobrança aberta no Outlook: um registro por fornecedor ou medição; junta os do mesmo e-mail.
    select jsonb_build_object(
      'id', 'm' || m.id, 'em', m.registrada_em, 'tipo', m.tipo,
      'titulo', coalesce(e.razao_social, o.nome, ''), 'para', m.destinatarios, 'assunto', m.assunto, 'corpo', m.corpo,
      'situacao', m.situacao, 'erro', null, 'teste', false, 'canal', 'outlook')
    from (
      select distinct on (c.tipo, coalesce(c.assunto, ''), coalesce(c.destinatarios, ''), date_trunc('minute', c.registrada_em)) c.*
      from public.cobrancas c
      where app.eh_admin() and c.situacao = 'aberta_no_outlook' and c.registrada_em >= now() - make_interval(days => greatest(coalesce(p_dias, 90), 1))
      order by c.tipo, coalesce(c.assunto, ''), coalesce(c.destinatarios, ''), date_trunc('minute', c.registrada_em), c.registrada_em) m
    left join public.empresas e on e.id = m.empresa_id
    left join public.obras o on o.id = m.obra_id
  ) t;
$$;
revoke all on function public.historico_cobrancas(integer) from public, anon;
grant execute on function public.historico_cobrancas(integer) to authenticated;
