-- Etiquetas livres dos fornecedores (ex.: Preferencial, Só emergência): marcação interna do Suprimentos e do administrativo.
-- O fornecedor e o TST leem a tabela empresas, por isso as etiquetas ficam numa tabela à parte, que só a gestão lê.

create table if not exists public.etiquetas_fornecedor (
  codigo     text primary key,
  nome       text not null,
  cor        text not null default 'azul' check (cor in ('verde', 'azul', 'roxo', 'laranja', 'vermelho', 'cinza')),
  ativo      boolean not null default true,
  criado_em  timestamptz not null default now()
);
alter table public.etiquetas_fornecedor enable row level security;
drop policy if exists leitura on public.etiquetas_fornecedor;
create policy leitura on public.etiquetas_fornecedor for select to authenticated using ((select app.eh_gestao_fornecedor()));
grant select on public.etiquetas_fornecedor to authenticated;

create table if not exists public.empresas_etiquetas (
  empresa_id uuid not null references public.empresas (id) on delete cascade,
  etiqueta   text not null references public.etiquetas_fornecedor (codigo),
  criado_em  timestamptz not null default now(),
  primary key (empresa_id, etiqueta)
);
create index if not exists empresas_etiquetas_etiqueta on public.empresas_etiquetas (etiqueta);
alter table public.empresas_etiquetas enable row level security;
drop policy if exists leitura on public.empresas_etiquetas;
create policy leitura on public.empresas_etiquetas for select to authenticated using ((select app.eh_gestao_fornecedor()));
grant select on public.empresas_etiquetas to authenticated;

-- Inclui (p_codigo nulo) ou altera nome e cor.
create or replace function public.salvar_etiqueta_fornecedor(p_codigo text, p_nome text, p_cor text) returns text
language plpgsql security definer set search_path = public as $$
declare
  t public.etiquetas_fornecedor;
  v_nome text := regexp_replace(btrim(coalesce(p_nome, '')), '\s+', ' ', 'g');
  v_cor text := coalesce(nullif(btrim(p_cor), ''), 'azul');
  v_codigo text;
begin
  if not app.eh_gestao_fornecedor() then raise exception 'Apenas o Suprimentos e o administrativo configuram as etiquetas'; end if;
  if length(v_nome) < 2 or length(v_nome) > 40 then raise exception 'Escreva o nome da etiqueta (de 2 a 40 letras)'; end if;
  if v_cor not in ('verde', 'azul', 'roxo', 'laranja', 'vermelho', 'cinza') then raise exception 'Cor inválida'; end if;
  if exists (select 1 from public.etiquetas_fornecedor where ativo and lower(nome) = lower(v_nome) and codigo is distinct from p_codigo) then
    raise exception 'Já existe uma etiqueta com este nome';
  end if;
  if p_codigo is null then
    v_codigo := 'etq_' || substr(md5(gen_random_uuid()::text), 1, 10);
    insert into public.etiquetas_fornecedor (codigo, nome, cor) values (v_codigo, v_nome, v_cor);
    insert into public.eventos (tabela, registro_id, acao, detalhe, usuario_id)
    values ('etiquetas_fornecedor', '00000000-0000-0000-0000-000000000000', 'etiqueta_incluida', jsonb_build_object('codigo', v_codigo, 'nome', v_nome, 'cor', v_cor), auth.uid());
    return v_codigo;
  end if;
  select * into t from public.etiquetas_fornecedor where codigo = p_codigo and ativo for update;
  if t.codigo is null then raise exception 'Etiqueta não encontrada'; end if;
  if t.nome = v_nome and t.cor = v_cor then return p_codigo; end if;
  update public.etiquetas_fornecedor set nome = v_nome, cor = v_cor where codigo = p_codigo;
  insert into public.eventos (tabela, registro_id, acao, detalhe, usuario_id)
  values ('etiquetas_fornecedor', '00000000-0000-0000-0000-000000000000', 'etiqueta_alterada',
          jsonb_build_object('codigo', p_codigo, 'nome', v_nome, 'cor', v_cor, 'nome_antes', t.nome, 'cor_antes', t.cor), auth.uid());
  return p_codigo;
end $$;

-- Remove a etiqueta da lista e dos fornecedores que estavam com ela. Devolve quantos fornecedores perderam a etiqueta.
create or replace function public.remover_etiqueta_fornecedor(p_codigo text) returns integer
language plpgsql security definer set search_path = public as $$
declare
  t public.etiquetas_fornecedor;
  n integer;
