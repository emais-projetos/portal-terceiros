-- Medição sem nada manual: ao concluir a conferência, o e-mail ao fornecedor entra sozinho na fila do envio
-- automático (aprovada ou devolvida com as pendências). Saem da tela os botões que abriam o Outlook ("Cobrar por
-- e-mail", "Aviso de retenção", "Cobrar o fornecedor", "Avisar o fornecedor da aprovação"): lembrete, atraso,
-- retenção e aviso à engenharia já saem pela fila. O texto de cada e-mail fica em Notificações > Cobranças enviadas.
-- Também sai o que ficou sem uso: fornecedores_para_liberar (antiga tela Liberar portal), informar_contrato
-- (caminho antigo da Ajuda) e registrar_cobranca_medicao (cobrança aberta no Outlook).

insert into public.modelos_email (tipo, nome, quando, para, ordem, campos, observacao, assunto, corpo) values
('medicao_aprovada', 'Medição aprovada', 'Quando o administrativo conclui a conferência e não falta nada', 'Fornecedor', 50,
 array['{empresa}', '{mes}', '{obra}', '{endereco_portal}', '{assinatura}'], 'Texto inicial',
 'Medição de {mes} aprovada: {obra}',
 E'Olá, equipe da {empresa},\n\nA medição de {mes} da obra {obra} foi conferida e aprovada pela Emais. Não há pendências nesta competência.\n\nOs próximos envios continuam pelo Portal de Terceiros: {endereco_portal}\n\n{assinatura}'),
('medicao_devolvida', 'Medição devolvida para correção', 'Quando o administrativo conclui a conferência e falta algo', 'Fornecedor', 51,
 array['{empresa}', '{mes}', '{obra}', '{pendencias}', '{prazo_regularizacao}', '{endereco_portal}', '{assinatura}'], 'Texto inicial',
 'Medição de {mes}: correções necessárias ({obra})',
 E'Olá, equipe da {empresa},\n\nConferimos a medição de {mes} da obra {obra} e estes itens precisam de correção:\n\n{pendencias}\n\nCorrija até {prazo_regularizacao} pelo portal, em Mensal trabalhista: {endereco_portal}. Ao anexar o último item que faltava, a medição volta sozinha para a conferência. Sem a regularização, o pagamento fica retido.\n\n{assinatura}')
on conflict (tipo) do nothing;

-- Assinatura dos e-mails da medição: o setor do administrativo, como nas cobranças.
do $$
declare
  f text := pg_get_functiondef('app.enfileirar_email(text, uuid, jsonb, text, text)'::regprocedure);
  antiga text := $x$case when p_tipo = 'portal_liberado' then$x$;
begin
  if strpos(f, 'medicao_aprovada') > 0 then return; end if;
  if strpos(f, antiga) = 0 then raise exception 'enfileirar_email mudou: revise a assinatura'; end if;
  execute replace(f, antiga, $x$case when p_tipo in ('portal_liberado', 'medicao_aprovada', 'medicao_devolvida') then$x$);
end $$;

-- Conclusão da conferência: o e-mail vai para a fila na mesma hora.
do $$
declare
  f text := pg_get_functiondef('public.concluir_conferencia_medicao(uuid)'::regprocedure);
  antiga text := $x$  perform app.registrar_evento('medicoes', p_medicao, 'conferida', jsonb_build_object('status', novo, 'pendencias', pendentes));$x$;
  nova text := $x$  perform app.registrar_evento('medicoes', p_medicao, 'conferida', jsonb_build_object('status', novo, 'pendencias', pendentes));
  perform app.enfileirar_email(
    case when novo = 'aprovada' then 'medicao_aprovada' else 'medicao_devolvida' end,
    m.empresa_id,
    jsonb_build_object(
      'mes', to_char(m.competencia, 'MM/YYYY'),
      'obra', coalesce((select o.nome from public.obras o where o.id = m.obra_id), 'sem obra'),
      'prazo_regularizacao', to_char(greatest(coalesce(m.prazo_combinado, m.prazo), m.prazo + 5), 'DD/MM/YYYY'),
      'pendencias', coalesce((
        select string_agg(l, E'\n' order by o)
        from (
          select 1 as g, t.ordem as o, '- ' || t.item || '. ' || t.nome || coalesce(': ' || nullif(btrim(i.motivo_devolucao), ''), case when i.status = 'nao_enviado' then ': não enviado' else '' end) as l
          from public.medicoes_itens i join public.tipos_medicao t on t.codigo = i.tipo_codigo
          where i.medicao_id = p_medicao and t.impeditivo and i.status in ('nao_enviado', 'devolvido')
          union all
          select 2, 1000, '- ' || c.nome || ': ' || (
            select string_agg(case x.key when 'holerite' then 'holerite' when 'pg_holerite' then 'pagamento do holerite' when 'vale' then 'vale'
                                 when 'pg_vale' then 'pagamento do vale' when 'vt' then 'VT' when 'ponto' then 'ponto' when 're' then 'RE' else x.key end, ', ')
            from jsonb_each_text(c.conferencia) x where x.value = 'pendente')
          from public.medicoes_colaboradores c
          where c.medicao_id = p_medicao and exists (select 1 from jsonb_each_text(c.conferencia) x where x.value = 'pendente')
        ) z), '')),
    'medicao-conferida-' || p_medicao || '-' || to_char(now(), 'YYYYMMDDHH24MISS'));$x$;
begin
  if strpos(f, 'medicao_aprovada') > 0 then return; end if;
  if strpos(f, antiga) = 0 then raise exception 'concluir_conferencia_medicao mudou: revise o envio do e-mail'; end if;
  execute replace(f, antiga, nova);
end $$;

drop function if exists public.fornecedores_para_liberar();
drop function if exists public.informar_contrato(uuid, uuid, text);
drop function if exists public.registrar_cobranca_medicao(uuid[]);
