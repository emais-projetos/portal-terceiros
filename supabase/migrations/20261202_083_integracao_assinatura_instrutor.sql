-- Integração: o instrutor(a) (técnico de segurança) também assina na tela. Antes a lista de presença saía com a
-- linha do instrutor em branco, só com o nome digitado na turma. Agora, em "Presença e assinaturas", o instrutor
-- assina no quadro (como os participantes) e a assinatura entra na linha do instrutor de cada folha da lista e na
-- folha de registro das assinaturas eletrônicas, com data, hora, código de verificação, quem assinou e o IP.
-- A presença só é registrada com a assinatura do instrutor.

alter table public.integracoes
  add column if not exists instrutor_assinatura text,
  add column if not exists instrutor_assinado_em timestamptz,
  add column if not exists instrutor_assinado_por uuid,
  add column if not exists instrutor_codigo text,
  add column if not exists instrutor_ip text;

-- Assinatura do instrutor (ou apagar, com caminho nulo para refazer). Arquivo em <integracao>/instrutor-<hora>.png.
create or replace function public.assinar_integracao_instrutor(p_integracao uuid, p_caminho text) returns text
language plpgsql security definer set search_path = public as $$
declare
  i public.integracoes;
  codigo text := case when p_caminho is not null then app.codigo_assinatura() end;
begin
  select * into i from public.integracoes where id = p_integracao;
  if i.id is null or not app.pode_integrar(i.obra_id) then raise exception 'Integração não encontrada'; end if;
  if i.concluida_em is not null then raise exception 'Esta integração já foi concluída'; end if;
  if i.cancelada_em is not null then raise exception 'Esta integração foi cancelada'; end if;
  if i.data > current_date then raise exception 'A assinatura abre no dia da integração (%).', to_char(i.data, 'DD/MM/YYYY'); end if;
  if p_caminho is not null and (p_caminho not like p_integracao::text || '/instrutor-%.png'
     or not exists (select 1 from storage.objects o where o.bucket_id = 'integracoes' and o.name = p_caminho)) then
    raise exception 'Assinatura não encontrada. Tente assinar de novo.';
  end if;
  update public.integracoes
     set instrutor_assinatura = p_caminho,
         instrutor_assinado_em = case when p_caminho is null then null else now() end,
         instrutor_assinado_por = case when p_caminho is null then null else auth.uid() end,
         instrutor_codigo = codigo,
         instrutor_ip = case when p_caminho is null then null else app.ip_da_requisicao() end
   where id = p_integracao;
  perform app.registrar_evento('integracoes', p_integracao,
    case when p_caminho is null then 'instrutor_assinatura_apagada' else 'instrutor_assinou' end,
    jsonb_build_object('codigo', codigo));
  return codigo;
end $$;
revoke all on function public.assinar_integracao_instrutor(uuid, text) from public, anon;
grant execute on function public.assinar_integracao_instrutor(uuid, text) to authenticated;

-- Registrar a presença exige a assinatura do instrutor.
do $$
declare
  f text := pg_get_functiondef('public.concluir_integracao(uuid, uuid[])'::regprocedure);
  antiga text := E'  update public.integracoes_participantes\n  set presente = (alocacao_id = any (coalesce(p_presentes, ''{}'')))';
begin
  if strpos(f, 'instrutor_assinatura') > 0 then return; end if;
  if strpos(f, antiga) = 0 then raise exception 'concluir_integracao mudou: revise a exigência da assinatura do instrutor'; end if;
  execute replace(f, antiga,
    E'  if i.instrutor_assinatura is null then raise exception ''Falta a assinatura do instrutor(a). Assine em "Presença e assinaturas" antes de registrar.''; end if;\n\n' || antiga);
end $$;

select app.travar_visualizacao_em_tudo();