begin
  if not app.eh_gestao_fornecedor() then raise exception 'Apenas o Suprimentos e o administrativo configuram as etiquetas'; end if;
  select * into t from public.etiquetas_fornecedor where codigo = p_codigo and ativo for update;
  if t.codigo is null then raise exception 'Etiqueta não encontrada'; end if;
  update public.etiquetas_fornecedor set ativo = false where codigo = p_codigo;
  delete from public.empresas_etiquetas where etiqueta = p_codigo;
  get diagnostics n = row_count;
  insert into public.eventos (tabela, registro_id, acao, detalhe, usuario_id)
  values ('etiquetas_fornecedor', '00000000-0000-0000-0000-000000000000', 'etiqueta_removida',
          jsonb_build_object('codigo', p_codigo, 'nome', t.nome, 'fornecedores', n), auth.uid());
  return n;
end $$;

create or replace function public.lista_etiquetas_fornecedor() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('codigo', t.codigo, 'nome', t.nome, 'cor', t.cor,
    'fornecedores', (select count(*) from public.empresas_etiquetas ee join public.empresas e on e.id = ee.empresa_id
                     where ee.etiqueta = t.codigo and e.situacao_fornecedor <> 'inativo')) order by t.nome), '[]'::jsonb)
  from public.etiquetas_fornecedor t
  where t.ativo and app.eh_gestao_fornecedor();
$$;

-- Troca as etiquetas de um fornecedor pela lista informada (vazia tira todas).
create or replace function public.definir_etiquetas_fornecedor(p_empresa uuid, p_etiquetas text[]) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_antes text[];
  v text[];
  fora text;
begin
  if not app.eh_gestao_fornecedor() then raise exception 'Apenas o Suprimentos e o administrativo marcam etiquetas'; end if;
  perform 1 from public.empresas where id = p_empresa for update;
  if not found then raise exception 'Fornecedor não encontrado'; end if;
  select string_agg(x, ', ') into fora from unnest(coalesce(p_etiquetas, '{}')) x
   where not exists (select 1 from public.etiquetas_fornecedor t where t.codigo = x and t.ativo);
  if fora is not null then raise exception 'Etiqueta não encontrada: %', fora; end if;
  v_antes := array(select etiqueta from public.empresas_etiquetas where empresa_id = p_empresa order by etiqueta);
  v := array(select distinct x from unnest(coalesce(p_etiquetas, '{}')) x order by x);
  if v = v_antes then return; end if;
  delete from public.empresas_etiquetas where empresa_id = p_empresa and etiqueta <> all (v);
  insert into public.empresas_etiquetas (empresa_id, etiqueta) select p_empresa, x from unnest(v) x on conflict do nothing;
  perform app.registrar_evento('empresas', p_empresa, 'etiquetas_alteradas', jsonb_build_object(
    'de', (select coalesce(jsonb_agg(t.nome order by t.nome), '[]'::jsonb) from public.etiquetas_fornecedor t where t.codigo = any (v_antes)),
    'para', (select coalesce(jsonb_agg(t.nome order by t.nome), '[]'::jsonb) from public.etiquetas_fornecedor t where t.codigo = any (v))));
end $$;

-- Lista e ficha de fornecedores (só a gestão chama): leva as etiquetas de cada um.
do $$
declare
  f text := pg_get_functiondef('public.fornecedores_cadastro(uuid)'::regprocedure);
  antiga text := $x$'categorias', to_jsonb(e.categorias),$x$;
  nova text := $x$'categorias', to_jsonb(e.categorias), 'etiquetas', to_jsonb(array(select ee.etiqueta from public.empresas_etiquetas ee join public.etiquetas_fornecedor t on t.codigo = ee.etiqueta and t.ativo where ee.empresa_id = e.id order by t.nome)),$x$;
begin
  if strpos(f, 'empresas_etiquetas') > 0 then return; end if;
  if strpos(f, antiga) = 0 then raise exception 'fornecedores_cadastro mudou: revise a inclusão das etiquetas'; end if;
  execute replace(f, antiga, nova);
end $$;

revoke all on function public.salvar_etiqueta_fornecedor(text, text, text) from public, anon;
revoke all on function public.remover_etiqueta_fornecedor(text) from public, anon;
revoke all on function public.lista_etiquetas_fornecedor() from public, anon;
revoke all on function public.definir_etiquetas_fornecedor(uuid, text[]) from public, anon;
grant execute on function public.salvar_etiqueta_fornecedor(text, text, text), public.remover_etiqueta_fornecedor(text),
  public.lista_etiquetas_fornecedor(), public.definir_etiquetas_fornecedor(uuid, text[]) to authenticated;

select app.travar_visualizacao_em_tudo();
