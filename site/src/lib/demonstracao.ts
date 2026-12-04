// Modo demonstração do "Ver como": as telas de cada perfil com dados fictícios, que existem só no navegador.
// Quando está ligado, as consultas ao banco são respondidas aqui (nada vai ao servidor, a não ser o login)
// e toda tentativa de gravar volta com "Modo demonstração: nada é gravado".
// As tabelas de configuração (tipos de documento, itens da medição, regras, formulário da homologação) são cópias
// do cadastro real, sem dado de pessoa; empresas, obras e colaboradores são inventados.
import referencia from './demoReferencia.json';
import avaliacaoPadrao from './avaliacaoPadrao.json';

export type ModoDemo = 'fornecedor' | 'homologacao' | 'tst' | 'engenharia' | 'suprimentos';
export const NOMES_DEMO: Record<ModoDemo, string> = {
  fornecedor: 'Fornecedor',
  homologacao: 'Fornecedor em homologação',
  tst: 'TST da obra',
  engenharia: 'Engenharia da obra',
  suprimentos: 'Suprimentos',
};

const CHAVE = 'portal-demonstracao';
export const MENSAGEM_DEMO = 'Modo demonstração: nada é gravado';

export function lerModoDemo(): ModoDemo | null {
  try {
    const v = window.sessionStorage.getItem(CHAVE);
    return v && v in NOMES_DEMO ? (v as ModoDemo) : null;
  } catch {
    return null;
  }
}
export function ligarDemo(modo: ModoDemo) {
  window.sessionStorage.setItem(CHAVE, modo);
}
export function desligarDemo() {
  try {
    window.sessionStorage.removeItem(CHAVE);
  } catch {
    // sem armazenamento: nada a desligar
  }
}

// ------------------------------------------------------------------ Datas relativas a hoje

const DIA = 86400000;
const hoje = new Date();
const iso = (d: Date) => d.toISOString().slice(0, 10);
const dias = (n: number) => iso(new Date(hoje.getTime() + n * DIA));
const quando = (n: number) => new Date(hoje.getTime() + n * DIA).toISOString();
const mes = (n: number) => iso(new Date(Date.UTC(hoje.getUTCFullYear(), hoje.getUTCMonth() + n, 1)));

// ------------------------------------------------------------------ Cadastro fictício

const O1 = 'd0000000-0000-4000-8000-000000000001';
const O2 = 'd0000000-0000-4000-8000-000000000002';
const obras = [
  { id: O1, nome: 'RESIDENCIAL EXEMPLO', ativa: true, situacao: 'ativa', emails_engenharia: null },
  { id: O2, nome: 'LOTEAMENTO DEMONSTRAÇÃO', ativa: true, situacao: 'ativa', emails_engenharia: null },
];
const nomeObra = (id: string) => obras.find((o) => o.id === id)?.nome ?? '';

const E1 = 'd1000000-0000-4000-8000-000000000001';
const E2 = 'd1000000-0000-4000-8000-000000000002';
const E3 = 'd1000000-0000-4000-8000-000000000003';
const E4 = 'd1000000-0000-4000-8000-000000000004';
const empresas = [
  { id: E1, razao_social: 'ELÉTRICA EXEMPLO LTDA', cnpj: '11111111000191', obras: [O1, O2], homologacao: 'homologada', codigo_bp: '100001', portal_liberado_em: quando(-200), tipos: ['mao_de_obra'] },
  { id: E2, razao_social: 'PINTURAS MODELO LTDA', cnpj: '22222222000182', obras: [O1], homologacao: 'anterior', codigo_bp: '100002', portal_liberado_em: quando(-300), tipos: ['mao_de_obra'] },
  { id: E3, razao_social: 'TERRAPLENAGEM AMOSTRA LTDA', cnpj: '33333333000173', obras: [O2], homologacao: 'anterior', codigo_bp: null, portal_liberado_em: quando(-150), tipos: ['locacao_com_operador'] },
  { id: E4, razao_social: 'HIDRÁULICA NOVA LTDA', cnpj: '44444444000164', obras: [] as string[], homologacao: 'enviada', codigo_bp: null, portal_liberado_em: null, tipos: ['mao_de_obra'] },
].map((e) => ({ ...e, exige_colaboradores: true, exige_mensal: true, categorias: e.id === E3 ? ['terraplenagem', 'locacao_maquinas'] : e.id === E2 ? ['pintura'] : e.id === E1 ? ['instalacoes_eletricas', 'rede_eletrica'] : ['instalacoes_hidraulicas'] }));

// Categorias de serviço como na migração 068.
const categoriasServico = [
  'Terraplenagem', 'Pavimentação', 'Drenagem', 'Redes de água e esgoto', 'Rede elétrica e iluminação pública', 'Instalações elétricas',
  'Instalações hidráulicas', 'Alvenaria e estrutura', 'Concreto, fôrmas e armação', 'Muros e cercamento', 'Pintura', 'Paisagismo',
  'Sinalização viária', 'Topografia', 'Sondagem e geotecnia', 'Projetos de engenharia', 'Laudos e consultoria',
  'Locação de máquinas e equipamentos', 'Transporte e frete', 'Materiais de construção', 'Limpeza e conservação', 'Segurança patrimonial e portaria',
].map((nome, i) => ({
  codigo: ['terraplenagem', 'pavimentacao', 'drenagem', 'agua_esgoto', 'rede_eletrica', 'instalacoes_eletricas', 'instalacoes_hidraulicas',
    'alvenaria_estrutura', 'concreto_formas', 'muros_cercamento', 'pintura', 'paisagismo', 'sinalizacao', 'topografia', 'sondagem', 'projetos',
    'laudos_consultoria', 'locacao_maquinas', 'transporte', 'materiais', 'limpeza', 'seguranca_portaria'][i],
  nome, ordem: i + 1, ativo: true,
}));

// Tipos de fornecedor como na migração 065.
const tiposFornecedor = ([
  ['mao_de_obra', 'Mão de obra na obra', 'Empreiteiro ou prestador com equipe trabalhando na obra.', true, true],
  ['locacao_com_operador', 'Locação de equipamento com operador', 'Máquina ou equipamento que vem com operador. Só os operadores entram no portal.', true, true],
  ['servico_tecnico', 'Serviço técnico', 'Projeto, laudo, sondagem, topografia, consultoria. Cadastra quem vai à obra.', true, false],
  ['locacao_sem_operador', 'Locação sem operador', 'Equipamento, andaime, container ou ferramenta sem operador da empresa.', false, false],
  ['material', 'Material', 'Fornecimento de material ou produto, sem equipe na obra.', false, false],
] as [string, string, string, boolean, boolean][]).map(([codigo, nome, descricao, colaboradores, mensal], i) => ({ codigo, nome, descricao, colaboradores, mensal, ordem: i + 1, personalizado: false, ativo: true }));
const empresa = (id: string) => empresas.find((e) => e.id === id)!;

type SitDoc = 'vigente' | 'a_vencer' | 'vencido' | 'nao_enviado' | 'devolvido' | 'em_analise';
const DOCS_COLABORADOR = ['rg_cpf', 'ctps', 'ficha_registro', 'esocial', 'aso', 'os', 'epi', 'nr06', 'nr18', 'nr35'];
const DOCS_EMPRESA = ['cartao_cnpj', 'seguro_vida', 'pgr', 'pcmso', 'ltcat'];

type Pessoa = {
  id: string; nome: string; funcao: string; empresa: string; obra: string;
  status: 'liberado' | 'pendente_fornecedor' | 'em_analise' | 'aprovado_admin';
  docs: Partial<Record<string, SitDoc>>; integracao: number | null;
};
const pessoa = (n: number, nome: string, funcao: string, emp: string, obra: string, status: Pessoa['status'], docs: Pessoa['docs'] = {}, integracao: number | null = -60): Pessoa => ({
  id: `d2000000-0000-4000-8000-0000000000${String(n).padStart(2, '0')}`, nome, funcao, empresa: emp, obra, status, docs, integracao,
});
const pessoas: Pessoa[] = [
  pessoa(1, 'ANDRÉ EXEMPLO SOUZA', 'ELETRICISTA', E1, O1, 'liberado'),
  pessoa(2, 'BRUNO DEMONSTRAÇÃO LIMA', 'AJUDANTE DE ELETRICISTA', E1, O1, 'pendente_fornecedor', { aso: 'vencido', nr35: 'nao_enviado' }, null),
  pessoa(3, 'CARLOS MODELO PEREIRA', 'ELETRICISTA', E1, O2, 'em_analise', { aso: 'em_analise', nr18: 'em_analise', epi: 'em_analise' }, null),
  pessoa(4, 'DIEGO AMOSTRA ROCHA', 'ENCARREGADO DE ELÉTRICA', E1, O2, 'liberado', { nr18: 'a_vencer' }, -330),
  pessoa(5, 'EDUARDO EXEMPLO DIAS', 'PINTOR', E2, O1, 'liberado'),
  pessoa(6, 'FÁBIO MODELO ALVES', 'PINTOR', E2, O1, 'aprovado_admin', {}, null),
  pessoa(7, 'GUSTAVO DEMONSTRAÇÃO REIS', 'OPERADOR DE MÁQUINA', E3, O2, 'liberado', { nr12: 'vigente' }),
  pessoa(8, 'HENRIQUE AMOSTRA COSTA', 'MOTORISTA', E3, O2, 'pendente_fornecedor', { aso: 'devolvido' }, null),
];
const alocacaoId = (p: Pessoa) => p.id.replace('d2', 'd3');

type Tipo = { codigo: string; nome: string; grupo: string; area: string; impeditivo: boolean; validade_dias: number | null };
const tipos = new Map<string, Tipo>((referencia.tipos_documento as unknown as Tipo[]).map((t) => [t.codigo, t]));
const nomeTipo = (c: string) => tipos.get(c)?.nome ?? c;

function vencimentoDe(s: SitDoc, indice: number): string | null {
  if (s === 'vencido') return dias(-12);
  if (s === 'a_vencer') return dias(18);
  if (s === 'nao_enviado' || s === 'devolvido' || s === 'em_analise') return null;
  return dias(120 + indice * 9);
}

