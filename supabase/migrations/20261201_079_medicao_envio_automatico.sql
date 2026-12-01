-- Medição vai sozinha para a conferência: sem o botão "Enviar para conferência" (os fornecedores anexavam tudo e
-- esqueciam de clicar). Ao anexar o último documento obrigatório (ou marcar "não se aplica"), com a lista de
-- colaboradores preenchida, a medição muda para "Em conferência" e entra nas Notificações do administrativo.
-- Na volta de uma devolução, vale o mesmo: corrigiu o último item, volta para a conferência.
-- Mesma regra de enviar_medicao, que continua para o caso raro de a lista de colaboradores estar vazia.

create or replace function app.medicao_completa(p_medicao uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select m.status in ('aberta', 'pendente_fornecedor')
    and not exists (select 1 from public.medicoes_itens i join public.tipos_medicao t on t.codigo = i.tipo_codigo
                    where i.medicao_id = m.id and t.impeditivo and i.status in ('nao_enviado', 'devolvido'))
    and exists (select 1 from public.medicoes_colaboradores c where c.medicao_id = m.id)
  from public.medicoes m where m.id = p_medicao;
$$;
revoke all on function app.medicao_completa(uuid) from public, anon, authenticated;

create or replace function app.enviar_medicao_se_completa(p_medicao uuid) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(app.medicao_completa(p_medicao), false) then return false; end if;
  update public.medicoes set status = 'em_analise', enviada_em = now(), primeiro_envio_em = coalesce(primeiro_envio_em, now())
   where id = p_medicao and status in ('aberta', 'pendente_fornecedor');
  if not found then return false; end if;
  perform app.registrar_evento('medicoes', p_medicao, 'enviada', jsonb_build_object('automatico', true));
  return true;
end $$;
revoke all on function app.enviar_medicao_se_completa(uuid) from public, anon, authenticated;

create or replace function app.medicao_item_enviado() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('em_analise', 'nao_aplica') and (tg_op = 'INSERT' or old.status is distinct from new.status or old.versao is distinct from new.versao) then
    perform app.enviar_medicao_se_completa(new.medicao_id);
  end if;
  return null;
end $$;
revoke all on function app.medicao_item_enviado() from public, anon, authenticated;

drop trigger if exists medicao_envio_automatico on public.medicoes_itens;
create trigger medicao_envio_automatico after insert or update on public.medicoes_itens
  for each row execute function app.medicao_item_enviado();

-- Notificações do administrativo: medição para conferir.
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
        'detalhe', case when m.primeiro_envio_em is distinct from m.enviada_em then 'Voltou corrigida depois da devolução.' end,
        'empresa_id', m.empresa_id, 'empresa', e.razao_social, 'obra', o.nome, 'desde', coalesce(m.enviada_em, m.primeiro_envio_em, now()), 'ref', m.id,
        'extra', jsonb_build_object('obra_id', m.obra_id)))
      from public.medicoes m join public.empresas e on e.id = m.empresa_id left join public.obras o on o.id = m.obra_id
      where m.status = 'em_analise'), '[]'::jsonb);
  end if;

$b$;
begin
  if strpos(v_def, 'medicao_conferir') > 0 then return; end if;
  if strpos(v_def, v_ancora) = 0 then raise exception 'minhas_notificacoes: trecho esperado não encontrado'; end if;
  execute replace(v_def, v_ancora, v_bloco || v_ancora);
end $$;

-- As que já estão completas e paradas esperando o clique vão agora para a conferência.
do $$
declare v uuid;
begin
  for v in select m.id from public.medicoes m where m.status = 'aberta' and m.origem = 'portal'
             and exists (select 1 from public.medicoes_itens i where i.medicao_id = m.id and i.status = 'em_analise') loop
    perform app.enviar_medicao_se_completa(v);
  end loop;
end $$;

select app.travar_visualizacao_em_tudo();
