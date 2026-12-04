// Teste de segurança no portal publicado, visto de fora, como um estranho na internet.
// Usa só a chave pública do site (a mesma que qualquer pessoa vê no navegador). Não grava nada.
//
//   node supabase/testes/testar_producao.mjs
//
// Confere: criação de conta fechada, tabelas e funções sem login, pasta de arquivos, link de convite desativado,
// funções do n8n e de acessos, e se o site publicado não carrega nenhuma chave secreta.
import { readFileSync } from 'node:fs';
import { randomBytes, randomUUID } from 'node:crypto';

const env = Object.fromEntries(
  readFileSync(new URL('../../site/.env.production', import.meta.url), 'utf8')
    .split('\n')
    .filter((l) => /^\s*[A-Z_]+=/.test(l))
    .map((l) => [l.split('=')[0].trim(), l.slice(l.indexOf('=') + 1).trim()]),
);
const BASE = env.VITE_SUPABASE_URL;
const CHAVE = env.VITE_SUPABASE_PUBLISHABLE_KEY;
const SITE = 'https://emais-projetos.github.io/portal-terceiros/';
if (!BASE || !CHAVE) throw new Error('Faltam VITE_SUPABASE_URL e VITE_SUPABASE_PUBLISHABLE_KEY em site/.env.production');

const falhas = [];
let verificacoes = 0;
function ok(cond, teste, detalhe) {
  verificacoes++;
  if (!cond) falhas.push(`${teste}: ${detalhe}`);
}

// Edge function às vezes responde 503 (ou trava) quando a instância está sendo desligada no plano gratuito.
// Não é falha do portal: tenta de novo até 2 vezes antes de contar o resultado.
async function chamar(caminho, { metodo = 'GET', corpo, cabecalhos = {}, comChave = true } = {}) {
  const url = caminho.startsWith('http') ? caminho : BASE + caminho;
  const funcao = url.includes('/functions/v1/');
  let r;
  for (let tentativa = 0; ; tentativa++) {
    try {
      r = await fetch(url, {
        method: metodo,
        headers: {
          ...(comChave ? { apikey: CHAVE } : {}),
          ...(corpo !== undefined ? { 'Content-Type': 'application/json' } : {}),
          ...cabecalhos,
        },
        body: corpo === undefined ? undefined : typeof corpo === 'string' ? corpo : JSON.stringify(corpo),
        signal: AbortSignal.timeout(30000),
      });
    } catch (e) {
      if (funcao && tentativa < 2) { await new Promise((ok) => setTimeout(ok, 3000)); continue; }
      throw e;
    }
    if (funcao && [502, 503, 504].includes(r.status) && tentativa < 2) { await new Promise((ok) => setTimeout(ok, 3000)); continue; }
    break;
  }
  const texto = await r.text();
  let json = null;
  try { json = JSON.parse(texto); } catch { /* não é JSON */ }
  return { status: r.status, texto, json };
}

const codigoAleatorio = () => randomBytes(32).toString('base64url');

// ------------------------------------------------------------------------------------------
// 1. Ninguém cria conta sozinho: só o administrativo cria acessos.
// ------------------------------------------------------------------------------------------
{
  const r = await chamar('/auth/v1/settings');
  ok(r.status === 200, 'Login', `não consegui ler a configuração (${r.status})`);
  if (r.json) {
    ok(r.json.disable_signup === true, 'Login', 'qualquer pessoa consegue criar uma conta no portal (cadastro aberto)');
    const externos = Object.entries(r.json.external ?? {}).filter(([k, v]) => v === true && k !== 'email').map(([k]) => k);
    ok(externos.length === 0, 'Login', `entrada por outros provedores ligada: ${externos.join(', ')}`);
  }
}