function pendenciasDe(p: Pessoa) {
  const docsEmpresa = DOCS_EMPRESA.map((c) => ({ c, s: (p.empresa === E3 && c === 'seguro_vida' ? 'a_vencer' : 'vigente') as SitDoc }));
  const docsColab = DOCS_COLABORADOR.map((c) => ({ c, s: (p.docs[c] ?? 'vigente') as SitDoc }));
  const integ: SitDoc = p.integracao === null ? 'nao_enviado' : p.integracao < -300 ? 'a_vencer' : 'vigente';
  return [...docsEmpresa, ...docsColab, { c: 'integracao', s: integ }].map(({ c, s }, i) => {
    const t = tipos.get(c);
    const venc = c === 'integracao' && p.integracao !== null ? dias(p.integracao + 365) : vencimentoDe(s, i);
    return {
      alocacao_id: alocacaoId(p), obra_id: p.obra, colaborador_id: p.id, empresa_id: p.empresa,
      tipo_codigo: c, documento: nomeTipo(c), grupo: t?.grupo ?? 'colaborador', area: t?.area ?? 'adm', impeditivo: t?.impeditivo ?? true,
      vencimento: venc, dias_para_vencer: venc ? Math.round((new Date(venc).getTime() - hoje.getTime()) / DIA) : null,
      status_envio_aberto: s === 'em_analise' ? 'em_analise' : s === 'devolvido' ? 'devolvido' : null,
      motivo_devolucao: s === 'devolvido' ? 'Documento ilegível, envie de novo' : null,
      situacao: s,
    };
  });
}
const vPendencias = pessoas.flatMap(pendenciasDe);

const vAlocacoes = pessoas.map((p) => {
  const pend = vPendencias.filter((x) => x.alocacao_id === alocacaoId(p));
  const abertas = pend.filter((x) => ['nao_enviado', 'devolvido', 'vencido'].includes(x.situacao));
  return {
    alocacao_id: alocacaoId(p), status: p.status, obra_id: p.obra, obra: nomeObra(p.obra), colaborador_id: p.id, colaborador: p.nome,
    funcao: p.funcao, empresa_id: p.empresa, empresa: empresa(p.empresa).razao_social, inicio_conferencia: quando(-20),
    aprovado_admin_em: ['liberado', 'aprovado_admin'].includes(p.status) ? quando(-15) : null,
    validado_tst_em: p.status === 'liberado' ? quando(-14) : null,
    data_integracao: p.integracao === null ? null : dias(p.integracao), vencimento_integracao: p.integracao === null ? null : dias(p.integracao + 365),
    impeditivos_pendentes: abertas.filter((x) => x.impeditivo).length, pendentes_adm: abertas.filter((x) => x.area !== 'sst').length,
    pendentes_sst: abertas.filter((x) => x.area === 'sst').length, devolvidos: pend.filter((x) => x.situacao === 'devolvido').length,
    em_analise: pend.filter((x) => x.situacao === 'em_analise').length, a_vencer: pend.filter((x) => x.situacao === 'a_vencer').length,
    bloqueado: false, bloqueio_motivo: null, pendencia_prazo: null,
  };
});

const colaboradores = pessoas.map((p, i) => ({
  id: p.id, empresa_id: p.empresa, nome: p.nome, cpf: `0000000000${i}`.slice(-11), funcao_id: null, funcao_texto: p.funcao, funcoes: { nome: p.funcao },
  situacao: 'ativo', pendencia_cadastro: null, data_admissao: dias(-400 + i * 30), data_nascimento: `199${i}-0${(i % 9) + 1}-15`,
  data_desligamento: null, rescisao_exigida: false, bloqueado: false, bloqueio_motivo: null, bloqueado_em: null, origem: 'portal',
}));

// Medição dos últimos meses, por empresa e obra.
const tiposMedicao = referencia.tipos_medicao as unknown as { codigo: string; ativo: boolean }[];
type MedDemo = { id: string; empresa: string; obra: string; comp: string; status: 'aprovada' | 'em_analise' | 'pendente_fornecedor' | 'aberta' };
const meds: MedDemo[] = [];
let nMed = 0;
for (const e of [E1, E2, E3])
  for (const o of empresa(e).obras)
    [-3, -2, -1].forEach((m) => {
      nMed += 1;
      const status = m < -1 ? 'aprovada' : e === E1 && o === O1 ? 'em_analise' : e === E3 ? 'pendente_fornecedor' : 'aprovada';
      meds.push({ id: `d4000000-0000-4000-8000-0000000000${String(nMed).padStart(2, '0')}`, empresa: e, obra: o, comp: mes(m), status });
    });
const prazoDaComp = (c: string) => iso(new Date(Date.UTC(Number(c.slice(0, 4)), Number(c.slice(5, 7)), 25)));
const toleranciaDaComp = (c: string) => iso(new Date(Date.UTC(Number(c.slice(0, 4)), Number(c.slice(5, 7)), 30)));
function itensDe(m: MedDemo) {
  return tiposMedicao.filter((t) => t.ativo).map((t, i) => {
    const status = m.status === 'aprovada' ? (t.codigo === 'rescisao' || t.codigo === 'adiantamento' ? 'nao_aplica' : 'aprovado')
      : m.status === 'em_analise' ? (i % 4 === 0 ? 'em_analise' : 'aprovado')
      : i % 3 === 0 ? 'devolvido' : i % 3 === 1 ? 'nao_enviado' : 'aprovado';
    return {
      id: `${m.id.slice(0, 30)}${String(i).padStart(6, '0')}`, medicao_id: m.id, tipo_codigo: t.codigo, status, versao: status === 'nao_enviado' ? 0 : 1,
      justificativa: null, motivo_devolucao: status === 'devolvido' ? 'Arquivo do mês errado, envie o do mês certo' : null,
      enviado_em: status === 'nao_enviado' || status === 'nao_aplica' ? null : quando(-10), analisado_em: status === 'aprovado' ? quando(-5) : null,
      medicoes_arquivos: [],
    };
  });
}
const medicoesItens = meds.flatMap(itensDe);
const vMedicoes = meds.map((m) => {
  const itens = medicoesItens.filter((i) => i.medicao_id === m.id);
  const e = empresa(m.empresa);
  return {
    id: m.id, empresa_id: e.id, empresa: e.razao_social, cnpj: e.cnpj, email_cobranca: null, obra_id: m.obra, obra: nomeObra(m.obra), competencia: m.comp,
    prazo: prazoDaComp(m.comp), status: m.status, primeiro_envio_em: m.status === 'aberta' ? null : quando(-12), enviada_em: m.status === 'aberta' ? null : quando(-12),
    conferente: m.status === 'aprovada' ? 'Exemplo' : null, ultima_analise_em: m.status === 'aprovada' ? quando(-5) : null, ultima_cobranca_em: null, observacao: null,
    origem: 'portal', qtd_colaboradores: pessoas.filter((p) => p.empresa === e.id && p.obra === m.obra).length, entregue_no_prazo: m.status === 'aprovada',
    retida: false, em_atraso: m.status === 'pendente_fornecedor', tolerancia: toleranciaDaComp(m.comp), prazo_combinado: null, prazo_combinado_obs: null,
    itens_pendentes: itens.filter((i) => i.status === 'nao_enviado' || i.status === 'devolvido').length,
    itens_em_analise: itens.filter((i) => i.status === 'em_analise').length, itens_devolvidos: itens.filter((i) => i.status === 'devolvido').length,
    colaboradores_pendentes: 0, dispensada_em: null, motivo_dispensa: null, dispensada_por: null,
  };
});

function painelObra(obraId: string) {
  return {
    obra: nomeObra(obraId),
    colaboradores: pessoas.filter((p) => p.obra === obraId).map((p) => {
      const pend = vPendencias.filter((x) => x.alocacao_id === alocacaoId(p));
      const a = vAlocacoes.find((x) => x.alocacao_id === alocacaoId(p))!;
      return {
        alocacao_id: a.alocacao_id, colaborador: p.nome, funcao: p.funcao, empresa_id: p.empresa, empresa: a.empresa, status: p.status,
        data_integracao: a.data_integracao, vencimento_integracao: a.vencimento_integracao, liberado_em: a.validado_tst_em, bloqueado: false, bloqueio_motivo: null,
        fornecedor_bloqueado: a.empresa_id === E3, fornecedor_bloqueio_motivo: a.empresa_id === E3 ? 'Documento de seguro adulterado na medição' : null,
        pendencias: pend.filter((x) => ['nao_enviado', 'devolvido', 'vencido', 'em_analise'].includes(x.situacao))
          .map((x) => ({ documento: x.documento, grupo: x.grupo, situacao: x.situacao, vencimento: x.vencimento })),
        a_vencer: pend.filter((x) => x.situacao === 'a_vencer').map((x) => ({ documento: x.documento, grupo: x.grupo, vencimento: x.vencimento! })),
      };
    }),
    medicoes: vMedicoes.filter((m) => m.obra_id === obraId).map((m) => ({
      id: m.id, empresa_id: m.empresa_id, empresa: m.empresa, cnpj: m.cnpj, obra: m.obra, origem: 'portal', competencia: m.competencia, prazo: m.prazo,
      tolerancia: m.tolerancia, status: m.status, retida: false, em_atraso: m.em_atraso, prazo_combinado: null, primeiro_envio_em: m.primeiro_envio_em,
      ultima_analise_em: m.ultima_analise_em, dispensada: false, motivo_dispensa: null,
      itens_pendentes: medicoesItens.filter((i) => i.medicao_id === m.id && (i.status === 'nao_enviado' || i.status === 'devolvido')).map((i) => i.tipo_codigo),
    })),
    integracoes: [
      { id: 'd5000000-0000-4000-8000-000000000001', data: dias(3), horario: '07:30', local: 'Canteiro', responsavel: 'TST Exemplo', concluida_em: null, participantes: 2, presentes: 0 },
    ],
  };
}

const empresasComObras = empresas.filter((e) => e.portal_liberado_em).map((e) => ({
  ...e, ativa: true, origem: 'portal', email_acesso: `contato@${e.razao_social.split(' ')[0].toLowerCase()}.exemplo`, email_contato: null,
  empresas_obras: e.obras.map((o) => ({ obra_id: o, subcontratada: false, ativo: true, empresa_principal_id: null, obras: { nome: nomeObra(o), ativa: true } })),
  contratos_fornecedor: [],
}));

const docsEmpresa = empresas.flatMap((e) => DOCS_EMPRESA.map((c, i) => ({
  empresa_id: e.id, colaborador_id: null, tipo_codigo: c, vencimento: e.id === E3 && c === 'seguro_vida' ? dias(18) : dias(150 + i * 20),
  situacao: e.id === E3 && c === 'seguro_vida' ? 'a_vencer' : 'vigente',
})));

