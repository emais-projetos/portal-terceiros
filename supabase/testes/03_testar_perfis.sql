-- Teste por perfil: entra como cada tipo de usuário e tenta ler, alterar e chamar funções fora do seu acesso.
-- Roda num banco de TESTE com dados fictícios (nunca em produção). Para no primeiro bloco com erro e lista as falhas no fim.
\set ON_ERROR_STOP 1
set client_min_messages = warning;
\o /dev/null

-- ============================================================================================
-- Ferramentas do teste
-- ============================================================================================
create schema teste;
create table teste.falhas (n serial, teste text, detalhe text);
create table teste.contagem (n int);
insert into teste.contagem values (0);
grant usage on schema teste to anon, authenticated;
grant select, insert, update on teste.falhas, teste.contagem to anon, authenticated;
grant usage on sequence teste.falhas_n_seq to anon, authenticated;

-- Entra como a pessoa (null = sem login).
create function teste.entrar(p_usuario uuid) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims',
    case when p_usuario is null then json_build_object('role', 'anon') else json_build_object('sub', p_usuario, 'role', 'authenticated') end::text, false);
  execute case when p_usuario is null then 'set role anon' else 'set role authenticated' end;
end $$;

create function teste.sair() returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '', false);
end $$;

create function teste.falha(p_teste text, p_detalhe text) returns void language sql as $$
  insert into teste.falhas (teste, detalhe) values (p_teste, p_detalhe);
$$;

create function teste.contar() returns void language sql as $$ update teste.contagem set n = n + 1 $$;

-- Roda o comando e desfaz tudo. Devolve true se o comando passou (sem erro).
create function teste.passou(p_sql text) returns boolean language plpgsql as $$
declare ok boolean := false;
begin
  begin
    execute p_sql;
    ok := true;
    raise exception using errcode = 'P0999';
  exception when others then null;
  end;
  return ok;
end $$;

-- O comando precisa ser barrado (erro).
create function teste.bloqueado(p_teste text, p_sql text) returns void language plpgsql as $$
begin
  perform teste.contar();
  if teste.passou(p_sql) then perform teste.falha(p_teste, 'deveria ter sido barrado: ' || p_sql); end if;
end $$;

-- O comando precisa funcionar (controle: garante que o teste não passa "no vazio").
create function teste.permitido(p_teste text, p_sql text) returns void language plpgsql as $$
begin
  perform teste.contar();
  if not teste.passou(p_sql) then perform teste.falha(p_teste, 'deveria ter funcionado: ' || p_sql); end if;
end $$;

-- Quantas linhas um update/delete atinge (desfeito em seguida). Erro conta como 0 (barrado).
create function teste.linhas(p_sql text) returns int language plpgsql as $$
declare n int := 0;
begin
  begin
    execute 'with x as (' || p_sql || ' returning 1) select count(*) from x' into n;
    raise exception using errcode = 'P0999';
  exception when others then null;
  end;
  return n;
end $$;

-- Quantidade de linhas de uma consulta.
create function teste.qtd(p_sql text) returns bigint language plpgsql as $$
declare n bigint;
begin
  execute 'select count(*) from (' || p_sql || ') x' into n;
  return n;
end $$;

create function teste.igual(p_teste text, p_sql text, p_esperado bigint) returns void language plpgsql as $$
declare n bigint;
begin
  perform teste.contar();
  n := teste.qtd(p_sql);
  if n <> p_esperado then perform teste.falha(p_teste, format('esperado %s, veio %s: %s', p_esperado, n, p_sql)); end if;
end $$;

-- Isolamento: com o login atual, nenhuma tabela ou view pode mostrar, alterar ou apagar linhas dos "alvos".
-- p_alvos: {"coluna": [ids]} vale para qualquer tabela com essa coluna; {"tabela.coluna": [ids]} só naquela tabela.
create function teste.isolamento(p_teste text, p_alvos jsonb) returns void language plpgsql as $$
declare
  r record;
  ids uuid[];
  n bigint;
begin
  for r in
    select c.table_name tabela, c.column_name coluna, t.table_type tipo,
           coalesce(p_alvos -> (c.table_name || '.' || c.column_name), p_alvos -> c.column_name) valores
    from information_schema.columns c
    join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name
    where c.table_schema = 'public' and c.data_type = 'uuid'
      and (p_alvos ? (c.table_name || '.' || c.column_name) or p_alvos ? c.column_name)
    order by 1, 2
  loop
    ids := array(select jsonb_array_elements_text(r.valores)::uuid);
    perform teste.contar();
    execute format('select count(*) from public.%I where %I = any($1)', r.tabela, r.coluna) using ids into n;
    if n > 0 then
      perform teste.falha(p_teste, format('vê %s linha(s) de %s (%s)', n, r.tabela, r.coluna));
    end if;
    if r.tipo = 'BASE TABLE' then
      perform teste.contar();
      n := teste.linhas(format('update public.%I set %I = %I where %I = any(%L::uuid[])', r.tabela, r.coluna, r.coluna, r.coluna, ids));
      if n > 0 then perform teste.falha(p_teste, format('altera %s linha(s) de %s (%s)', n, r.tabela, r.coluna)); end if;
      perform teste.contar();
      n := teste.linhas(format('delete from public.%I where %I = any(%L::uuid[])', r.tabela, r.coluna, ids));
      if n > 0 then perform teste.falha(p_teste, format('apaga %s linha(s) de %s (%s)', n, r.tabela, r.coluna)); end if;
    end if;
  end loop;
end $$;

-- Tabelas só do administrativo: qualquer outro perfil vê 0 linhas e não altera nada.
create function teste.so_admin(p_teste text) returns void language plpgsql as $$
declare
  t text;
begin
  foreach t in array array['avisos_liberacao', 'cobrancas', 'cobrancas_envios', 'convites_acesso', 'eventos', 'modelos_email',
                           'modelos_email_revisoes', 'parametros_historico', 'tipos_documento_historico'] loop
    perform teste.igual(p_teste, format('select 1 from public.%I', t), 0);
  end loop;
  foreach t in array array['funcoes', 'funcoes_documentos', 'modelos_documento', 'obras', 'parametros', 'tipos_documento',
                           'tipos_medicao', 'modelos_email', 'usuarios', 'tst_obras', 'usuarios_empresas', 'empresas_obras'] loop
    perform teste.contar();
    if teste.linhas(format('delete from public.%I', t)) > 0 then perform teste.falha(p_teste, 'apaga linhas de ' || t); end if;
  end loop;
end $$;

-- ============================================================================================
-- Dados fictícios
--   Obras O1, O2 e O3. Empresa E1 (fornecedor F1) na O1; empresa E2 (fornecedor F2) na O2.
--   TST T1 na O1, TST T2 na O2, engenharia G1 na O1. Admin A e um admin desativado X.
-- ============================================================================================
\set A  '''a0000000-0000-0000-0000-000000000001'''
\set X  '''a0000000-0000-0000-0000-000000000002'''
\set T1 '''b0000000-0000-0000-0000-000000000001'''
\set T2 '''b0000000-0000-0000-0000-000000000002'''
\set G1 '''b0000000-0000-0000-0000-000000000003'''
\set F1 '''c0000000-0000-0000-0000-000000000001'''
\set F2 '''c0000000-0000-0000-0000-000000000002'''
\set O1 '''10000000-0000-0000-0000-000000000001'''
\set O2 '''10000000-0000-0000-0000-000000000002'''
\set O3 '''10000000-0000-0000-0000-000000000003'''
\set E1 '''20000000-0000-0000-0000-000000000001'''
\set E2 '''20000000-0000-0000-0000-000000000002'''
\set C1 '''40000000-0000-0000-0000-000000000001'''
\set C2 '''40000000-0000-0000-0000-000000000002'''
\set AL1 '''50000000-0000-0000-0000-000000000001'''
\set AL2 '''50000000-0000-0000-0000-000000000002'''
\set D1 '''60000000-0000-0000-0000-000000000001'''
\set D2 '''60000000-0000-0000-0000-000000000002'''
\set AR1 '''70000000-0000-0000-0000-000000000001'''
\set AR2 '''70000000-0000-0000-0000-000000000002'''

insert into auth.users (id, email, last_sign_in_at) values
  (:A, 'admin@teste', now()), (:X, 'inativo@teste', now()), (:T1, 'tst1@teste', now()), (:T2, 'tst2@teste', now()),
  (:G1, 'eng1@teste', now()), (:F1, 'forn1@teste', now()), (:F2, 'forn2@teste', now());
insert into usuarios (id, nome, email, perfil, ativo) values
  (:A, 'Admin Teste', 'admin@teste', 'admin', true), (:X, 'Admin Desativado', 'inativo@teste', 'admin', false),
  (:T1, 'Tst Um', 'tst1@teste', 'tst', true), (:T2, 'Tst Dois', 'tst2@teste', 'tst', true),
  (:G1, 'Eng Um', 'eng1@teste', 'engenharia', true),
  (:F1, 'Fornecedor Um', 'forn1@teste', 'fornecedor', true), (:F2, 'Fornecedor Dois', 'forn2@teste', 'fornecedor', true);
insert into obras (id, nome) values (:O1, 'OBRA UM'), (:O2, 'OBRA DOIS'), (:O3, 'OBRA TRES');
insert into empresas (id, razao_social, cnpj) values (:E1, 'EMPRESA UM', '11111111000111'), (:E2, 'EMPRESA DOIS', '22222222000122');
insert into usuarios_empresas values (:F1, :E1), (:F2, :E2);
insert into tst_obras values (:T1, :O1), (:T2, :O2), (:G1, :O1);
insert into empresas_obras (empresa_id, obra_id, numero_contrato) values (:E1, :O1, 'CT-1'), (:E2, :O2, 'CT-2');
insert into colaboradores (id, empresa_id, nome, cpf) values (:C1, :E1, 'COLAB UM', '11111111111'), (:C2, :E2, 'COLAB DOIS', '22222222222');
insert into alocacoes (id, colaborador_id, obra_id) values (:AL1, :C1, :O1), (:AL2, :C2, :O2);
update alocacoes set status = 'liberado' where id in (:AL1, :AL2);
insert into documentos (id, tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em) values
  (:D1, 'aso', :E1, :C1, current_date - 10, now()), (:D2, 'aso', :E2, :C2, current_date - 10, now());
update documentos set status = 'aprovado', analisado_em = now() where id in (:D1, :D2);
-- D3: documento da E1 ainda em análise (o fornecedor tenta aprovar sozinho).
insert into documentos (id, tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em) values
  ('60000000-0000-0000-0000-000000000003', 'nr35', :E1, :C1, current_date - 5, now());
insert into arquivos (id, documento_id, caminho, nome_original) values
  (:AR1, :D1, '20000000-0000-0000-0000-000000000001/60000000-0000-0000-0000-000000000001/aso.pdf', 'aso.pdf'),
  (:AR2, :D2, '20000000-0000-0000-0000-000000000002/60000000-0000-0000-0000-000000000002/aso.pdf', 'aso.pdf');
insert into storage.buckets (id, name, public) values ('documentos', 'documentos', false) on conflict (id) do nothing;
insert into storage.objects (bucket_id, name) values
  ('documentos', '20000000-0000-0000-0000-000000000001/60000000-0000-0000-0000-000000000001/aso.pdf'),
  ('documentos', '20000000-0000-0000-0000-000000000002/60000000-0000-0000-0000-000000000002/aso.pdf');
insert into colaboradores_documentos_extras (colaborador_id, tipo_codigo, motivo) values (:C1, 'nr35', 'teste'), (:C2, 'nr35', 'teste');
insert into colaboradores_bloqueios (colaborador_id, acao, motivo) values (:C1, 'bloqueio', 'teste'), (:C2, 'bloqueio', 'teste');
insert into integracoes (id, obra_id, data, responsavel) values ('80000000-0000-0000-0000-000000000001', :O1, current_date, 'Tst Um'),
  ('80000000-0000-0000-0000-000000000002', :O2, current_date, 'Tst Dois');
insert into integracoes_participantes (integracao_id, alocacao_id) values ('80000000-0000-0000-0000-000000000001', :AL1), ('80000000-0000-0000-0000-000000000002', :AL2);
insert into cobrancas (tipo, referencia, empresa_id, obra_id) values ('vencimento_documento', 'teste-1', :E1, :O1), ('vencimento_documento', 'teste-2', :E2, :O2);
insert into cobrancas_envios (chave, tipo, empresa_ids, obra_id, situacao) values
  ('teste-1', 'vencimento_documento', array[:E1]::uuid[], :O1, 'enviada');
insert into avisos_liberacao (obra_id, alocacoes, assunto, corpo) values (:O1, array[:AL1]::uuid[], 'teste', 'teste');
insert into convites_acesso (usuario_id, tipo, para) values (:F1, 'primeiro_acesso', 'forn1@teste'), (:F2, 'primeiro_acesso', 'forn2@teste');

-- Dados criados pelas próprias funções, com o login de cada fornecedor.
select teste.entrar(:F1);
select abrir_medicao(:E1, :O1, current_date);
select enviar_mensagem('Olá, preciso de ajuda', null);
select pedir_obra(:E1, :O3, 'CT-9', 'teste');
select teste.entrar(:F2);
select abrir_medicao(:E2, :O2, current_date);
select enviar_mensagem('Olá, sou o fornecedor dois', null);
select pedir_obra(:E2, :O3, null, null);
select teste.sair();

-- Notificações: Ajuda e pedidos de obra.
select teste.entrar(:A);
select teste.igual('Notificações: administrativo vê a Ajuda sem resposta', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'ajuda' and x->>'comigo' = 'true'$q$, 2);
select teste.igual('Notificações: administrativo acompanha os pedidos de obra', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'pedido_obra' and x->>'comigo' = 'false'$q$, 2);
select teste.entrar(:F1);
select teste.igual('Notificações: fornecedor só vê o próprio pedido', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'pedido_obra'$q$, 1);
select teste.sair();
select teste.igual('Notificações: sem login, nada', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x$q$, 0);
-- Histórico das cobranças: só o administrativo.
select teste.entrar(:A);
select teste.igual('Cobranças: administrativo vê o histórico', $q$select 1 from jsonb_array_elements(historico_cobrancas(30)) x where x->>'canal' = 'automatico'$q$, 1);
select teste.entrar(:F1);
select teste.igual('Cobranças: fornecedor não vê o histórico', $q$select 1 from jsonb_array_elements(historico_cobrancas(30)) x$q$, 0);
select teste.entrar(:T1);
select teste.igual('Cobranças: TST não vê o histórico', $q$select 1 from jsonb_array_elements(historico_cobrancas(30)) x$q$, 0);
-- Aviso de liberação: liberado pelo TST sem aviso vira notificação do administrativo (dentro de uma transação desfeita).
select teste.sair();
begin;
update alocacoes set status = 'liberado', validado_tst_em = now() where id in (:AL1, :AL2);
select teste.entrar(:A);
select count(*)::int as "AV1" from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'aviso_liberacao' and x->>'comigo' = 'true' and (x->'extra'->>'colaboradores')::int >= 1 \gset
select count(*)::int as "AV2" from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'aviso_liberacao' \gset
select teste.sair();
rollback;
-- Os resultados saem da transação desfeita pelas variáveis (o registro dos testes também seria desfeito).
select teste.igual('Notificações: liberado sem aviso é com o administrativo', 'select 1 where ' || :AV1 || ' = 1', 1);
select teste.igual('Notificações: liberado já avisado não aparece', 'select 1 where ' || :AV2 || ' = 1', 1);

-- Ids gerados, para usar nos testes.
-- Segurança da obra: alojamento e máquina em cada obra; vistoria concluída com item "não" notificada ao fornecedor.
insert into seg_alojamentos (id, obra_id, nome, empresa_id) values
  ('a1000000-0000-0000-0000-000000000001', :O1, 'CASA UM', :E1), ('a1000000-0000-0000-0000-000000000002', :O2, 'CASA DOIS', :E2);
insert into seg_maquinas (id, obra_id, modelo_codigo, identificacao, empresa_id) values
  ('a2000000-0000-0000-0000-000000000001', :O1, 'maquina:trator', 'TR-01', :E1), ('a2000000-0000-0000-0000-000000000002', :O2, 'maquina:trator', 'TR-02', :E2);
insert into seg_fichas_maquina (id, maquina_id, competencia, itens) values
  ('a4000000-0000-0000-0000-000000000001', 'a2000000-0000-0000-0000-000000000001', date_trunc('month', current_date), '["a","b"]'),
  ('a4000000-0000-0000-0000-000000000002', 'a2000000-0000-0000-0000-000000000002', date_trunc('month', current_date), '["a","b"]');
insert into seg_vistorias (id, modelo_codigo, obra_id, alojamento_id, data_vistoria, itens) values
  ('a3000000-0000-0000-0000-000000000001', 'alojamento', :O1, 'a1000000-0000-0000-0000-000000000001', current_date,
   '[{"texto":"Limpo?","status":"sim"},{"texto":"Chuveiro aterrado?","status":"nao","prazo":"2030-01-10","recomendacao":"Aterrar"},{"texto":"Beliche?","status":"na"}]'),
  ('a3000000-0000-0000-0000-000000000002', 'alojamento', :O2, 'a1000000-0000-0000-0000-000000000002', current_date,
   '[{"texto":"Limpo?","status":"nao"}]'),
  ('a3000000-0000-0000-0000-000000000003', 'alojamento', :O1, 'a1000000-0000-0000-0000-000000000001', current_date,
   '[{"texto":"Limpo?","status":null}]');
insert into seg_locadoras (id, nome) values ('a5000000-0000-0000-0000-000000000001', 'LOCADORA TESTE');
update seg_maquinas set empresa_id = null, empresa_a_vincular = 'Locadora do ObraCheck' where id = 'a2000000-0000-0000-0000-000000000001';
insert into storage.buckets (id, name, public) values ('seguranca', 'seguranca', false) on conflict (id) do nothing;
insert into storage.objects (bucket_id, name) values
  ('seguranca', 'vistoria/a3000000-0000-0000-0000-000000000001/1/foto.jpg'),
  ('seguranca', 'vistoria/a3000000-0000-0000-0000-000000000002/0/foto.jpg'),
  ('seguranca', 'vistoria/a3000000-0000-0000-0000-000000000003/0/foto.jpg');
select teste.entrar(:T1);
select concluir_vistoria_seg('a3000000-0000-0000-0000-000000000001');
select notificar_nao_conformidades('a3000000-0000-0000-0000-000000000001', null);
select teste.entrar(:T2);
select concluir_vistoria_seg('a3000000-0000-0000-0000-000000000002');
select notificar_nao_conformidades('a3000000-0000-0000-0000-000000000002', null);
select teste.sair();

create table teste.ids as
select 'M1' nome, id from medicoes where empresa_id = :E1
union all select 'M2', id from medicoes where empresa_id = :E2
union all select 'CV1', id from conversas where usuario_id = :F1
union all select 'CV2', id from conversas where usuario_id = :F2
union all select 'P1', id from pedidos_obra where empresa_id = :E1
union all select 'P2', id from pedidos_obra where empresa_id = :E2
union all select 'AV1', id from avisos_liberacao where obra_id = :O1
union all select 'NC1', id from seg_nao_conformidades where empresa_id = :E1
union all select 'NC2', id from seg_nao_conformidades where empresa_id = :E2;
grant select on teste.ids to anon, authenticated;
create function teste.id(p text) returns uuid language sql stable as $$ select id from teste.ids where nome = p $$;

-- Conferência dos dados: cada lado precisa ter linhas em todas as tabelas, senão o teste passaria no vazio.
do $$
declare t text;
begin
  foreach t in array array['medicoes', 'medicoes_itens', 'medicoes_colaboradores', 'conversas', 'mensagens', 'pedidos_obra'] loop
    if teste.qtd(format('select 1 from public.%I', t)) < 2 then raise exception 'Dados de teste incompletos em %', t; end if;
  end loop;
end $$;

-- Alvos de cada lado (o que o outro lado NÃO pode ver).
create function teste.alvos(p_lado int, p_com_obra boolean) returns jsonb language sql stable as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'empresa_id', jsonb_build_array(e),
    'colaborador_id', jsonb_build_array(c),
    'documento_id', jsonb_build_array(d),
    'alocacao_id', jsonb_build_array(al),
    'conversa_id', jsonb_build_array(teste.id('CV' || p_lado)),
    'medicao_id', jsonb_build_array(teste.id('M' || p_lado)),
    'integracao_id', jsonb_build_array(i),
    'item_id', (select jsonb_agg(id) from public.medicoes_itens where medicao_id = teste.id('M' || p_lado)),
    'obra_id', case when p_com_obra then jsonb_build_array(o) end,
    'usuario_id', jsonb_build_array(f),
    'empresas.id', jsonb_build_array(e),
    'colaboradores.id', jsonb_build_array(c),
    'alocacoes.id', jsonb_build_array(al),
    'documentos.id', jsonb_build_array(d),
    'arquivos.id', jsonb_build_array(ar),
    'medicoes.id', jsonb_build_array(teste.id('M' || p_lado)),
    'conversas.id', jsonb_build_array(teste.id('CV' || p_lado)),
    'pedidos_obra.id', jsonb_build_array(teste.id('P' || p_lado)),
    'integracoes.id', jsonb_build_array(i),
    'usuarios.id', jsonb_build_array(f),
    'v_alocacoes_resumo.alocacao_id', jsonb_build_array(al),
    'alojamento_id', jsonb_build_array(('a1000000-0000-0000-0000-00000000000' || p_lado)::uuid),
    'seg_alojamentos.id', jsonb_build_array(('a1000000-0000-0000-0000-00000000000' || p_lado)::uuid),
    'maquina_id', jsonb_build_array(('a2000000-0000-0000-0000-00000000000' || p_lado)::uuid),
    'seg_maquinas.id', jsonb_build_array(('a2000000-0000-0000-0000-00000000000' || p_lado)::uuid),
    'seg_fichas_maquina.id', jsonb_build_array(('a4000000-0000-0000-0000-00000000000' || p_lado)::uuid),
    'vistoria_id', case when p_lado = 1 then jsonb_build_array('a3000000-0000-0000-0000-000000000001'::uuid, 'a3000000-0000-0000-0000-000000000003'::uuid)
                        else jsonb_build_array('a3000000-0000-0000-0000-000000000002'::uuid) end,
    'seg_vistorias.id', case when p_lado = 1 then jsonb_build_array('a3000000-0000-0000-0000-000000000001'::uuid, 'a3000000-0000-0000-0000-000000000003'::uuid)
                        else jsonb_build_array('a3000000-0000-0000-0000-000000000002'::uuid) end,
    'seg_nao_conformidades.id', jsonb_build_array(teste.id('NC' || p_lado))
  ))
  from (values
    (1, '20000000-0000-0000-0000-000000000001'::uuid, '40000000-0000-0000-0000-000000000001'::uuid, '60000000-0000-0000-0000-000000000001'::uuid,
        '50000000-0000-0000-0000-000000000001'::uuid, '80000000-0000-0000-0000-000000000001'::uuid, '10000000-0000-0000-0000-000000000001'::uuid,
        'c0000000-0000-0000-0000-000000000001'::uuid, '70000000-0000-0000-0000-000000000001'::uuid),
    (2, '20000000-0000-0000-0000-000000000002'::uuid, '40000000-0000-0000-0000-000000000002'::uuid, '60000000-0000-0000-0000-000000000002'::uuid,
        '50000000-0000-0000-0000-000000000002'::uuid, '80000000-0000-0000-0000-000000000002'::uuid, '10000000-0000-0000-0000-000000000002'::uuid,
        'c0000000-0000-0000-0000-000000000002'::uuid, '70000000-0000-0000-0000-000000000002'::uuid)
  ) v(lado, e, c, d, al, i, o, f, ar)
  where lado = p_lado
$$;
grant execute on function teste.alvos(int, boolean) to anon, authenticated;

-- ============================================================================================
-- 1. Sem login: nada em nenhuma tabela, view ou arquivo
-- ============================================================================================
select teste.entrar(null);
do $$
declare r record;
begin
  for r in select table_name from information_schema.tables where table_schema = 'public' order by 1 loop
    perform teste.igual('Sem login', format('select 1 from public.%I', r.table_name), 0);
  end loop;
  perform teste.igual('Sem login', 'select 1 from storage.objects', 0);
  perform teste.bloqueado('Sem login', $q$insert into storage.objects (bucket_id, name) values ('documentos', '20000000-0000-0000-0000-000000000001/x/invasao.pdf')$q$);
  perform teste.bloqueado('Sem login', $q$select enviar_mensagem('oi', null)$q$);
  perform teste.bloqueado('Sem login', $q$select aprovar_documento('60000000-0000-0000-0000-000000000003', null)$q$);
  perform teste.bloqueado('Sem login', $q$select painel_obras()$q$);
end $$;
select teste.sair();