// ------------------------------------------------------------------------------------------
// 2. Sem login, nenhuma tabela ou view devolve dados.
// ------------------------------------------------------------------------------------------
const TABELAS = [
  'alocacoes', 'analises_conclusoes', 'arquivos', 'avisos_liberacao', 'cobrancas', 'cobrancas_envios', 'colaboradores', 'colaboradores_bloqueios',
  'colaboradores_documentos_extras', 'codigos_acesso_envios', 'contratos_fornecedor', 'contratos_obras', 'conversas', 'convites_acesso', 'documentos', 'empresas', 'empresas_obras',
  'envios_fila', 'eventos', 'exportacoes', 'homologacao_campos', 'homologacao_documentos', 'homologacao_tipos', 'homologacoes',
  'funcoes', 'funcoes_documentos', 'integracoes', 'integracoes_participantes', 'liberacoes_pendencia', 'medicoes', 'medicoes_arquivos',
  'medicoes_colaboradores', 'medicoes_itens', 'mensagens', 'modelos_documento', 'modelos_email', 'modelos_email_revisoes',
  'obras', 'parametros', 'parametros_historico', 'pedidos_obra', 'seg_alojamentos', 'seg_fichas_maquina',
  'seg_locadoras', 'seg_maquinas', 'seg_modelos', 'seg_modelos_revisoes', 'seg_nao_conformidades', 'seg_termos_alojamento', 'seg_vistorias',
  'tipos_documento', 'tipos_documento_historico', 'tipos_fornecedor', 'categorias_servico', 'etiquetas_fornecedor', 'empresas_etiquetas', 'pausas_obra', 'consultas_receita',
  'tipos_medicao', 'tst_obras', 'usuarios', 'usuarios_empresas', 'visualizacoes', 'v_alocacoes_resumo', 'v_documentos_atuais',
  'v_documentos_em_aberto', 'v_exigencias', 'v_medicoes', 'v_pendencias', 'v_rescisao',
];
{
  // Tabelas novas que a API mostrar entram no teste automaticamente.
  const raiz = await chamar('/rest/v1/');
  const descobertas = raiz.json?.paths ? Object.keys(raiz.json.paths).map((p) => p.replace(/^\//, '')).filter((p) => p && !p.startsWith('rpc/')) : [];
  for (const t of new Set([...TABELAS, ...descobertas])) {
    const r = await chamar(`/rest/v1/${t}?select=*&limit=1`);
    const vazou = r.status === 200 && Array.isArray(r.json) && r.json.length > 0;
    ok(!vazou, 'Sem login (tabelas)', `${t} devolveu dados`);
    ok(r.status === 200 || r.status === 401 || r.status === 403 || r.status === 404, 'Sem login (tabelas)', `${t} respondeu ${r.status}`);
  }
}

// ------------------------------------------------------------------------------------------
// 3. Sem login, nenhuma função do portal roda (o banco precisa recusar antes de executar).
// ------------------------------------------------------------------------------------------
const FUNCOES = {
  abrir_ficha_maquina: 'p_maquina uuid, p_competencia date',
  abrir_medicao: 'p_empresa uuid, p_obra uuid, p_competencia date',
  acessos_ultimo_login: '',
  alterar_tipo_documento: 'p_codigo text, p_validade_dias integer, p_impeditivo boolean, p_motivo text',
  aprovar_alocacao: 'p_alocacao uuid, p_pendencia text',
  aprovar_documento: 'p_documento uuid, p_vencimento date',
  avaliar_item_medicao: 'p_item uuid, p_aprovar boolean, p_motivo text',
  avaliar_nao_conformidade: 'p_nc uuid, p_aprovar boolean, p_motivo text',
  colaboradores_ativos_empresa: 'p_empresa uuid',
  concluir_vistoria_seg: 'p_vistoria uuid',
  fechar_ficha_maquina: 'p_ficha uuid, p_fechamento jsonb',
  notificar_nao_conformidades: 'p_vistoria uuid, p_itens integer[]',
  reabrir_vistoria_seg: 'p_vistoria uuid, p_motivo text',
  responder_nao_conformidade: 'p_nc uuid, p_resposta text, p_fotos jsonb',
  salvar_dia_ficha: 'p_ficha uuid, p_dia integer, p_dados jsonb',
  salvar_modelo_seg: 'p_codigo text, p_grupo text, p_nome text, p_itens jsonb, p_ativo boolean, p_motivo text',
  seg_fornecedores_obra: 'p_obra uuid',
  seg_resumo_obra: 'p_obra uuid, p_desde date',
  seg_resumo_fornecedor: 'p_desde date',
  assinar_integracao: 'p_integracao uuid, p_alocacao uuid, p_caminho text',
  assinar_integracao_instrutor: 'p_integracao uuid, p_caminho text',
  salvar_lista_integracao: 'p_integracao uuid, p_caminho text',
  registrar_sem_assinatura: 'p_integracao uuid, p_alocacao uuid, p_registrar boolean',
  arquivos_sem_vinculo: 'p_horas integer, p_limite integer',
  registrar_exportacao: 'p_tabelas integer, p_linhas integer, p_arquivos integer, p_bytes bigint',
  juntar_alojamentos: 'p_origem uuid, p_destino uuid',
  seg_moradores_obra: 'p_obra uuid, p_empresa uuid',
  seg_pendencias_emais: 'p_obra uuid',
  previa_conclusao_analise: 'p_empresa uuid',
  concluir_analise: 'p_empresa uuid, p_documentos uuid[]',
  analises_para_concluir: '',
  corrigir_documento: 'p_documento uuid, p_data_emissao date, p_vigencia date, p_motivo text, p_aprovar boolean',
  dispensar_documento: 'p_empresa uuid, p_colaborador uuid, p_tipo text, p_motivo text',
  desfazer_dispensa: 'p_documento uuid, p_motivo text',
  salvar_emails_empresa: 'p_empresa uuid, p_emails text',
  bloquear_colaborador: 'p_colaborador uuid, p_bloquear boolean, p_motivo text',
  cadastrar_subcontratada: 'p_principal uuid, p_cnpj text, p_razao_social text, p_email text, p_obras uuid[]',
  cancelar_integracao: 'p_integracao uuid',
  combinar_prazo_medicao: 'p_medicao uuid, p_data date, p_obs text',
  concluir_conferencia_medicao: 'p_medicao uuid',
  concluir_integracao: 'p_integracao uuid, p_presentes uuid[]',
  conferir_encerramento_obra: 'p_obra uuid',
  conferir_colaborador_medicao: 'p_linha uuid, p_conferencia jsonb, p_situacao situacao_colaborador_medicao',
  corrigir_colaborador: 'p_colaborador uuid, p_empresa uuid, p_nome text, p_cpf text, p_funcao_id uuid, p_funcao_texto text',
  criar_integracao: 'p_obra uuid, p_data date, p_horario text, p_local text, p_responsavel text, p_alocacoes uuid[]',
  definir_colaborador_medicao: 'p_medicao uuid, p_colaborador uuid, p_situacao situacao_colaborador_medicao, p_observacao text',
  desligar_colaborador: 'p_colaborador uuid, p_data date, p_desistente boolean',
  devolver_alocacao_tst: 'p_alocacao uuid, p_motivo text',
  devolver_documento: 'p_documento uuid, p_motivo text',
  enviar_aviso_liberacao: 'p_obra uuid, p_alocacoes uuid[], p_destinatarios text',
  enviar_documento: 'p_id uuid, p_tipo text, p_empresa uuid, p_colaborador uuid, p_data_emissao date, p_vencimento date, p_dispensado boolean, p_dados jsonb, p_arquivos jsonb, p_aceite_lgpd boolean',
  enviar_item_medicao: 'p_medicao uuid, p_tipo text, p_arquivos jsonb, p_nao_aplica boolean, p_justificativa text, p_aceite_lgpd boolean',
  enviar_medicao: 'p_medicao uuid',
  enviar_mensagem: 'p_texto text, p_conversa uuid',
  enviar_para_analise: 'p_alocacao uuid',
  gerar_aviso_liberacao: 'p_obra uuid, p_alocacoes uuid[], p_destinatarios text',
  incluir_documento_colaborador: 'p_colaborador uuid, p_tipo text, p_descricao text',
  marcar_conversa_lida: 'p_conversa uuid',
  mudar_situacao_obra: 'p_obra uuid, p_acao text, p_data date, p_observacao text, p_confirmo boolean',
  painel_obra: 'p_obra uuid',
  painel_obras: '',
  pedir_obra: 'p_empresa uuid, p_obra uuid, p_contrato text, p_observacao text',
  reenviar_aviso_liberacao: 'p_aviso uuid',
  registrar_download: 'p_arquivos uuid[]',
  registrar_download_medicao: 'p_arquivos uuid[]',
  registrar_integracao: 'p_alocacao uuid, p_data date',
  remover_colaborador_medicao: 'p_medicao uuid, p_colaborador uuid',
  resolver_conversa: 'p_conversa uuid, p_resolvida boolean',
  responder_pedido_obra: 'p_pedido uuid, p_aprovar boolean, p_motivo text',
  validar_alocacao_tst: 'p_alocacao uuid, p_ciente_pendencia boolean',
  analisar_documento_homologacao: 'p_documento uuid, p_aprovar boolean',
  avisar_certidoes_vencidas: '',
  cadastrar_fornecedor_homologacao: 'p_razao text, p_cnpj text, p_email text, p_contato text, p_obras uuid[]',
  configurar_campo_homologacao: 'p_campo text, p_obrigatorio boolean',
  configurar_documento_homologacao: 'p_codigo text, p_obrigatorio boolean, p_validade_dias integer',
  contadores_suprimentos: '',
  historico_configuracao_homologacao: '',
  incluir_item_homologacao: 'p_pergunta text, p_formato text, p_obrigatorio boolean',
  remover_item_homologacao: 'p_codigo text',
  detalhe_homologacao: 'p_empresa uuid',
  devolver_homologacao: 'p_empresa uuid',
  encerrar_contrato: 'p_contrato uuid, p_motivo text',
  enviar_convite_homologacao: 'p_empresa uuid',
  enviar_documento_homologacao: 'p_empresa uuid, p_tipo text, p_data_emissao date, p_arquivos jsonb',
  enviar_homologacao: 'p_empresa uuid',
  fornecedores_a_regularizar: '',
  fornecedores_cadastro: '',
  dispensar_medicao: 'p_empresa uuid, p_obra uuid, p_competencia date, p_motivo text',
  marcar_envio_manual: 'p_envio uuid',
  desfazer_dispensa_medicao: 'p_medicao uuid',
  salvar_cadastro_fornecedor: 'p_empresa uuid, p_razao text, p_cnpj text, p_emails text, p_dados jsonb',
  homologar_fornecedor: 'p_empresa uuid, p_qualificacao jsonb, p_comentarios text, p_responsavel text',
  liberar_portal_fornecedor: 'p_empresa uuid',
  lista_homologacoes: '',
  minha_homologacao: '',
  registrar_contrato: 'p_empresa uuid, p_numero text, p_bp text, p_inicio date, p_termino date, p_arquivo text, p_arquivo_nome text, p_obras uuid[]',
  reprovar_homologacao: 'p_empresa uuid, p_motivo text',
  salvar_homologacao: 'p_empresa uuid, p_dados jsonb',
  processar_pendencias_liberacao: '',
  salvar_tipo_fornecedor: 'p_codigo text, p_nome text, p_descricao text, p_colaboradores boolean, p_mensal boolean',
  remover_tipo_fornecedor: 'p_codigo text',
  lista_tipos_fornecedor: '',
  definir_tipos_fornecedor: 'p_empresa uuid, p_tipos text[]',
  mudar_situacao_fornecedor: 'p_empresa uuid, p_situacao text, p_motivo text',
  salvar_categoria_servico: 'p_codigo text, p_nome text',
  remover_categoria_servico: 'p_codigo text',
  lista_categorias_servico: '',
  definir_categorias_fornecedor: 'p_empresa uuid, p_categorias text[]',
  funil_homologacao: '',
  historico_fornecedor: 'p_empresa uuid',
  minhas_notificacoes: '',
  marcar_validacao_admin: 'p_codigo text, p_valida boolean',
  historico_cobrancas: 'p_dias integer',
  previa_envio_tst: 'p_empresa uuid',
  documentos_em_pausa: '',
  acoes_seguranca: 'p_obra uuid',
  salvar_etiqueta_fornecedor: 'p_codigo text, p_nome text, p_cor text',
  remover_etiqueta_fornecedor: 'p_codigo text',
  lista_etiquetas_fornecedor: '',
  definir_etiquetas_fornecedor: 'p_empresa uuid, p_etiquetas text[]',
  medicoes_em_aberto_fornecedor: 'p_empresa uuid',
  pausar_atuacao_obra: 'p_empresa uuid, p_obras uuid[], p_inicio date, p_volta_prevista date, p_motivo text, p_dispensar uuid[]',
  reativar_atuacao_obra: 'p_pausa uuid, p_contrato uuid',
  avaliacao_config: '',
  salvar_config_avaliacao: 'p_dados jsonb',
  publicar_config_avaliacao: 'p_observacao text',
  ativar_avaliacao: 'p_ativa boolean, p_inicio date',
  avaliacao_contador: '',
  avaliacao_lista: 'p_competencia date',
  avaliacao_formulario: 'p_competencia date, p_empresa uuid, p_obra uuid, p_bloco text',
  salvar_avaliacao: 'p_competencia date, p_empresa uuid, p_obra uuid, p_bloco text, p_respostas jsonb, p_tolerancia jsonb, p_observacao text, p_enviar boolean',
  avaliacao_painel: 'p_competencia date, p_obra uuid, p_tipo text',
  avaliacao_historico_fornecedor: 'p_empresa uuid',
  reabrir_avaliacao: 'p_competencia date, p_empresa uuid, p_obra uuid, p_bloco text, p_motivo text',
  decidir_fornecedor_critico: 'p_empresa uuid, p_competencia date, p_decisao text, p_justificativa text',
  avaliacao_meu_resultado: 'p_competencia date',
  salvar_plano_acao: 'p_empresa uuid, p_competencia date, p_itens jsonb, p_melhorias text, p_enviar boolean',
  conferir_plano_acao: 'p_plano uuid, p_aceitar boolean, p_motivo text',
  processar_avaliacoes: '',
};
// Valores inofensivos: ids que não existem, datas antigas. Só serviriam para mostrar se a função roda sem login.
function valor(tipo) {
  if (tipo.endsWith('[]')) return [];
  if (tipo === 'uuid') return randomUUID();
  if (tipo === 'date') return '2000-01-01';
  if (tipo === 'boolean') return false;
  if (tipo === 'integer') return 0;
  if (tipo === 'jsonb') return {};
  if (tipo === 'situacao_colaborador_medicao') return 'trabalhou';
  return 'teste de segurança';
}
for (const [nome, args] of Object.entries(FUNCOES)) {
  const corpo = Object.fromEntries(args ? args.split(', ').map((a) => { const [n, ...t] = a.split(' '); return [n, valor(t.join(' '))]; }) : []);
  const r = await chamar(`/rest/v1/rpc/${nome}`, { metodo: 'POST', corpo });
  const recusada = (r.status === 401 || r.status === 403) && r.json?.code === '42501';
  ok(r.status !== 404, 'Sem login (funções)', `${nome}: a função não foi encontrada com esses parâmetros (atualize a lista do teste)`);
  if (r.status !== 404) ok(recusada, 'Sem login (funções)', `${nome} rodou sem login (${r.status} ${r.json?.code ?? ''} ${r.json?.message ?? ''})`.trim());
}

// ------------------------------------------------------------------------------------------
// 4. Arquivos: a pasta não é pública e não lista nada sem login.
// ------------------------------------------------------------------------------------------
{
  const lista = await chamar('/storage/v1/object/list/documentos', { metodo: 'POST', corpo: { prefix: '', limit: 5 } });
  ok(!(lista.status === 200 && Array.isArray(lista.json) && lista.json.length > 0), 'Arquivos', 'a pasta de documentos lista arquivos sem login');
  const publico = await chamar('/storage/v1/object/public/documentos/teste.pdf');
  ok(publico.status !== 200, 'Arquivos', 'a pasta de documentos abre arquivos por link público');
  const pastas = await chamar('/storage/v1/bucket');
  ok(!(pastas.status === 200 && Array.isArray(pastas.json) && pastas.json.some((b) => b.public)), 'Arquivos', 'existe pasta pública');
}

// ------------------------------------------------------------------------------------------
// 5. Link de convite antigo: desativado. Qualquer pedido é recusado e nada volta com link ou token.
// ------------------------------------------------------------------------------------------
{
  const fn = '/functions/v1/resgatar-convite';
  for (const [rotulo, corpo] of [
    ['código inventado', { acao: 'ver', codigo: codigoAleatorio() }],
    ['código inventado ao usar', { acao: 'usar', codigo: codigoAleatorio(), destino: SITE }],
    ['retorno para outro site', { acao: 'usar', codigo: codigoAleatorio(), destino: 'https://site-falso.example/' }],
  ]) {
    const r = await chamar(fn, { metodo: 'POST', corpo });
    ok(r.status === 410, 'Convite', `${rotulo}: esperado 410 (desativado), veio ${r.status} ${r.texto.slice(0, 120)}`);
    ok(!/action_link|token|https?:\/\//i.test(r.texto), 'Convite', `${rotulo}: a resposta trouxe link ou token`);
  }
  const get = await chamar(fn);
  ok(get.status !== 200, 'Convite', `GET respondeu 200 (esperado recusar)`);
}

// ------------------------------------------------------------------------------------------
// 5b. Código de primeiro acesso: e-mail sem acesso recebe a resposta de sempre, sem código nem link.
// ------------------------------------------------------------------------------------------
{
  const fn = '/functions/v1/enviar-codigo';
  const invalido = await chamar(fn, { metodo: 'POST', corpo: { email: 'nao-e-email' } });
  ok(invalido.status === 400, 'Código de acesso', `e-mail inválido respondeu ${invalido.status}`);
  const r = await chamar(fn, { metodo: 'POST', corpo: { email: 'teste-seguranca-codigo@example.com' } });
  ok(r.status === 200 || r.status === 429, 'Código de acesso', `e-mail sem acesso respondeu ${r.status} ${r.texto.slice(0, 120)}`);
  ok(!/codigo"|token|link|otp/i.test(r.texto), 'Código de acesso', 'a resposta trouxe código, token ou link');
  const get = await chamar(fn);
  ok(get.status !== 200, 'Código de acesso', 'GET respondeu 200 (esperado recusar)');
}

// ------------------------------------------------------------------------------------------
// 6. Funções do servidor: o n8n só entra com a chave dele, e criar acesso exige login de admin.
// ------------------------------------------------------------------------------------------
{
  const n8n = '/functions/v1/cobrancas-automaticas';
  for (const [rotulo, cab] of [
    ['sem a chave do n8n', {}],
    ['com chave errada', { 'x-chave-n8n': codigoAleatorio() }],
    ['com a chave pública do site', { 'x-chave-n8n': CHAVE, Authorization: `Bearer ${CHAVE}` }],
  ]) {
    for (const acao of ['fila', 'liberacoes', 'resumo']) {
      const r = await chamar(n8n, { metodo: 'POST', corpo: { acao }, cabecalhos: cab });
      ok(r.status === 401 || r.status === 403, 'n8n', `${acao} ${rotulo}: respondeu ${r.status}`);
    }
  }
  const acessos = '/functions/v1/gerenciar-acesso';
  for (const [rotulo, cab] of [['sem login', {}], ['com a chave pública no lugar do login', { Authorization: `Bearer ${CHAVE}` }]]) {
    for (const corpo of [
      { acao: 'criar', nome: 'Teste Seguranca', email: 'teste-seguranca@example.com', perfil: 'admin', destino: SITE },
      { acao: 'enviar', usuario_id: randomUUID() },
      { acao: 'link', usuario_id: randomUUID() },
    ]) {
      const r = await chamar(acessos, { metodo: 'POST', corpo, cabecalhos: cab });
      ok(r.status === 401 || r.status === 403, 'Acessos', `${corpo.acao} ${rotulo}: respondeu ${r.status}`);
    }
  }
}

// ------------------------------------------------------------------------------------------
// 7. Site publicado: nenhuma chave secreta no código que vai para o navegador.
// ------------------------------------------------------------------------------------------
{
  const pagina = await chamar(SITE, { comChave: false });
  ok(pagina.status === 200, 'Site', `não abriu (${pagina.status})`);
  const scripts = [...pagina.texto.matchAll(/(?:src|href)="([^"]+\.js)"/g)].map((m) => new URL(m[1], SITE).href);
  ok(scripts.length > 0, 'Site', 'não achei os arquivos do site para conferir');
  for (const s of scripts) {
    const js = (await chamar(s, { comChave: false })).texto;
    ok(!/sb_secret_[A-Za-z0-9_-]{10,}/.test(js), 'Site', `${s} contém chave secreta (sb_secret_)`);
    ok(!/c2VydmljZV9yb2xl|"role"\s*:\s*"service_role"/.test(js), 'Site', `${s} contém chave service_role`);
    ok(!/CHAVE_N8N|x-chave-n8n/.test(js), 'Site', `${s} menciona a chave do n8n`);
  }
}

// ------------------------------------------------------------------------------------------
console.log(`Verificações: ${verificacoes}`);
if (falhas.length) {
  console.log(`\n${falhas.length} falha(s):`);
  for (const f of falhas) console.log(` - ${f}`);
  process.exit(1);
}
console.log('Nenhuma falha encontrada.');