// ------------------------------------------------------------------ Homologação (fornecedor novo e Suprimentos)

const dadosHomologacao = {
  razao_social: 'HIDRÁULICA NOVA LTDA', ramo: 'Instalações hidráulicas', endereco: 'Rua Exemplo', numero: '100', bairro: 'Centro', cep: '15000-000',
  cidade: 'São José do Rio Preto', estado: 'SP', telefone: '(17) 0000-0000', contato: 'Responsável Exemplo', email_empresa: 'contato@hidraulica.exemplo',
  banco: 'Banco Exemplo', agencia: '0001', conta: '12345-6', email: 'contato@hidraulica.exemplo',
  referencias: [{ empresa: 'Construtora Exemplo', contato: 'Fulano', telefone: '(17) 0000-0001', email: '', endereco: '', cidade: 'São José do Rio Preto', estado: 'SP' }],
};
const docsHomologacao = [
  { id: 'd6000000-0000-4000-8000-000000000001', tipo: 'contrato_social', data_emissao: dias(-60), vencimento: null, status: 'aprovado', motivo: null, arquivos: [{ caminho: 'demo', nome: 'contrato_social.pdf' }], enviado_em: quando(-6), analisado_por: 'Suprimentos Exemplo', analisado_em: dias(-4) },
  { id: 'd6000000-0000-4000-8000-000000000002', tipo: 'cartao_cnpj', data_emissao: dias(-10), vencimento: dias(170), status: 'em_analise', motivo: null, arquivos: [{ caminho: 'demo', nome: 'cartao_cnpj.pdf' }], enviado_em: quando(-6) },
  { id: 'd6000000-0000-4000-8000-000000000009', tipo: 'pgr', data_emissao: dias(-40), vencimento: dias(325), status: 'em_analise', motivo: null, arquivos: [{ caminho: 'demo', nome: 'pgr_hidraulica.pdf' }], enviado_em: quando(-2) },
  { id: 'd6000000-0000-4000-8000-000000000003', tipo: 'crf_fgts', data_emissao: dias(-40), vencimento: dias(-10), status: 'devolvido', motivo: 'Certidão vencida, envie a atual', arquivos: [{ caminho: 'demo', nome: 'crf.pdf' }], enviado_em: quando(-6) },
];
const minhaHomologacao = [{ empresa_id: E4, razao_social: 'HIDRÁULICA NOVA LTDA', cnpj: '44444444000164', situacao: 'devolvida', liberado: false, tipos: ['mao_de_obra'], categorias: ['instalacoes_hidraulicas'], dados: dadosHomologacao, motivo: 'Confira o CRF do FGTS.', enviada_em: dias(-6), documentos: docsHomologacao }];
const listaHomologacoes = [
  { empresa_id: E4, razao_social: 'HIDRÁULICA NOVA LTDA', cnpj: '44444444000164', situacao: 'enviada', email: 'contato@hidraulica.exemplo', convidada_em: dias(-12), enviada_em: dias(-6), decidida_em: null, tipos: ['mao_de_obra'], liberado_em: null, codigo_bp: null, tem_acesso: true, contratos: 0, docs_em_analise: 1, docs_devolvidos: 1, obras_previstas: ['RESIDENCIAL EXEMPLO'] },
];
const detalheHomologacao = {
  empresa_id: E4, razao_social: 'HIDRÁULICA NOVA LTDA', cnpj: '44444444000164', situacao: 'enviada', codigo_bp: null, tipos: ['mao_de_obra'], categorias: ['instalacoes_hidraulicas'], liberado_em: null, email: 'contato@hidraulica.exemplo',
  dados: dadosHomologacao, qualificacao: null, comentarios: null, responsavel: null, motivo: null, convidada_em: dias(-12), enviada_em: dias(-6), decidida_em: null,
  decidida_por: null, obras_previstas: [{ id: O1, nome: 'RESIDENCIAL EXEMPLO' }], documentos: docsHomologacao, contratos: [], obras_ativas: obras.map((o) => ({ id: o.id, nome: o.nome })),
};
const dadosCadastro = {
  nome_fantasia: 'Exemplo', ramo: 'Instalações', praca: 'Noroeste paulista', inscricao_estadual: '123456789110', endereco: 'Rua Exemplo', numero: '120', bairro: 'Centro',
  cep: '15000-000', cidade: 'São José do Rio Preto', estado: 'SP', contato: 'Responsável Exemplo', telefone: '(17) 0000-0000', email_empresa: 'contato@empresa.exemplo',
  banco: 'Banco Exemplo', agencia: '0001', conta: '12345-6',
};
const fornecedoresCadastro = empresasComObras.map((e) => ({
  empresa_id: e.id, razao_social: e.razao_social, cnpj: e.cnpj, ativa: true, homologacao: e.homologacao, codigo_bp: e.codigo_bp, liberado_em: e.portal_liberado_em,
  tipos: e.tipos, categorias: e.categorias, etiquetas: e.id === E1 ? ['preferencial'] : e.id === E3 ? ['so_emergencia', 'em_avaliacao'] : [], exige_colaboradores: e.exige_colaboradores, exige_mensal: e.exige_mensal,
  situacao: e.id === E3 ? 'bloqueado' : 'ativo', situacao_motivo: e.id === E3 ? 'Documento de seguro adulterado na medição' : null,
  situacao_em: e.id === E3 ? dias(-3) : null, situacao_por: e.id === E3 ? 'Suprimentos Exemplo' : null,
  email_acesso: e.email_acesso, emails_contato: e.id === E1 ? 'financeiro@eletrica.exemplo' : null, dados: dadosCadastro,
  receita: e.id === E4 ? null : { situacao: 'ATIVA', consultada_em: quando(-1), aviso: null, situacao_desde: '03/11/2015', abertura: '03/11/2015', cnae: '4321-5/00 Instalação e manutenção elétrica' },
  subcontratada: false, obras: e.obras.map(nomeObra), contratos_ativos: e.codigo_bp ? 1 : 0, proximo_termino: e.codigo_bp ? dias(90) : null,
  documentos: docsEmpresa.filter((d) => d.empresa_id === e.id).map((d) => ({ nome: nomeTipo(d.tipo_codigo), situacao: d.situacao, vencimento: d.vencimento, impeditivo: true })),
  certidoes: [], colaboradores: {
    em_obra: pessoas.filter((p) => p.empresa === e.id).length, liberados: pessoas.filter((p) => p.empresa === e.id && p.status === 'liberado').length,
    com_vencido: pessoas.filter((p) => p.empresa === e.id && Object.values(p.docs).includes('vencido')).length,
    com_vencendo: pessoas.filter((p) => p.empresa === e.id && Object.values(p.docs).includes('a_vencer')).length,
  },
}));

// Ficha de quem já está no portal (homologado ou anterior): documentos aprovados, contrato e histórico fictícios.
type TipoHomDemo = { codigo: string; ativo: boolean; obrigatorio: boolean; validade_dias: number | null; tipos_fornecedor?: string[] };
function detalheDe(id: unknown) {
  const e = empresasComObras.find((x) => x.id === id);
  if (!e || e.id === E4) return detalheHomologacao;
  const homologada = e.homologacao === 'homologada';
  const tiposHom = (referencia.homologacao_tipos as unknown as TipoHomDemo[]).filter((t) => t.ativo && (t.tipos_fornecedor ?? []).some((x) => e.tipos.includes(x)));
  const vencendo = tiposHom.find((t) => t.obrigatorio && t.validade_dias)?.codigo;
  const documentos = homologada
    ? tiposHom.filter((t) => t.obrigatorio).map((t, i) => ({
        id: `d6100000-0000-4000-8000-0000000000${String(i).padStart(2, '0')}`, tipo: t.codigo, data_emissao: dias(-240 + i), status: 'aprovado', motivo: null,
        vencimento: t.validade_dias ? (t.codigo === vencendo ? dias(9) : dias(60 + i * 10)) : null, arquivos: [{ caminho: 'demo', nome: `${t.codigo}.pdf` }],
        enviado_em: quando(-242), analisado_por: 'Suprimentos Exemplo', analisado_em: dias(-235),
      }))
    : [];
  const contratos = e.codigo_bp
    ? [{ id: `d6200000-0000-4000-8000-0000000000${e.id.slice(-2)}`, numero: `0${e.id.slice(-1)}5/2026`, codigo_bp: e.codigo_bp, inicio: dias(-200), termino: dias(e.id === E1 ? 25 : 160),
        arquivo: 'demo', arquivo_nome: 'contrato.pdf', situacao: 'ativo', obras: e.obras.map((o) => ({ id: o, nome: nomeObra(o) })) }]
    : [];
  return {
    empresa_id: e.id, razao_social: e.razao_social, cnpj: e.cnpj, situacao: e.homologacao, codigo_bp: e.codigo_bp, tipos: e.tipos, categorias: e.categorias,
    liberado_em: e.portal_liberado_em, email: e.email_acesso, dados: dadosCadastro, qualificacao: homologada ? { documentos: 'sim', missao: 'sim', certificacao: 'na' } : null,
    comentarios: null, responsavel: homologada ? 'Responsável Exemplo' : null, motivo: null, convidada_em: homologada ? dias(-250) : null, enviada_em: homologada ? dias(-240) : null,
    decidida_em: homologada ? dias(-230) : null, decidida_por: homologada ? 'Suprimentos Exemplo' : null, obras_previstas: [], documentos, contratos,
    obras_ativas: e.obras.map((o, i) => ({
      id: o, nome: nomeObra(o), numero_contrato: contratos[0]?.numero ?? null,
      pausa: e.id === E1 && i === 1 ? { id: 'pausa-1', inicio: dias(-75), volta_prevista: dias(10), motivo: 'Rede elétrica concluída. Volta na etapa de iluminação pública.', por: 'Suprimentos Exemplo', em: quando(-75) } : null,
    })),
  };
}
function historicoDe(id: unknown) {
  const e = empresasComObras.find((x) => x.id === id);
  if (!e) return [];
  const ev = (n: number, acao: string, detalhe: Record<string, unknown> = {}, tabela = 'empresas') => ({ em: quando(n), acao, tabela, detalhe, quem: 'Suprimentos Exemplo' });
  if (e.id === E4) return [ev(-6, 'homologacao_enviada', {}), ev(-12, 'convite_homologacao', { para: 'contato@hidraulica.exemplo' }), ev(-12, 'homologacao_cadastrada', {})];
  const lista = [
    ev(-5, 'cadastro_alterado', { campos: ['telefone', 'email_empresa'] }),
    ...(e.id === E3 ? [ev(-3, 'situacao_fornecedor_alterada', { de: 'ativo', para: 'bloqueado', motivo: 'Documento de seguro adulterado na medição' })] : []),
    ...(e.codigo_bp ? [ev(-200, 'contrato_registrado', { numero: `0${e.id.slice(-1)}5/2026` }, 'contratos_fornecedor')] : []),
    ...(e.homologacao === 'homologada'
      ? [ev(-200, 'portal_liberado'), ev(-230, 'homologada', { responsavel: 'Responsável Exemplo' }), ev(-240, 'homologacao_enviada'), ev(-250, 'convite_homologacao', { para: e.email_acesso })]
      : []),
  ];
  return lista.sort((a, b) => b.em.localeCompare(a.em));
}

