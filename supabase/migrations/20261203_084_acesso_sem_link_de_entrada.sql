-- Acesso sem link de entrada: o convite e o e-mail de nova senha deixam de levar um link que abre a conta. Quem tinha
-- o link (inclusive quem gerou pelo "Gerar link") entrava como a pessoa. Agora o e-mail traz o passo a passo: abrir o
-- portal, clicar em "Primeiro acesso ou esqueci a senha", digitar o e-mail e usar o código, que chega só na caixa dela.
-- Sai também o parâmetro da validade do link e os códigos de convite que ainda existissem.

-- Os campos do modelo só mudam aqui (a tela não altera campos).
alter table public.modelos_email disable trigger antes_salvar;
update public.modelos_email set campos = array['{nome}', '{primeiro_nome}', '{motivo}', '{email}', '{endereco_portal}', '{assinatura}']
 where tipo = 'convite_acesso';
update public.modelos_email set campos = array['{nome}', '{primeiro_nome}', '{email}', '{endereco_portal}', '{assinatura}']
 where tipo = 'nova_senha_acesso';
alter table public.modelos_email enable trigger antes_salvar;

update public.modelos_email set
  corpo = E'Olá, {primeiro_nome},\n\nSeu acesso ao Portal de Terceiros do Grupo Emais foi criado. {motivo}\n\nPara entrar pela primeira vez:\n1. Abra {endereco_portal}\n2. Clique em Primeiro acesso ou esqueci a senha\n3. Digite o e-mail {email}\n4. Digite o código que vai chegar neste e-mail e crie a sua senha\n\nDepois, entre sempre por {endereco_portal} com o e-mail {email} e a sua senha.\n\nAtenciosamente,\n{assinatura}',
  observacao = 'Sem link de entrada: a pessoa cria a senha com o código que chega no e-mail dela'
 where tipo = 'convite_acesso';

update public.modelos_email set
  nome = 'Nova senha',
  corpo = E'Olá, {primeiro_nome},\n\nPara criar uma nova senha no Portal de Terceiros do Grupo Emais:\n1. Abra {endereco_portal}\n2. Clique em Primeiro acesso ou esqueci a senha\n3. Digite o e-mail {email}\n4. Digite o código que vai chegar neste e-mail e crie a nova senha\n\nSe você não pediu uma nova senha, ignore este e-mail. A senha atual continua valendo.\n\nAtenciosamente,\n{assinatura}',
  observacao = 'Sem link de entrada: a pessoa cria a senha com o código que chega no e-mail dela'
 where tipo = 'nova_senha_acesso';

-- Nenhum convite guarda mais código de entrada.
update public.convites_acesso set token_hash = null, expira_em = null where token_hash is not null or expira_em is not null;

delete from public.parametros where chave = 'convite_validade_dias';
