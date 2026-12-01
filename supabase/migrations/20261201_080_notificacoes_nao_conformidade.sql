-- Não conformidade respondida nas Notificações: o TST da obra e o administrativo avaliam ali (aceitar ou devolver),
-- em vez de procurar dentro da vistoria. A Segurança da obra fica com o histórico das ações.

do $$
declare
  v_def text := pg_get_functiondef('public.minhas_notificacoes()'::regprocedure);
  v_ancora text := E'  if v_perfil = ''fornecedor'' then';
  v_bloco text := $b$
  if v_perfil in ('admin', 'tst') then
    r := r || coalesce((
      select jsonb_agg(jsonb_build_object(
        'chave', 'nc-' || n.id, 'tipo', 'nc_avaliar', 'vez', 'voce', 'comigo', true,
        'titulo', 'Resposta de não conformidade para avaliar',
        'detalhe', n.descricao,
        'empresa_id', n.empresa_id, 'empresa', coalesce(e.razao_social, 'Emais (engenharia da obra)'), 'obra', o.nome,
        'desde', n.respondida_em, 'ref', n.id,
        'extra', jsonb_build_object(
          'vistoria_id', n.vistoria_id, 'data_vistoria', v.data_vistoria,
          'local', coalesce(a.nome, 'Canteiro'),
          'quarto', n.quarto, 'descricao', n.descricao, 'recomendacao', n.recomendacao, 'prazo', n.prazo,
          'resposta', n.resposta, 'fotos', coalesce(n.resposta_fotos, '[]'::jsonb),
          'reaberta_antes', n.motivo_reabertura is not null)))
      from public.seg_nao_conformidades n
      join public.seg_vistorias v on v.id = n.vistoria_id
      join public.obras o on o.id = v.obra_id
      left join public.seg_alojamentos a on a.id = v.alojamento_id
      left join public.empresas e on e.id = n.empresa_id
      where n.situacao = 'respondida' and app.tst_da_obra(v.obra_id)), '[]'::jsonb);
  end if;

$b$;
begin
  if strpos(v_def, 'nc_avaliar') > 0 then return; end if;
  if strpos(v_def, v_ancora) = 0 then raise exception 'minhas_notificacoes: trecho esperado não encontrado'; end if;
  execute replace(v_def, v_ancora, v_bloco || v_ancora);
end $$;

-- Histórico das ações (itens a regularizar) para a aba Ações da Segurança da obra: abertas, respondidas e concluídas.
-- Quem vê: o TST da obra e o administrativo (mesma regra da tela). p_obra nulo = todas as obras que vê.
create or replace function public.acoes_seguranca(p_obra uuid default null) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', n.id, 'situacao', n.situacao, 'descricao', n.descricao, 'recomendacao', n.recomendacao, 'quarto', n.quarto,
    'prazo', n.prazo, 'criado_em', n.criado_em, 'respondida_em', n.respondida_em, 'avaliada_em', n.avaliada_em,
    'resposta', n.resposta, 'motivo_reabertura', n.motivo_reabertura,
    'respondida_por', (select u.nome from public.usuarios u where u.id = n.respondida_por),
    'avaliada_por', (select u.nome from public.usuarios u where u.id = n.avaliada_por),
    'empresa_id', n.empresa_id, 'empresa', coalesce(e.razao_social, 'Emais (engenharia da obra)'),
    'obra_id', v.obra_id, 'obra', o.nome, 'vistoria_id', v.id, 'data_vistoria', v.data_vistoria,
    'local', coalesce(a.nome, 'Canteiro')) order by n.criado_em desc), '[]'::jsonb)
  from public.seg_nao_conformidades n
  join public.seg_vistorias v on v.id = n.vistoria_id
  join public.obras o on o.id = v.obra_id
  left join public.seg_alojamentos a on a.id = v.alojamento_id
  left join public.empresas e on e.id = n.empresa_id
  where (p_obra is null or v.obra_id = p_obra) and app.ve_obra_seguranca(v.obra_id);
$$;
revoke all on function public.acoes_seguranca(uuid) from public, anon;
grant execute on function public.acoes_seguranca(uuid) to authenticated;