// Notificações fictícias: o que é com o perfil aparece como "comigo", o resto para acompanhar.
function notificacoesDe(modo: ModoDemo) {
  const perfil = perfilDoModo(modo);
  const n = (chave: string, tipo: string, vez: string, titulo: string, dias: number, extra: Record<string, unknown> = {}) => ({
    chave, tipo, vez, titulo, desde: quando(-dias), detalhe: null, empresa_id: null, empresa: null, obra: null, ref: null, extra: null, ...extra,
    comigo: vez === perfil || vez === 'voce',
  });
  if (perfil === 'admin' || perfil === 'suprimentos') {
    return [
      n('sst-1', 'validar_sst', 'admin', 'Validar o PGR enviado na homologação', 2, {
        empresa_id: E4, empresa: 'HIDRÁULICA NOVA LTDA', ref: 'd6000000-0000-4000-8000-000000000009',
        detalhe: 'O Suprimentos só homologa depois da validação do administrativo.',
        extra: { documento: 'PGR (inventário de riscos)', data_emissao: dias(-40), vencimento: dias(325), validade_dias: 365, arquivos: [{ caminho: 'demo', nome: 'pgr_hidraulica.pdf' }] },
      }),
      n('sst-2', 'validar_sst', 'admin', 'Validar o PCMSO enviado na homologação', 2, {
        empresa_id: E4, empresa: 'HIDRÁULICA NOVA LTDA', ref: 'd6000000-0000-4000-8000-000000000010',
        extra: { documento: 'PCMSO', data_emissao: dias(-350), vencimento: dias(15), validade_dias: 365, arquivos: [{ caminho: 'demo', nome: 'pcmso.pdf' }] },
      }),
      n('hom-1', 'homologacao', 'suprimentos', 'Homologação enviada para análise', 6, { empresa_id: E4, empresa: 'HIDRÁULICA NOVA LTDA', detalhe: '1 documento para conferir; PGR e PCMSO aguardando o administrativo.' }),
      n('ctr-1', 'registrar_contrato', 'suprimentos', 'Homologado e sem contrato registrado', 0, {
        empresa_id: 'd1000000-0000-4000-8000-000000000005', empresa: 'ARTEFATOS EXEMPLO LTDA', detalhe: 'Sem o contrato, o administrativo não consegue liberar o portal.', extra: { codigo_bp: null, obras_ids: [] },
      }),
      n('volta-1', 'volta_prevista', 'suprimentos', 'Previsão de volta chegou: confirme se o fornecedor voltou à obra', 0, {
        empresa_id: E1, empresa: 'ELÉTRICA EXEMPLO LTDA', obra: nomeObra(O2), comigo: true,
        detalhe: 'Sem atuação desde ' + dias(-75).split('-').reverse().join('/') + '. Para reativar: cadastro revisado e contrato novo da obra.',
      }),
      n('lib-1', 'liberar_portal', 'admin', 'Homologado e com contrato: falta liberar o portal', 1, {
        empresa_id: 'd1000000-0000-4000-8000-000000000006', empresa: 'ESQUADRIAS MODELO LTDA', obra: nomeObra(O1), detalhe: 'Contrato 052/2026 registrado pelo Suprimentos.',
      }),
      n('ped-1', 'pedido_obra', 'suprimentos', 'Pedido para atuar em outra obra', 2, {
        empresa_id: E2, empresa: 'PINTURAS MODELO LTDA', obra: nomeObra(O2), ref: 'd6300000-0000-4000-8000-000000000001', detalhe: 'Equipe disponível a partir de dezembro',
        extra: { obra_id: O2, numero_contrato: null, codigo_bp: '100002' },
      }),
      ...(perfil === 'admin'
        ? [
            n('nc-1', 'nc_avaliar', 'voce', 'Resposta de não conformidade para avaliar', 0, {
              empresa_id: E1, empresa: 'ELÉTRICA EXEMPLO LTDA', obra: nomeObra(O1), ref: 'a1', detalhe: 'Os chuveiros estão aterrados adequadamente?',
              extra: { vistoria_id: 'demo', data_vistoria: dias(-7), local: 'Alojamento 01', descricao: 'Os chuveiros estão aterrados adequadamente?', prazo: dias(0), resposta: 'Aterramento feito nos dois alojamentos.', fotos: [], reaberta_antes: false },
            }),
            n('medc-1', 'medicao_conferir', 'admin', `Medição de ${mes(-1).slice(5, 7)}/${mes(-1).slice(0, 4)} para conferir`, 0, { empresa_id: E1, empresa: 'ELÉTRICA EXEMPLO LTDA', obra: nomeObra(O1), ref: 'd4000000-0000-4000-8000-000000000003' }),
          ]
        : []),
      ...(perfil === 'admin'
        ? [n('av-1', 'aviso_liberacao', 'admin', '1 colaborador liberado pelo TST ainda sem aviso', 1, {
            empresa_id: E1, empresa: 'ELÉTRICA EXEMPLO LTDA', obra: nomeObra(O1), detalhe: 'O e-mail de liberação vai ao fornecedor e ao TST da obra.', extra: { obra_id: O1, colaboradores: 1 },
          })]
        : []),
      ...(perfil === 'admin'
        ? [n('aj-1', 'ajuda', 'admin', 'Fornecedor Exemplo: "Como envio o ASO de um colaborador novo?"', 0, { ref: 'd8800000-0000-4000-8000-000000000001', empresa: 'ELÉTRICA EXEMPLO LTDA', detalhe: '2 mensagens sem resposta' })]
        : [n('aj-2', 'ajuda', 'voce', 'Resposta da Emais na Ajuda', 0, { detalhe: '"O contrato da Pinturas Modelo já foi assinado, pode registrar."' })]),
    ];
  }
  if (perfil === 'fornecedor' && modo === 'fornecedor') {
    return [
      n('aj-3', 'ajuda', 'voce', 'Resposta da Emais na Ajuda', 0, { detalhe: '"Pode enviar o ASO em Colaboradores, no nome da pessoa."' }),
      n('ped-2', 'pedido_obra', 'suprimentos', 'Seu pedido para atuar em outra obra', 2, { obra: nomeObra(O2), detalhe: 'Aguardando o Suprimentos registrar o contrato da obra.' }),
    ];
  }
  return perfil === 'fornecedor' ? [] : [n('aj-4', 'ajuda', 'voce', 'Resposta da Emais na Ajuda', 1, { detalhe: '"A integração de segunda foi remarcada para as 8h."' })];
}

const blocoVazio = { conformidade: null, vistorias: 0, ultima: null, meses: [], mais_nao: [] };

// ------------------------------------------------------------------ Respostas

type Linha = Record<string, unknown>;
// Fila da Análise de documentos (administrativo): documentos enviados e ainda não conferidos.
function filaAnaliseDemo(): Linha[] {
  const tipo = (c: string) => (referencia.tipos_documento as unknown as Linha[]).find((t) => t.codigo === c) ?? { nome: c };
  const emp = (id: string) => ({ razao_social: empresa(id).razao_social, cnpj: empresa(id).cnpj });
  const linha = (n: number, c: string, emp_id: string, pessoa: Pessoa | null, diasEnvio: number, emissao: number) => ({
    id: `d6400000-0000-4000-8000-0000000000${String(n).padStart(2, '0')}`, tipo_codigo: c, colaborador_id: pessoa?.id ?? null, empresa_id: emp_id, status: 'em_analise',
    data_emissao: dias(emissao), data_vencimento_informada: null, dispensado: false, dados: {}, enviado_em: quando(diasEnvio), aceite_lgpd_em: quando(diasEnvio),
    tipos_documento: tipo(c), empresas: emp(emp_id), colaboradores: pessoa ? { nome: pessoa.nome, cpf: '00000000000' } : null,
    arquivos: [{ id: `d6500000-0000-4000-8000-0000000000${String(n).padStart(2, '0')}`, caminho: 'demo', nome_original: `${c}.pdf`, tamanho_bytes: 180000 + n * 9000, tipo_mime: 'application/pdf', baixado_em: null, apagado_em: null }],
  });
  const p3 = pessoas[2];
  const p8 = pessoas[pessoas.length - 1];
  return [
    linha(1, 'aso', E1, p3, -3, -10), linha(2, 'nr18', E1, p3, -3, -40), linha(3, 'epi', E1, p3, -3, -5),
    linha(4, 'pgr', E1, null, -2, -60), linha(5, 'rg_cpf', p8.empresa, p8, -1, -900), linha(6, 'nr35', p8.empresa, p8, -1, -200),
  ];
}