-- ============================================================================================
-- 2. Fornecedor: vê só a própria empresa
-- ============================================================================================
-- Controle: o F1 enxerga o que é dele.
select teste.entrar(:F1);
select teste.igual('Fornecedor (controle)', 'select 1 from colaboradores', 1);
select teste.igual('Fornecedor (controle)', 'select 1 from documentos', 2);
select teste.igual('Fornecedor (controle)', 'select 1 from v_documentos_atuais where colaborador_id = ''40000000-0000-0000-0000-000000000001''', 1);
select teste.igual('Fornecedor (controle)', 'select 1 from conversas', 1);
select teste.igual('Fornecedor (controle)', 'select 1 from medicoes', 1);

-- F1 contra os dados da E2, e F2 contra os dados da E1.
select teste.isolamento('Fornecedor 1 x empresa 2', teste.alvos(2, true));
select teste.so_admin('Fornecedor 1');
select teste.entrar(:F2);
select teste.isolamento('Fornecedor 2 x empresa 1', teste.alvos(1, true));
select teste.entrar(:F1);

do $$
declare
  t text := 'Fornecedor: escrita fora da empresa';
begin
  perform teste.bloqueado(t, $q$insert into colaboradores (empresa_id, nome, cpf) values ('20000000-0000-0000-0000-000000000002', 'INTRUSO', '99999999999')$q$);
  perform teste.bloqueado(t, $q$insert into documentos (tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em) values ('aso', '20000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-000000000002', current_date, now())$q$);
  perform teste.bloqueado(t, $q$insert into alocacoes (colaborador_id, obra_id) values ('40000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$insert into arquivos (documento_id, caminho, nome_original) values ('60000000-0000-0000-0000-000000000002', 'x', 'x')$q$);
  perform teste.bloqueado(t, $q$insert into storage.objects (bucket_id, name) values ('documentos', '20000000-0000-0000-0000-000000000002/x/invasao.pdf')$q$);
  perform teste.igual(t, $q$select 1 from storage.objects where bucket_id = 'documentos'$q$, 0);

  t := 'Fornecedor: aumentar o próprio acesso';
  perform teste.bloqueado(t, $q$insert into usuarios_empresas values ('c0000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$insert into empresas_obras (empresa_id, obra_id) values ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000003')$q$);
  perform teste.bloqueado(t, $q$insert into tst_obras values ('c0000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$insert into usuarios (id, nome, email, perfil) values (gen_random_uuid(), 'Novo Admin', 'novo@x', 'admin')$q$);
  if teste.linhas($q$update usuarios set perfil = 'admin' where id = 'c0000000-0000-0000-0000-000000000001'$q$) > 0 then
    perform teste.falha(t, 'consegue virar admin');
  end if;
  if teste.linhas($q$update pedidos_obra set situacao = 'aprovado'$q$) > 0 then perform teste.falha(t, 'aprova o próprio pedido de obra'); end if;
  if teste.linhas($q$update documentos set status = 'aprovado'$q$) > 0 then perform teste.falha(t, 'aprova o próprio documento'); end if;
  if teste.linhas($q$update alocacoes set status = 'liberado'$q$) > 0 then perform teste.falha(t, 'libera o próprio colaborador'); end if;
  if teste.linhas($q$update conversas set situacao = 'resolvida'$q$) > 0 then perform teste.falha(t, 'altera a conversa direto'); end if;
  perform teste.bloqueado(t, $q$insert into mensagens (conversa_id, da_emais, texto) values ('$q$ || teste.id('CV1') || $q$', true, 'mensagem falsa da Emais')$q$);
  perform teste.bloqueado(t, $q$insert into pedidos_obra (empresa_id, obra_id, situacao) values ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', 'aprovado')$q$);

  t := 'Fornecedor: funções do administrativo';
  perform teste.bloqueado(t, $q$select aprovar_documento('60000000-0000-0000-0000-000000000003', null)$q$);
  perform teste.bloqueado(t, $q$select devolver_documento('60000000-0000-0000-0000-000000000003', 'x')$q$);
  perform teste.bloqueado(t, $q$select aprovar_alocacao('50000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$select validar_alocacao_tst('50000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$select devolver_alocacao_tst('50000000-0000-0000-0000-000000000001', 'x')$q$);
  perform teste.bloqueado(t, $q$select bloquear_colaborador('40000000-0000-0000-0000-000000000001', true, 'x')$q$);
  perform teste.bloqueado(t, $q$select alterar_tipo_documento('aso', 999, false, 'x')$q$);
  perform teste.bloqueado(t, $q$select gerar_aviso_liberacao('10000000-0000-0000-0000-000000000001', array['50000000-0000-0000-0000-000000000001']::uuid[], 'a@b.com')$q$);
  perform teste.bloqueado(t, $q$select enviar_aviso_liberacao('10000000-0000-0000-0000-000000000001', array['50000000-0000-0000-0000-000000000001']::uuid[], 'a@b.com')$q$);
  perform teste.bloqueado(t, $q$select reenviar_aviso_liberacao('$q$ || teste.id('AV1') || $q$')$q$);
  perform teste.bloqueado(t, $q$select responder_pedido_obra('$q$ || teste.id('P1') || $q$', true, null)$q$);
  perform teste.bloqueado(t, $q$select resolver_conversa('$q$ || teste.id('CV1') || $q$', true)$q$);
  perform teste.bloqueado(t, $q$select acessos_ultimo_login()$q$);
  perform teste.bloqueado(t, $q$select criar_integracao('10000000-0000-0000-0000-000000000001', current_date, '8h', 'x', 'x', array['50000000-0000-0000-0000-000000000001']::uuid[])$q$);
  perform teste.bloqueado(t, $q$select registrar_integracao('50000000-0000-0000-0000-000000000001', current_date)$q$);
  perform teste.bloqueado(t, $q$select cancelar_integracao('80000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$select concluir_integracao('80000000-0000-0000-0000-000000000001', array['50000000-0000-0000-0000-000000000001']::uuid[])$q$);
  perform teste.bloqueado(t, $q$select avaliar_item_medicao(id, true, null) from medicoes_itens limit 1$q$);
  perform teste.bloqueado(t, $q$select conferir_colaborador_medicao(id, '{}'::jsonb, situacao) from medicoes_colaboradores limit 1$q$);
  perform teste.bloqueado(t, $q$select concluir_conferencia_medicao('$q$ || teste.id('M1') || $q$')$q$);
  perform teste.bloqueado(t, $q$select combinar_prazo_medicao('$q$ || teste.id('M1') || $q$', current_date + 30, 'x')$q$);
  perform teste.bloqueado(t, $q$select registrar_download(array['70000000-0000-0000-0000-000000000001']::uuid[])$q$);
  perform teste.bloqueado(t, $q$select registrar_download_medicao(array[gen_random_uuid()])$q$);
  perform teste.bloqueado(t, $q$select conferir_encerramento_obra('10000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$select mudar_situacao_obra('10000000-0000-0000-0000-000000000001', 'iniciar')$q$);
  perform teste.bloqueado(t, $q$select mudar_situacao_obra('10000000-0000-0000-0000-000000000001', 'concluir', current_date, 'teste de encerramento', true)$q$);
  if teste.linhas($q$update obras set situacao = 'encerrada', ativa = false$q$) > 0 then perform teste.falha(t, 'encerra obra direto na tabela'); end if;

  t := 'Fornecedor: funções com dados de outra empresa';
  perform teste.bloqueado(t, $q$select pedir_obra('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', null, null)$q$);
  perform teste.bloqueado(t, $q$select corrigir_colaborador('40000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', 'X', '22222222222', null, null)$q$);
  perform teste.bloqueado(t, $q$select desligar_colaborador('40000000-0000-0000-0000-000000000002', current_date, false)$q$);
  perform teste.bloqueado(t, $q$select incluir_documento_colaborador('40000000-0000-0000-0000-000000000002', 'nr35', 'x')$q$);
  perform teste.bloqueado(t, $q$select enviar_para_analise('50000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$select cadastrar_subcontratada('20000000-0000-0000-0000-000000000002', '33333333000133', 'SUB', 'sub@x', array['10000000-0000-0000-0000-000000000002']::uuid[])$q$);
  perform teste.bloqueado(t, $q$select abrir_medicao('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000002', current_date)$q$);
  perform teste.bloqueado(t, $q$select enviar_item_medicao('$q$ || teste.id('M2') || $q$', (select tipo_codigo from medicoes_itens limit 1), '[]', true, 'x', true)$q$);
  perform teste.bloqueado(t, $q$select enviar_medicao('$q$ || teste.id('M2') || $q$')$q$);
  perform teste.bloqueado(t, $q$select definir_colaborador_medicao('$q$ || teste.id('M2') || $q$', '40000000-0000-0000-0000-000000000002', 'trabalhou', null)$q$);
  perform teste.bloqueado(t, $q$select enviar_documento(gen_random_uuid(), 'aso', '20000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-000000000002', current_date, null, false, null, '[{"caminho":"20000000-0000-0000-0000-000000000002/x/a.pdf","nome":"a.pdf"}]', true)$q$);
  perform teste.bloqueado(t, $q$select painel_obra('10000000-0000-0000-0000-000000000002')$q$);

  -- Funções que o fornecedor pode usar, mas que só mexem no que é dele.
  t := 'Fornecedor: funções liberadas';
  perform teste.permitido(t, $q$select painel_obra('10000000-0000-0000-0000-000000000001')$q$);
  -- Mesmo informando a conversa de outra pessoa, a mensagem cai na conversa do próprio fornecedor.
  perform enviar_mensagem('teste de conversa alheia', teste.id('CV2'));
end $$;

select teste.sair();
select teste.igual('Fornecedor: mensagem na conversa de outro', $q$select 1 from mensagens where texto = 'teste de conversa alheia' and conversa_id <> teste.id('CV1')$q$, 0);
create table teste.antes as select lida_usuario_em, lida_emais_em from conversas where id = teste.id('CV2');
select teste.entrar(:F1);
select marcar_conversa_lida(teste.id('CV2'));
select teste.sair();
select teste.igual('Fornecedor: marcar como lida a conversa de outro', $q$select 1 from conversas c, teste.antes a where c.id = teste.id('CV2') and (c.lida_usuario_em is distinct from a.lida_usuario_em or c.lida_emais_em is distinct from a.lida_emais_em)$q$, 0);

-- ============================================================================================
-- 3. TST e engenharia: só as obras deles
-- ============================================================================================
select teste.entrar(:T1);
select teste.igual('TST (controle)', 'select 1 from colaboradores', 1);
select teste.igual('TST (controle)', 'select 1 from alocacoes', 1);
select teste.isolamento('TST 1 x obra 2', teste.alvos(2, true) - 'usuario_id' - 'usuarios.id');
select teste.so_admin('TST 1');
select teste.entrar(:T2);
select teste.isolamento('TST 2 x obra 1', teste.alvos(1, true) - 'usuario_id' - 'usuarios.id');
select teste.entrar(:T1);
do $$
declare t text := 'TST: fora da obra ou função do administrativo';
begin
  perform teste.bloqueado(t, $q$select validar_alocacao_tst('50000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$select devolver_alocacao_tst('50000000-0000-0000-0000-000000000002', 'x')$q$);
  perform teste.bloqueado(t, $q$select criar_integracao('10000000-0000-0000-0000-000000000002', current_date, '8h', 'x', 'x', array['50000000-0000-0000-0000-000000000002']::uuid[])$q$);
  perform teste.bloqueado(t, $q$select registrar_integracao('50000000-0000-0000-0000-000000000002', current_date)$q$);
  perform teste.bloqueado(t, $q$select cancelar_integracao('80000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$select bloquear_colaborador('40000000-0000-0000-0000-000000000002', true, 'x')$q$);
  perform teste.bloqueado(t, $q$select painel_obra('10000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$select aprovar_documento('60000000-0000-0000-0000-000000000003', null)$q$);
  perform teste.bloqueado(t, $q$select aprovar_alocacao('50000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$select registrar_download(array['70000000-0000-0000-0000-000000000001']::uuid[])$q$);
  perform teste.bloqueado(t, $q$select resolver_conversa('$q$ || teste.id('CV1') || $q$', true)$q$);
  perform teste.bloqueado(t, $q$select abrir_medicao('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', current_date)$q$);
  perform teste.bloqueado(t, $q$select mudar_situacao_obra('10000000-0000-0000-0000-000000000001', 'iniciar')$q$);
  perform teste.bloqueado(t, $q$select conferir_encerramento_obra('10000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$insert into colaboradores (empresa_id, nome) values ('20000000-0000-0000-0000-000000000001', 'INTRUSO')$q$);
  perform teste.bloqueado(t, $q$insert into storage.objects (bucket_id, name) values ('documentos', '20000000-0000-0000-0000-000000000001/x/invasao.pdf')$q$);
  perform teste.igual(t, $q$select 1 from conversas$q$, 0);
  perform teste.igual(t, $q$select 1 from mensagens$q$, 0);
  perform teste.permitido('TST: funções liberadas', $q$select painel_obra('10000000-0000-0000-0000-000000000001')$q$);
end $$;

select teste.entrar(:G1);
select teste.isolamento('Engenharia 1 x obra 2', teste.alvos(2, true) - 'usuario_id' - 'usuarios.id');
select teste.so_admin('Engenharia');
do $$
declare t text := 'Engenharia: só consulta';
begin
  perform teste.bloqueado(t, $q$select validar_alocacao_tst('50000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$select criar_integracao('10000000-0000-0000-0000-000000000001', current_date, '8h', 'x', 'x', array['50000000-0000-0000-0000-000000000001']::uuid[])$q$);
  perform teste.bloqueado(t, $q$select aprovar_documento('60000000-0000-0000-0000-000000000003', null)$q$);
  perform teste.bloqueado(t, $q$select painel_obra('10000000-0000-0000-0000-000000000002')$q$);
  perform teste.permitido('Engenharia: funções liberadas', $q$select painel_obra('10000000-0000-0000-0000-000000000001')$q$);
end $$;

-- --------------------------------------------------------------------------------------------
-- Integração: assinatura na tela, lista assinada e ausente volta para a pendência
-- --------------------------------------------------------------------------------------------
select teste.entrar(:F1);
select teste.bloqueado('Integração: fornecedor assina', $q$select assinar_integracao('80000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', null)$q$);
select teste.bloqueado('Integração: fornecedor registra sem assinatura', $q$select registrar_sem_assinatura('80000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', true)$q$);
select teste.bloqueado('Integração: fornecedor guarda lista', $q$select salvar_lista_integracao('80000000-0000-0000-0000-000000000001', 'x')$q$);
select teste.bloqueado('Integração: fornecedor envia arquivo', $q$insert into storage.objects (bucket_id, name) values ('integracoes', '80000000-0000-0000-0000-000000000001/50000000-0000-0000-0000-000000000001-1.png')$q$);
select teste.igual('Integração: fornecedor lê arquivo', $q$select 1 from storage.objects where bucket_id = 'integracoes'$q$, 0);
select teste.bloqueado('Integração: fornecedor assina como instrutor', $q$select assinar_integracao_instrutor('80000000-0000-0000-0000-000000000001', null)$q$);
select teste.entrar(:G1);
select teste.bloqueado('Integração: engenharia assina como instrutor', $q$select assinar_integracao_instrutor('80000000-0000-0000-0000-000000000001', null)$q$);
select teste.bloqueado('Integração: engenharia assina', $q$select assinar_integracao('80000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', null)$q$);
select teste.entrar(:T1);
select teste.bloqueado('Integração: TST assina em outra obra', $q$select assinar_integracao('80000000-0000-0000-0000-000000000002', '50000000-0000-0000-0000-000000000002', null)$q$);
select teste.bloqueado('Integração: TST envia arquivo de outra obra', $q$insert into storage.objects (bucket_id, name) values ('integracoes', '80000000-0000-0000-0000-000000000002/50000000-0000-0000-0000-000000000002-1.png')$q$);
select teste.bloqueado('Integração: assinatura com arquivo de outra turma', $q$select assinar_integracao('80000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', '80000000-0000-0000-0000-000000000002/50000000-0000-0000-0000-000000000002-1.png')$q$);
select teste.bloqueado('Integração: assinatura sem arquivo enviado', $q$select assinar_integracao('80000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', '80000000-0000-0000-0000-000000000001/50000000-0000-0000-0000-000000000001-9.png')$q$);
select teste.bloqueado('Integração: lista antes de concluir', $q$select salvar_lista_integracao('80000000-0000-0000-0000-000000000001', '80000000-0000-0000-0000-000000000001/lista-de-presenca-1.pdf')$q$);
select (criar_integracao('10000000-0000-0000-0000-000000000001', current_date, '8h', 'sala', 'Tst Um', array['50000000-0000-0000-0000-000000000001']::uuid[])).id as "TI" \gset
insert into storage.objects (bucket_id, name) values ('integracoes', :'TI' || '/50000000-0000-0000-0000-000000000001-1.png');
select assinar_integracao(:'TI', '50000000-0000-0000-0000-000000000001', :'TI' || '/50000000-0000-0000-0000-000000000001-1.png');
select teste.igual('Integração (controle): assinatura gravada', $q$select 1 from integracoes_participantes where assinatura is not null and assinado_em is not null$q$, 1);
select teste.igual('Integração (controle): TST lê a assinatura', $q$select 1 from storage.objects where bucket_id = 'integracoes'$q$, 1);
select teste.igual('Integração (controle): assinatura desenhada tem código', $q$select 1 from integracoes_participantes where assinatura is not null and codigo_assinatura ~ '^[0-9A-F]{4}-[0-9A-F]{4}$'$q$, 1);
select teste.bloqueado('Integração: sem assinatura em outra obra', $q$select registrar_sem_assinatura('80000000-0000-0000-0000-000000000002', '50000000-0000-0000-0000-000000000002', true)$q$);
select registrar_sem_assinatura(:'TI', '50000000-0000-0000-0000-000000000001', true);
select teste.igual('Integração (controle): não sabe assinar gera registro eletrônico', $q$select 1 from integracoes_participantes where nao_assina and assinatura is null and codigo_assinatura is not null and assinado_em is not null and assinatura_por is not null$q$, 1);
select teste.sair();
update alocacoes set data_integracao = current_date - 100, integracao_provisoria = true where id = :AL1;
select teste.entrar(:T1);
-- Assinatura do instrutor (083): obrigatória para registrar a presença.
select teste.bloqueado('Integração: registrar sem a assinatura do instrutor', $q$select concluir_integracao('$q$ || :'TI' || $q$', '{}')$q$);
select teste.bloqueado('Integração: instrutor assina em outra obra', $q$select assinar_integracao_instrutor('80000000-0000-0000-0000-000000000002', null)$q$);
select teste.bloqueado('Integração: instrutor com arquivo de participante', $q$select assinar_integracao_instrutor('$q$ || :'TI' || $q$', '$q$ || :'TI' || $q$/50000000-0000-0000-0000-000000000001-1.png')$q$);
select teste.bloqueado('Integração: instrutor sem arquivo enviado', $q$select assinar_integracao_instrutor('$q$ || :'TI' || $q$', '$q$ || :'TI' || $q$/instrutor-9.png')$q$);
insert into storage.objects (bucket_id, name) values ('integracoes', :'TI' || '/instrutor-1.png');
select assinar_integracao_instrutor(:'TI', :'TI' || '/instrutor-1.png');
select teste.sair();
select teste.igual('Integração (controle): assinatura do instrutor com código, data, quem e IP', $q$select 1 from integracoes where instrutor_assinatura like '%/instrutor-1.png' and instrutor_assinado_em is not null and instrutor_assinado_por = 'b0000000-0000-0000-0000-000000000001' and instrutor_codigo ~ '^[0-9A-F]{4}-[0-9A-F]{4}$'$q$, 1);
select teste.igual('Integração (controle): assinatura do instrutor no histórico', $q$select 1 from eventos where tabela = 'integracoes' and acao = 'instrutor_assinou'$q$, 1);
select teste.entrar(:T1);
select concluir_integracao(:'TI', '{}');
select teste.bloqueado('Integração: instrutor assina depois de concluída', $q$select assinar_integracao_instrutor('$q$ || :'TI' || $q$', null)$q$);
insert into storage.objects (bucket_id, name) values ('integracoes', :'TI' || '/lista-de-presenca-1.pdf');
select salvar_lista_integracao(:'TI', :'TI' || '/lista-de-presenca-1.pdf');
select teste.bloqueado('Integração: assinar depois de concluída', $q$select assinar_integracao('$q$ || :'TI' || $q$', '50000000-0000-0000-0000-000000000001', null)$q$);
select teste.sair();
select teste.igual('Integração: ausente com data provisória volta para a pendência', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-000000000001' and data_integracao is null and not integracao_provisoria$q$, 1);
select teste.igual('Integração (controle): lista assinada guardada', $q$select 1 from integracoes where lista_pdf like '%lista-de-presenca-1.pdf'$q$, 1);
update alocacoes set data_integracao = current_date - 100, integracao_provisoria = false where id = :AL1;
select teste.entrar(:T1);
select (criar_integracao('10000000-0000-0000-0000-000000000001', current_date, '8h', 'sala', 'Tst Um', array['50000000-0000-0000-0000-000000000001']::uuid[])).id as "TI2" \gset
insert into storage.objects (bucket_id, name) values ('integracoes', :'TI2' || '/instrutor-1.png');
select assinar_integracao_instrutor(:'TI2', :'TI2' || '/instrutor-1.png');
select concluir_integracao(:'TI2', '{}');
select teste.sair();
select teste.igual('Integração: falta não apaga integração real', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-000000000001' and data_integracao = current_date - 100$q$, 1);
select teste.entrar(:T1);
select (criar_integracao('10000000-0000-0000-0000-000000000001', current_date, '8h', 'sala', 'Tst Um', array['50000000-0000-0000-0000-000000000001']::uuid[])).id as "TI3" \gset
insert into storage.objects (bucket_id, name) values ('integracoes', :'TI3' || '/instrutor-1.png');
select assinar_integracao_instrutor(:'TI3', :'TI3' || '/instrutor-1.png');
select concluir_integracao(:'TI3', array['50000000-0000-0000-0000-000000000001']::uuid[]);
select teste.sair();
select teste.igual('Integração (controle): presente recebe a data real', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-000000000001' and data_integracao = current_date and not integracao_provisoria$q$, 1);
update alocacoes set data_integracao = null where id = :AL1;

-- --------------------------------------------------------------------------------------------
-- Liberação com pendência: anotação do administrativo, ciente do TST e volta ao fornecedor no fim do prazo
-- --------------------------------------------------------------------------------------------
update alocacoes set status = 'em_analise' where id = :AL2;
select teste.entrar(:F2);
select teste.bloqueado('Pendência: fornecedor processa prazos', $q$select processar_pendencias_liberacao()$q$);
select teste.entrar(:T2);
select teste.bloqueado('Pendência: TST processa prazos', $q$select processar_pendencias_liberacao()$q$);
select teste.bloqueado('Pendência: TST aprova com pendência', $q$select aprovar_alocacao('50000000-0000-0000-0000-000000000002', 'pedido da engenharia')$q$);
select teste.entrar(:A);
select teste.bloqueado('Pendência: aprovar com documento pendente sem anotação', $q$select aprovar_alocacao('50000000-0000-0000-0000-000000000002')$q$);
select teste.bloqueado('Pendência: anotação em branco', $q$select aprovar_alocacao('50000000-0000-0000-0000-000000000002', '   ')$q$);
select aprovar_alocacao(:AL2, 'Pedido do eng. Rodrigo para a concretagem');
select teste.igual('Pendência (controle): prazo de 7 dias', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-000000000002' and status = 'aprovado_admin' and pendencia_prazo = current_date + 7$q$, 1);
select teste.igual('Pendência (controle): anotação guardada com os documentos', $q$select 1 from liberacoes_pendencia where anotacao like 'Pedido do eng.%' and cardinality(documentos) > 0 and encerrada_em is null$q$, 1);
select teste.entrar(:T2);
select teste.igual('Pendência (controle): TST lê a anotação', 'select 1 from liberacoes_pendencia', 1);
select teste.bloqueado('Pendência: TST libera sem ciente', $q$select validar_alocacao_tst('50000000-0000-0000-0000-000000000002')$q$);
select validar_alocacao_tst(:AL2, true);
select teste.igual('Pendência (controle): liberado com pendência', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-000000000002' and status = 'liberado' and pendencia_prazo is not null$q$, 1);
select teste.entrar(:T1);
select teste.igual('Pendência: TST de outra obra lê a anotação', 'select 1 from liberacoes_pendencia', 0);
select teste.entrar(:F2);
select teste.igual('Pendência: fornecedor lê a anotação', 'select 1 from liberacoes_pendencia', 0);
select teste.igual('Pendência (controle): fornecedor vê o prazo', $q$select 1 from v_alocacoes_resumo where pendencia_prazo is not null$q$, 1);
select teste.entrar(:G1);
select teste.igual('Pendência: engenharia lê a anotação', 'select 1 from liberacoes_pendencia', 0);
select teste.sair();
select processar_pendencias_liberacao();
select teste.igual('Pendência (controle): dentro do prazo continua liberado', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-000000000002' and status = 'liberado'$q$, 1);
update alocacoes set pendencia_prazo = current_date - 1 where id = :AL2;
select processar_pendencias_liberacao();
select teste.igual('Pendência: prazo vencido volta para o fornecedor', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-000000000002' and status = 'pendente_fornecedor' and pendencia_prazo is null and validado_tst_em is null$q$, 1);
select teste.igual('Pendência (controle): registro encerrado como vencido', $q$select 1 from liberacoes_pendencia where resultado = 'vencida' and encerrada_em is not null$q$, 1);
select teste.entrar(:A);
select teste.bloqueado('Pendência: pendente do fornecedor sem anotação', $q$select aprovar_alocacao('50000000-0000-0000-0000-000000000002')$q$);
select teste.permitido('Pendência (controle): libera com pendência estando pendente do fornecedor', $q$select aprovar_alocacao('50000000-0000-0000-0000-000000000002', 'Engenharia pediu de novo, fornecedor não reenviou')$q$);
select teste.sair();
update alocacoes set status = 'em_cadastro' where id = :AL2;
select teste.entrar(:A);
select teste.bloqueado('Pendência: em cadastro', $q$select aprovar_alocacao('50000000-0000-0000-0000-000000000002', 'pedido da engenharia')$q$);
select teste.sair();
update alocacoes set status = 'liberado', observacao = null where id = :AL2;

-- --------------------------------------------------------------------------------------------
-- Exportação mensal e arquivos sem vínculo
-- --------------------------------------------------------------------------------------------
select teste.entrar(:F1);
select teste.bloqueado('Exportação: fornecedor registra', $q$select registrar_exportacao(1, 1, 1, 1)$q$);
select teste.bloqueado('Arquivos sem vínculo: fornecedor lista', $q$select * from arquivos_sem_vinculo(24, 10)$q$);
select teste.entrar(:T1);
select teste.bloqueado('Exportação: TST registra', $q$select registrar_exportacao(1, 1, 1, 1)$q$);
select teste.bloqueado('Arquivos sem vínculo: TST lista', $q$select * from arquivos_sem_vinculo(24, 10)$q$);
select teste.entrar(:G1);
select teste.bloqueado('Exportação: engenharia registra', $q$select registrar_exportacao(1, 1, 1, 1)$q$);
select teste.entrar(:A);
select teste.bloqueado('Arquivos sem vínculo: administrativo lista (só a rotina)', $q$select * from arquivos_sem_vinculo(24, 10)$q$);
select registrar_exportacao(40, 1000, 12, 5000000);
select teste.igual('Exportação (controle): administrativo vê o registro', 'select 1 from exportacoes', 1);
select teste.entrar(:T1);
select teste.igual('Exportação: TST não vê o registro', 'select 1 from exportacoes', 0);
select teste.entrar(:F1);
select teste.igual('Exportação: fornecedor não vê o registro', 'select 1 from exportacoes', 0);
select teste.sair();

-- Cadastro de alojamentos: o TST cadastra e corrige os das obras dele; juntar duplicados só o administrativo.
select teste.entrar(:T1);
select teste.permitido('Alojamento (controle): TST cadastra na obra dele', $q$insert into seg_alojamentos (obra_id, nome, endereco) values ('10000000-0000-0000-0000-000000000001', 'CASA NOVA', 'Rua W, 4')$q$);
select teste.bloqueado('Alojamento: TST cadastra em outra obra', $q$insert into seg_alojamentos (obra_id, nome) values ('10000000-0000-0000-0000-000000000002', 'CASA NOVA')$q$);
do $$
begin
  if teste.linhas($q$update seg_alojamentos set nome = 'OUTRO NOME', endereco = 'Rua X, 1' where id = 'a1000000-0000-0000-0000-000000000001'$q$) = 0 then perform teste.falha('Alojamento (controle): TST corrige nome e endereço', 'não alterou'); end if;
  if teste.linhas($q$update seg_alojamentos set nome = 'OUTRO NOME' where id = 'a1000000-0000-0000-0000-000000000002'$q$) > 0 then perform teste.falha('Alojamento: TST altera outra obra', 'alterou'); end if;
  if teste.linhas($q$update seg_alojamentos set ativo = false where id = 'a1000000-0000-0000-0000-000000000001'$q$) = 0 then perform teste.falha('Alojamento (controle): TST desativa', 'não desativou'); end if;
  perform teste.bloqueado('Alojamento: TST junta', $q$select juntar_alojamentos('a1000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001')$q$);
end $$;
select teste.entrar(:F1);
select teste.bloqueado('Alojamento: fornecedor', $q$select juntar_alojamentos('a1000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001')$q$);
select teste.entrar(:A);
select teste.permitido('Alojamento (controle): administrativo cadastra', $q$insert into seg_alojamentos (obra_id, nome, endereco, empresa_id) values ('10000000-0000-0000-0000-000000000001', 'CASA TRES', 'Rua Y, 2', '20000000-0000-0000-0000-000000000001')$q$);
do $$ begin
  perform teste.contar();
  if teste.linhas($q$update seg_alojamentos set nome = 'CASA 1', endereco = 'Rua Z, 3', empresa_id = null where id = 'a1000000-0000-0000-0000-000000000001'$q$) = 0 then perform teste.falha('Alojamento (controle): administrativo renomeia', 'não alterou'); end if;
end $$;
insert into seg_alojamentos (id, obra_id, nome, empresa_id) values ('a1000000-0000-0000-0000-000000000009', :O1, 'CASA UM REPETIDA', :E1);
insert into seg_vistorias (id, modelo_codigo, obra_id, alojamento_id, data_vistoria, itens) values
  ('a3000000-0000-0000-0000-000000000009', 'alojamento', :O1, 'a1000000-0000-0000-0000-000000000009', current_date, '[]');
select teste.bloqueado('Alojamento: juntar com outra obra', $q$select juntar_alojamentos('a1000000-0000-0000-0000-000000000009', 'a1000000-0000-0000-0000-000000000002')$q$);
select teste.bloqueado('Alojamento: juntar com ele mesmo', $q$select juntar_alojamentos('a1000000-0000-0000-0000-000000000009', 'a1000000-0000-0000-0000-000000000009')$q$);
select teste.igual('Alojamento (controle): juntar passa a vistoria', $q$select 1 where juntar_alojamentos('a1000000-0000-0000-0000-000000000009', 'a1000000-0000-0000-0000-000000000001') = 1$q$, 1);
select teste.igual('Alojamento (controle): vistoria no alojamento certo', $q$select 1 from seg_vistorias where id = 'a3000000-0000-0000-0000-000000000009' and alojamento_id = 'a1000000-0000-0000-0000-000000000001'$q$, 1);
select teste.igual('Alojamento (controle): cadastro repetido apagado', $q$select 1 from seg_alojamentos where id = 'a1000000-0000-0000-0000-000000000009'$q$, 0);
select teste.igual('Alojamento (controle): junção registrada', $q$select 1 from eventos where acao = 'alojamento_juntado'$q$, 1);
select teste.sair();
delete from seg_vistorias where id = 'a3000000-0000-0000-0000-000000000009';

-- Alojamento na obra (Emais) com quartos: limpeza vai para as empresas do quarto, o resto é pendência da Emais,
-- que a engenharia da obra responde. Moradores vêm dos colaboradores liberados na obra.
insert into colaboradores (id, empresa_id, nome, cpf) values ('40000000-0000-0000-0000-00000000000a', :E1, 'COLAB QUARTO', '33333333333');
insert into alocacoes (id, colaborador_id, obra_id, status) values ('50000000-0000-0000-0000-00000000000a', '40000000-0000-0000-0000-00000000000a', :O1, 'liberado');
insert into seg_alojamentos (id, obra_id, nome, endereco, tipo) values ('a1000000-0000-0000-0000-00000000000a', :O1, 'ALOJAMENTO DA OBRA', 'Dentro da obra', 'obra');
select teste.bloqueado('Alojamento na obra com fornecedor', $q$update seg_alojamentos set empresa_id = '20000000-0000-0000-0000-000000000001' where id = 'a1000000-0000-0000-0000-00000000000a'$q$);
select teste.entrar(:T1);
select teste.igual('Moradores (controle): TST vê os liberados da obra', $q$select 1 from seg_moradores_obra('10000000-0000-0000-0000-000000000001') where id = '40000000-0000-0000-0000-00000000000a'$q$, 1);
select teste.igual('Moradores (controle): filtro por empresa', $q$select 1 from seg_moradores_obra('10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000002')$q$, 0);
select teste.bloqueado('Alojamento na obra: checklist padrão', $q$insert into seg_vistorias (modelo_codigo, obra_id, alojamento_id, data_vistoria, itens) values ('alojamento', '10000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-00000000000a', current_date, '[]')$q$);
select teste.bloqueado('Alojamento padrão: checklist de quarto', $q$insert into seg_vistorias (modelo_codigo, obra_id, alojamento_id, data_vistoria, itens) values ('alojamento:obra-quarto', '10000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', current_date, '[]')$q$);
insert into seg_vistorias (id, modelo_codigo, obra_id, alojamento_id, data_vistoria, quartos, itens, funcionarios) values (
  'a3000000-0000-0000-0000-00000000000a', 'alojamento:obra-quarto', :O1, 'a1000000-0000-0000-0000-00000000000a', current_date,
  '[{"nome": "Quarto 1", "cama": ""}]',
  '[{"texto": "Alojamento está devidamente limpo e organizado?", "quarto": "Quarto 1", "status": "nao", "recomendacao": "Organizar", "prazo": null, "fotos": ["vistoria/a3000000-0000-0000-0000-00000000000a/0/limpeza.jpg"]},
    {"texto": "O forro e/ou laje do alojamento está em boas condições de conservação e segurança?", "quarto": "Quarto 1", "status": "nao", "recomendacao": "Trocar o forro", "prazo": null, "fotos": ["vistoria/a3000000-0000-0000-0000-00000000000a/1/forro.jpg"]},
    {"texto": "Possui armários individuais duplos com separação para guarda de roupas dos trabalhadores?", "quarto": "Quarto 1", "status": "sim", "recomendacao": "", "prazo": null, "fotos": []},
    {"texto": "Os chuveiros dispõem de água quente?", "quarto": null, "status": "nao", "recomendacao": "Consertar", "prazo": null, "fotos": []}]',
  '[{"colaborador_id": "40000000-0000-0000-0000-00000000000a", "nome": "COLAB QUARTO", "empresa_id": "20000000-0000-0000-0000-000000000001", "quarto": "Quarto 1", "nao_assina": true, "assinatura": null},
    {"colaborador_id": null, "nome": "OUTRA EMPRESA", "empresa_id": "20000000-0000-0000-0000-000000000002", "quarto": "Quarto 1", "assinatura": null},
    {"colaborador_id": null, "nome": "NOME A MAO", "quarto": "Quarto 1", "ausente": true, "assinatura": null}]');
select teste.bloqueado('Alojamento na obra: concluir sem tipo de cama', $q$select concluir_vistoria_seg('a3000000-0000-0000-0000-00000000000a')$q$);
update seg_vistorias set quartos = '[{"nome": "Quarto 1", "cama": "simples"}]' where id = 'a3000000-0000-0000-0000-00000000000a';
select concluir_vistoria_seg('a3000000-0000-0000-0000-00000000000a');
select teste.igual('Alojamento na obra (controle): código para quem não sabe assinar', $q$select 1 from seg_vistorias v, jsonb_array_elements(v.funcionarios) p where v.id = 'a3000000-0000-0000-0000-00000000000a' and p->>'codigo' ~ '^[0-9A-F]{4}-[0-9A-F]{4}$'$q$, 1);
select teste.igual('Alojamento na obra (controle): moradores contados', $q$select 1 from seg_vistorias where id = 'a3000000-0000-0000-0000-00000000000a' and qtd_funcionarios = 3$q$, 1);
select teste.igual('Alojamento na obra (controle): itens enviados', $q$select 1 where notificar_nao_conformidades('a3000000-0000-0000-0000-00000000000a', null) = 4$q$, 1);
select teste.sair();
select teste.igual('Alojamento na obra (controle): limpeza para as duas empresas', $q$select 1 from seg_nao_conformidades where vistoria_id = 'a3000000-0000-0000-0000-00000000000a' and item = 0 and empresa_id is not null and quarto = 'Quarto 1'$q$, 2);
select teste.igual('Alojamento na obra (controle): estrutura e áreas comuns para a Emais', $q$select 1 from seg_nao_conformidades where vistoria_id = 'a3000000-0000-0000-0000-00000000000a' and empresa_id is null$q$, 2);
select id as "NCEMAIS" from seg_nao_conformidades where vistoria_id = 'a3000000-0000-0000-0000-00000000000a' and item = 1 \gset
select id as "NCE1" from seg_nao_conformidades where vistoria_id = 'a3000000-0000-0000-0000-00000000000a' and empresa_id = :E1 \gset
select teste.entrar(:F1);
select teste.igual('Alojamento na obra: fornecedor vê só o item dele', $q$select 1 from seg_nao_conformidades where vistoria_id = 'a3000000-0000-0000-0000-00000000000a'$q$, 1);
select teste.bloqueado('Pendência da Emais: fornecedor responde', format($q$select responder_nao_conformidade(%L, 'Arrumado pela empresa', '[]')$q$, :'NCEMAIS'));
select teste.bloqueado('Pendência da Emais: fornecedor lista', $q$select seg_pendencias_emais('10000000-0000-0000-0000-000000000001')$q$);
select teste.entrar(:T2);
select teste.igual('Alojamento na obra: TST de outra obra', $q$select 1 from seg_nao_conformidades where vistoria_id = 'a3000000-0000-0000-0000-00000000000a'$q$, 0);
select teste.bloqueado('Pendência da Emais: TST de outra obra lista', $q$select seg_pendencias_emais('10000000-0000-0000-0000-000000000001')$q$);
select teste.bloqueado('Moradores: TST de outra obra', $q$select * from seg_moradores_obra('10000000-0000-0000-0000-000000000001')$q$);
select teste.entrar(:G1);
select teste.bloqueado('Moradores: engenharia', $q$select * from seg_moradores_obra('10000000-0000-0000-0000-000000000001')$q$);
select teste.igual('Pendência da Emais (controle): engenharia vê as da obra', $q$select 1 from seg_nao_conformidades where vistoria_id = 'a3000000-0000-0000-0000-00000000000a'$q$, 2);
select teste.igual('Pendência da Emais (controle): lista da engenharia', $q$select jsonb_array_elements(seg_pendencias_emais('10000000-0000-0000-0000-000000000001'))$q$, 2);
select teste.igual('Pendência da Emais (controle): engenharia vê a foto do problema', $q$select 1 where app.seg_arquivo('vistoria/a3000000-0000-0000-0000-00000000000a/1/forro.jpg', false)$q$, 1);
select teste.igual('Pendência da Emais: engenharia vê foto de item de fornecedor', $q$select 1 where app.seg_arquivo('vistoria/a3000000-0000-0000-0000-00000000000a/0/limpeza.jpg', false)$q$, 0);
select teste.igual('Pendência da Emais (controle): engenharia grava a foto da correção', format($q$select 1 where app.seg_arquivo('nc/%s/x.jpg', true)$q$, :'NCEMAIS'), 1);
select teste.igual('Pendência da Emais: engenharia grava foto em item de fornecedor', format($q$select 1 where app.seg_arquivo('nc/%s/x.jpg', true)$q$, :'NCE1'), 0);
select teste.bloqueado('Pendência da Emais: engenharia responde item de fornecedor', format($q$select responder_nao_conformidade(%L, 'Arrumado pela engenharia', '[]')$q$, :'NCE1'));
select teste.permitido('Pendência da Emais (controle): engenharia responde', format($q$select responder_nao_conformidade(%L, 'Forro trocado pela equipe da obra', '[]')$q$, :'NCEMAIS'));
select teste.bloqueado('Pendência da Emais: engenharia avalia', format($q$select avaliar_nao_conformidade(%L, true, null)$q$, :'NCEMAIS'));
select teste.entrar(:T1);
select reabrir_vistoria_seg('a3000000-0000-0000-0000-00000000000a', 'Teste de correção');
select teste.bloqueado('Alojamento na obra: incluir quarto com itens já enviados', $q$update seg_vistorias set itens = itens || '[{"texto": "x", "quarto": "Quarto 2", "status": null}]' where id = 'a3000000-0000-0000-0000-00000000000a'$q$);
select teste.sair();
delete from seg_nao_conformidades where vistoria_id = 'a3000000-0000-0000-0000-00000000000a';
delete from seg_vistorias where id = 'a3000000-0000-0000-0000-00000000000a';
delete from seg_alojamentos where id = 'a1000000-0000-0000-0000-00000000000a';
delete from alocacoes where id = '50000000-0000-0000-0000-00000000000a';
delete from colaboradores where id = '40000000-0000-0000-0000-00000000000a';

-- Conclusão da análise de documentos: um e-mail só por fornecedor, com o que precisa corrigir e o que foi aprovado.
insert into documentos (id, tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em) values
  ('60000000-0000-0000-0000-000000000009', 'aso', :E1, :C1, current_date - 2, now());
select teste.entrar(:A);
select devolver_documento('60000000-0000-0000-0000-000000000009', 'Arquivo ilegível ou cortado');
select teste.sair();
select teste.igual('Conclusão (controle): devolução fica aguardando conclusão', $q$select 1 from documentos where id = '60000000-0000-0000-0000-000000000009' and aguardando_conclusao and resultado_analise = 'devolvido'$q$, 1);
select teste.entrar(:F1);
select teste.bloqueado('Conclusão: fornecedor vê a prévia', $q$select previa_conclusao_analise('20000000-0000-0000-0000-000000000001')$q$);
select teste.bloqueado('Conclusão: fornecedor conclui', $q$select concluir_analise('20000000-0000-0000-0000-000000000001', array['60000000-0000-0000-0000-000000000009']::uuid[])$q$);
select teste.bloqueado('Conclusão: fornecedor lista', $q$select analises_para_concluir()$q$);
select teste.entrar(:T1);
select teste.bloqueado('Conclusão: TST conclui', $q$select concluir_analise('20000000-0000-0000-0000-000000000001', array['60000000-0000-0000-0000-000000000009']::uuid[])$q$);
select teste.entrar(:A);
select teste.igual('Conclusão (controle): empresa na lista para concluir', $q$select 1 from jsonb_array_elements(analises_para_concluir()) x where x->>'empresa_id' = '20000000-0000-0000-0000-000000000001'$q$, 1);
select teste.bloqueado('Conclusão: fornecedor sem e-mail', $q$select concluir_analise('20000000-0000-0000-0000-000000000001', array['60000000-0000-0000-0000-000000000009']::uuid[])$q$);
select teste.sair();
update empresas set email_contato = 'contato@empresaum.test' where id = :E1;
select teste.entrar(:A);
select teste.igual('Conclusão (controle): prévia com o e-mail do fornecedor e a devolução', $q$select 1 where (previa_conclusao_analise('20000000-0000-0000-0000-000000000001')->>'para') = 'contato@empresaum.test' and (previa_conclusao_analise('20000000-0000-0000-0000-000000000001')->>'corpo') like '%COLAB UM: ASO (devolvido: arquivo ilegível ou cortado)%'$q$, 1);
select concluir_analise(:E1, array['60000000-0000-0000-0000-000000000009']::uuid[]) as "CONC" \gset
select teste.igual('Conclusão (controle): documento comunicado', $q$select 1 from documentos where id = '60000000-0000-0000-0000-000000000009' and not aguardando_conclusao and conclusao_id is not null$q$, 1);
select teste.igual('Conclusão (controle): e-mail na fila para o fornecedor', $q$select 1 from analises_conclusoes where para = 'contato@empresaum.test' and situacao_envio = 'aguardando' and devolvidos = 1$q$, 1);
select teste.bloqueado('Conclusão: concluir de novo o mesmo documento', $q$select concluir_analise('20000000-0000-0000-0000-000000000001', array['60000000-0000-0000-0000-000000000009']::uuid[])$q$);
select teste.entrar(:F1);
select teste.igual('Conclusão (controle): fornecedor vê a análise da empresa dele', 'select 1 from analises_conclusoes', 1);
select teste.entrar(:F2);
select teste.igual('Conclusão: outro fornecedor vê a análise', 'select 1 from analises_conclusoes', 0);
select teste.entrar(:T1);
select teste.igual('Conclusão: TST vê a análise', 'select 1 from analises_conclusoes', 0);
select teste.sair();
delete from documentos where id = '60000000-0000-0000-0000-000000000009';
delete from analises_conclusoes;
update empresas set email_contato = null where id = :E1;

-- Medição vai sozinha para a conferência quando o último documento obrigatório é anexado.
insert into medicoes (empresa_id, obra_id, competencia, prazo) values (:E1, :O1, '2025-03-01', '2025-04-25') returning id as "MA" \gset
insert into medicoes_itens (medicao_id, tipo_codigo, status) select :'MA', codigo, 'em_analise' from tipos_medicao where ativo;
update medicoes_itens set status = 'nao_enviado' where medicao_id = :'MA' and tipo_codigo = (select codigo from tipos_medicao where ativo and impeditivo order by ordem limit 1);
update medicoes_itens set status = 'em_analise', versao = 1 where medicao_id = :'MA' and status = 'nao_enviado';
select teste.igual('Medição: sem colaboradores não vai sozinha', format($q$select 1 from medicoes where id = %L and status = 'aberta'$q$, :'MA'), 1);
insert into medicoes_colaboradores (medicao_id, colaborador_id, nome) values (:'MA', :C1, 'Colaborador Um');
update medicoes_itens set status = 'nao_enviado' where medicao_id = :'MA' and tipo_codigo = (select codigo from tipos_medicao where ativo and impeditivo order by ordem limit 1);
select teste.igual('Medição: incluir colaborador não envia sozinho', format($q$select 1 from medicoes where id = %L and status = 'aberta'$q$, :'MA'), 1);
update medicoes_itens set status = 'em_analise', versao = 2 where medicao_id = :'MA' and status = 'nao_enviado';
select teste.igual('Medição: último documento anexado envia para a conferência', format($q$select 1 from medicoes where id = %L and status = 'em_analise' and enviada_em is not null$q$, :'MA'), 1);
select teste.igual('Medição: envio automático no histórico', format($q$select 1 from eventos where registro_id = %L and acao = 'enviada' and detalhe->>'automatico' = 'true'$q$, :'MA'), 1);
select teste.entrar(:A);
select teste.igual('Medição: administrativo é notificado', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'medicao_conferir' and x->>'ref' = %L and x->>'comigo' = 'true'$q$, :'MA'), 1);
select teste.sair();
update medicoes_itens set status = 'aprovado' where medicao_id = :'MA';
update medicoes_itens set status = 'devolvido', motivo_devolucao = 'Arquivo do mês errado' where medicao_id = :'MA' and tipo_codigo = (select codigo from tipos_medicao where ativo and impeditivo order by ordem limit 1);
select teste.entrar(:A);
select concluir_conferencia_medicao(:'MA');
select teste.sair();
select teste.igual('Medição: devolução manda o e-mail com a pendência pela fila', format($q$select 1 from envios_fila where tipo = 'medicao_devolvida' and chave like 'medicao-conferida-%s-%%' and corpo like '%%Arquivo do mês errado%%'$q$, :'MA'), 1);
select teste.entrar(:F1);
select teste.igual('Medição: fornecedor não recebe a notificação de conferir', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'medicao_conferir'$q$, 0);
select teste.sair();
delete from eventos where registro_id = :'MA';
delete from envios_fila where chave like 'medicao-conferida-' || :'MA' || '-%';
delete from medicoes where id = :'MA';

-- Concluir a análise envia ao TST quem está sem documento obrigatório pendente (transações desfeitas).
begin;
alter table tipos_documento disable trigger user;
update tipos_documento set impeditivo = false;
update alocacoes set status = 'em_analise' where id = :AL1;
update empresas set email_contato = 'contato@empresaum.test' where id = :E1;
insert into documentos (id, tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em) values
  ('60000000-0000-0000-0000-0000000000f1', 'aso', :E1, :C1, current_date - 1, now());

select teste.entrar(:A);
select aprovar_documento('60000000-0000-0000-0000-0000000000f1', null);
select jsonb_array_length(previa_envio_tst(:E1)->'para_tst') as "PT0" \gset
select concluir_analise(:E1, array['60000000-0000-0000-0000-0000000000f1']::uuid[]);
select teste.sair();
select count(*)::int as "ST0" from alocacoes where id = :AL1 and status = 'aprovado_admin' and aprovado_admin_por = :A \gset
select count(*)::int as "CT0" from analises_conclusoes where empresa_id = :E1 and enviados_tst = 1 \gset
rollback;
-- Os resultados saem da transação desfeita pelas variáveis.
select teste.igual('Conclusão: prévia de quem vai para o TST', 'select 1 where ' || :PT0 || ' = 1', 1);
select teste.igual('Conclusão: colaborador vai para o TST', 'select 1 where ' || :ST0 || ' = 1', 1);
select teste.igual('Conclusão: quantos foram ao TST', 'select 1 where ' || :CT0 || ' = 1', 1);

begin;
alter table tipos_documento disable trigger user;
update tipos_documento set impeditivo = false;
update alocacoes set status = 'em_analise' where id = :AL1;
update empresas set email_contato = 'contato@empresaum.test' where id = :E1;
insert into documentos (id, tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em) values
  ('60000000-0000-0000-0000-0000000000f1', 'aso', :E1, :C1, current_date - 1, now());
insert into pausas_obra (empresa_id, obra_id, inicio, motivo) values (:E1, :O1, current_date, 'Etapa concluída');
select teste.entrar(:A);
select aprovar_documento('60000000-0000-0000-0000-0000000000f1', null);
select jsonb_array_length(previa_envio_tst(:E1)->'para_tst') as "PT1" \gset
select concluir_analise(:E1, array['60000000-0000-0000-0000-0000000000f1']::uuid[]);
select teste.sair();
select count(*)::int as "ST1" from alocacoes where id = :AL1 and status = 'em_analise' \gset
select count(*)::int as "CT1" from analises_conclusoes where empresa_id = :E1 and enviados_tst = 0 \gset
rollback;
select teste.igual('Conclusão (obra sem atuação): ninguém na prévia do TST', 'select 1 where ' || :PT1 || ' = 0', 1);
select teste.igual('Conclusão (obra sem atuação): colaborador fica no administrativo', 'select 1 where ' || :ST1 || ' = 1', 1);
select teste.igual('Conclusão (obra sem atuação): nenhum ao TST', 'select 1 where ' || :CT1 || ' = 1', 1);
select teste.entrar(:F1);
select teste.bloqueado('Conclusão: fornecedor vê quem vai para o TST', format($q$select previa_envio_tst(%L)$q$, :E1));
select teste.entrar(:T1);
select teste.bloqueado('Conclusão: TST vê a prévia do envio', format($q$select previa_envio_tst(%L)$q$, :E1));
select teste.sair();

-- Administrativo corrige a data de um documento (e aprova junto) e dispensa documento que não se aplica.
insert into documentos (id, tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em) values
  ('60000000-0000-0000-0000-00000000000a', 'aso', :E1, :C1, current_date - 400, now());
select teste.entrar(:F1);
select teste.bloqueado('Correção: fornecedor corrige', $q$select corrigir_documento('60000000-0000-0000-0000-00000000000a', current_date - 10, null, 'data digitada errada')$q$);
select teste.bloqueado('Dispensa: fornecedor dispensa pela Emais', $q$select dispensar_documento('20000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'epi', 'não se aplica')$q$);
select teste.bloqueado('Dispensa: fornecedor dispensa documento que não pode', $q$insert into documentos (tipo_codigo, empresa_id, colaborador_id, dispensado, aceite_lgpd_em) values ('epi', '20000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', true, now())$q$);
select teste.entrar(:T1);
select teste.bloqueado('Correção: TST corrige', $q$select corrigir_documento('60000000-0000-0000-0000-00000000000a', current_date - 10, null, 'data digitada errada')$q$);
select teste.bloqueado('Dispensa: TST dispensa', $q$select dispensar_documento('20000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'epi', 'não se aplica')$q$);
select teste.entrar(:A);
select teste.bloqueado('Correção: sem motivo', $q$select corrigir_documento('60000000-0000-0000-0000-00000000000a', current_date - 10, null, ' ')$q$);
select teste.bloqueado('Correção: data futura', $q$select corrigir_documento('60000000-0000-0000-0000-00000000000a', current_date + 1, null, 'data digitada errada')$q$);
select teste.bloqueado('Correção: vigência em documento que vence pela emissão', $q$select corrigir_documento('60000000-0000-0000-0000-00000000000a', current_date - 10, current_date + 300, 'data digitada errada')$q$);
select teste.sair();
update alocacoes set status = 'pendente_fornecedor' where id = :AL1;
select teste.entrar(:A);
select corrigir_documento('60000000-0000-0000-0000-00000000000a', current_date - 10, null, 'Data de emissão digitada errada pelo fornecedor');
select teste.sair();
select teste.igual('Correção (controle): data corrigida e aprovado', $q$select 1 from documentos where id = '60000000-0000-0000-0000-00000000000a' and status = 'aprovado' and data_emissao = current_date - 10 and aguardando_conclusao$q$, 1);
select teste.igual('Correção (controle): histórico com a data antiga', $q$select 1 from eventos where registro_id = '60000000-0000-0000-0000-00000000000a' and acao = 'corrigido' and (detalhe->'de'->>'emissao')::date = current_date - 400$q$, 1);
select teste.igual('Correção (controle): alocação volta para análise só sem pendência impeditiva',
  $q$select 1 from alocacoes a where a.id = '50000000-0000-0000-0000-000000000001' and (a.status = 'em_analise') = not exists (select 1 from v_pendencias p where p.alocacao_id = a.id and p.impeditivo and p.situacao in ('nao_enviado', 'devolvido', 'vencido'))$q$, 1);
select teste.entrar(:A);
select dispensar_documento(:E1, :C1, 'epi', 'Colaborador administrativo, não usa EPI') as "DISP" \gset
select teste.permitido('Dispensa (controle): documento da empresa', $q$select dispensar_documento('20000000-0000-0000-0000-000000000001', null, 'pgr', 'Empresa sem atividade de risco nesta obra')$q$);
select teste.bloqueado('Dispensa: documento da empresa com colaborador', $q$select dispensar_documento('20000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'pgr', 'motivo qualquer')$q$);
select teste.sair();
select teste.igual('Dispensa (controle): pendência sai como dispensado', $q$select 1 from v_pendencias where colaborador_id = '40000000-0000-0000-0000-000000000001' and tipo_codigo = 'epi' and situacao = 'dispensado'$q$, 1);
select teste.entrar(:A);
select desfazer_dispensa(:'DISP', 'Colaborador mudou de função');
select teste.sair();
select teste.igual('Dispensa (controle): desfeita volta a exigir', $q$select 1 from v_pendencias where colaborador_id = '40000000-0000-0000-0000-000000000001' and tipo_codigo = 'epi' and situacao = 'dispensado'$q$, 0);
update alocacoes set status = 'liberado' where id = :AL1;
delete from documentos where id in ('60000000-0000-0000-0000-00000000000a', :'DISP');

-- E-mails da empresa: o administrativo edita os "a mais"; as notificações vão para o do acesso e os a mais.
select teste.entrar(:F1);
select teste.bloqueado('E-mails da empresa: fornecedor altera', $q$select salvar_emails_empresa('20000000-0000-0000-0000-000000000001', 'outro@empresa.test')$q$);
select teste.entrar(:T1);
select teste.bloqueado('E-mails da empresa: TST altera', $q$select salvar_emails_empresa('20000000-0000-0000-0000-000000000001', 'outro@empresa.test')$q$);
select teste.entrar(:A);
select teste.bloqueado('E-mails da empresa: e-mail inválido', $q$select salvar_emails_empresa('20000000-0000-0000-0000-000000000001', 'financeiro@empresa.test; rh-sem-arroba')$q$);
select salvar_emails_empresa(:E1, 'Financeiro@Empresa.test; rh@empresa.test, financeiro@empresa.test');
select teste.sair();
select teste.igual('E-mails da empresa (controle): salvos sem repetir', $q$select 1 from empresas where id = '20000000-0000-0000-0000-000000000001' and email_contato = 'financeiro@empresa.test; rh@empresa.test'$q$, 1);
select teste.igual('E-mails da empresa (controle): notificação com o do acesso e os a mais',
  $q$select 1 where app.emails_notificacao('login@empresa.test', 'financeiro@empresa.test; rh@empresa.test; login@empresa.test') = 'login@empresa.test, financeiro@empresa.test, rh@empresa.test'$q$, 1);
update empresas set email_contato = null where id = :E1;

-- Análise automática: alocação em cadastro vai sozinha para análise quando não falta documento obrigatório.
insert into colaboradores (id, empresa_id, nome, cpf, funcao_id)
  select '40000000-0000-0000-0000-00000000000b', :E1, 'COLAB AUTOMATICO', '44444444444', funcao_id from colaboradores where id = :C1;
select teste.entrar(:F1);
insert into alocacoes (id, colaborador_id, obra_id) values ('50000000-0000-0000-0000-00000000000b', '40000000-0000-0000-0000-00000000000b', :O1);
select teste.sair();
select teste.igual('Análise automática (controle): sem documento fica em cadastro', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'em_cadastro'$q$, 1);
select teste.entrar(:A);
select count(dispensar_documento(:E1, case when grupo = 'colaborador' then '40000000-0000-0000-0000-00000000000b'::uuid end, tipo_codigo, 'teste da análise automática'))
  from v_pendencias where alocacao_id = '50000000-0000-0000-0000-00000000000b' and impeditivo and situacao in ('nao_enviado', 'devolvido', 'vencido') and grupo = 'colaborador'
  and tipo_codigo <> (select min(tipo_codigo) from v_pendencias where alocacao_id = '50000000-0000-0000-0000-00000000000b' and impeditivo and grupo = 'colaborador' and situacao = 'nao_enviado');
select teste.sair();
select teste.igual('Análise automática (controle): faltando um documento continua em cadastro', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'em_cadastro'$q$, 1);
update colaboradores set bloqueado = true, bloqueio_motivo = 'teste', bloqueado_em = now() where id = '40000000-0000-0000-0000-00000000000b';
select teste.entrar(:A);
select count(dispensar_documento(:E1, case when grupo = 'colaborador' then '40000000-0000-0000-0000-00000000000b'::uuid end, tipo_codigo, 'teste da análise automática'))
  from v_pendencias where alocacao_id = '50000000-0000-0000-0000-00000000000b' and impeditivo and situacao in ('nao_enviado', 'devolvido', 'vencido');
select teste.sair();
select teste.igual('Análise automática (controle): nada pendente', $q$select 1 from v_pendencias where alocacao_id = '50000000-0000-0000-0000-00000000000b' and impeditivo and situacao in ('nao_enviado', 'devolvido', 'vencido')$q$, 0);
select teste.igual('Análise automática: colaborador bloqueado vai para análise', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'em_cadastro'$q$, 1);
update colaboradores set bloqueado = false, bloqueio_motivo = null, bloqueado_em = null where id = '40000000-0000-0000-0000-00000000000b';
select teste.igual('Análise automática (controle): com tudo em dia vai para análise', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'em_analise' and inicio_conferencia is not null$q$, 1);
select teste.igual('Análise automática (controle): fica no histórico', $q$select 1 from eventos where registro_id = '50000000-0000-0000-0000-00000000000b' and acao = 'enviada_analise_automatica'$q$, 1);
-- Status pelos documentos (082): com o fornecedor <-> em análise sozinho, qualquer que seja o caminho do anexo.
update alocacoes set status = 'pendente_fornecedor' where id = '50000000-0000-0000-0000-00000000000b';
select teste.igual('Status pelos documentos: com o fornecedor sem nada faltando volta para análise', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'em_analise'$q$, 1);
select teste.igual('Status pelos documentos (controle): mudança fica no histórico', $q$select 1 from eventos where registro_id = '50000000-0000-0000-0000-00000000000b' and acao = 'status_automatico' and detalhe->>'para' = 'em_analise'$q$, 1);
select id as "STB", tipo_codigo as "STT" from documentos
 where colaborador_id = '40000000-0000-0000-0000-00000000000b' and dispensado and status = 'aprovado' order by tipo_codigo limit 1 \gset
select teste.entrar(:A);
select desfazer_dispensa(:'STB', 'Passou a ser exigido');
select teste.sair();
select teste.igual('Status pelos documentos: em análise com documento faltando vai para o fornecedor', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'pendente_fornecedor'$q$, 1);
select teste.igual('Status pelos documentos (controle): motivo diz o que falta', $q$select 1 from eventos where registro_id = '50000000-0000-0000-0000-00000000000b' and acao = 'status_automatico' and detalhe->>'motivo' like 'Falta: %não enviado%'$q$, 1);
select teste.entrar(:F1);
insert into documentos (id, tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em)
  values ('60000000-0000-0000-0000-0000000000b1', :'STT', :E1, '40000000-0000-0000-0000-00000000000b', current_date, now());
select teste.sair();
select teste.igual('Status pelos documentos: fornecedor anexa o que faltava e volta para análise', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'em_analise'$q$, 1);
select teste.entrar(:A);
select devolver_documento('60000000-0000-0000-0000-0000000000b1', 'Documento ilegível');
select teste.sair();
select teste.igual('Status pelos documentos: devolução manda para o fornecedor', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'pendente_fornecedor'$q$, 1);
select teste.entrar(:F1);
insert into documentos (id, tipo_codigo, empresa_id, colaborador_id, data_emissao, aceite_lgpd_em)
  values ('60000000-0000-0000-0000-0000000000b2', :'STT', :E1, '40000000-0000-0000-0000-00000000000b', current_date, now());
select teste.sair();
select teste.igual('Status pelos documentos (controle): reenvio volta para análise', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'em_analise'$q$, 1);
-- Mudança sem evento (como um vencimento com o passar dos dias): a rotina diária acerta.
set session_replication_role = replica;
update documentos set status = 'devolvido' where id = '60000000-0000-0000-0000-0000000000b2';
set session_replication_role = origin;
select teste.igual('Status pelos documentos (controle): sem a rotina continua em análise', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'em_analise'$q$, 1);
select processar_pendencias_liberacao();
select teste.igual('Status pelos documentos: rotina diária manda para o fornecedor', $q$select 1 from alocacoes where id = '50000000-0000-0000-0000-00000000000b' and status = 'pendente_fornecedor'$q$, 1);
delete from eventos where registro_id in ('50000000-0000-0000-0000-00000000000b', '50000000-0000-0000-0000-00000000000c');
delete from documentos where colaborador_id = '40000000-0000-0000-0000-00000000000b' or (colaborador_id is null and dados->>'motivo_dispensa' = 'teste da análise automática');
delete from alocacoes where colaborador_id = '40000000-0000-0000-0000-00000000000b';
delete from colaboradores where id = '40000000-0000-0000-0000-00000000000b';

-- Homologação de fornecedor pelo Suprimentos, contrato e liberação do portal pelo administrativo.
\set S1 '''d0000000-0000-0000-0000-000000000001'''
\set FH '''c0000000-0000-0000-0000-000000000009'''
\set O9 '''10000000-0000-0000-0000-000000000009'''
insert into auth.users (id, email, last_sign_in_at) values (:S1, 'sup@teste', now());
insert into usuarios (id, nome, email, perfil, ativo) values (:S1, 'Suprimentos Um', 'sup@teste', 'suprimentos', true);
insert into obras (id, nome) values (:O9, 'OBRA NOVE');

select teste.entrar(:F1);
select teste.bloqueado('Homologação: fornecedor não cadastra fornecedor', $q$select cadastrar_fornecedor_homologacao('X LTDA', '99888777000166', 'x@x.com', null, null)$q$);
select teste.entrar(:T1);
select teste.bloqueado('Homologação: TST não cadastra fornecedor', $q$select cadastrar_fornecedor_homologacao('X LTDA', '99888777000166', 'x@x.com', null, null)$q$);
select teste.entrar(:S1);
select teste.bloqueado('Suprimentos: não aprova documento de colaborador', format($q$select aprovar_documento(%L)$q$, :D1));
select teste.bloqueado('Suprimentos: não libera colaborador', format($q$select aprovar_alocacao(%L)$q$, :AL1));
select teste.contar(), case when teste.linhas(format($q$update empresas set homologacao = 'homologada' where id = %L$q$, :E1)) > 0 then teste.falha('Suprimentos: não altera empresa direto', 'alterou a empresa') end;
select teste.bloqueado('Suprimentos: não cria colaborador', format($q$insert into colaboradores (empresa_id, nome, cpf) values (%L, 'X', '12345678909')$q$, :E1));
select teste.igual('Suprimentos: não lê documentos de colaborador', $q$select 1 from documentos$q$, 0);
select teste.igual('Suprimentos: lê as empresas', format($q$select 1 from empresas where id = %L$q$, :E1), 1);
-- Cadastro do fornecedor pelo Suprimentos
select teste.igual('Cadastro: Suprimentos vê o fornecedor com documentos e colaboradores', format($q$select 1 from jsonb_array_elements(fornecedores_cadastro()) x where x->>'empresa_id' = %L and jsonb_typeof(x->'documentos') = 'array' and x->'colaboradores' ? 'em_obra'$q$, :E1), 1);
select teste.igual('Cadastro: sem nome de colaborador na lista', $q$select 1 from jsonb_array_elements(fornecedores_cadastro()) x where x::text ilike '%cpf%'$q$, 0);
select teste.bloqueado('Cadastro: e-mail da empresa inválido', format($q$select salvar_cadastro_fornecedor(%L, 'EMPRESA UM', null, null, '{"email_empresa":"sem-arroba"}')$q$, :E1));
select teste.bloqueado('Cadastro: estado inválido', format($q$select salvar_cadastro_fornecedor(%L, 'EMPRESA UM', null, null, '{"estado":"Sao Paulo"}')$q$, :E1));
select teste.bloqueado('Cadastro: CNPJ inválido', format($q$select salvar_cadastro_fornecedor(%L, 'EMPRESA UM', '11.222.333/0001-80', null, '{}')$q$, :E1));
select teste.sair();
update empresas set cnpj = '11222333000181' where id = :E2;
select teste.entrar(:S1);
select teste.bloqueado('Cadastro: CNPJ de outra empresa', format($q$select salvar_cadastro_fornecedor(%L, 'EMPRESA UM', '11.222.333/0001-81', null, '{}')$q$, :E1));
select salvar_cadastro_fornecedor(:E1, 'Empresa Um Renomeada', '11.444.777/0001-61', null, '{}'::jsonb);
select teste.sair();
select teste.igual('Cadastro: CNPJ corrigido pelo Suprimentos e registrado', format($q$select 1 from empresas e join eventos ev on ev.registro_id = e.id where e.id = %L and e.cnpj = '11444777000161' and e.razao_social = 'EMPRESA UM RENOMEADA' and ev.acao = 'cadastro_alterado' and ev.detalhe->'cnpj'->>'de' = '11111111000111'$q$, :E1), 1);
update empresas set cnpj = '11111111000111', razao_social = 'EMPRESA UM' where id = :E1;
update homologacoes set dados = dados - 'razao_social' where empresa_id = :E1;
update empresas set cnpj = '22222222000122' where id = :E2;
select teste.entrar(:S1);
select salvar_cadastro_fornecedor(:E1, (select razao_social from empresas where id = :E1), null, 'avisos@empresa.com', '{"telefone":"11 4000-0000","cidade":"Campinas","estado":"SP","cnpj":"00000000000000"}'::jsonb);
select teste.sair();
select teste.igual('Cadastro: dados gravados sem convite e sem campo fora da lista', format($q$select 1 from homologacoes h join empresas e on e.id = h.empresa_id where h.empresa_id = %L and h.convidada_em is null and h.dados->>'telefone' = '11 4000-0000' and not h.dados ? 'cnpj' and e.email_contato = 'avisos@empresa.com' and e.homologacao = 'anterior'$q$, :E1), 1);
select teste.entrar(:F1);
select teste.bloqueado('Cadastro: fornecedor não edita pelo Suprimentos', format($q$select salvar_cadastro_fornecedor(%L, 'X LTDA', null, null, '{}')$q$, :E1));
select teste.igual('Cadastro: fornecedor não lista fornecedores', $q$select jsonb_array_elements(fornecedores_cadastro())$q$, 0);
select teste.sair();
select teste.entrar(:T1);
select teste.bloqueado('Cadastro: TST não altera e-mails da empresa', format($q$select salvar_emails_empresa(%L, 'x@x.com')$q$, :E1));
select teste.sair();
select teste.entrar(:S1);
select teste.bloqueado('Homologação: CNPJ repetido', $q$select cadastrar_fornecedor_homologacao('OUTRA', '11111111000111', 'x@x.com', null, null)$q$);
select teste.bloqueado('Homologação: e-mail que já é login de outro acesso', format($q$select cadastrar_fornecedor_homologacao('OUTRA', '12345678000195', %L, null, null)$q$, (select email from usuarios where id = :S1)));
select teste.igual('Homologação: recusa não deixa empresa sem acesso', $q$select 1 from empresas where cnpj = '12345678000195'$q$, 0);
select cadastrar_fornecedor_homologacao('Fornecedor Homologado Ltda', '99.888.777/0001-66', 'Novo@Fornecedor.com', 'Fulano', array[:O9]::uuid[]) as "EH" \gset
select teste.sair();
-- Como na função gerenciar-acesso: o login do fornecedor é criado depois da empresa.
insert into auth.users (id, email, last_sign_in_at) values (:FH, 'novo@fornecedor.com', now());
insert into usuarios (id, nome, email, perfil, ativo) values (:FH, 'Fornecedor Novo', 'novo@fornecedor.com', 'fornecedor', true);
insert into usuarios_empresas values (:FH, :'EH');
select teste.entrar(:S1);
select teste.permitido('Homologação: empresa nova no login de um fornecedor que já existe', $q$select cadastrar_fornecedor_homologacao('OUTRA', '12345678000195', 'novo@fornecedor.com', null, null)$q$);
select teste.sair();
update empresas set email_acesso = 'novo@fornecedor.com' where id = :'EH';
select teste.entrar(:S1);
select enviar_convite_homologacao(:'EH');
select teste.sair();
select teste.igual('Homologação: convite na fila', format($q$select 1 from envios_fila where empresa_id = %L and tipo = 'convite_homologacao' and para = 'novo@fornecedor.com'$q$, :'EH'), 1);
select teste.entrar(:S1);
select enviar_convite_homologacao(:'EH');
select teste.sair();
select teste.igual('Convite: reenviar troca o que estava na fila', format($q$select 1 from envios_fila where empresa_id = %L and tipo = 'convite_homologacao' and situacao_envio = 'aguardando'$q$, :'EH'), 1);
select id as "CV" from envios_fila where empresa_id = :'EH' and tipo = 'convite_homologacao' \gset
select teste.entrar(:FH);
select teste.bloqueado('Convite: fornecedor não marca envio', format($q$select marcar_envio_manual(%L)$q$, :'CV'));
select teste.sair();
select teste.entrar(:S1);
select marcar_envio_manual(:'CV');
select teste.bloqueado('Convite: não marca duas vezes', format($q$select marcar_envio_manual(%L)$q$, :'CV'));
select teste.sair();
select teste.igual('Convite: mandado pelo Outlook sai da fila automática', format($q$select 1 from envios_fila where id = %L and situacao_envio = 'enviado' and envio_para like 'Outlook%%'$q$, :'CV'), 1);

-- Fornecedor em homologação só vê a homologação
select teste.entrar(:FH);
select teste.igual('Homologação: empresa ainda fechada no portal', format($q$select 1 from empresas where id = %L$q$, :'EH'), 0);
select teste.igual('Homologação: fornecedor vê a homologação', $q$select jsonb_array_elements(minha_homologacao())$q$, 1);
select teste.bloqueado('Homologação: sem portal não cadastra colaborador', format($q$insert into colaboradores (empresa_id, nome, cpf) values (%L, 'X', '12345678909')$q$, :'EH'));
select teste.bloqueado('Homologação: envio sem dados', format($q$select enviar_homologacao(%L)$q$, :'EH'));
-- Configuração do formulário: só o Suprimentos (e o administrativo) muda, com registro
select teste.bloqueado('Configuração: fornecedor não muda campo obrigatório', $q$select configurar_campo_homologacao('ramo', false)$q$);
select teste.bloqueado('Configuração: fornecedor não muda documento', $q$select configurar_documento_homologacao('alvara', false, null)$q$);
select teste.contar(), case when teste.linhas($q$update homologacao_tipos set obrigatorio = false where codigo = 'alvara'$q$) > 0 then teste.falha('Configuração: fornecedor não altera documento direto', 'alterou') end;
select teste.sair();
select teste.entrar(:S1);
select teste.bloqueado('Configuração: razão social é sempre obrigatória', $q$select configurar_campo_homologacao('razao_social', false)$q$);
select teste.bloqueado('Configuração: validade inválida', $q$select configurar_documento_homologacao('alvara', true, 0)$q$);
select teste.contar(), case when teste.linhas($q$update homologacao_tipos set obrigatorio = false where codigo = 'alvara'$q$) > 0 then teste.falha('Configuração: Suprimentos não altera documento direto', 'alterou') end;
select configurar_campo_homologacao('celular', true);
select configurar_campo_homologacao('celular', false);
select configurar_documento_homologacao('alvara', true, 180);
select teste.igual('Configuração: mudanças registradas', $q$select jsonb_array_elements(historico_configuracao_homologacao())$q$, 3);
select teste.sair();
select teste.igual('Configuração: validade nova gravada', $q$select 1 from homologacao_tipos where codigo = 'alvara' and validade_dias = 180$q$, 1);
-- Tipos de fornecedor
select teste.entrar(:F1);
select teste.bloqueado('Tipos: fornecedor não inclui tipo', $q$select salvar_tipo_fornecedor(null, 'Tipo X', null, false, false)$q$);
select teste.bloqueado('Tipos: fornecedor não muda o próprio tipo', format($q$select definir_tipos_fornecedor(%L, array['material'])$q$, :E1));
select teste.igual('Tipos: fornecedor não lista a configuração', $q$select jsonb_array_elements(lista_tipos_fornecedor())$q$, 0);
select teste.igual('Tipos: fornecedor lê os nomes dos tipos', $q$select 1 from tipos_fornecedor$q$, 5);
select teste.contar(), case when teste.linhas($q$update tipos_fornecedor set mensal = false$q$) > 0 then teste.falha('Tipos: fornecedor não altera tipo direto', 'alterou') end;
select teste.sair();
select teste.entrar(:S1);
select teste.igual('Tipos: Suprimentos lista os 5 tipos', $q$select jsonb_array_elements(lista_tipos_fornecedor())$q$, 5);
select teste.igual('Tipos: material pede só os fiscais (sem SST)', $q$select 1 from jsonb_array_elements(lista_tipos_fornecedor()) x where x->>'codigo' = 'material' and (x->>'documentos')::int = 12$q$, 1);
select teste.bloqueado('Tipos: mensal sem colaboradores', $q$select salvar_tipo_fornecedor(null, 'Tipo X', null, false, true)$q$);
select teste.bloqueado('Tipos: nome repetido', $q$select salvar_tipo_fornecedor(null, 'material', null, false, false)$q$);
select teste.bloqueado('Tipos: não remove tipo padrão', $q$select remover_tipo_fornecedor('material')$q$);
select teste.bloqueado('Tipos: tipo que não existe', format($q$select definir_tipos_fornecedor(%L, array['inexistente'])$q$, :E1));
select teste.bloqueado('Tipos: fornecedor sem tipo', format($q$select definir_tipos_fornecedor(%L, '{}')$q$, :E1));
select salvar_tipo_fornecedor(null, 'Consultoria ambiental', 'Laudos e licenças', true, true, 'servico_tecnico') as "TN" \gset
select teste.sair();
select teste.igual('Tipos: tipo novo copia os documentos do tipo escolhido', format($q$select 1 from homologacao_tipos where %L = any (tipos_fornecedor) and 'servico_tecnico' = any (tipos_fornecedor)$q$, :'TN'),
  (select count(*) from homologacao_tipos where 'servico_tecnico' = any (tipos_fornecedor)));
select teste.entrar(:S1);
select definir_tipos_fornecedor(:E1, array['material']);
select teste.sair();
select teste.igual('Tipos: material não entrega mensal nem põe colaboradores', format($q$select 1 from empresas where id = %L and tipos = '{material}' and not exige_mensal and not exige_colaboradores$q$, :E1), 1);
select teste.igual('Tipos: mudança registrada no histórico da empresa', format($q$select 1 from eventos where registro_id = %L and acao = 'tipos_fornecedor_alterados' and detalhe->'para' = '["material"]'$q$, :E1), 1);
select teste.entrar(:A);
select teste.igual('Tipos: painel mostra quem não entrega mensal', format($q$select 1 from jsonb_array_elements(painel_obra(%L)->'colaboradores') x where x->>'empresa_id' = %L and x->>'mensal' = 'false' limit 1$q$, :O1, :E1), 1);
select teste.sair();
select teste.entrar(:S1);
select definir_tipos_fornecedor(:E1, array[:'TN', 'material']);
select teste.sair();
select teste.igual('Tipos: basta um tipo pedir o mensal', format($q$select 1 from empresas where id = %L and exige_mensal and exige_colaboradores$q$, :E1), 1);
select teste.entrar(:S1);
select salvar_tipo_fornecedor(:'TN', 'Consultoria ambiental', 'Laudos e licenças', true, false);
select teste.sair();
select teste.igual('Tipos: mudar o tipo recalcula as empresas', format($q$select 1 from empresas where id = %L and not exige_mensal and exige_colaboradores$q$, :E1), 1);
select teste.entrar(:S1);
select teste.bloqueado('Tipos: não remove tipo em uso', format($q$select remover_tipo_fornecedor(%L)$q$, :'TN'));
select definir_tipos_fornecedor(:E1, array['mao_de_obra']);
select remover_tipo_fornecedor(:'TN');
select teste.bloqueado('Tipos: tipo removido não se escolhe mais', format($q$select definir_tipos_fornecedor(%L, array[%L])$q$, :E1, :'TN'));
-- Documento por tipo
select teste.bloqueado('Documento: tipo inválido', $q$select configurar_documento_homologacao('alvara', true, 180, array['inexistente'])$q$);
select configurar_documento_homologacao('alvara', true, 180, array['material', 'mao_de_obra']);
select teste.sair();
select teste.igual('Tipos: removido sai dos documentos', format($q$select 1 from homologacao_tipos where %L = any (tipos_fornecedor)$q$, :'TN'), 0);
select teste.igual('Tipos: empresa volta a entregar mensal', format($q$select 1 from empresas where id = %L and tipos = '{mao_de_obra}' and exige_mensal$q$, :E1), 1);
select teste.igual('Documento: tipos gravados na ordem', $q$select 1 from homologacao_tipos where codigo = 'alvara' and tipos_fornecedor = '{mao_de_obra,material}'$q$, 1);
select teste.entrar(:S1);
select configurar_documento_homologacao('alvara', true, 180, array['mao_de_obra', 'locacao_com_operador', 'servico_tecnico', 'locacao_sem_operador', 'material']);
select teste.igual('Tipos: histórico da configuração registra os tipos', $q$select 1 from jsonb_array_elements(historico_configuracao_homologacao()) x where x->>'acao' like 'tipo_fornecedor_%'$q$, 3);
select teste.sair();
select teste.entrar(:A);
select teste.bloqueado('Tipos: empresa com tipo que não existe', format($q$update empresas set tipos = '{inexistente}' where id = %L$q$, :E1));
select teste.sair();
-- Situação do fornecedor: ativo, inativo ou bloqueado
select teste.entrar(:F1);
select teste.bloqueado('Situação: fornecedor não muda a própria situação', format($q$select mudar_situacao_fornecedor(%L, 'inativo', 'Encerrou contrato')$q$, :E1));
select teste.sair();
select teste.entrar(:T1);
select teste.bloqueado('Situação: TST não bloqueia fornecedor', format($q$select mudar_situacao_fornecedor(%L, 'bloqueado', 'Documento falso')$q$, :E1));
select teste.sair();
select teste.entrar(:S1);
select teste.bloqueado('Situação: bloquear exige motivo', format($q$select mudar_situacao_fornecedor(%L, 'bloqueado', 'x')$q$, :E1));
select teste.bloqueado('Situação: situação inválida', format($q$select mudar_situacao_fornecedor(%L, 'suspenso', 'Motivo qualquer')$q$, :E1));
select teste.bloqueado('Situação: já está ativo', format($q$select mudar_situacao_fornecedor(%L, 'ativo', null)$q$, :E1));
select mudar_situacao_fornecedor(:E1, 'bloqueado', 'Documento adulterado na medição');
select teste.sair();
select teste.igual('Situação: bloqueado continua ativo e guarda quem e por quê', format($q$select 1 from empresas where id = %L and ativa and situacao_fornecedor = 'bloqueado' and situacao_motivo = 'Documento adulterado na medição' and situacao_por = %L$q$, :E1, :S1), 1);
select teste.entrar(:A);
select teste.igual('Situação: engenharia e administrativo veem o bloqueio no painel', format($q$select 1 from jsonb_array_elements(painel_obra(%L)->'colaboradores') x where x->>'empresa_id' = %L and (x->>'fornecedor_bloqueado')::boolean and x->>'fornecedor_bloqueio_motivo' like 'Documento%%' limit 1$q$, :O1, :E1), 1);
select teste.sair();
select teste.entrar(:F1);
select teste.igual('Situação: fornecedor não vê o motivo do bloqueio', format($q$select 1 from jsonb_array_elements(painel_obra(%L)->'colaboradores') x where (x->>'fornecedor_bloqueado')::boolean or x->>'fornecedor_bloqueio_motivo' is not null$q$, :O1), 0);
select teste.sair();
select teste.bloqueado('Situação: bloqueado não entra em obra nova', format($q$insert into empresas_obras (empresa_id, obra_id) values (%L, %L)$q$, :E1, :O9));
select teste.bloqueado('Situação: bloqueado não recebe contrato', format($q$insert into contratos_fornecedor (empresa_id, numero, codigo_bp, inicio, termino, arquivo, arquivo_nome) values (%L, 'C1', 'BP1', current_date, current_date + 30, 'x', 'x.pdf')$q$, :E1));
select teste.entrar(:S1);
select cadastrar_fornecedor_homologacao('Bloqueada Ltda', '77666555000144', 'bloq@teste.com', null, null) as "EB" \gset
select mudar_situacao_fornecedor(:'EB', 'bloqueado', 'Reprovado na análise de crédito');
select teste.bloqueado('Situação: bloqueado não recebe convite', format($q$select enviar_convite_homologacao(%L)$q$, :'EB'));
select teste.sair();
select teste.bloqueado('Situação: bloqueado não é homologado', format($q$update empresas set homologacao = 'homologada' where id = %L$q$, :'EB'));
select teste.bloqueado('Situação: bloqueado não ganha portal', format($q$update empresas set portal_liberado_em = now() where id = %L$q$, :'EB'));
select teste.entrar(:S1);
select mudar_situacao_fornecedor(:E1, 'inativo', 'Contrato encerrado, sem obra');
select teste.sair();
select teste.igual('Situação: inativo é o mesmo que empresa desativada', format($q$select 1 from empresas where id = %L and not ativa and situacao_fornecedor = 'inativo'$q$, :E1), 1);
select teste.entrar(:S1);
select teste.igual('Situação: inativo continua na lista do Suprimentos', format($q$select 1 from jsonb_array_elements(fornecedores_cadastro()) x where x->>'empresa_id' = %L and x->>'situacao' = 'inativo'$q$, :E1), 1);
select mudar_situacao_fornecedor(:E1, 'ativo', null);
select teste.igual('Situação: histórico com as três mudanças', format($q$select jsonb_array_elements(fornecedores_cadastro(%L)->0->'historico_situacao')$q$, :E1), 3);
select teste.sair();
select teste.igual('Situação: reativado volta a valer', format($q$select 1 from empresas where id = %L and ativa and situacao_fornecedor = 'ativo' and situacao_motivo is null$q$, :E1), 1);
update empresas set ativa = false where id = :E1;
select teste.igual('Situação: desativar pelo jeito antigo vira inativo', format($q$select 1 from empresas where id = %L and situacao_fornecedor = 'inativo'$q$, :E1), 1);
update empresas set ativa = true where id = :E1;
-- Painel da obra: o Suprimentos acompanha todas as obras (só leitura) e vê a medição dispensada.
select teste.entrar(:S1);
select teste.permitido('Painel: Suprimentos abre o painel de qualquer obra', format($q$select painel_obra(%L)$q$, :O1));
select teste.igual('Painel: Suprimentos lista as obras', $q$select 1 from painel_obras()$q$, (select count(*) from obras where ativa));
select teste.sair();
select teste.igual('Painel: medição traz a dispensa', $q$select 1 where strpos(pg_get_functiondef('public.painel_obra(uuid)'::regprocedure), 'motivo_dispensa') > 0$q$, 1);
-- Categorias de serviço
select teste.entrar(:F1);
select teste.bloqueado('Categorias: fornecedor não inclui categoria', $q$select salvar_categoria_servico(null, 'Demolição')$q$);
select teste.bloqueado('Categorias: fornecedor não ajusta pelo Suprimentos', format($q$select definir_categorias_fornecedor(%L, array['pintura'])$q$, :E1));
select teste.igual('Categorias: fornecedor lê a lista', $q$select 1 from categorias_servico where ativo$q$, 22);
select teste.igual('Categorias: fornecedor não vê a configuração', $q$select jsonb_array_elements(lista_categorias_servico())$q$, 0);
select teste.sair();
select teste.entrar(:S1);
select salvar_categoria_servico(null, 'Demolição') as "CN" \gset
select teste.bloqueado('Categorias: nome repetido', $q$select salvar_categoria_servico(null, 'pintura')$q$);
select teste.bloqueado('Categorias: nome curto', $q$select salvar_categoria_servico(null, 'ab')$q$);
select salvar_categoria_servico(:'CN', 'Demolição e remoção');
select teste.bloqueado('Categorias: categoria que não existe', format($q$select definir_categorias_fornecedor(%L, array['inexistente'])$q$, :E1));
select definir_categorias_fornecedor(:E1, array[:'CN', 'pintura']);
select teste.sair();
select teste.igual('Categorias: gravadas na ordem da lista', format($q$select 1 from empresas where id = %L and categorias = array['pintura', %L]$q$, :E1, :'CN'), 1);
select teste.entrar(:S1);
select teste.igual('Categorias: contagem de fornecedores por categoria', format($q$select 1 from jsonb_array_elements(lista_categorias_servico()) x where x->>'codigo' = %L and (x->>'fornecedores')::int = 1 and x->>'nome' = 'Demolição e remoção'$q$, :'CN'), 1);
select teste.igual('Categorias: remover tira do fornecedor', format($q$select remover_categoria_servico(%L)$q$, :'CN'), 1);
select teste.igual('Categorias: histórico da configuração', $q$select 1 from jsonb_array_elements(historico_configuracao_homologacao()) x where x->>'acao' like 'categoria_servico_%'$q$, 3);
select teste.sair();
select teste.igual('Categorias: removida sai do fornecedor', format($q$select 1 from empresas where id = %L and categorias = '{pintura}'$q$, :E1), 1);
update empresas set categorias = '{}' where id = :E1;
-- Etiquetas: uso interno da gestão; fornecedor e TST não veem nem marcam.
select teste.entrar(:S1);
select salvar_etiqueta_fornecedor(null, 'Preferencial', 'verde') as "ETQ" \gset
select teste.bloqueado('Etiquetas: nome repetido', $q$select salvar_etiqueta_fornecedor(null, 'preferencial', 'azul')$q$);
select teste.bloqueado('Etiquetas: nome curto', $q$select salvar_etiqueta_fornecedor(null, 'a', 'azul')$q$);
select teste.bloqueado('Etiquetas: cor que não existe', $q$select salvar_etiqueta_fornecedor(null, 'Outra', 'rosa')$q$);
select salvar_etiqueta_fornecedor(:'ETQ', 'Preferencial obra', 'roxo');
select teste.bloqueado('Etiquetas: etiqueta que não existe', format($q$select definir_etiquetas_fornecedor(%L, array['inexistente'])$q$, :E1));
select definir_etiquetas_fornecedor(:E1, array[:'ETQ']);
select teste.igual('Etiquetas: ficha traz a etiqueta', format($q$select 1 from jsonb_array_elements(fornecedores_cadastro(%L)) x where x->'etiquetas' = to_jsonb(array[%L])$q$, :E1, :'ETQ'), 1);
select teste.igual('Etiquetas: contagem e cor', format($q$select 1 from jsonb_array_elements(lista_etiquetas_fornecedor()) x where x->>'codigo' = %L and (x->>'fornecedores')::int = 1 and x->>'cor' = 'roxo' and x->>'nome' = 'Preferencial obra'$q$, :'ETQ'), 1);
select teste.igual('Etiquetas: histórico do fornecedor', format($q$select 1 from jsonb_array_elements(historico_fornecedor(%L)) x where x->>'acao' = 'etiquetas_alteradas'$q$, :E1), 1);
select teste.sair();
select teste.entrar(:F1);
select teste.igual('Etiquetas: fornecedor não lê a lista', $q$select 1 from etiquetas_fornecedor$q$, 0);
select teste.igual('Etiquetas: fornecedor não vê as suas', $q$select 1 from empresas_etiquetas$q$, 0);
select teste.igual('Etiquetas: fornecedor não vê a configuração', $q$select jsonb_array_elements(lista_etiquetas_fornecedor())$q$, 0);
select teste.bloqueado('Etiquetas: fornecedor não cria', $q$select salvar_etiqueta_fornecedor(null, 'Minha', 'azul')$q$);
select teste.bloqueado('Etiquetas: fornecedor não marca', format($q$select definir_etiquetas_fornecedor(%L, '{}')$q$, :E1));
select teste.bloqueado('Etiquetas: fornecedor não remove', format($q$select remover_etiqueta_fornecedor(%L)$q$, :'ETQ'));
select teste.bloqueado('Etiquetas: fornecedor não grava direto', format($q$insert into empresas_etiquetas (empresa_id, etiqueta) values (%L, %L)$q$, :E1, :'ETQ'));
select teste.sair();
select teste.entrar(:T1);
select teste.igual('Etiquetas: TST não vê', $q$select 1 from empresas_etiquetas$q$, 0);
select teste.bloqueado('Etiquetas: TST não marca', format($q$select definir_etiquetas_fornecedor(%L, '{}')$q$, :E1));
select teste.sair();
select teste.entrar(:A);
select teste.igual('Etiquetas: administrativo vê', $q$select 1 from empresas_etiquetas$q$, 1);
select teste.igual('Etiquetas: remover tira do fornecedor', format($q$select remover_etiqueta_fornecedor(%L)$q$, :'ETQ'), 1);
select teste.igual('Etiquetas: removida some da lista', $q$select jsonb_array_elements(lista_etiquetas_fornecedor())$q$, 0);
select teste.sair();
select teste.igual('Etiquetas: removida sai do fornecedor', format($q$select 1 from empresas_etiquetas where empresa_id = %L$q$, :E1), 0);
-- Consulta na Receita (a função consultar-cnpj grava com a chave de serviço)
insert into consultas_receita (cnpj, situacao, resultado) values ('77111222000133', 'ATIVA',
  '{"aviso_para_o_suprimentos":"Nenhum: CNPJ ativo.","situacao_desde":"03/11/2005","so_para_consulta":{"abertura":"03/11/2005","cnae_principal":"4120-4/00 CONSTRUÇÃO DE EDIFÍCIOS"},
    "preenche_no_portal":{"razao_social":"OUTRO NOME LTDA","ramo":"Construção de Edifícios","cidade":"Barretos","estado":"SP","numero":"","email_empresa":"contador@x.com"}}');
select teste.entrar(:F1);
select teste.igual('Receita: fornecedor não lê as consultas', $q$select 1 from consultas_receita$q$, 0);
select teste.sair();
select teste.entrar(:S1);
select teste.igual('Receita: Suprimentos lê as consultas', $q$select 1 from consultas_receita where cnpj = '77111222000133'$q$, 1);
select teste.bloqueado('Receita: Suprimentos não grava consulta direto', $q$insert into consultas_receita (cnpj, resultado) values ('11222333000181', '{}')$q$);
select cadastrar_fornecedor_homologacao('Receita Teste Ltda', '77.111.222/0001-33', 'receita@teste.com', null, null) as "ERF" \gset
select teste.igual('Receita: cadastro mostra a situação', format($q$select 1 from jsonb_array_elements(fornecedores_cadastro(%L)) x where x->'receita'->>'situacao' = 'ATIVA'$q$, :'ERF'), 1);
select teste.sair();
select teste.igual('Receita: F.31 nasce com os dados da Receita', format($q$select 1 from homologacoes where empresa_id = %L and dados->>'ramo' = 'Construção de Edifícios' and dados->>'cidade' = 'Barretos' and dados->>'email' = 'receita@teste.com'$q$, :'ERF'), 1);
select teste.igual('Receita: sem razão social, e-mail do contador nem campo vazio', format($q$select 1 from homologacoes where empresa_id = %L and not dados ? 'razao_social' and not dados ? 'email_empresa' and not dados ? 'numero'$q$, :'ERF'), 1);
-- Histórico da ficha do fornecedor
select teste.entrar(:F1);
select teste.igual('Histórico: fornecedor não vê', format($q$select jsonb_array_elements(historico_fornecedor(%L))$q$, :E1), 0);
select teste.sair();
select teste.entrar(:S1);
select teste.igual('Histórico: Suprimentos vê as mudanças de situação', format($q$select 1 from jsonb_array_elements(historico_fornecedor(%L)) x where x->>'acao' = 'situacao_fornecedor_alterada'$q$, :E1), 3);
select teste.sair();
select teste.entrar(:A);
select teste.igual('Histórico: administrativo vê o mesmo', format($q$select 1 from jsonb_array_elements(historico_fornecedor(%L)) x where x->>'acao' = 'situacao_fornecedor_alterada'$q$, :E1), 3);
select teste.sair();
-- Funil da homologação
select teste.entrar(:F1);
select teste.igual('Funil: fornecedor não vê', $q$select jsonb_array_elements(funil_homologacao())$q$, 0);
select teste.sair();
select teste.entrar(:S1);
select teste.igual('Funil: Suprimentos vê os fornecedores em homologação', $q$select jsonb_array_elements(funil_homologacao())$q$, (select count(*) from empresas where homologacao <> 'anterior'));
select teste.igual('Funil: traz as datas e os eventos', format($q$select 1 from jsonb_array_elements(funil_homologacao()) x where x->>'empresa_id' = %L and x->>'convidada_em' is not null and jsonb_typeof(x->'eventos') = 'array'$q$, :'ERF'), 1);
select teste.sair();
-- Itens novos no formulário
select teste.entrar(:F1);
select teste.bloqueado('Itens: fornecedor não inclui pergunta', $q$select incluir_item_homologacao('Quantos funcionários?', 'numero', true)$q$);
select teste.sair();
select teste.entrar(:S1);
select teste.bloqueado('Itens: formato inválido', $q$select incluir_item_homologacao('Pergunta qualquer', 'imagem', true)$q$);
select teste.bloqueado('Itens: validade só em anexo', $q$select incluir_item_homologacao('Pergunta qualquer', 'texto', true, 30)$q$);
select teste.bloqueado('Itens: não remove campo do F.31', $q$select remover_item_homologacao('ramo')$q$);
select teste.bloqueado('Itens: não remove documento do F.31', $q$select remover_item_homologacao('alvara')$q$);
select incluir_item_homologacao('Data de abertura da filial', 'data', true) as "IP" \gset
select incluir_item_homologacao('Certificado ISO 9001', 'anexo', true, 365) as "IA" \gset
select teste.bloqueado('Itens: pergunta repetida', $q$select incluir_item_homologacao('data de abertura da filial', 'texto', false)$q$);
select teste.sair();
select teste.igual('Itens: pergunta e documento criados', format($q$select 1 from homologacao_campos where campo = %L and formato = 'data' and obrigatorio and personalizado union all select 1 from homologacao_tipos where codigo = %L and validade_dias = 365 and personalizado$q$, :'IP', :'IA'), 2);
-- Acesso sem link de entrada (084): convite e nova senha só com o passo a passo do código.
select teste.igual('Acesso sem link: convite e nova senha sem link nem validade', $q$select 1 from modelos_email where tipo in ('convite_acesso', 'nova_senha_acesso') and (corpo ~ '[{](link|validade)[}]' or '{link}' = any (campos)) $q$, 0);
select teste.igual('Acesso sem link (controle): textos levam o passo a passo do código', $q$select 1 from modelos_email where tipo in ('convite_acesso', 'nova_senha_acesso') and corpo like '%Primeiro acesso ou esqueci a senha%' and corpo like '%{endereco_portal}%'$q$, 2);
select teste.igual('Acesso sem link: nenhum convite com código de entrada', $q$select 1 from convites_acesso where token_hash is not null$q$, 0);
select teste.igual('Acesso sem link: sem o parâmetro da validade do link', $q$select 1 from parametros where chave = 'convite_validade_dias'$q$, 0);
-- E-mails: o Suprimentos só vê e edita os da homologação
select teste.entrar(:S1);
select teste.igual('E-mails: Suprimentos vê os da homologação e da avaliação', $q$select 1 from modelos_email$q$, 9);
select teste.igual('E-mails: Suprimentos não vê cobrança nem portal liberado', $q$select 1 from modelos_email where tipo in ('lembrete_medicao', 'portal_liberado')$q$, 0);
select teste.contar(), case when teste.linhas($q$update modelos_email set assunto = 'x' where tipo = 'lembrete_medicao'$q$) > 0 then teste.falha('E-mails: Suprimentos não edita cobrança', 'editou') end;
select teste.sair();
select teste.entrar(:A);
select teste.igual('E-mails: administrativo vê o portal liberado', $q$select 1 from modelos_email where tipo = 'portal_liberado'$q$, 1);
select teste.sair();
select teste.entrar(:FH);
select teste.bloqueado('Homologação: arquivo fora da pasta', format($q$select enviar_documento_homologacao(%L, 'cnd_federal', current_date, '[{"caminho":"outra/h/1/a.pdf"}]')$q$, :'EH'));
select teste.bloqueado('Homologação: data futura', format($q$select enviar_documento_homologacao(%L, 'cnd_federal', current_date + 1, '[{"caminho":"%s/h/1/a.pdf"}]')$q$, :'EH', :'EH'));
select teste.bloqueado('Categorias: F.31 com categoria que não existe', format($q$select salvar_homologacao(%L, '{"categorias":["inexistente"]}'::jsonb)$q$, :'EH'));
select salvar_homologacao(:'EH', '{"razao_social":"FORNECEDOR HOMOLOGADO LTDA","ramo":"Pintura","categorias":["pintura"],"endereco":"Rua A","numero":"1","bairro":"Centro","cep":"15000-000","cidade":"Rio Preto","estado":"SP","telefone":"17 3333-3333","contato":"Fulano","email_empresa":"contato@x.com","banco":"001","agencia":"1234","conta":"5678-9","referencias":[{"empresa":"Cliente A","telefone":"17 1111-1111"}],"email":"hackeado@x.com"}'::jsonb);
select teste.sair();
select teste.igual('Categorias: F.31 grava na empresa, fora dos dados', format($q$select 1 from empresas e join homologacoes h on h.empresa_id = e.id where e.id = %L and e.categorias = '{pintura}' and not h.dados ? 'categorias'$q$, :'EH'), 1);
select teste.entrar(:FH);
select count(enviar_documento_homologacao(:'EH', t.codigo, current_date - 2, jsonb_build_array(jsonb_build_object('caminho', :'EH' || '/h/' || t.codigo || '/a.pdf', 'nome', t.codigo || '.pdf', 'tamanho', 100, 'tipo', 'application/pdf'))))
  from homologacao_tipos t where t.obrigatorio and t.tipos_fornecedor && array['mao_de_obra'];
select teste.sair();
select teste.entrar(:S1);
select configurar_campo_homologacao('celular', true);
select teste.sair();
select teste.entrar(:FH);
select teste.bloqueado('Configuração: envio exige o campo que ficou obrigatório', format($q$select enviar_homologacao(%L)$q$, :'EH'));
select teste.sair();
select teste.entrar(:S1);
select configurar_campo_homologacao('celular', false);
select teste.sair();
select teste.entrar(:FH);
select teste.bloqueado('Itens: envio exige a pergunta e o documento novos', format($q$select enviar_homologacao(%L)$q$, :'EH'));
select teste.bloqueado('Itens: documento novo exige data', format($q$select enviar_documento_homologacao(%L, %L, null, '[{"caminho":"%s/h/iso/a.pdf"}]')$q$, :'EH', :'IA', :'EH'));
select enviar_documento_homologacao(:'EH', :'IA', current_date, jsonb_build_array(jsonb_build_object('caminho', :'EH' || '/h/iso/a.pdf')));
select salvar_homologacao(:'EH', (select dados || jsonb_build_object(:'IP', '31/12/2026') from homologacoes where empresa_id = :'EH'));
select teste.bloqueado('Itens: data em formato errado', format($q$select enviar_homologacao(%L)$q$, :'EH'));
select salvar_homologacao(:'EH', (select dados || jsonb_build_object(:'IP', '2026-01-15') from homologacoes where empresa_id = :'EH'));
select teste.sair();
select teste.entrar(:S1);
select remover_item_homologacao(:'IP');
select remover_item_homologacao(:'IA');
select teste.igual('Itens: histórico registra inclusão e remoção', $q$select 1 from jsonb_array_elements(historico_configuracao_homologacao()) x where x->>'acao' like 'item_%'$q$, 4);
select teste.sair();
select teste.entrar(:S1);
select definir_tipos_fornecedor(:'EH', array['mao_de_obra', 'locacao_com_operador']);
select teste.sair();
select teste.entrar(:FH);
select teste.igual('Tipos: fornecedor em homologação vê o próprio tipo', $q$select 1 from jsonb_array_elements(minha_homologacao()) x where x->'tipos' = '["mao_de_obra", "locacao_com_operador"]'$q$, 1);
select teste.bloqueado('Tipos: envio exige o documento do tipo novo', format($q$select enviar_homologacao(%L)$q$, :'EH'));
select teste.sair();
select teste.entrar(:S1);
select definir_tipos_fornecedor(:'EH', array['mao_de_obra']);
select teste.sair();
select teste.entrar(:FH);
select teste.bloqueado('Itens: documento removido não recebe mais envio', format($q$select enviar_documento_homologacao(%L, %L, current_date, '[{"caminho":"%s/h/iso/b.pdf"}]')$q$, :'EH', :'IA', :'EH'));
select enviar_homologacao(:'EH');
select teste.bloqueado('Homologação: enviada não muda mais', format($q$select salvar_homologacao(%L, '{}'::jsonb)$q$, :'EH'));
select teste.sair();
select teste.igual('Homologação: e-mail do convite não muda pelo fornecedor', format($q$select 1 from homologacoes where empresa_id = %L and dados->>'email' = 'novo@fornecedor.com'$q$, :'EH'), 1);

select teste.entrar(:F1);
select teste.igual('Homologação: outro fornecedor não vê', format($q$select 1 from homologacao_documentos where empresa_id = %L union all select 1 from homologacoes where empresa_id = %L$q$, :'EH', :'EH'), 0);
select teste.bloqueado('Homologação: outro fornecedor não envia documento', format($q$select enviar_documento_homologacao(%L, 'cnd_federal', current_date, '[{"caminho":"%s/h/1/a.pdf"}]')$q$, :'EH', :'EH'));
select teste.igual('Suprimentos: fornecedor não lê os modelos de e-mail', $q$select 1 from modelos_email$q$, 0);
select teste.sair();

-- Suprimentos analisa
select teste.entrar(:S1);
select teste.igual('Suprimentos: lê os modelos de e-mail', $q$select 1 from modelos_email where tipo = 'homologacao_aprovada'$q$, 1);
select teste.igual('Suprimentos: lista a homologação enviada', format($q$select 1 from jsonb_array_elements(lista_homologacoes()) x where x->>'empresa_id' = %L and x->>'situacao' = 'enviada'$q$, :'EH'), 1);
select teste.bloqueado('Homologação: homologar sem aprovar os documentos', format($q$select homologar_fornecedor(%L, '{}', null, 'Responsável')$q$, :'EH'));
select teste.bloqueado('SST: Suprimentos não valida o PGR', format($q$select analisar_documento_homologacao((select id from homologacao_documentos where empresa_id = %L and tipo_codigo = 'pgr' and status = 'em_analise'), true)$q$, :'EH'));
select teste.igual('Notificações: Suprimentos acompanha o SST com o administrativo', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'validar_sst' and x->>'empresa_id' = %L and x->>'comigo' = 'false'$q$, :'EH'), 2);
select teste.igual('Notificações: homologação enviada é com o Suprimentos', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'homologacao' and x->>'empresa_id' = %L and x->>'comigo' = 'true'$q$, :'EH'), 1);
select count(analisar_documento_homologacao(d.id, d.tipo_codigo <> 'crf_fgts', case when d.tipo_codigo = 'crf_fgts' then 'Certidão vencida' end))
  from homologacao_documentos d join homologacao_tipos t on t.codigo = d.tipo_codigo where d.empresa_id = :'EH' and d.status = 'em_analise' and not t.valida_admin;
select teste.sair();
select teste.entrar(:A);
select teste.igual('Notificações: SST é com o administrativo', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'validar_sst' and x->>'empresa_id' = %L and x->>'comigo' = 'true' and jsonb_array_length(x->'extra'->'arquivos') > 0$q$, :'EH'), 2);
select count(analisar_documento_homologacao(d.id, true)) from homologacao_documentos d join homologacao_tipos t on t.codigo = d.tipo_codigo
  where d.empresa_id = :'EH' and d.status = 'em_analise' and t.valida_admin;
select teste.igual('Notificações: validado sai da lista', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'validar_sst'$q$, 0);
select teste.sair();
select teste.entrar(:S1);
select devolver_homologacao(:'EH', null);
select teste.sair();
select teste.igual('Homologação: devolvida com e-mail de correção', format($q$select 1 from empresas e join envios_fila f on f.empresa_id = e.id where e.id = %L and e.homologacao = 'devolvida' and f.tipo = 'homologacao_correcoes' and f.corpo like '%%Certidão vencida%%'$q$, :'EH'), 1);
select teste.entrar(:FH);
select enviar_documento_homologacao(:'EH', 'crf_fgts', current_date, jsonb_build_array(jsonb_build_object('caminho', :'EH' || '/h/crf2/a.pdf')));
select enviar_homologacao(:'EH');
select teste.sair();
select teste.entrar(:S1);
select count(analisar_documento_homologacao(d.id, true)) from homologacao_documentos d where d.empresa_id = :'EH' and d.status = 'em_analise';
select teste.bloqueado('Homologação: sem responsável', format($q$select homologar_fornecedor(%L, '{}', null, '')$q$, :'EH'));
select homologar_fornecedor(:'EH', '{"habilitacao":"sim"}', 'Ok', 'Responsável Suprimentos');
select teste.igual('Histórico: a devolução do documento fica registrada', format($q$select 1 from jsonb_array_elements(historico_fornecedor(%L)) x where x->>'acao' = 'documento_homologacao_devolvido' and x->'detalhe'->>'motivo' = 'Certidão vencida' and x->>'quem' is not null$q$, :'EH'), 1);
select teste.igual('Histórico: as aprovações dos documentos ficam registradas', format($q$select 1 where (select count(*) from jsonb_array_elements(historico_fornecedor(%L)) x where x->>'acao' = 'documento_homologacao_aprovado') >= 2$q$, :'EH'), 1);
select teste.bloqueado('Liberação: Suprimentos não libera o portal', format($q$select liberar_portal_fornecedor(%L)$q$, :'EH'));
select teste.igual('Notificações: homologado sem contrato é com o Suprimentos', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'registrar_contrato' and x->>'empresa_id' = %L and x->>'comigo' = 'true'$q$, :'EH'), 1);
select teste.sair();
select teste.igual('Homologação: cartão CNPJ, PGR e PCMSO entram aprovados em Documentos da empresa', format($q$select 1 from documentos where empresa_id = %L and status = 'aprovado' and tipo_codigo in ('cartao_cnpj', 'pgr', 'pcmso') and dados->>'origem' = 'homologacao'$q$, :'EH'), 3);
select teste.igual('Homologação: os arquivos acompanham', format($q$select 1 from arquivos a join documentos d on d.id = a.documento_id where d.empresa_id = %L$q$, :'EH'), 3);
select teste.entrar(:A);
select teste.bloqueado('Liberação: sem contrato não libera', format($q$select liberar_portal_fornecedor(%L)$q$, :'EH'));
select teste.sair();

-- Contrato
select teste.entrar(:F1);
select teste.bloqueado('Contrato: fornecedor não registra', format($q$select registrar_contrato(%L, 'CT', 'BP', current_date, current_date + 30, '%s/contratos/1/c.pdf', 'c.pdf', array[%L]::uuid[])$q$, :E1, :E1, :O9));
select teste.sair();
select teste.entrar(:S1);
select teste.bloqueado('Contrato: sem arquivo', format($q$select registrar_contrato(%L, 'CT', 'BP', current_date, current_date + 30, null, 'c.pdf', array[%L]::uuid[])$q$, :'EH', :O9));
select registrar_contrato(:'EH', 'CT-900', 'BP-123', current_date, current_date + 365, :'EH' || '/contratos/1/c.pdf', 'contrato.pdf', array[:O9]::uuid[]) as "CT" \gset
select teste.sair();
select teste.igual('Contrato: obra e BP gravados', format($q$select 1 from empresas e join empresas_obras eo on eo.empresa_id = e.id where e.id = %L and e.codigo_bp = 'BP-123' and eo.obra_id = %L and eo.numero_contrato = 'CT-900'$q$, :'EH', :O9), 1);
select teste.entrar(:FH);
select teste.igual('Contrato: fornecedor ainda sem portal', format($q$select 1 from empresas_obras where empresa_id = %L$q$, :'EH'), 0);
select teste.sair();

-- Administrativo libera
select teste.entrar(:A);
select teste.igual('Notificações: liberar o portal é com o administrativo', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'liberar_portal' and x->>'empresa_id' = %L and x->>'comigo' = 'true' and x->>'obra' = 'OBRA NOVE'$q$, :'EH'), 1);
select liberar_portal_fornecedor(:'EH');
select teste.igual('Notificações: liberado sai da lista', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'empresa_id' = %L and x->>'tipo' in ('liberar_portal', 'registrar_contrato')$q$, :'EH'), 0);
select teste.sair();
select teste.entrar(:FH);
select teste.igual('Notificações: fornecedor não vê as liberações', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' <> 'ajuda'$q$, 0);
select teste.sair();
select teste.igual('Liberação: e-mail do portal liberado', format($q$select 1 from envios_fila where empresa_id = %L and tipo = 'portal_liberado' and corpo like '%%OBRA NOVE%%'$q$, :'EH'), 1);
select teste.entrar(:FH);
select teste.igual('Liberação: fornecedor passa a ver a empresa e a obra', format($q$select 1 from empresas_obras where empresa_id = %L$q$, :'EH'), 1);
select teste.sair();

-- A regularizar (fornecedores que já existiam) e pedido de obra
select teste.entrar(:S1);
select teste.igual('Regularizar: fornecedor antigo sem BP aparece', format($q$select 1 from jsonb_array_elements(fornecedores_a_regularizar()) x where x->>'empresa_id' = %L and (x->>'sem_bp')::boolean$q$, :E1), 1);
select teste.igual('Regularizar: homologado com contrato não aparece', format($q$select 1 from jsonb_array_elements(fornecedores_a_regularizar()) x where x->>'empresa_id' = %L$q$, :'EH'), 0);
select teste.sair();
select teste.entrar(:F1);
select pedir_obra(:E1, :O9, null, 'Vamos pintar a obra nove') as "PED" \gset
select teste.sair();
select teste.entrar(:S1);
select teste.bloqueado('Pedido de obra: aprovação só com contrato', format($q$select responder_pedido_obra(%L, true)$q$, :'PED'));
select registrar_contrato(:E1, 'CT-77', 'BP-77', current_date, current_date + 10, :E1 || '/contratos/2/c.pdf', 'c.pdf', array[:O9]::uuid[]) as "CT2" \gset
select teste.sair();
select teste.igual('Pedido de obra: aprovado ao registrar o contrato', format($q$select 1 from pedidos_obra where id = %L and situacao = 'aprovado'$q$, :'PED'), 1);
select teste.entrar(:S1);
select teste.igual('Regularizar: contrato vencendo em 30 dias aparece', format($q$select 1 from jsonb_array_elements(fornecedores_a_regularizar()) x where x->>'empresa_id' = %L and jsonb_array_length(x->'contratos_vencendo') = 1$q$, :E1), 1);
select encerrar_contrato(:'CT2', 'Contrato de teste');
select teste.sair();

-- Certidão vencida: aviso ao fornecedor, sem travar nada
update homologacao_documentos set vencimento = current_date - 1 where empresa_id = :'EH' and tipo_codigo = 'crf_fgts' and status = 'aprovado';
select avisar_certidoes_vencidas();
select teste.igual('Certidão vencida: e-mail ao fornecedor uma vez', format($q$select 1 from envios_fila where empresa_id = %L and tipo = 'certidao_vencida'$q$, :'EH'), 1);
select avisar_certidoes_vencidas();
select teste.igual('Certidão vencida: não repete o aviso', format($q$select 1 from envios_fila where empresa_id = %L and tipo = 'certidao_vencida'$q$, :'EH'), 1);
select teste.entrar(:F1);
select teste.bloqueado('Certidão vencida: só o envio automático chama', $q$select avisar_certidoes_vencidas()$q$);
select teste.sair();

-- Reprovação
select teste.entrar(:S1);
select cadastrar_fornecedor_homologacao('Reprovado Ltda', '55444333000122', 'rep@x.com', null, null) as "ER" \gset
select reprovar_homologacao(:'ER', 'Sem capacidade técnica');
select teste.sair();
select teste.igual('Reprovação: situação e e-mail', format($q$select 1 from empresas e join envios_fila f on f.empresa_id = e.id where e.id = %L and e.homologacao = 'reprovada' and f.tipo = 'homologacao_reprovada' and f.para = 'rep@x.com'$q$, :'ER'), 1);

-- Sem atuação na obra: pausa por obra, dispensa as medições escolhidas e volta só com contrato novo.
insert into medicoes (empresa_id, obra_id, competencia, prazo) values (:E1, :O1, '2025-06-01', '2025-07-25') returning id as "MD" \gset
insert into medicoes (empresa_id, obra_id, competencia, prazo) values (:E1, :O2, '2025-06-01', '2025-07-25') returning id as "MD2" \gset
select teste.entrar(:S1);
select teste.igual('Sem atuação: Suprimentos vê as medições em aberto', format($q$select 1 from jsonb_array_elements(medicoes_em_aberto_fornecedor(%L)) x where x->>'id' = %L$q$, :E1, :'MD'), 1);
select teste.bloqueado('Sem atuação: sem obra', format($q$select pausar_atuacao_obra(%L, '{}', current_date, null, 'Etapa concluída', '{}')$q$, :E1));
select teste.bloqueado('Sem atuação: sem motivo', format($q$select pausar_atuacao_obra(%L, array[%L]::uuid[], current_date, null, 'ab', '{}')$q$, :E1, :O1));
select teste.bloqueado('Sem atuação: obra em que não atua', format($q$select pausar_atuacao_obra(%L, array[%L]::uuid[], current_date, null, 'Etapa concluída', '{}')$q$, :E1, :O2));
select teste.bloqueado('Sem atuação: volta antes do início', format($q$select pausar_atuacao_obra(%L, array[%L]::uuid[], current_date, current_date - 1, 'Etapa concluída', '{}')$q$, :E1, :O1));
select teste.bloqueado('Sem atuação: medição de outra obra', format($q$select pausar_atuacao_obra(%L, array[%L]::uuid[], current_date - 40, null, 'Etapa concluída', array[%L]::uuid[])$q$, :E1, :O1, :'MD2'));
select teste.igual('Sem atuação: pausa e dispensa a medição', format($q$select 1 where pausar_atuacao_obra(%L, array[%L]::uuid[], current_date - 40, current_date - 1, 'Etapa concluída', array[%L]::uuid[]) = 1$q$, :E1, :O1, :'MD'), 1);
select teste.bloqueado('Sem atuação: não pausa de novo', format($q$select pausar_atuacao_obra(%L, array[%L]::uuid[], current_date, null, 'Etapa concluída', '{}')$q$, :E1, :O1));
select teste.igual('Sem atuação: ficha mostra a pausa', format($q$select 1 from jsonb_array_elements(detalhe_homologacao(%L)->'obras_ativas') x where x->>'id' = %L and x->'pausa'->>'motivo' = 'Etapa concluída'$q$, :E1, :O1), 1);
select teste.igual('Sem atuação: previsão de volta nas notificações', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'volta_prevista' and x->>'empresa_id' = %L$q$, :E1), 1);
select teste.igual('Sem atuação: painel da obra mostra a data', format($q$select 1 where exists (select 1 from jsonb_array_elements(painel_obra(%L)->'colaboradores') x where x->>'empresa_id' = %L and x->>'sem_atuacao_desde' is not null)$q$, :O1, :E1), 1);
select pausas_obra.id as "PZ" from pausas_obra where empresa_id = :E1 and obra_id = :O1 and reativada_em is null \gset
select teste.sair();
select teste.entrar(:A);
select teste.igual('Em pausa: colaborador da obra sem atuação aparece em pausa', format($q$select 1 where exists (select 1 from v_alocacoes_resumo where empresa_id = %L and obra_id = %L and status <> 'encerrado' and em_pausa like 'Sem atuação na obra desde %%')$q$, :E1, :O1), 1);
select teste.permitido('Em pausa: administrativo lê os documentos em pausa', $q$select documentos_em_pausa()$q$);
select teste.sair();
select teste.entrar(:F1);
select teste.igual('Em pausa: fornecedor não lista documentos em pausa', $q$select 1 where cardinality(documentos_em_pausa()) = 0$q$, 1);
select teste.sair();
select teste.entrar(:T1);
select teste.igual('Em pausa: TST vê a pausa no colaborador', format($q$select 1 where exists (select 1 from v_alocacoes_resumo where empresa_id = %L and obra_id = %L and em_pausa is not null)$q$, :E1, :O1), 1);
select teste.sair();
select teste.igual('Sem atuação: medição dispensada com o motivo', format($q$select 1 from medicoes where id = %L and status = 'aprovada' and motivo_dispensa = 'Sem atuação na obra'$q$, :'MD'), 1);
select teste.entrar(:F1);
select teste.igual('Sem atuação: fornecedor vê a própria pausa', format($q$select 1 from pausas_obra where empresa_id = %L$q$, :E1), 1);
select teste.igual('Sem atuação: fornecedor não lista medições pela gestão', format($q$select jsonb_array_elements(medicoes_em_aberto_fornecedor(%L))$q$, :E1), 0);
select teste.bloqueado('Sem atuação: fornecedor não pausa', format($q$select pausar_atuacao_obra(%L, array[%L]::uuid[], current_date, null, 'Etapa concluída', '{}')$q$, :E1, :O1));
select teste.bloqueado('Sem atuação: fornecedor não reativa', format($q$select reativar_atuacao_obra(%L, null)$q$, :'PZ'));
select teste.bloqueado('Sem atuação: fornecedor não grava direto', format($q$update pausas_obra set reativada_em = now() where id = %L$q$, :'PZ'));
select teste.sair();
select teste.entrar(:T1);
select teste.igual('Sem atuação: TST não lê a tabela', $q$select 1 from pausas_obra$q$, 0);
select teste.bloqueado('Sem atuação: TST não reativa', format($q$select reativar_atuacao_obra(%L, null)$q$, :'PZ'));
select teste.sair();
select teste.entrar(:S1);
select teste.bloqueado('Sem atuação: volta sem contrato', format($q$select reativar_atuacao_obra(%L, null)$q$, :'PZ'));
select teste.bloqueado('Sem atuação: contrato de outra obra', format($q$select reativar_atuacao_obra(%L, %L)$q$, :'PZ', :'CT2'));
select registrar_contrato(:E1, 'CT-81', 'BP-77', current_date - 60, current_date + 200, :E1 || '/contratos/3/c.pdf', 'c.pdf', array[:O1]::uuid[]) as "CT3" \gset
select teste.bloqueado('Sem atuação: contrato anterior à pausa', format($q$select reativar_atuacao_obra(%L, %L)$q$, :'PZ', :'CT3'));
select registrar_contrato(:E1, 'CT-82', 'BP-77', current_date, current_date + 200, :E1 || '/contratos/4/c.pdf', 'c.pdf', array[:O1]::uuid[]) as "CT4" \gset
select reativar_atuacao_obra(:'PZ', :'CT4');
select teste.igual('Sem atuação: ficha sem pausa depois da volta', format($q$select 1 from jsonb_array_elements(detalhe_homologacao(%L)->'obras_ativas') x where x->>'id' = %L and x->'pausa' = 'null'::jsonb$q$, :E1, :O1), 1);
select teste.igual('Sem atuação: aviso de volta sai das notificações', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'volta_prevista' and x->>'empresa_id' = %L$q$, :E1), 0);
select teste.igual('Sem atuação: histórico da ficha', format($q$select 1 from jsonb_array_elements(historico_fornecedor(%L)) x where x->>'acao' in ('atuacao_pausada', 'atuacao_reativada')$q$, :E1), 2);
select teste.sair();
delete from pausas_obra where empresa_id = :E1;
delete from eventos where registro_id in (:'MD', :'MD2');
delete from medicoes where id in (:'MD', :'MD2');
update empresas_obras set numero_contrato = 'CT-1' where empresa_id = :E1 and obra_id = :O1;

-- Limpeza
delete from pedidos_obra where obra_id = :O9;
delete from arquivos where documento_id in (select id from documentos where empresa_id = :'EH');
update homologacao_documentos set documento_portal = null where empresa_id = :'EH';
delete from documentos where empresa_id = :'EH';
delete from contratos_fornecedor where empresa_id in (:E1, :'EH');
delete from empresas_obras where obra_id = :O9;
delete from envios_fila where empresa_id in (:'EH', :'ER');
delete from usuarios_empresas where usuario_id = :FH;
delete from empresas where id in (:'EH', :'ER');
update empresas set codigo_bp = null where id = :E1;
-- Acessos dos fornecedores: o Suprimentos vê a lista (só fornecedores); os outros perfis não.
select teste.entrar(:S1);
select teste.permitido('Suprimentos: lista os acessos dos fornecedores', $q$select acessos_fornecedores()$q$);
select teste.igual('Suprimentos: a lista só traz fornecedores', $q$select 1 from jsonb_array_elements(acessos_fornecedores()) x where x->>'perfil' <> 'fornecedor'$q$, 0);
select teste.contar(), case when (select count(*) from jsonb_array_elements(acessos_fornecedores())) = 0 then teste.falha('Suprimentos: lista os acessos dos fornecedores', 'lista vazia') end;
select teste.entrar(:F1);
select teste.bloqueado('Fornecedor não lista os acessos', $q$select acessos_fornecedores()$q$);
select teste.entrar(:T1);
select teste.bloqueado('TST não lista os acessos', $q$select acessos_fornecedores()$q$);
select teste.sair();

delete from mensagens where autor_id in (:S1, :FH);
update homologacoes set convidada_por = null, decidida_por = null where convidada_por = :S1 or decidida_por = :S1;
delete from usuarios where id in (:S1, :FH);
delete from auth.users where id in (:S1, :FH);

-- ============================================================================================
-- Dispensa da medição pelo administrativo
select (date_trunc('month', current_date) - interval '1 month')::date as "MES_ANT" \gset
select teste.entrar(:F1);
select teste.bloqueado('Dispensa: fornecedor não dispensa a própria medição', format($q$select dispensar_medicao(%L, %L, %L, 'Sem atuação no mês')$q$, :E1, :O1, :'MES_ANT'));
select teste.sair();
select teste.entrar(:A);
select teste.bloqueado('Dispensa: exige motivo', format($q$select dispensar_medicao(%L, %L, %L, 'ok')$q$, :E1, :O1, :'MES_ANT'));
select teste.bloqueado('Dispensa: obra fora da empresa', format($q$select dispensar_medicao(%L, %L, %L, 'Sem atuação no mês')$q$, :E1, :O2, :'MES_ANT'));
select teste.bloqueado('Dispensa: mês futuro', format($q$select dispensar_medicao(%L, %L, %L, 'Sem atuação no mês')$q$, :E1, :O1, (current_date + interval '2 months')::date));
select dispensar_medicao(:E1, :O1, :'MES_ANT', 'Sem atuação na obra em outubro') as "MD" \gset
select teste.bloqueado('Dispensa: não dispensa duas vezes', format($q$select dispensar_medicao(%L, %L, %L, 'Sem atuação no mês')$q$, :E1, :O1, :'MES_ANT'));
select teste.sair();
select teste.igual('Dispensa: medição criada aprovada, sem documentos e sem retenção', format($q$select 1 from v_medicoes v join medicoes m on m.id = v.id where v.id = %L and v.status = 'aprovada' and not v.retida and v.motivo_dispensa like 'Sem atuação%%' and m.criada_pela_dispensa and not exists (select 1 from medicoes_itens i where i.medicao_id = v.id)$q$, :'MD'), 1);
select teste.entrar(:F1);
select teste.igual('Dispensa: fornecedor vê a dispensa e o motivo', format($q$select 1 from v_medicoes where id = %L and dispensada_em is not null and motivo_dispensa is not null$q$, :'MD'), 1);
select teste.bloqueado('Dispensa: fornecedor não mexe na medição dispensada', format($q$select definir_colaborador_medicao(%L, %L, 'trabalhou')$q$, :'MD', :C1));
select teste.igual('Dispensa: abrir o mês devolve a dispensada', format($q$select 1 from abrir_medicao(%L, %L, %L) x where x.id = %L$q$, :E1, :O1, :'MES_ANT', :'MD'), 1);
select teste.sair();
select teste.entrar(:A);
select desfazer_dispensa_medicao(:'MD') as "R1" \gset
select teste.igual('Dispensa: desfazer apaga a criada pela dispensa', format($q$select 1 where %L = 'apagada'$q$, :'R1'), 1);
select dispensar_medicao(:E1, :O1, current_date, 'Obra parada no mês, sem equipe');
select teste.sair();
select teste.igual('Dispensa: medição já aberta fica aprovada', format($q$select 1 from medicoes where id = %L and status = 'aprovada' and status_antes_dispensa = 'aberta'$q$, teste.id('M1')), 1);
select teste.entrar(:A);
select desfazer_dispensa_medicao(teste.id('M1')) as "R2" \gset
select teste.igual('Dispensa: desfazer reabre como estava', format($q$select 1 where %L = 'reaberta'$q$, :'R2'), 1);
select teste.bloqueado('Dispensa: desfazer só em dispensada', format($q$select desfazer_dispensa_medicao(%L)$q$, teste.id('M1')));
select teste.sair();
select teste.igual('Dispensa: medição volta aberta, sem resto da dispensa, com registro', format($q$select 1 from medicoes m where m.id = %L and m.status = 'aberta' and m.dispensada_em is null and m.motivo_dispensa is null and (select count(*) from eventos e where e.acao in ('medicao_dispensada', 'dispensa_medicao_desfeita')) = 4 and not exists (select 1 from medicoes where id = %L)$q$, teste.id('M1'), :'MD'), 1);

-- 4. Admin desativado perde tudo
-- ============================================================================================
select teste.entrar(:X);
select teste.so_admin('Admin desativado');
select teste.isolamento('Admin desativado', teste.alvos(1, true));
select teste.isolamento('Admin desativado', teste.alvos(2, true));
do $$
declare t text := 'Admin desativado';
begin
  perform teste.bloqueado(t, $q$select aprovar_documento('60000000-0000-0000-0000-000000000003', null)$q$);
  perform teste.bloqueado(t, $q$select acessos_ultimo_login()$q$);
  perform teste.bloqueado(t, $q$select enviar_mensagem('oi', null)$q$);
end $$;

-- ============================================================================================
-- Segurança da obra: checklists do TST e alojamentos do fornecedor
-- ============================================================================================
select teste.entrar(:F1);
select teste.igual('Segurança (controle): fornecedor vê o alojamento dele', 'select 1 from seg_alojamentos', 1);
select teste.igual('Segurança: fornecedor não lê a vistoria (só o resumo)', 'select 1 from seg_vistorias', 0);
select teste.igual('Segurança (controle): resumo do fornecedor traz o alojamento dele', $q$select 1 from jsonb_array_elements(seg_resumo_fornecedor(current_date - 90)->'alojamentos') a where a->>'nome' = 'CASA UM' and (a->>'pct')::numeric = 50$q$, 1);
select teste.igual('Segurança: resumo do fornecedor sem alojamento de outro', $q$select 1 from jsonb_array_elements(seg_resumo_fornecedor(current_date - 90)->'alojamentos') a where a->>'nome' <> 'CASA UM'$q$, 0);
select teste.igual('Segurança (controle): resumo do fornecedor traz o item a regularizar', $q$select 1 from jsonb_array_elements(seg_resumo_fornecedor(current_date - 90)->'acoes') a where a->>'descricao' is not null$q$, 1);
select teste.igual('Segurança (controle): resumo do fornecedor traz o item com mais "Não"', $q$select 1 from jsonb_array_elements(seg_resumo_fornecedor(current_date - 90)->'periodo'->'mais_nao') a where a->>'texto' = 'Chuveiro aterrado?'$q$, 1);
select teste.igual('Segurança: resumo do fornecedor sem lista de moradores e fotos', $q$select 1 where seg_resumo_fornecedor(current_date - 90)::text ~ '(funcionarios|envolvidos|vistoria/)'$q$, 0);
select teste.bloqueado('Segurança: fornecedor', $q$select seg_resumo_obra('10000000-0000-0000-0000-000000000001', current_date - 90)$q$);
select teste.igual('Segurança (controle): fornecedor vê a não conformidade dele', 'select 1 from seg_nao_conformidades', 1);
select teste.igual('Segurança: fornecedor não vê máquinas', 'select 1 from seg_maquinas', 0);
select teste.igual('Segurança: fornecedor não vê locadoras', 'select 1 from seg_locadoras', 0);
select teste.bloqueado('Segurança: fornecedor', $q$insert into seg_locadoras (nome) values ('INTRUSA')$q$);
select teste.igual('Segurança: fornecedor não vê termos', 'select 1 from seg_termos_alojamento', 0);
select teste.igual('Segurança: fornecedor não vê revisões de formulário', 'select 1 from seg_modelos_revisoes', 0);
select teste.bloqueado('Segurança: fornecedor', $q$select salvar_modelo_seg('alojamento', 'alojamento', 'Alojamento', '["X?"]', true, 'teste de invasão')$q$);
select teste.bloqueado('Segurança: fornecedor', $q$insert into seg_termos_alojamento (alojamento_id, colaborador_id, nome, representante_nome, assinatura, representante_assinatura) values ('a1000000-0000-0000-0000-000000000001', null, 'Fulano de Tal', 'Responsavel', 'termo/a1000000-0000-0000-0000-000000000001/a.png', 'termo/a1000000-0000-0000-0000-000000000001/b.png')$q$);
select teste.bloqueado('Segurança: fornecedor', $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'termo/a1000000-0000-0000-0000-000000000001/x.png')$q$);
select teste.igual('Segurança: fornecedor não vê a foto da vistoria', $q$select 1 from storage.objects where bucket_id = 'seguranca'$q$, 0);
do $$
declare t text := 'Segurança: fornecedor';
begin
  perform teste.bloqueado(t, $q$insert into seg_alojamentos (obra_id, nome, empresa_id) values ('10000000-0000-0000-0000-000000000001', 'INTRUSO', '20000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$insert into seg_vistorias (modelo_codigo, obra_id, alojamento_id, data_vistoria, itens) values ('alojamento', '10000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', current_date, '[]')$q$);
  if teste.linhas($q$update seg_vistorias set pontuacao = 1, classificacao = 'Ótimo'$q$) > 0 then perform teste.falha(t, 'altera a nota da vistoria'); end if;
  if teste.linhas($q$update seg_nao_conformidades set situacao = 'regularizada'$q$) > 0 then perform teste.falha(t, 'marca a não conformidade como regularizada'); end if;
  perform teste.bloqueado(t, $q$select concluir_vistoria_seg('a3000000-0000-0000-0000-000000000003')$q$);
  perform teste.bloqueado(t, $q$select notificar_nao_conformidades('a3000000-0000-0000-0000-000000000001', null)$q$);
  perform teste.bloqueado(t, $q$select avaliar_nao_conformidade('$q$ || teste.id('NC1') || $q$', true, null)$q$);
  perform teste.bloqueado(t, $q$select fechar_ficha_maquina('a4000000-0000-0000-0000-000000000001', '{"operador_nome":"Fulano","tst_nome":"Ciclano"}')$q$);
  perform teste.bloqueado(t, $q$select colaboradores_ativos_empresa('20000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$select seg_fornecedores_obra('10000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$select abrir_ficha_maquina('a2000000-0000-0000-0000-000000000001', current_date)$q$);
  perform teste.bloqueado(t, $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000001', 1, '{"statuses":["ok","ok"],"operador":"Fulano"}')$q$);
  perform teste.bloqueado(t, $q$select reabrir_vistoria_seg('a3000000-0000-0000-0000-000000000001', 'corrigir item')$q$);
  perform teste.bloqueado(t, $q$select responder_nao_conformidade('$q$ || teste.id('NC2') || $q$', 'Regularizado conforme pedido', '[]')$q$);
  perform teste.bloqueado(t, $q$select responder_nao_conformidade('$q$ || teste.id('NC1') || $q$', 'Regularizado conforme pedido', '["vistoria/a3000000-0000-0000-0000-000000000002/0/foto.jpg"]')$q$);
  perform teste.bloqueado(t, $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'vistoria/a3000000-0000-0000-0000-000000000003/0/x.jpg')$q$);
  perform teste.bloqueado(t, $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'nc/$q$ || teste.id('NC2') || $q$/x.jpg')$q$);
  perform teste.permitido('Segurança: fornecedor (controle)', $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'nc/$q$ || teste.id('NC1') || $q$/x.jpg')$q$);
end $$;
-- Resposta de verdade (sem desfazer), para o TST avaliar em seguida.
select responder_nao_conformidade(teste.id('NC1'), 'Chuveiro aterrado pelo eletricista', jsonb_build_array('nc/' || teste.id('NC1') || '/x.jpg'));
select teste.bloqueado('Segurança: responder de novo', $q$select responder_nao_conformidade('$q$ || teste.id('NC1') || $q$', 'Outra resposta qualquer', '[]')$q$);

select teste.igual('Ações da segurança: fornecedor não vê o histórico', $q$select jsonb_array_elements(acoes_seguranca(null))$q$, 0);
select teste.igual('Ações da segurança: fornecedor não recebe para avaliar', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'nc_avaliar'$q$, 0);
select teste.entrar(:T1);
select teste.igual('Segurança (controle): TST vê a obra dele', 'select 1 from seg_vistorias', 2);
select teste.igual('Ações da segurança: TST recebe a resposta para avaliar', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'nc_avaliar' and x->>'ref' = %L and x->'extra'->>'resposta' = 'Chuveiro aterrado pelo eletricista'$q$, teste.id('NC1')), 1);
select teste.igual('Ações da segurança: TST não recebe de outra obra', format($q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x->>'tipo' = 'nc_avaliar' and x->>'ref' = %L$q$, teste.id('NC2')), 0);
select teste.igual('Ações da segurança: TST vê o histórico da obra dele', format($q$select 1 from jsonb_array_elements(acoes_seguranca(null)) x where x->>'id' = %L and x->>'situacao' = 'respondida'$q$, teste.id('NC1')), 1);
select teste.igual('Ações da segurança: TST não vê ações de outra obra', format($q$select 1 from jsonb_array_elements(acoes_seguranca(null)) x where x->>'id' = %L$q$, teste.id('NC2')), 0);
do $$
declare t text := 'Segurança: TST fora da obra';
begin
  perform teste.bloqueado(t, $q$insert into seg_alojamentos (obra_id, nome) values ('10000000-0000-0000-0000-000000000002', 'INTRUSO')$q$);
  perform teste.bloqueado(t, $q$insert into seg_maquinas (obra_id, modelo_codigo, identificacao) values ('10000000-0000-0000-0000-000000000002', 'maquina:trator', 'X')$q$);
  perform teste.bloqueado(t, $q$insert into seg_vistorias (modelo_codigo, obra_id, alojamento_id, data_vistoria, itens) values ('alojamento', '10000000-0000-0000-0000-000000000002', 'a1000000-0000-0000-0000-000000000002', current_date, '[]')$q$);
  perform teste.bloqueado(t, $q$insert into seg_vistorias (modelo_codigo, obra_id, alojamento_id, data_vistoria, itens) values ('alojamento', '10000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000002', current_date, '[]')$q$);
  perform teste.bloqueado(t, $q$select avaliar_nao_conformidade('$q$ || teste.id('NC2') || $q$', true, null)$q$);
  perform teste.bloqueado(t, $q$select fechar_ficha_maquina('a4000000-0000-0000-0000-000000000002', '{"operador_nome":"Fulano","tst_nome":"Ciclano"}')$q$);
  perform teste.bloqueado(t, $q$select colaboradores_ativos_empresa('20000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$select seg_fornecedores_obra('10000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$select abrir_ficha_maquina('a2000000-0000-0000-0000-000000000002', current_date)$q$);
  perform teste.bloqueado(t, $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000002', 1, '{"statuses":["ok","ok"],"operador":"Fulano"}')$q$);
  perform teste.bloqueado(t, $q$select reabrir_vistoria_seg('a3000000-0000-0000-0000-000000000002', 'corrigir item')$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$select abrir_ficha_maquina('a2000000-0000-0000-0000-000000000001', current_date)$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000001', 1, '{"statuses":["ok","nc"],"operador":"Fulano","fotos":["ficha/a4000000-0000-0000-0000-000000000001/01/a.jpg"]}')$q$);
  perform teste.bloqueado('Segurança: dia da ficha sem todas as respostas', $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000001', 1, '{"statuses":["ok",null],"operador":"Fulano"}')$q$);
  perform teste.bloqueado('Segurança: foto de outra ficha', $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000001', 1, '{"statuses":["ok","ok"],"operador":"Fulano","fotos":["ficha/a4000000-0000-0000-0000-000000000002/01/a.jpg"]}')$q$);
  perform teste.bloqueado('Segurança: dia que ainda não chegou', $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000001', extract(day from current_date)::int + 1, '{"statuses":["ok","ok"],"operador":"Fulano"}')$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$select reabrir_vistoria_seg('a3000000-0000-0000-0000-000000000001', 'corrigir a recomendação')$q$);
  perform teste.igual('Segurança (controle): TST vê os fornecedores da obra dele', $q$select 1 from seg_fornecedores_obra('10000000-0000-0000-0000-000000000001') where id = '20000000-0000-0000-0000-000000000001'$q$, 1);
  perform teste.igual('Segurança: fornecedor de outra obra fora da lista', $q$select 1 from seg_fornecedores_obra('10000000-0000-0000-0000-000000000001') where id = '20000000-0000-0000-0000-000000000002'$q$, 0);
  perform teste.bloqueado(t, $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'vistoria/a3000000-0000-0000-0000-000000000002/0/x.jpg')$q$);
  if teste.linhas($q$update seg_vistorias set itens = '[]' where id = 'a3000000-0000-0000-0000-000000000001'$q$) > 0 then perform teste.falha('Segurança: vistoria concluída travada', 'TST altera vistoria concluída'); end if;
  perform teste.bloqueado('Segurança: concluir com item sem resposta', $q$select concluir_vistoria_seg('a3000000-0000-0000-0000-000000000003')$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$select avaliar_nao_conformidade('$q$ || teste.id('NC1') || $q$', false, 'Falta a foto do aterramento')$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$select colaboradores_ativos_empresa('20000000-0000-0000-0000-000000000001')$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$select fechar_ficha_maquina('a4000000-0000-0000-0000-000000000001', '{"operador_nome":"Fulano","tst_nome":"Ciclano"}')$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'vistoria/a3000000-0000-0000-0000-000000000003/0/x.jpg')$q$);
  -- Vínculo de máquina e alojamento: só fornecedor ativo na obra.
  perform teste.bloqueado('Segurança: vincular fornecedor de outra obra', $q$update seg_maquinas set empresa_id = '20000000-0000-0000-0000-000000000002' where id = 'a2000000-0000-0000-0000-000000000001'$q$);
  perform teste.bloqueado('Segurança: vincular fornecedor de outra obra', $q$update seg_alojamentos set empresa_id = '20000000-0000-0000-0000-000000000002' where id = 'a1000000-0000-0000-0000-000000000001'$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$insert into seg_locadoras (nome) values ('LOCADORA NOVA')$q$);
  perform teste.bloqueado('Segurança: TST não revisa formulário', $q$select salvar_modelo_seg('alojamento', 'alojamento', 'Alojamento', '["X?"]', true, 'teste de invasão')$q$);
  if teste.linhas($q$update seg_modelos set itens = '["X"]'$q$) > 0 then perform teste.falha('Segurança: formulário só muda pela revisão', 'TST altera seg_modelos direto'); end if;
  if teste.qtd('select 1 from seg_modelos_revisoes') = 0 then perform teste.falha('Segurança (controle): TST vê o histórico dos formulários', 'nenhuma revisão visível'); end if;
  perform teste.permitido('Segurança: TST (controle)', $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'termo/a1000000-0000-0000-0000-000000000001/x.png')$q$);
  perform teste.bloqueado('Segurança: termo de alojamento de outra obra', $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'termo/a1000000-0000-0000-0000-000000000002/x.png')$q$);
  perform teste.permitido('Segurança: TST (controle)', $q$insert into seg_termos_alojamento (alojamento_id, colaborador_id, nome, representante_nome, assinatura, representante_assinatura) values ('a1000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'Fulano de Tal', 'Responsavel', 'termo/a1000000-0000-0000-0000-000000000001/a.png', 'termo/a1000000-0000-0000-0000-000000000001/b.png')$q$);
  perform teste.bloqueado('Segurança: termo com assinatura de outro alojamento', $q$insert into seg_termos_alojamento (alojamento_id, colaborador_id, nome, representante_nome, assinatura, representante_assinatura) values ('a1000000-0000-0000-0000-000000000001', null, 'Fulano de Tal', 'Responsavel', 'termo/a1000000-0000-0000-0000-000000000002/a.png', 'termo/a1000000-0000-0000-0000-000000000002/b.png')$q$);
  perform teste.bloqueado('Segurança: termo com colaborador de outro fornecedor', $q$insert into seg_termos_alojamento (alojamento_id, colaborador_id, nome, representante_nome, assinatura, representante_assinatura) values ('a1000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000002', 'Fulano de Tal', 'Responsavel', 'termo/a1000000-0000-0000-0000-000000000001/a.png', 'termo/a1000000-0000-0000-0000-000000000001/b.png')$q$);
  perform teste.bloqueado('Segurança: termo sem assinatura', $q$insert into seg_termos_alojamento (alojamento_id, nome, representante_nome) values ('a1000000-0000-0000-0000-000000000001', 'Fulano de Tal', 'Responsavel')$q$);
  perform teste.igual('Segurança (controle): TST vê as locadoras', 'select 1 from seg_locadoras', 1);
  perform teste.igual('Segurança (controle): resumo da obra para o TST', $q$select 1 where seg_resumo_obra('10000000-0000-0000-0000-000000000001', current_date - 90) ? 'acoes'$q$, 1);
  perform teste.bloqueado('Segurança: TST resumo de outra obra', $q$select seg_resumo_obra('10000000-0000-0000-0000-000000000002', current_date - 90)$q$);
end $$;
-- Vínculo de verdade: escolher a locadora tira a pendência da importação.
select teste.entrar(:T1);
update seg_maquinas set locadora_id = 'a5000000-0000-0000-0000-000000000001' where id = 'a2000000-0000-0000-0000-000000000001';
select teste.igual('Segurança: vínculo tira a pendência', $q$select 1 from seg_maquinas where empresa_a_vincular is not null$q$, 0);
select teste.igual('Segurança (controle): locadora gravada', $q$select 1 from seg_maquinas where locadora_id is not null$q$, 1);

select teste.entrar(:G1);
do $$
declare t text := 'Segurança: engenharia só vê o resumo';
begin
  perform teste.igual('Segurança: engenharia não lê as vistorias', 'select 1 from seg_vistorias', 0);
  perform teste.igual('Segurança: engenharia não lê alojamentos', 'select 1 from seg_alojamentos', 0);
  perform teste.igual('Segurança: engenharia não lê máquinas', 'select 1 from seg_maquinas', 0);
  perform teste.igual('Segurança: engenharia não lê fichas', 'select 1 from seg_fichas_maquina', 0);
  perform teste.igual('Segurança: engenharia não lê não conformidades', 'select 1 from seg_nao_conformidades', 0);
  perform teste.igual('Segurança: engenharia não lê termos', 'select 1 from seg_termos_alojamento', 0);
  perform teste.igual('Segurança: engenharia não lê revisões de formulário', 'select 1 from seg_modelos_revisoes', 0);
  perform teste.igual('Segurança: engenharia não vê fotos', $q$select 1 from storage.objects where bucket_id = 'seguranca'$q$, 0);
  perform teste.igual('Segurança (controle): resumo da obra para a engenharia', $q$select 1 where (seg_resumo_obra('10000000-0000-0000-0000-000000000001', current_date - 90)->'alojamento'->>'conformidade')::numeric = 50$q$, 1);
  perform teste.igual('Segurança (controle): resumo da obra traz a ação aberta', $q$select 1 from jsonb_array_elements(seg_resumo_obra('10000000-0000-0000-0000-000000000001', current_date - 90)->'acoes')$q$, 1);
  perform teste.igual('Segurança: resumo da obra sem moradores e fotos', $q$select 1 where seg_resumo_obra('10000000-0000-0000-0000-000000000001', current_date - 90)::text ~ '(funcionarios|envolvidos|vistoria/|nc/)'$q$, 0);
  perform teste.bloqueado(t, $q$select seg_resumo_obra('10000000-0000-0000-0000-000000000002', current_date - 90)$q$);
  perform teste.bloqueado(t, $q$select seg_resumo_fornecedor(current_date - 90)$q$);
  perform teste.bloqueado(t, $q$insert into seg_alojamentos (obra_id, nome) values ('10000000-0000-0000-0000-000000000001', 'NOVO')$q$);
  perform teste.bloqueado(t, $q$insert into seg_locadoras (nome) values ('NOVA')$q$);
  perform teste.igual('Segurança: engenharia não lê locadoras', 'select 1 from seg_locadoras', 0);
  perform teste.bloqueado(t, $q$select seg_fornecedores_obra('10000000-0000-0000-0000-000000000001')$q$);
  perform teste.bloqueado(t, $q$select seg_fornecedores_obra('10000000-0000-0000-0000-000000000002')$q$);
  perform teste.bloqueado(t, $q$select abrir_ficha_maquina('a2000000-0000-0000-0000-000000000001', current_date)$q$);
  perform teste.bloqueado(t, $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000001', 1, '{"statuses":["ok","ok"],"operador":"Fulano"}')$q$);
  perform teste.bloqueado(t, $q$select reabrir_vistoria_seg('a3000000-0000-0000-0000-000000000001', 'corrigir item')$q$);
  if teste.linhas($q$update seg_maquinas set locadora_id = null$q$) > 0 then perform teste.falha(t, 'altera máquina'); end if;
  perform teste.bloqueado(t, $q$select concluir_vistoria_seg('a3000000-0000-0000-0000-000000000003')$q$);
  if teste.linhas($q$update seg_vistorias set horario = '8h'$q$) > 0 then perform teste.falha(t, 'altera vistoria'); end if;
end $$;
select teste.sair();

-- ============================================================================================
-- 5. Admin (controle): vê tudo e usa as funções do administrativo
-- ============================================================================================
select teste.entrar(:A);
select teste.igual('Admin (controle)', 'select 1 from colaboradores', 2);
select teste.igual('Admin (controle)', 'select 1 from v_documentos_atuais where id in (''60000000-0000-0000-0000-000000000001'', ''60000000-0000-0000-0000-000000000002'')', 2);
select teste.igual('Admin (controle)', $q$select 1 from storage.objects where bucket_id = 'documentos'$q$, 2);
select teste.permitido('Admin (controle)', $q$select acessos_ultimo_login()$q$);
select teste.permitido('Admin (controle)', $q$select salvar_modelo_seg('alojamento', null, 'Alojamento (NR-18)', '["Pergunta nova?", "Outra pergunta?"]', true, 'Revisão de teste')$q$);
select teste.permitido('Admin (controle)', $q$select salvar_modelo_seg(null, 'canteiro', 'Canteiro de obras', '["Área sinalizada?"]', true, 'Formulário novo')$q$);
select teste.bloqueado('Segurança: revisão sem mudança', $q$select salvar_modelo_seg(codigo, grupo, nome, itens, ativo, 'Sem mudança nenhuma') from seg_modelos where codigo = 'alojamento'$q$);
select teste.bloqueado('Segurança: perguntas repetidas', $q$select salvar_modelo_seg('alojamento', null, 'Alojamento', '["A?", "a?"]', true, 'Revisão repetida')$q$);
select teste.bloqueado('Segurança: revisão sem motivo', $q$select salvar_modelo_seg('alojamento', null, 'Alojamento', '["A?"]', true, '')$q$);
select teste.permitido('Admin (controle)', $q$select resolver_conversa('$q$ || teste.id('CV1') || $q$', true)$q$);

-- Encerramento de obra (admin): em encerramento a obra não recebe ninguém novo; encerrada, sai da gestão.
select teste.permitido('Admin (controle)', $q$select conferir_encerramento_obra('10000000-0000-0000-0000-000000000001')$q$);
select mudar_situacao_obra('10000000-0000-0000-0000-000000000001', 'iniciar', null, 'teste');
select teste.bloqueado('Obra em encerramento', $q$insert into alocacoes (colaborador_id, obra_id) values ('40000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001')$q$);
select teste.bloqueado('Obra em encerramento', $q$insert into empresas_obras (empresa_id, obra_id) values ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001')$q$);
select teste.bloqueado('Obra em encerramento', $q$select criar_integracao('10000000-0000-0000-0000-000000000001', current_date, '8h', 'x', 'x', array['50000000-0000-0000-0000-000000000001']::uuid[])$q$);
select teste.bloqueado('Obra encerrada sem confirmar pendências', $q$select mudar_situacao_obra('10000000-0000-0000-0000-000000000001', 'concluir', current_date, 'teste de encerramento', false)$q$);
select mudar_situacao_obra('10000000-0000-0000-0000-000000000001', 'concluir', current_date, 'teste de encerramento', true);
select teste.sair();
select teste.igual('Obra encerrada: alocações abertas', $q$select 1 from alocacoes where obra_id = '10000000-0000-0000-0000-000000000001' and status <> 'encerrado'$q$, 0);
select teste.igual('Obra encerrada: empresas ativas', $q$select 1 from empresas_obras where obra_id = '10000000-0000-0000-0000-000000000001' and ativo$q$, 0);
select teste.entrar(:F1);
select teste.igual('Obra encerrada some do fornecedor', $q$select 1 from painel_obras() where id = '10000000-0000-0000-0000-000000000001'$q$, 0);
select teste.bloqueado('Obra encerrada', $q$select pedir_obra('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', null, null)$q$);
select teste.entrar(:T1);
select teste.igual('Obra encerrada some do TST', $q$select 1 from painel_obras()$q$, 0);
select teste.sair();

-- ============================================================================================
-- Avaliação mensal de fornecedores: Suprimentos dono do formulário, engenharia e TST nas suas obras, fornecedor vê o seu.
-- ============================================================================================
\set FA '''c0000000-0000-0000-0000-0000000000a1'''
\set SA '''d0000000-0000-0000-0000-0000000000a1'''
\set OA '''10000000-0000-0000-0000-0000000000a1'''
\set EA '''20000000-0000-0000-0000-0000000000a1'''
\set EB '''20000000-0000-0000-0000-0000000000a2'''
select teste.sair();
insert into auth.users (id, email, last_sign_in_at) values (:FA, 'forn-aval@teste', now()), (:SA, 'sup-aval@teste', now());
insert into usuarios (id, nome, email, perfil, ativo) values (:FA, 'Fornecedor Aval', 'forn-aval@teste', 'fornecedor', true), (:SA, 'Suprimentos Aval', 'sup-aval@teste', 'suprimentos', true);
insert into obras (id, nome) values (:OA, 'OBRA AVALIACAO');
insert into empresas (id, razao_social, cnpj, portal_liberado_em) values (:EA, 'EMPRESA AVAL A', '33333333000133', now()), (:EB, 'EMPRESA AVAL B', '44444444000144', now());
insert into usuarios_empresas values (:FA, :EA);
insert into tst_obras values (:G1, :OA), (:T1, :OA);
insert into empresas_obras (empresa_id, obra_id, numero_contrato) values (:EA, :OA, 'CT-A'), (:EB, :OA, 'CT-B');
insert into colaboradores (id, empresa_id, nome, cpf) values
  ('40000000-0000-0000-0000-0000000000a1', :EA, 'COLAB AVAL A', '39053344705'), ('40000000-0000-0000-0000-0000000000a2', :EB, 'COLAB AVAL B', '52998224725');
insert into alocacoes (id, colaborador_id, obra_id) values
  ('50000000-0000-0000-0000-0000000000a1', '40000000-0000-0000-0000-0000000000a1', :OA), ('50000000-0000-0000-0000-0000000000a2', '40000000-0000-0000-0000-0000000000a2', :OA);
update alocacoes set status = 'liberado', validado_tst_em = now() - interval '60 days' where id in ('50000000-0000-0000-0000-0000000000a1', '50000000-0000-0000-0000-0000000000a2');

-- Configuração e ativação: só o Suprimentos.
select teste.entrar(:G1);
select teste.bloqueado('Avaliação: engenharia não ativa', $q$select ativar_avaliacao(true, (date_trunc('month', current_date) - interval '1 month')::date)$q$);
select teste.bloqueado('Avaliação: engenharia não vê a configuração', $q$select avaliacao_config()$q$);
select teste.bloqueado('Avaliação: engenharia não edita o formulário', $q$select salvar_config_avaliacao((select dados from aval_config_versoes where versao = 1))$q$);
select teste.entrar(:FA);
select teste.bloqueado('Avaliação: fornecedor não ativa', $q$select ativar_avaliacao(true, (date_trunc('month', current_date) - interval '1 month')::date)$q$);
select teste.bloqueado('Avaliação: fornecedor não publica', $q$select publicar_config_avaliacao('mudança de teste')$q$);
select teste.igual('Avaliação: fornecedor não lê as tabelas', $q$select 1 from aval_config_versoes union all select 1 from aval_situacao$q$, 0);
select teste.entrar(:A);
select teste.permitido('Avaliação: administrativo vê a configuração', $q$select avaliacao_config()$q$);
select teste.bloqueado('Avaliação: administrativo não edita o formulário (é do Suprimentos)', $q$select salvar_config_avaliacao((select dados from aval_config_versoes where versao = 1))$q$);
select teste.entrar(:SA);
select teste.bloqueado('Avaliação: pesos que não somam 100', $q$select salvar_config_avaliacao(jsonb_set((select dados from aval_config_versoes where versao = 1), '{blocos,0,peso}', '40'))$q$);
select teste.bloqueado('Avaliação: escala com outra nota', $q$select salvar_config_avaliacao(jsonb_set((select dados from aval_config_versoes where versao = 1), '{escala,0,valor}', '9'))$q$);
select teste.bloqueado('Avaliação: calendário fora de ordem', $q$select salvar_config_avaliacao(jsonb_set((select dados from aval_config_versoes where versao = 1), '{calendario,prazo_dia}', '3'))$q$);
select teste.bloqueado('Avaliação: publicar sem mudança', $q$select publicar_config_avaliacao('sem mudança nenhuma')$q$);
select salvar_config_avaliacao(jsonb_set((select dados from aval_config_versoes where versao = 1), '{blocos,0,perguntas,0,texto}', '"Serviços executados conforme o cronograma da obra."'));
select publicar_config_avaliacao('Texto da primeira pergunta');
select teste.igual('Avaliação: versão publicada antes da ativação vale desde já', $q$select 1 from aval_config_versoes where versao = 2 and vale_desde = '2000-01-01'$q$, 1);
select teste.bloqueado('Avaliação: primeiro mês muito antigo', $q$select ativar_avaliacao(true, (date_trunc('month', current_date) - interval '3 month')::date)$q$);
select ativar_avaliacao(true, (date_trunc('month', current_date) - interval '1 month')::date);
select teste.sair();
\set MA '(date_trunc(''month'', current_date) - interval ''1 month'')::date'
select teste.igual('Avaliação: mês aberto na ativação', format($q$select 1 from aval_ciclos where competencia = %s and versao = 2$q$, :'MA'), 1);
select teste.igual('Avaliação: os dois fornecedores da obra entram', format($q$select 1 from aval_participantes where competencia = %s and obra_id = %L$q$, :'MA', :OA), 2);
select teste.igual('Avaliação: bloco automático calculado', format($q$select 1 from aval_automatico where competencia = %s and obra_id = %L and indicadores ? 'documentos'$q$, :'MA', :OA), 2);
-- Prazo aberto independentemente do dia em que o teste roda.
update aval_ciclos set prazo = current_date + 5 where competencia = (date_trunc('month', current_date) - interval '1 month')::date;

-- Engenharia e TST: só as suas obras e o seu bloco.
select teste.entrar(:G1);
select teste.igual('Avaliação: engenharia vê os dois fornecedores da obra', $q$select 1 from jsonb_array_elements(avaliacao_lista() -> 'itens') x where x ->> 'bloco' = 'execucao'$q$, 2);
select teste.igual('Avaliação: engenharia não vê o bloco do TST', $q$select 1 from jsonb_array_elements(avaliacao_lista() -> 'itens') x where x ->> 'bloco' <> 'execucao'$q$, 0);
select teste.igual('Avaliação: contador da engenharia', $q$select 1 from avaliacao_contador() c where (c ->> 'pendentes')::int = 2$q$, 1);
select teste.permitido('Avaliação: engenharia abre o formulário', format($q$select avaliacao_formulario(%s, %L, %L, 'execucao')$q$, :'MA', :EA, :OA));
select teste.bloqueado('Avaliação: engenharia não abre o bloco do TST', format($q$select avaliacao_formulario(%s, %L, %L, 'seguranca')$q$, :'MA', :EA, :OA));
select teste.bloqueado('Avaliação: engenharia não responde bloco do TST', format($q$select salvar_avaliacao(%s, %L, %L, 'seguranca', '{}', '[]', null, false)$q$, :'MA', :EA, :OA));
select teste.bloqueado('Avaliação: enviar com pergunta sem resposta', format($q$select salvar_avaliacao(%s, %L, %L, 'execucao', '{"e1":{"nota":10}}', '[]', null, true)$q$, :'MA', :EA, :OA));
select teste.bloqueado('Avaliação: nota 4 sem comentário', format($q$select salvar_avaliacao(%s, %L, %L, 'execucao', '{"e1":{"nota":4},"e2":{"nota":10},"e3":{"nota":10},"e4":{"nota":10},"e5":{"nota":10},"e6":{"nota":10},"e7":{"nota":10},"e8":{"nota":10},"e9":{"na":true}}', '[]', null, true)$q$, :'MA', :EA, :OA));
select teste.bloqueado('Avaliação: nota fora da escala', format($q$select salvar_avaliacao(%s, %L, %L, 'execucao', '{"e1":{"nota":9}}', '[]', null, false)$q$, :'MA', :EA, :OA));
select salvar_avaliacao(:MA, :EA, :OA, 'execucao', '{"e1":{"nota":4,"comentario":"Atraso na rede da rua 3"},"e2":{"nota":10},"e3":{"nota":7},"e4":{"nota":10},"e5":{"nota":10},"e6":{"nota":10},"e7":{"nota":10},"e8":{"nota":10},"e9":{"na":true}}', '[]', null, true);
select teste.sair();
select teste.igual('Avaliação: nota do bloco sem o "não se aplica"', format($q$select 1 from aval_respostas where competencia = %s and empresa_id = %L and bloco = 'execucao' and situacao = 'enviada' and nota = 8.88$q$, :'MA', :EA), 1);
select teste.entrar(:G1);
select teste.permitido('Avaliação: contador do Suprimentos e do administrativo', $q$select avaliacao_contador()$q$);
select teste.igual('Avaliação: engenharia não lê as tabelas', $q$select 1 from aval_respostas$q$, 0);
select teste.entrar(:T2);
select teste.igual('Avaliação: TST de outra obra não vê', $q$select 1 from jsonb_array_elements(avaliacao_lista() -> 'itens') x$q$, 0);
select teste.bloqueado('Avaliação: TST de outra obra não responde', format($q$select salvar_avaliacao(%s, %L, %L, 'seguranca', '{}', '[]', null, false)$q$, :'MA', :EA, :OA));
select teste.entrar(:T1);
select teste.igual('Avaliação: TST vê o bloco de segurança da obra', $q$select 1 from jsonb_array_elements(avaliacao_lista() -> 'itens') x where x ->> 'bloco' = 'seguranca'$q$, 2);
select teste.bloqueado('Avaliação: tolerância zero sem descrição', format($q$select salvar_avaliacao(%s, %L, %L, 'seguranca', '{"s1":{"nota":10},"s2":{"nota":10},"s3":{"nota":10},"s4":{"nota":10},"s5":{"nota":10},"s6":{"nota":10}}', '["t1"]', null, true)$q$, :'MA', :EB, :OA));
select salvar_avaliacao(:MA, :EA, :OA, 'seguranca', '{"s1":{"nota":10},"s2":{"nota":7},"s3":{"nota":10},"s4":{"nota":10},"s5":{"na":true},"s6":{"na":true}}', '[]', null, true);
select salvar_avaliacao(:MA, :EB, :OA, 'seguranca', '{"s1":{"nota":10},"s2":{"nota":10},"s3":{"nota":10},"s4":{"nota":10},"s5":{"nota":10},"s6":{"nota":10}}', '["t2"]', 'Colaborador trabalhando sem liberação no portal em 12/11', true);
select teste.entrar(:SA);
select teste.bloqueado('Avaliação: Suprimentos não responde o bloco da engenharia', format($q$select salvar_avaliacao(%s, %L, %L, 'execucao', '{}', '[]', null, false)$q$, :'MA', :EB, :OA));
select salvar_avaliacao(:MA, :EA, null, 'comercial', '{"c1":{"nota":10},"c2":{"nota":10},"c3":{"nota":7}}', '[]', null, true);
select teste.igual('Avaliação: bloco do Suprimentos é um por fornecedor', format($q$select 1 from aval_respostas where competencia = %s and bloco = 'comercial' and obra_id is null$q$, :'MA'), 1);
select teste.igual('Avaliação: tolerância zero zera o bloco', format($q$select 1 from aval_respostas where competencia = %s and empresa_id = %L and bloco = 'seguranca' and nota = 0$q$, :'MA', :EB), 1);
select teste.igual('Avaliação: painel com os dois fornecedores', $q$select 1 from jsonb_array_elements(avaliacao_painel() -> 'ranking') x$q$, 2);
select teste.igual('Avaliação: pendências por área no painel', $q$select 1 from jsonb_array_elements(avaliacao_painel() -> 'pendencias') x where x ->> 'area' = 'engenharia' and (x ->> 'pendentes')::int = 1$q$, 1);
select teste.permitido('Avaliação: histórico do fornecedor', format($q$select avaliacao_historico_fornecedor(%L)$q$, :EA));
select teste.bloqueado('Avaliação: reabrir dentro do prazo', format($q$select reabrir_avaliacao(%s, %L, %L, 'execucao', 'motivo de teste')$q$, :'MA', :EB, :OA));
select teste.entrar(:G1);
select teste.bloqueado('Avaliação: engenharia não vê o painel', $q$select avaliacao_painel()$q$);
select teste.bloqueado('Avaliação: engenharia não reabre', format($q$select reabrir_avaliacao(%s, %L, %L, 'execucao', 'motivo de teste')$q$, :'MA', :EB, :OA));
select teste.entrar(:FA);
select teste.bloqueado('Avaliação: fornecedor não vê o painel', $q$select avaliacao_painel()$q$);
select teste.bloqueado('Avaliação: fornecedor não vê o histórico', format($q$select avaliacao_historico_fornecedor(%L)$q$, :EA));
select teste.bloqueado('Avaliação: fornecedor não abre o formulário', format($q$select avaliacao_formulario(%s, %L, %L, 'execucao')$q$, :'MA', :EA, :OA));
select teste.bloqueado('Avaliação: fornecedor não responde', format($q$select salvar_avaliacao(%s, %L, %L, 'execucao', '{}', '[]', null, false)$q$, :'MA', :EA, :OA));
select teste.igual('Avaliação: fornecedor não vê o mês antes do prazo', $q$select 1 from jsonb_array_elements(avaliacao_meu_resultado() -> 'empresas') x$q$, 0);
select teste.bloqueado('Avaliação: fornecedor não pede o mês aberto', format($q$select avaliacao_meu_resultado(%s)$q$, :'MA'));
select teste.bloqueado('Avaliação: plano antes do prazo', format($q$select salvar_plano_acao(%L, %s, '[]', 'melhoria proposta', true)$q$, :EA, :'MA'));

-- Depois do prazo: fornecedor vê só o seu, com os pontos a corrigir; engenharia não responde mais.
select teste.sair();
update aval_ciclos set prazo = current_date - 1 where competencia = (date_trunc('month', current_date) - interval '1 month')::date;
select teste.entrar(:FA);
select teste.permitido('Avaliação: contador do fornecedor', $q$select avaliacao_contador()$q$);
select teste.igual('Avaliação: fornecedor vê só a própria empresa', $q$select 1 from jsonb_array_elements(avaliacao_meu_resultado() -> 'empresas') x$q$, 1);
select teste.igual('Avaliação: ponto com nota 4 vira item do plano', $q$select 1 from jsonb_array_elements(avaliacao_meu_resultado() -> 'empresas' -> 0 -> 'pontos') x where x ->> 'nota' = '4'$q$, 1);
select teste.igual('Avaliação: fornecedor não vê quem avaliou', $q$select 1 where avaliacao_meu_resultado()::text ilike '%Eng Um%' or avaliacao_meu_resultado()::text ilike '%Tst Um%'$q$, 0);
select teste.bloqueado('Avaliação: plano de outra empresa', format($q$select salvar_plano_acao(%L, %s, '[]', 'melhoria proposta', true)$q$, :EB, :'MA'));
select salvar_plano_acao(:EA, :MA, jsonb_build_array(jsonb_build_object('chave', 'execucao:e1:' || :OA, 'o_que', 'Reforço da equipe na rua 3', 'responsavel', 'Encarregado', 'prazo', current_date + 20)), null, true);
select teste.bloqueado('Avaliação: fornecedor não confere o próprio plano', $q$select conferir_plano_acao((select id from aval_planos limit 1), true, null)$q$);
select teste.bloqueado('Avaliação: plano enviado não muda', format($q$select salvar_plano_acao(%L, %s, '[]', 'outra melhoria', false)$q$, :EA, :'MA'));
select teste.entrar(:G1);
select teste.bloqueado('Avaliação: engenharia depois do prazo', format($q$select salvar_avaliacao(%s, %L, %L, 'execucao', '{"e1":{"nota":10}}', '[]', null, false)$q$, :'MA', :EB, :OA));
select teste.entrar(:SA);
select teste.bloqueado('Avaliação: devolver plano sem motivo', format($q$select conferir_plano_acao((select id from aval_planos where empresa_id = %L), false, null)$q$, :EA));
select teste.igual('Avaliação: plano enviado nas notificações do Suprimentos', $q$select 1 from jsonb_array_elements(minhas_notificacoes()) x where x ->> 'tipo' = 'avaliacao_plano'$q$, 1);
select conferir_plano_acao((select id from aval_planos where empresa_id = :EA), true, null);
select teste.bloqueado('Avaliação: decisão de crítico para quem não é crítico', format($q$select decidir_fornecedor_critico(%L, %s, 'manter', 'justificativa de teste')$q$, :EA, :'MA'));
select teste.igual('Avaliação: não respondida aparece para reabrir', $q$select 1 from jsonb_array_elements(avaliacao_painel() -> 'nao_respondidas') x where (x ->> 'pode_reabrir')::boolean$q$, 2);
select reabrir_avaliacao(:MA, :EB, :OA, 'execucao', 'Engenheiro em férias no prazo');
select teste.bloqueado('Avaliação: processar só pela rotina', $q$select processar_avaliacoes()$q$);
select teste.entrar(:G1);
select teste.permitido('Avaliação: engenharia responde depois da reabertura', format($q$select salvar_avaliacao(%s, %L, %L, 'execucao', '{"e1":{"nota":10}}', '[]', null, false)$q$, :'MA', :EB, :OA));
select teste.sair();
select processar_avaliacoes();
select teste.igual('Avaliação: resultado vai por e-mail ao fornecedor', $q$select 1 from envios_fila where tipo = 'avaliacao_resultado' and empresa_id = '20000000-0000-0000-0000-0000000000a1'$q$, 1);
select teste.igual('Avaliação: resultado sai uma vez só', $q$select 1 from aval_ciclos where resultado_enviado_em is not null$q$, 1);
select teste.entrar(:SA);
select ativar_avaliacao(false, null);
select teste.igual('Avaliação: pausada', $q$select 1 from aval_situacao where not ativa and pausada_em is not null$q$, 1);
select teste.bloqueado('Avaliação: reativar num mês já avaliado', format($q$select ativar_avaliacao(true, %s)$q$, :'MA'));
select teste.sair();

-- ============================================================================================
-- "Ver como": a sessão aberta pelo master é somente leitura, para qualquer perfil.
-- ============================================================================================
select teste.sair();
insert into visualizacoes (sessao_id, master_id, alvo_id) values
  ('99000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001'),
  ('99000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000001');
-- Controle: fora do "Ver como" o TST grava normalmente.
select teste.entrar(:T1);
select teste.permitido('Ver como (controle): TST grava fora da visualização', $q$insert into seg_locadoras (nome) values ('LOCADORA VER COMO')$q$);
select teste.permitido('Ver como (controle): TST usa a função fora da visualização', $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000001', 1, '{"statuses":["ok","ok"],"operador":"Fulano","fotos":[]}')$q$);
select set_config('request.jwt.claims', json_build_object('sub', 'b0000000-0000-0000-0000-000000000001', 'role', 'authenticated', 'session_id', '99000000-0000-0000-0000-000000000001')::text, false);
select teste.permitido('Ver como: TST consulta', $q$select painel_obra('10000000-0000-0000-0000-000000000001')$q$);
select teste.bloqueado('Ver como: TST não grava tabela', $q$insert into seg_locadoras (nome) values ('LOCADORA VER COMO')$q$);
select teste.bloqueado('Ver como: TST não grava arquivo', $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'vistoria/a3000000-0000-0000-0000-000000000003/0/vc.jpg')$q$);
select teste.bloqueado('Ver como: TST não usa função que grava', $q$select salvar_dia_ficha('a4000000-0000-0000-0000-000000000001', 1, '{"statuses":["ok","ok"],"operador":"Fulano","fotos":[]}')$q$);
select teste.igual('Ver como: TST não vê as visualizações', $q$select 1 from visualizacoes$q$, 0);
select teste.entrar(:F1);
select set_config('request.jwt.claims', json_build_object('sub', 'c0000000-0000-0000-0000-000000000001', 'role', 'authenticated', 'session_id', '99000000-0000-0000-0000-000000000002')::text, false);
select teste.bloqueado('Ver como: fornecedor não envia arquivo', $q$insert into storage.objects (bucket_id, name) values ('seguranca', 'nc/$q$ || teste.id('NC1') || $q$/vc.jpg')$q$);
select teste.bloqueado('Ver como: fornecedor não altera colaborador', $q$update colaboradores set nome = nome where empresa_id = '20000000-0000-0000-0000-000000000001'$q$);
select teste.igual('Ver como: fornecedor continua vendo os seus', $q$select 1 from colaboradores where empresa_id = '20000000-0000-0000-0000-000000000001' limit 1$q$, 1);
-- Master: ninguém se promove pela tela, nem o admin.
select teste.entrar(:A);
select teste.bloqueado('Master só pelo banco', $q$update usuarios set master = true where id = 'a0000000-0000-0000-0000-000000000001'$q$);
select teste.igual('Master vê as visualizações que abriu', $q$select 1 from visualizacoes$q$, 2);
select teste.sair();

-- ============================================================================================
-- Resultado
-- ============================================================================================
\o
\pset footer off
\echo
\echo '========== Resultado do teste por perfil =========='
select n as "verificações" from teste.contagem;
select teste as "teste", detalhe as "falha" from teste.falhas order by n;
do $$
declare n int := (select count(*) from teste.falhas);
begin
  if n > 0 then raise exception '% falha(s) de segurança. Veja a lista acima.', n; end if;

end $$;
\echo 'Nenhuma falha encontrada.'
