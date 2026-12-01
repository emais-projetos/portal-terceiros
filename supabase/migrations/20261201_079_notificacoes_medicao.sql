-- Medição nas Notificações.
-- Administrativo: "Medição para conferir" (o fornecedor enviou) e, só para acompanhar, as medições prontas que o
-- fornecedor ainda não enviou (mandou tudo, mas não clicou em "Enviar para conferência").
-- Fornecedor: "Medição pronta para enviar", que também aparece como balão em qualquer tela do portal.
-- "Pronta" segue a mesma regra de enviar_medicao: nenhum item obrigatório faltando ou devolvido e colaboradores informados.

create or replace function app.medicao_pronta_para_enviar(p_medicao uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select m.status in ('aberta', 'pendente_fornecedor')
    and exists (select 1 from public.medicoes_itens i where i.medicao_id = m.id and i.status = 'em_analise')
    and not exists (select 1 from public.medicoes_itens i join public.tipos_medicao t on t.codigo = i.tipo_codigo
                    where i.medicao_id = m.id and t.impeditivo and i.status in ('nao_enviado', 'devolvido'))
    and exists (select 1 from public.medicoes_colaboradores c where c.medicao_id = m.id)
  from public.medicoes m where m.id = p_medicao;
$$;
revoke all on function app.medicao_pronta_para_enviar(uuid) from public, anon;
revoke all on function app.medicao_pronta_para_enviar(uuid) from authenticated;

do $$
declare
  v_def text := pg_get_functiondef('public.minhas_notificacoes()'::regprocedure);
  v_ancora text := E'  if v_perfil = ''fornecedor'' then';
  v_bloco text := $b$
  if v_admin then
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'medc-' || m.id, 'tipo', 'medicao_conferir', 'vez', 'admin', 'comigo', true,
        'titulo', 'Medição de ' || to_char(m.competencia, 'MM/YYYY') || ' para conferir',
        'detalhe', case when m.status = 'em_analise' and m.primeiro_envio_em is distinct from m.enviada_em then 'Reenviada depois da devolução.' end,
        'empresa_id', m.empresa_id, 'empresa', e.razao_social, 'obra', o.nome, 'desde', coalesce(m.enviada_em, m.primeiro_envio_em, now()), 'ref', m.id,
        'extra', jsonb_build_object('obra_id', m.obra_id)))
      from public.medicoes m join public.empresas e on e.id = m.empresa_id left join public.obras o on o.id = m.obra_id
      where m.status = 'em_analise'), '[]'::jsonb);
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'medp-' || m.id, 'tipo', 'medicao_pronta', 'vez', 'fornecedor', 'comigo', false,
        'titulo', 'Medição de ' || to_char(m.competencia, 'MM/YYYY') || ' pronta, falta o fornecedor enviar',
        'detalhe', 'Todos os itens foram enviados, mas o fornecedor ainda não clicou em "Enviar para conferência".',
        'empresa_id', m.empresa_id, 'empresa', e.razao_social, 'obra', o.nome,
        'desde', (select max(a.enviado_em) from public.medicoes_arquivos a join public.medicoes_itens i on i.id = a.item_id where i.medicao_id = m.id),
        'ref', m.id, 'extra', jsonb_build_object('obra_id', m.obra_id)))
      from public.medicoes m join public.empresas e on e.id = m.empresa_id left join public.obras o on o.id = m.obra_id
      where m.status in ('aberta', 'pendente_fornecedor') and app.medicao_pronta_para_enviar(m.id)), '[]'::jsonb);
  end if;

  if v_perfil = 'fornecedor' then
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'medp-' || m.id, 'tipo', 'medicao_pronta', 'vez', 'voce', 'comigo', true,
        'titulo', 'Medição de ' || to_char(m.competencia, 'MM/YYYY') || ' não enviada',
        'detalhe', 'Está tudo pronto. Clique em "Enviar para conferência" para concluir.',
        'empresa_id', m.empresa_id, 'empresa', e.razao_social, 'obra', o.nome,
        'desde', (select max(a.enviado_em) from public.medicoes_arquivos a join public.medicoes_itens i on i.id = a.item_id where i.medicao_id = m.id),
        'ref', m.id, 'extra', jsonb_build_object('obra_id', m.obra_id)))
      from public.medicoes m join public.empresas e on e.id = m.empresa_id left join public.obras o on o.id = m.obra_id
      where m.empresa_id in (select app.minhas_empresas()) and m.status in ('aberta', 'pendente_fornecedor')
        and app.medicao_pronta_para_enviar(m.id)), '[]'::jsonb);
  end if;

$b$;
begin
  if strpos(v_def, 'medicao_conferir') > 0 then return; end if;
  if strpos(v_def, v_ancora) = 0 then raise exception 'minhas_notificacoes: trecho esperado não encontrado'; end if;
  execute replace(v_def, v_ancora, v_bloco || v_ancora);
end $$;