const TABELAS: Record<string, (modo: ModoDemo) => Linha[]> = {
  documentos: (m) => (m === 'suprimentos' ? filaAnaliseDemo() : []),
  obras: () => obras,
  empresas: (m) => (m === 'fornecedor' ? empresasComObras.filter((e) => e.id === E1) : m === 'homologacao' ? [] : empresasComObras),
  empresas_obras: (m) => empresasComObras.filter((e) => m !== 'fornecedor' || e.id === E1).flatMap((e) => e.empresas_obras.map((eo) => ({ ...eo, empresa_id: e.id, empresas: { razao_social: e.razao_social } }))),
  v_alocacoes_resumo: (m) => vAlocacoes.filter((a) => m !== 'fornecedor' || a.empresa_id === E1),
  v_pendencias: (m) => vPendencias.filter((a) => m !== 'fornecedor' || a.empresa_id === E1),
  colaboradores: (m) => colaboradores.filter((c) => m !== 'fornecedor' || c.empresa_id === E1),
  v_documentos_atuais: (m) => docsEmpresa.filter((d) => m !== 'fornecedor' || d.empresa_id === E1),
  v_medicoes: (m) => vMedicoes.filter((x) => m !== 'fornecedor' || x.empresa_id === E1),
  medicoes_itens: () => medicoesItens,
  tipos_documento: () => referencia.tipos_documento as unknown as Linha[],
  tipos_medicao: () => referencia.tipos_medicao as unknown as Linha[],
  parametros: () => referencia.parametros as unknown as Linha[],
  homologacao_tipos: () => (referencia.homologacao_tipos as unknown as Linha[]).map((t) => ({ ...t, valida_admin: ['pgr', 'pcmso'].includes(String(t.codigo)) })),
  tipos_fornecedor: () => tiposFornecedor,
  categorias_servico: () => categoriasServico,
  homologacao_campos: () => referencia.homologacao_campos as unknown as Linha[],
  seg_modelos: () => referencia.seg_modelos as unknown as Linha[],
  funcoes: () => [...new Set(pessoas.map((p) => p.funcao))].map((nome, i) => ({ id: `d7000000-0000-4000-8000-0000000000${i}0`, nome })),
  usuarios: () => [],
  integracoes: (m) => (m === 'fornecedor' ? [] : [{
    id: 'd5000000-0000-4000-8000-000000000002', obra_id: O1, data: dias(0), horario: '07:30', local: 'Sala de integração do canteiro', responsavel: 'TST Exemplo',
    criado_em: quando(-2), concluida_em: null, cancelada_em: null, lista_pdf: null, instrutor_assinatura: null, instrutor_assinado_em: null, instrutor_codigo: null,
    integracoes_participantes: ['d3000000-0000-4000-8000-000000000001', 'd3000000-0000-4000-8000-000000000005'].map((alocacao_id) => ({
      alocacao_id, presente: null, assinatura: null, assinado_em: null, nao_assina: false, codigo_assinatura: null,
    })),
  }]),
  pedidos_obra: () => [{
    id: 'd6300000-0000-4000-8000-000000000001', empresa_id: E2, obra_id: O2, numero_contrato: null, observacao: 'Equipe disponível a partir de dezembro', situacao: 'pendente',
    pedido_em: quando(-2), analisado_em: null, motivo_recusa: null, empresas: { razao_social: 'PINTURAS MODELO LTDA', cnpj: '22222222000182' }, obras: { nome: nomeObra(O2) },
    usuarios: { nome: 'Fornecedor Exemplo', email: 'contato@pinturas.exemplo' },
  }],
};


// ------------------------------------------------------------------ Avaliação mensal de fornecedores

const AV_ABERTA = mes(-1); // em avaliação, prazo daqui a alguns dias
const AV_FECHADA = mes(-2); // resultado já visível ao fornecedor
const avCfg = avaliacaoPadrao as unknown as { blocos: { codigo: string; nome: string; descricao: string; area: string; peso: number; perguntas?: { codigo: string; grupo: string; texto: string; ativa: boolean }[] }[]; escala: unknown[]; faixas: { codigo: string; nome: string; minimo: number; acao: string; exige_plano: boolean; critica: boolean }[]; tolerancia_zero: { bloco: string; itens: unknown[] }; calendario: { reabrir_dias: number } };
const faixaDe = (m: number | null) => (m === null ? null : avCfg.faixas.find((f) => m >= f.minimo) ?? null);
type AvLinha = { e: string; o: string; exe: number | null; seg: number | null; doc: number | null; com: number | null };
const avNotas: Record<string, AvLinha[]> = {
  [AV_FECHADA]: [
    { e: E1, o: O1, exe: 6.0, seg: 5.2, doc: 6.7, com: 7.0 },
    { e: E1, o: O2, exe: 6.4, seg: 6.0, doc: 6.7, com: 7.0 },
    { e: E2, o: O1, exe: 9.2, seg: 9.0, doc: 10, com: 9.0 },
    { e: E3, o: O2, exe: 8.8, seg: 8.6, doc: 10, com: 8.0 },
  ],
  [AV_ABERTA]: [
    { e: E1, o: O1, exe: 7.6, seg: null, doc: 6.7, com: 9.0 },
    { e: E1, o: O2, exe: null, seg: 7.0, doc: 6.7, com: 9.0 },
    { e: E2, o: O1, exe: 9.4, seg: 9.2, doc: 10, com: 9.0 },
    { e: E3, o: O2, exe: null, seg: null, doc: 10, com: null },
  ],
};
const notaObra = (l: AvLinha) => {
  const v: [number | null, number][] = [[l.exe, 45], [l.seg, 30], [l.doc, 15], [l.com, 10]];
  const ok = v.filter(([n]) => n !== null) as [number, number][];
  return ok.length ? Math.round((ok.reduce((a, [n, p]) => a + n * p, 0) / ok.reduce((a, [, p]) => a + p, 0)) * 100) / 100 : null;
};
const notaMes = (c: string, e: string) => {
  const l = (avNotas[c] ?? []).filter((x) => x.e === e).map(notaObra).filter((n): n is number => n !== null);
  return l.length ? Math.round((l.reduce((a, b) => a + b, 0) / l.length) * 100) / 100 : null;
};
const mediaAte = (c: string, e: string) => {
  const ms = [AV_FECHADA, AV_ABERTA].filter((x) => x <= c);
  const l = ms.map((x) => notaMes(x, e)).filter((n): n is number => n !== null);
  return { media: l.length ? Math.round((l.reduce((a, b) => a + b, 0) / l.length) * 100) / 100 : null, meses: l.length };
};
const avCompetencias = () => [AV_ABERTA, AV_FECHADA].map((c) => ({ competencia: c, prazo: c === AV_ABERTA ? dias(6) : dias(-24), aberta: c === AV_ABERTA }));
const avPontosE1 = [
  { chave: `execucao:e4:${O1}`, bloco: 'execucao', bloco_nome: 'Execução e qualidade', area: 'engenharia', obra: nomeObra(O1), pergunta: 'Serviços entregues sem retrabalho.', nota: 4, comentario: 'Retrabalho em 2 postes da rua 3 por alinhamento fora do projeto.' },
  { chave: `seguranca:s1:${O1}`, bloco: 'seguranca', bloco_nome: 'Segurança do trabalho', area: 'tst', obra: nomeObra(O1), pergunta: 'EPIs e uniformes fornecidos e em boas condições de uso.', nota: 0, comentario: 'Dois colaboradores sem cinto de segurança no trabalho em altura.' },
];
const areaDe = (b: string) => avCfg.blocos.find((x) => x.codigo === b)?.area ?? 'engenharia';
function avListaDemo(modo: ModoDemo, args: Record<string, unknown>) {
  const area = modo === 'tst' ? 'tst' : modo === 'suprimentos' ? 'suprimentos' : 'engenharia';
  const c = String(args.p_competencia ?? '') || AV_ABERTA;
  const bloco = avCfg.blocos.find((b) => b.area === area)!;
  const linhas = avNotas[c] ?? [];
  const chave = area === 'engenharia' ? 'exe' : area === 'tst' ? 'seg' : 'com';
  const vistos = area === 'suprimentos' ? [...new Map(linhas.map((l) => [l.e, l])).values()] : linhas;
  return {
    area, ativa: true, competencias: avCompetencias(), competencia: c, abertura: c, prazo: c === AV_ABERTA ? dias(6) : dias(-24), aberta: c === AV_ABERTA,
    itens: vistos.map((l) => {
      const n = l[chave as 'exe'];
      const ant = mediaAte(AV_FECHADA, l.e);
      return {
        empresa_id: l.e, empresa: empresa(l.e).razao_social, obra_id: area === 'suprimentos' ? null : l.o, obra: area === 'suprimentos' ? null : nomeObra(l.o),
        bloco: bloco.codigo, bloco_nome: bloco.nome, peso: bloco.peso,
        situacao: n !== null ? 'enviada' : c === AV_ABERTA ? (l.e === E1 ? 'rascunho' : 'pendente') : 'nao_respondida',
        editavel: c === AV_ABERTA, ate: c === AV_ABERTA ? dias(6) : dias(-24), nota: n, atualizada_em: quando(-1), enviada_em: n !== null ? quando(-2) : null,
        iniciada_por: n === null && l.e === E1 ? usuarioDemo(modo).nome : null, enviada_por: n !== null ? usuarioDemo(modo).nome : null,
        media: c === AV_ABERTA ? ant.media : null, meses_media: c === AV_ABERTA ? ant.meses : 0, faixa: c === AV_ABERTA ? faixaDe(ant.media)?.codigo ?? null : null, tipos: empresa(l.e).tipos,
      };
    }),
  };
}
function avFormularioDemo(modo: ModoDemo, args: Record<string, unknown>) {
  const b = avCfg.blocos.find((x) => x.codigo === String(args.p_bloco)) ?? avCfg.blocos[0];
  const e = String(args.p_empresa);
  const ant = mediaAte(AV_FECHADA, e);
  const resp = e === E1 && b.codigo === 'execucao' ? { e1: { nota: 7 }, e2: { nota: 10 }, e3: { nota: 10 }, e4: { nota: 4, comentario: 'Retrabalho em 1 poste da rua 5.' } } : {};
  return {
    competencia: String(args.p_competencia), prazo: dias(6), editavel: String(args.p_competencia) === AV_ABERTA,
    empresa: empresa(e).razao_social, empresa_id: e, obra: args.p_obra ? nomeObra(String(args.p_obra)) : null, obra_id: args.p_obra ?? null,
    bloco: { codigo: b.codigo, nome: b.nome, descricao: b.descricao, area: b.area, peso: b.peso },
    perguntas: (b.perguntas ?? []).filter((p) => p.ativa), escala: avCfg.escala,
    tolerancia: avCfg.tolerancia_zero.bloco === b.codigo ? avCfg.tolerancia_zero.itens : [],
    resposta: Object.keys(resp).length ? { situacao: 'rascunho', respostas: resp, tolerancia: [], observacao: null, nota: null, iniciada_por: usuarioDemo(modo).nome, atualizada_por: usuarioDemo(modo).nome, atualizada_em: quando(-1), enviada_por: null, enviada_em: null } : null,
    contexto: {
      resultado_anterior: ant.media !== null ? { media: ant.media, meses_media: ant.meses, faixa: faixaDe(ant.media)?.codigo ?? null, faixa_nome: faixaDe(ant.media)?.nome ?? null } : null,
      nota_anterior: (avNotas[AV_FECHADA].find((l) => l.e === e) ?? null)?.[b.codigo === 'seguranca' ? 'seg' : b.codigo === 'comercial' ? 'com' : 'exe'] ?? null,
      pendencias_portal: e === E1 ? 1 : 0, ncs_abertas: 0, automatico: null,
      plano: e === E1 ? { situacao: 'aceito', competencia: AV_FECHADA, enviado_em: quando(-15), melhorias: null, itens: [
        { chave: avPontosE1[0].chave, o_que: 'Conferência topográfica antes da concretagem de cada base.', responsavel: 'Encarregado de obra', prazo: dias(-5) },
        { chave: avPontosE1[1].chave, o_que: 'Reciclagem de NR-35 e checagem diária do cinto pelo encarregado.', responsavel: 'Técnico de segurança da empresa', prazo: dias(-10) },
      ] } : null,
    },
  };
}
function avRankingDemo(c: string) {
  return [E2, E3, E1].map((e) => {
    const linhas = (avNotas[c] ?? []).filter((l) => l.e === e);
    const m = mediaAte(c, e);
    const ant = c === AV_ABERTA ? notaMes(AV_FECHADA, e) : null;
    return {
      empresa_id: e, empresa: empresa(e).razao_social, tipos: empresa(e).tipos, situacao_fornecedor: 'ativo',
      obras: linhas.map((l) => ({ obra_id: l.o, obra: nomeObra(l.o), nota: notaObra(l), blocos: { execucao: l.exe, seguranca: l.seg, documental: l.doc, comercial: l.com } })),
      nota: notaMes(c, e), media: m.media, meses_media: m.meses, faixa: faixaDe(m.media), tolerancia_zero: false,
      nota_anterior: ant, faixa_anterior: faixaDe(ant)?.codigo ?? null, critico: false, decisao: null,
      plano: e === E1 && c === AV_FECHADA ? { id: 'd8000000-0000-4000-8000-000000000001', situacao: 'enviado', enviado_em: quando(-3) } : null,
    };
  }).sort((a, b) => (b.media ?? -1) - (a.media ?? -1));
}
function avPainelDemo(args: Record<string, unknown>) {
  const c = String(args.p_competencia ?? '') || AV_ABERTA;
  const aberta = c === AV_ABERTA;
  return {
    ativa: true, pode_decidir: true, competencias: avCompetencias(), competencia: c, prazo: aberta ? dias(6) : dias(-24), aberta,
    blocos: avCfg.blocos.map((b) => ({ codigo: b.codigo, nome: b.nome, area: b.area, peso: b.peso })), faixas: avCfg.faixas, reabrir_dias: avCfg.calendario.reabrir_dias,
    ranking: avRankingDemo(c), media_anterior: aberta ? 7.6 : null,
    pendencias: aberta
      ? [{ area: 'engenharia', respondidas: 2, pendentes: 2, nao_respondidas: 0 }, { area: 'tst', respondidas: 2, pendentes: 2, nao_respondidas: 0 }, { area: 'suprimentos', respondidas: 2, pendentes: 1, nao_respondidas: 0 }]
      : [{ area: 'engenharia', respondidas: 4, pendentes: 0, nao_respondidas: 0 }, { area: 'tst', respondidas: 4, pendentes: 0, nao_respondidas: 0 }, { area: 'suprimentos', respondidas: 3, pendentes: 0, nao_respondidas: 0 }],
    nao_respondidas: [],
    planos: [{
      id: 'd8000000-0000-4000-8000-000000000001', empresa_id: E1, empresa: empresa(E1).razao_social, competencia: AV_FECHADA, situacao: 'enviado',
      itens: [{ chave: avPontosE1[0].chave, o_que: 'Conferência topográfica antes da concretagem de cada base.', responsavel: 'Encarregado de obra', prazo: dias(10) },
              { chave: avPontosE1[1].chave, o_que: 'Reciclagem de NR-35 e checagem diária do cinto pelo encarregado.', responsavel: 'Técnico de segurança da empresa', prazo: dias(7) }],
      melhorias: null, enviado_em: quando(-3), enviado_por: 'Fornecedor Exemplo', conferido_em: null, motivo_devolucao: null, pontos: avPontosE1,
    }],
  };
}
function avMeuResultadoDemo() {
  const c = AV_FECHADA;
  const m = mediaAte(c, E1);
  const f = faixaDe(m.media);
  return {
    competencias: [c], competencia: c,
    empresas: [{
      empresa_id: E1, empresa: empresa(E1).razao_social, nota: notaMes(c, E1), media: m.media, meses_media: m.meses, faixa: f, nota_anterior: null,
      obras: avNotas[c].filter((l) => l.e === E1).map((l) => ({
        obra: nomeObra(l.o), nota: notaObra(l),
        blocos: avCfg.blocos.map((b) => ({ codigo: b.codigo, nome: b.nome, peso: b.peso, area: { engenharia: 'Engenharia da obra', tst: 'Segurança do trabalho', suprimentos: 'Suprimentos', automatico: 'Calculado pelo portal' }[b.area], nota: { execucao: l.exe, seguranca: l.seg, documental: l.doc, comercial: l.com }[b.codigo] ?? null })),
      })),
      observacoes: [{ obra: nomeObra(O1), area: 'Segurança do trabalho', texto: 'Reforçar o uso do cinto no trabalho em altura e o DDS antes da frente de poste.' }],
      pontos: avPontosE1, plano_obrigatorio: !!f?.exige_plano, plano_prazo: dias(6), plano: null,
    }],
  };
}
function avHistoricoDemo(args: Record<string, unknown>) {
  const e = String(args.p_empresa);
  return {
    empresa: empresa(e).razao_social, situacao_fornecedor: 'ativo',
    meses: [AV_ABERTA, AV_FECHADA].map((c) => {
      const m = mediaAte(c, e);
      return {
        competencia: c, prazo: c === AV_ABERTA ? dias(6) : dias(-24), nota: notaMes(c, e), media: m.media, meses_media: m.meses, faixa: faixaDe(m.media), tolerancia_zero: false,
        obras: (avNotas[c] ?? []).filter((l) => l.e === e).map((l) => ({ obra: nomeObra(l.o), nota: notaObra(l), blocos: {} })),
        respostas: (avNotas[c] ?? []).filter((l) => l.e === e).flatMap((l) => ([['execucao', l.exe], ['seguranca', l.seg]] as [string, number | null][]).filter(([, n]) => n !== null).map(([b, n]) => ({
          bloco: b, area: areaDe(b), obra: nomeObra(l.o), situacao: 'enviada', nota: n, observacao: null, tolerancia: [],
          comentarios: e === E1 && c === AV_FECHADA && l.o === O1 ? [b === 'execucao' ? { pergunta: avPontosE1[0].pergunta, nota: 4, comentario: avPontosE1[0].comentario } : { pergunta: avPontosE1[1].pergunta, nota: 0, comentario: avPontosE1[1].comentario }] : null,
          enviada_por: b === 'execucao' ? 'Engenharia Exemplo' : 'TST Exemplo', enviada_em: quando(c === AV_ABERTA ? -2 : -30),
        }))),
        plano: e === E1 && c === AV_FECHADA ? { situacao: 'enviado', itens: [], melhorias: null, enviado_em: quando(-3), conferido_em: null, motivo_devolucao: null } : null,
        decisao: null,
      };
    }),
  };
}
function avConfigDemo() {
  return {
    pode_editar: true,
    situacao: { ativa: true, inicio: AV_FECHADA, ativada_em: quando(-60), ativada_por: 'Suprimentos Exemplo', pausada_em: null, pausada_por: null, ultimo_mes: AV_ABERTA },
    rascunho: { dados: avCfg, atualizado_em: quando(-60), atualizado_por: 'Suprimentos Exemplo' },
    vigente: { versao: 1, dados: avCfg, vale_desde: '2000-01-01', publicada_em: quando(-60), publicada_por: null },
    versoes: [{ versao: 1, vale_desde: '2000-01-01', observacao: 'Versão inicial, a partir do F.29 R02', publicada_em: quando(-60), publicada_por: null }],
    proxima_vigencia: mes(0),
  };
}

const RPCS: Record<string, (modo: ModoDemo, args: Record<string, unknown>) => unknown> = {
  avaliacao_contador: (m) => ({ ativa: true, area: m === 'homologacao' ? 'fornecedor' : m, pendentes: m === 'fornecedor' || m === 'homologacao' ? 0 : 2, planos: m === 'suprimentos' || m === 'fornecedor' ? 1 : 0 }),
  avaliacao_lista: (m, a) => avListaDemo(m, a),
  avaliacao_formulario: (m, a) => avFormularioDemo(m, a),
  avaliacao_painel: (_m, a) => avPainelDemo(a),
  avaliacao_historico_fornecedor: (_m, a) => avHistoricoDemo(a),
  avaliacao_meu_resultado: () => avMeuResultadoDemo(),
  avaliacao_config: () => avConfigDemo(),
  painel_obras: (m) => obras.filter((o) => m !== 'fornecedor' || empresa(E1).obras.includes(o.id)).map((o) => ({ id: o.id, nome: o.nome, situacao: 'ativa' })),
  painel_obra: (m, a) => {
    const p = painelObra(String(a.p_obra));
    if (m !== 'fornecedor') return p;
    return { ...p, colaboradores: p.colaboradores.filter((c) => c.empresa_id === E1), medicoes: p.medicoes.filter((x) => x.empresa_id === E1) };
  },
  minha_homologacao: (m) => {
    if (m === 'homologacao') return minhaHomologacao;
    if (m !== 'fornecedor') return [];
    const x = detalheDe(E1);
    return [{ empresa_id: E1, razao_social: x.razao_social, cnpj: x.cnpj, situacao: 'homologada', liberado: true, tipos: x.tipos, categorias: x.categorias, dados: x.dados, motivo: null, enviada_em: x.enviada_em, documentos: x.documentos }];
  },
  lista_homologacoes: () => listaHomologacoes,
  detalhe_homologacao: (_m, a) => detalheDe(a.p_empresa),
  fornecedores_cadastro: (_m, a) => (a.p_empresa ? fornecedoresCadastro.filter((f) => f.empresa_id === a.p_empresa) : fornecedoresCadastro),
  historico_fornecedor: (_m, a) => historicoDe(a.p_empresa),
  minhas_notificacoes: (m) => notificacoesDe(m),
  historico_cobrancas: () => [
    { id: 'a1', em: quando(0), tipo: 'vencimento_documento', titulo: 'ELÉTRICA EXEMPLO LTDA', para: 'contato@eletrica.exemplo', assunto: 'Documentos vencendo', corpo: 'Olá,\n\n2 documentos vencem em 30 dias. Envie os novos pelo portal.', situacao: 'enviada', erro: null, teste: false, canal: 'automatico' },
    { id: 'a2', em: quando(-1), tipo: 'cobranca_medicao', titulo: 'TERRAPLENAGEM AMOSTRA LTDA', para: 'contato@terraplenagem.exemplo', assunto: 'Medição de outubro: pagamento retido', corpo: 'Olá,\n\nA medição de outubro não foi aprovada no prazo e o pagamento está retido.', situacao: 'enviada', erro: null, teste: false, canal: 'automatico' },
    { id: 'a3', em: quando(-1), tipo: 'retencao_obra', titulo: 'LOTEAMENTO DEMONSTRAÇÃO', para: 'engenharia.obra@emais.exemplo', assunto: 'Aviso de retenção', corpo: 'Fornecedor com pagamento retido em outubro.', situacao: 'enviada', erro: null, teste: false, canal: 'automatico' },
    { id: 'a4', em: quando(-3), tipo: 'integracao_documentos', titulo: 'PINTURAS MODELO LTDA', para: null, assunto: 'Colaboradores sem liberação', corpo: 'Há colaborador parado há 4 dias úteis.', situacao: 'erro', erro: 'empresa sem e-mail cadastrado', teste: false, canal: 'automatico' },
    { id: 'm1', em: quando(-6), tipo: 'lembrete_medicao', titulo: 'ELÉTRICA EXEMPLO LTDA', para: 'contato@eletrica.exemplo', assunto: 'Lembrete: medição de outubro', corpo: 'O prazo da medição é dia 25.', situacao: 'aberta_no_outlook', erro: null, teste: false, canal: 'outlook' },
  ],
  fornecedores_a_regularizar: () => [
    { empresa_id: E3, razao_social: 'TERRAPLENAGEM AMOSTRA LTDA', cnpj: '33333333000173', homologacao: 'anterior', sem_bp: true, obras_sem_contrato: ['LOTEAMENTO DEMONSTRAÇÃO'], contratos_vencendo: [], certidoes: [] },
  ],
  fornecedores_para_liberar: () => [],
  contadores_suprimentos: () => ({ homologacao: 1, pedidos: 1, contrato: 1 }),
  historico_configuracao_homologacao: () => [],
  funil_homologacao: () => {
    // Doze fornecedores fictícios espalhados pelas etapas.
    const d = (n: number) => dias(n);
    const ev = (acao: string, n: number, texto: string | null = null) => ({ acao, em: d(n), texto });
    const base = (i: number, nome: string, situacao: string, convite: number, extra: Record<string, unknown> = {}) => ({
      empresa_id: `00000000-0000-4000-8000-0000000009${String(i).padStart(2, '0')}`, razao_social: nome, situacao, tipos: ['mao_de_obra'], situacao_fornecedor: 'ativo',
      convidada_em: d(convite), atualizado_em: d(convite), enviada_em: null, decidida_em: null, homologada_em: null, liberado_em: null,
      primeiro_documento_em: null, eventos: [], documentos_devolvidos: [], ...extra,
    });
    return [
      base(1, 'ALFA TERRAPLENAGEM LTDA', 'homologada', -120, { homologada_em: d(-95), liberado_em: d(-80), enviada_em: d(-100), eventos: [ev('homologacao_enviada', -100), ev('homologada', -95), ev('portal_liberado', -80)] }),
      base(2, 'BETA PAVIMENTOS LTDA', 'homologada', -90, { homologada_em: d(-60), liberado_em: d(-52), eventos: [ev('homologacao_enviada', -82), ev('homologacao_devolvida', -78, 'CND estadual vencida'), ev('homologacao_enviada', -70), ev('homologada', -60), ev('portal_liberado', -52)], documentos_devolvidos: [{ documento: 'CND da Receita Estadual', motivo: 'Vencida', em: d(-78) }] }),
      base(3, 'GAMA ELÉTRICA LTDA', 'homologada', -60, { homologada_em: d(-40), eventos: [ev('homologacao_enviada', -48), ev('homologada', -40)] }),
      base(4, 'DELTA HIDRÁULICA LTDA', 'enviada', -30, { enviada_em: d(-12), primeiro_documento_em: d(-25), eventos: [ev('homologacao_enviada', -12)] }),
      base(5, 'ÉPSILON PINTURAS LTDA', 'enviada', -20, { enviada_em: d(-3), primeiro_documento_em: d(-15), eventos: [ev('homologacao_enviada', -3)] }),
      base(6, 'ZETA LOCAÇÕES LTDA', 'devolvida', -45, { tipos: ['locacao_com_operador'], decidida_em: d(-20), eventos: [ev('homologacao_enviada', -25), ev('homologacao_devolvida', -20, 'Faltou o laudo da máquina e a CRF do FGTS está vencida')], documentos_devolvidos: [{ documento: 'CRF: certidão de regularidade do FGTS', motivo: 'Vencida', em: d(-20) }, { documento: 'Documentos da máquina ou equipamento', motivo: 'Sem laudo', em: d(-20) }] }),
      base(7, 'ETA SONDAGENS LTDA', 'convidada', -40, { tipos: ['servico_tecnico'] }),
      base(8, 'TETA MATERIAIS LTDA', 'convidada', -6, { tipos: ['material'] }),
      base(9, 'IOTA CERCAMENTOS LTDA', 'convidada', -35, { atualizado_em: d(-28), primeiro_documento_em: d(-30) }),
      base(10, 'CAPA DRENAGEM LTDA', 'convidada', -10, { atualizado_em: d(-2), primeiro_documento_em: d(-8) }),
      base(11, 'LAMBDA TOPOGRAFIA LTDA', 'reprovada', -70, { tipos: ['servico_tecnico'], decidida_em: d(-50), eventos: [ev('homologacao_enviada', -55), ev('homologacao_reprovada', -50, 'CNPJ com pendências na Receita')] }),
      base(12, 'MI ALVENARIA LTDA', 'homologada', -50, { homologada_em: d(-18), eventos: [ev('homologacao_enviada', -40), ev('homologacao_devolvida', -35, 'CRF do FGTS vencida'), ev('homologacao_enviada', -25), ev('homologada', -18)], documentos_devolvidos: [{ documento: 'CRF: certidão de regularidade do FGTS', motivo: 'Vencida', em: d(-35) }] }),
    ];
  },
  analises_para_concluir: () => [{ empresa_id: E1, empresa: 'ELÉTRICA EXEMPLO LTDA', cnpj: '11111111000191', colaboradores: 3, aprovados: 7, devolvidos: 1, desde: dias(-1), na_fila: 0, tem_email: true }],
  previa_conclusao_analise: () => ({
    para: 'contato@eletrica.exemplo', assunto: 'Análise dos documentos: ELÉTRICA EXEMPLO LTDA', documentos: ['x'], aprovados: 2, devolvidos: 1, colaboradores: 3, modelo_ativo: true, na_fila: 0,
    corpo: 'Olá,\n\nConcluímos a análise dos documentos enviados no portal.\n\nPrecisa corrigir:\n- CARLOS FICTÍCIO LIMA: NR-35 (devolvido: certificado sem carga horária)\n\nAprovados:\n- JOÃO EXEMPLO DA SILVA\n- PEDRO MODELO SOUZA',
  }),
  acoes_seguranca: () => {
    const base = { recomendacao: null, quarto: null, resposta: null, motivo_reabertura: null, respondida_por: null, avaliada_por: null, respondida_em: null, avaliada_em: null, obra_id: O1, obra: nomeObra(O1), vistoria_id: 'demo', local: 'Alojamento 01' };
    return [
      { ...base, id: 'a1', situacao: 'respondida', descricao: 'Os chuveiros estão aterrados adequadamente?', prazo: dias(0), criado_em: quando(-7), data_vistoria: dias(-7), empresa_id: E1, empresa: 'ELÉTRICA EXEMPLO LTDA', respondida_em: quando(0), respondida_por: 'ELÉTRICA EXEMPLO LTDA', resposta: 'Aterramento feito nos dois alojamentos.' },
      { ...base, id: 'a2', situacao: 'aberta', descricao: 'Possui cesto de lixo com tampa?', prazo: dias(3), criado_em: quando(-2), data_vistoria: dias(-2), empresa_id: E2, empresa: 'PINTURAS MODELO LTDA', local: 'Alojamento 02' },
      { ...base, id: 'a3', situacao: 'reaberta', descricao: 'A cama superior do beliche tem proteção lateral e escada?', prazo: dias(-1), criado_em: quando(-10), data_vistoria: dias(-10), empresa_id: E1, empresa: 'ELÉTRICA EXEMPLO LTDA', quarto: 'Quarto 2', respondida_em: quando(-5), respondida_por: 'ELÉTRICA EXEMPLO LTDA', motivo_reabertura: 'A foto não mostra a escada instalada.' },
      { ...base, id: 'a4', situacao: 'aberta', descricao: 'O forro do alojamento está em boas condições?', prazo: dias(5), criado_em: quando(-2), data_vistoria: dias(-2), empresa_id: null, empresa: 'Emais (engenharia da obra)' },
      { ...base, id: 'a5', situacao: 'regularizada', descricao: 'Possui bebedouro com filtro?', prazo: dias(-12), criado_em: quando(-20), data_vistoria: dias(-20), empresa_id: E2, empresa: 'PINTURAS MODELO LTDA', respondida_em: quando(-15), respondida_por: 'PINTURAS MODELO LTDA', avaliada_em: quando(-14), avaliada_por: 'TST Exemplo' },
    ];
  },
  previa_envio_tst: () => ({
    para_tst: [{ colaborador: 'JOÃO EXEMPLO DA SILVA', funcao: 'Eletricista', obra: 'RESIDENCIAL EXEMPLO' }, { colaborador: 'PEDRO MODELO SOUZA', funcao: 'Ajudante', obra: 'RESIDENCIAL EXEMPLO' }],
    com_pendencia: [{ colaborador: 'CARLOS FICTÍCIO LIMA', obra: 'LOTEAMENTO DEMONSTRAÇÃO', documentos: ['NR-35', 'ASO'] }],
  }),
  medicoes_em_aberto_fornecedor: (_m, a) =>
    vMedicoes.filter((x) => x.empresa_id === a.p_empresa && x.status !== 'aprovada').map((x) => ({ id: x.id, obra_id: x.obra_id, obra: x.obra, competencia: x.competencia, status: x.status, em_atraso: x.em_atraso })),
  lista_etiquetas_fornecedor: () => [
    { codigo: 'em_avaliacao', nome: 'Em avaliação', cor: 'azul', fornecedores: 1 },
    { codigo: 'preferencial', nome: 'Preferencial', cor: 'verde', fornecedores: 1 },
    { codigo: 'so_emergencia', nome: 'Só emergência', cor: 'laranja', fornecedores: 1 },
  ],
  lista_categorias_servico: () =>
    [...categoriasServico].sort((a, b) => a.nome.localeCompare(b.nome, 'pt-BR')).map((c) => ({ ...c, fornecedores: empresas.filter((e) => e.categorias.includes(c.codigo)).length })),
  lista_tipos_fornecedor: () =>
    tiposFornecedor.map((t) => {
      const docs = (referencia.homologacao_tipos as { ativo: boolean; obrigatorio: boolean; tipos_fornecedor?: string[] }[]).filter((d) => d.ativo && d.tipos_fornecedor?.includes(t.codigo));
      return { ...t, fornecedores: empresas.filter((e) => e.tipos.includes(t.codigo)).length, documentos: docs.length, obrigatorios: docs.filter((d) => d.obrigatorio).length };
    }),
  acessos_fornecedores: () => [
    { id: 'd8000000-0000-4000-8000-000000000001', nome: 'Escritório Contábil Exemplo', email: 'contato@contabil.exemplo', perfil: 'fornecedor', ativo: true, criado_em: quando(-120),
      empresas: [{ id: E1, razao_social: 'ELÉTRICA EXEMPLO LTDA' }, { id: E2, razao_social: 'PINTURAS MODELO LTDA' }], obras: [], ultimo_login: quando(-2), convite: null },
    { id: 'd8000000-0000-4000-8000-000000000002', nome: 'Terraplenagem Amostra', email: 'contato@terraplenagem.exemplo', perfil: 'fornecedor', ativo: true, criado_em: quando(-60),
      empresas: [{ id: E3, razao_social: 'TERRAPLENAGEM AMOSTRA LTDA' }], obras: [], ultimo_login: null, convite: null },
  ],
  seg_resumo_obra: () => ({ metas: { alojamento: 90, canteiro: 90 }, alojamento: { ...blocoVazio, por_alojamento: [], alojamentos_ativos: 0 }, canteiro: blocoVazio, maquinas: { conformidade: null, dias: 0, nao_conformes: 0, mais_nc: [] }, acoes: [] }),
  seg_resumo_fornecedor: () => ({ meta: 90, periodo: blocoVazio, alojamentos: [], acoes: [] }),
};

// Funções que gravam: no modo demonstração, voltam com a mensagem.
const GRAVA = /^(enviar|aprovar|devolver|salvar|registrar|criar|dispensar|desfazer|marcar|incluir|remover|cadastrar|homologar|reprovar|pedir|responder|abrir|fechar|concluir|avaliar|assinar|juntar|mudar|corrigir|informar|configurar|validar|resolver|reenviar|gerar|alterar|processar|notificar|reabrir|liberar|encerrar|trocar|atualizar|excluir|apagar|solicitar|aceitar|definir|conferir|combinar|cancelar|bloquear|desligar|publicar|ativar|decidir)_/;

function aplicarFiltros(linhas: Linha[], params: URLSearchParams): Linha[] {
  let r = linhas;
  params.forEach((valor, coluna) => {
    if (['select', 'order', 'limit', 'offset', 'or', 'and', 'columns', 'on_conflict'].includes(coluna) || coluna.includes('.')) return;
    const nao = valor.startsWith('not.');
    const v = nao ? valor.slice(4) : valor;
    const [op, ...resto] = v.split('.');
    const alvo = resto.join('.');
    const teste = (x: unknown): boolean => {
      const s = x === null || x === undefined ? null : String(x);
      switch (op) {
        case 'eq': return s === alvo;
        case 'neq': return s !== alvo;
        case 'is': return alvo === 'null' ? s === null : s === alvo;
        case 'in': return alvo.replace(/^\(|\)$/g, '').split(',').map((z) => z.replace(/^"|"$/g, '')).includes(s ?? '');
        case 'gt': return s !== null && s > alvo;
        case 'gte': return s !== null && s >= alvo;
        case 'lt': return s !== null && s < alvo;
        case 'lte': return s !== null && s <= alvo;
        default: return true;
      }
    };
    r = r.filter((l) => !(coluna in l) || (nao ? !teste(l[coluna]) : teste(l[coluna])));
  });
  return r;
}

function json(status: number, corpo: unknown, extra: Record<string, string> = {}) {
  return new Response(corpo === undefined ? null : JSON.stringify(corpo), { status, headers: { 'Content-Type': 'application/json', ...extra } });
}
const recusa = () => json(400, { message: MENSAGEM_DEMO, code: 'P0001', details: null, hint: null });

// fetch usado pelo cliente do Supabase: no modo demonstração, responde daqui.
export async function fetchComDemo(entrada: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  const modo = lerModoDemo();
  const url = new URL(typeof entrada === 'string' ? entrada : entrada instanceof URL ? entrada.href : entrada.url);
  if (!modo || url.pathname.includes('/auth/v1/')) return fetch(entrada, init);
  // O próprio cadastro de quem está logado (lido pela sessão, com a coluna master) continua indo ao banco.
  if (url.pathname.endsWith('/rest/v1/usuarios') && (url.searchParams.get('select') ?? '').includes('master')) return fetch(entrada, init);
  const metodo = (init?.method ?? (entrada instanceof Request ? entrada.method : 'GET')).toUpperCase();
  const cab = new Headers(init?.headers ?? (entrada instanceof Request ? entrada.headers : undefined));
  const caminho = url.pathname;

  // Consulta na Receita: resposta fictícia (CNPJ terminado em 91 aparece como baixado).
  if (caminho.endsWith('/functions/v1/consultar-cnpj')) {
    let cnpj = '';
    try {
      cnpj = String(JSON.parse(typeof init?.body === 'string' ? init.body : '{}').cnpj ?? '');
    } catch { /* corpo inválido */ }
    const baixada = cnpj.endsWith('91');
    return json(200, {
      consultada_em: new Date().toISOString(), cache: false,
      ja_cadastrado: empresas.find((e) => e.cnpj === cnpj) ? { empresa_id: empresas.find((e) => e.cnpj === cnpj)!.id, razao_social: empresas.find((e) => e.cnpj === cnpj)!.razao_social } : null,
      resultado: {
        cnpj, consulta: { brasilapi: '200 ok', cnpj_ws: '200 ok' },
        situacao_receita: baixada ? 'BAIXADA' : 'ATIVA', situacao_desde: baixada ? '10/02/2021' : '03/11/2015',
        aviso_para_o_suprimentos: baixada ? 'CNPJ BAIXADA na Receita desde 10/02/2021 (Extinção por Encerramento Liquidação Voluntária).' : 'Nenhum: CNPJ ativo.',
        preenche_no_portal: {
          razao_social: 'CONSTRUTORA DEMONSTRAÇÃO LTDA', nome_fantasia: 'Construtora Demo', ramo: 'Construção de Edifícios', cep: '14780-000',
          endereco: 'Avenida das Indústrias', numero: '1200', complemento: '', bairro: 'Distrito Industrial', cidade: 'Barretos', estado: 'SP',
          telefone: '(17) 3322-0000', email_empresa: '', inscricao_estadual: '123456789110',
        },
        campos_vazios: ['complemento', 'email_empresa'],
        so_para_consulta: { abertura: '03/11/2015', natureza_juridica: 'Sociedade Empresária Limitada', porte: 'DEMAIS', simples: 'Não', mei: 'Não', cnae_principal: '4120-4/00 Construção de edifícios', cnaes_secundarios: [], quantidade_de_socios: 2 },
        divergencias_entre_fontes: [],
      },
    });
  }
  if (caminho.includes('/storage/v1/') || caminho.includes('/functions/v1/')) return recusa();
  const rpc = caminho.match(/\/rest\/v1\/rpc\/([a-z0-9_]+)/)?.[1];
  if (rpc) {
    if (GRAVA.test(rpc)) return recusa();
    let args: Record<string, unknown> = {};
    try {
      args = typeof init?.body === 'string' ? JSON.parse(init.body) : {};
    } catch {
      args = {};
    }
    const f = RPCS[rpc];
    return json(200, f ? f(modo, args) : []);
  }
  const tabela = caminho.match(/\/rest\/v1\/([a-z0-9_]+)/)?.[1];
  if (!tabela) return json(404, { message: 'Não encontrado' });
  if (metodo !== 'GET' && metodo !== 'HEAD') return recusa();
  const linhas = aplicarFiltros(TABELAS[tabela]?.(modo) ?? [], url.searchParams);
  const faixa = { 'Content-Range': linhas.length ? `0-${linhas.length - 1}/${linhas.length}` : '*/0' };
  if (metodo === 'HEAD') return new Response(null, { status: 200, headers: faixa });
  if ((cab.get('Accept') ?? '').includes('vnd.pgrst.object')) {
    if (linhas.length !== 1 && !linhas.length) return json(406, { message: 'JSON object requested, multiple (or no) rows returned', code: 'PGRST116', details: 'The result contains 0 rows', hint: null });
    return json(200, linhas[0], faixa);
  }
  return json(200, linhas, faixa);
}

const perfilDoModo = (modo: ModoDemo): 'fornecedor' | 'tst' | 'engenharia' | 'suprimentos' | 'admin' => (modo === 'homologacao' ? 'fornecedor' : modo);

// Usuário de mentira para o menu e as telas do perfil escolhido.
export function usuarioDemo(modo: ModoDemo) {
  const perfil = perfilDoModo(modo);
  const nomes: Record<ModoDemo, string> = {
    fornecedor: 'Fornecedor Exemplo', homologacao: 'Fornecedor Novo Exemplo', tst: 'TST Exemplo', engenharia: 'Engenharia Exemplo', suprimentos: 'Suprimentos Exemplo',
  };
  return { id: 'd9000000-0000-4000-8000-000000000001', nome: nomes[modo], email: 'demonstracao@exemplo', perfil, ativo: true, master: false } as const;
}
