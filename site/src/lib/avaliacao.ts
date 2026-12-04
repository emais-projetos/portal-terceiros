import { supabase } from './supabase';

// Avaliação mensal dos prestadores de serviço: engenharia e TST avaliam nas suas obras, o Suprimentos avalia uma vez
// por fornecedor e é o dono do formulário; um bloco é calculado pelo portal. O fornecedor vê o resultado depois do prazo.

export type Area = 'engenharia' | 'tst' | 'suprimentos' | 'automatico';
export const NOME_AREA: Record<Area, string> = {
  engenharia: 'Engenharia',
  tst: 'TST',
  suprimentos: 'Suprimentos',
  automatico: 'Automático',
};

export type Pergunta = { codigo: string; grupo: string; texto: string; ativa: boolean };
export type Indicador = { codigo: 'documentos' | 'mensal' | 'integracao'; nome: string; ativo: boolean };
export type Bloco = {
  codigo: string;
  nome: string;
  descricao: string;
  area: Area;
  peso: number;
  perguntas?: Pergunta[];
  indicadores?: Indicador[];
};
export type NivelEscala = { valor: 10 | 7 | 4 | 0; nome: string; comentario: boolean };
export type Faixa = { codigo: string; nome: string; minimo: number; acao: string; exige_plano: boolean; critica: boolean };
export type ConfigAvaliacao = {
  blocos: Bloco[];
  escala: NivelEscala[];
  faixas: Faixa[];
  tolerancia_zero: { bloco: string | null; itens: { codigo: string; texto: string }[] };
  calendario: { abre_dia: number; lembrete_dia: number; prazo_dia: number; reabrir_dias: number; media_meses: number };
  plano: { prazo_dias: number; lembrete_dias_antes: number; pontos_ate: 0 | 4 | 7 };
  critico: { meses_seguidos: number };
};

export type SituacaoAvaliacao = {
  ativa: boolean;
  inicio: string | null;
  ativada_em: string | null;
  ativada_por: string | null;
  pausada_em: string | null;
  pausada_por: string | null;
  ultimo_mes: string | null;
};
export type DadosConfig = {
  pode_editar: boolean;
  situacao: SituacaoAvaliacao;
  rascunho: { dados: ConfigAvaliacao; atualizado_em: string; atualizado_por: string | null };
  vigente: { versao: number; dados: ConfigAvaliacao; vale_desde: string; publicada_em: string; publicada_por: string | null };
  versoes: { versao: number; vale_desde: string; observacao: string | null; publicada_em: string; publicada_por: string | null }[];
  proxima_vigencia: string | null;
};

export type Contador = { ativa: boolean; area: Area | 'admin' | 'fornecedor' | null; pendentes: number; planos: number };

export type SituacaoItem = 'pendente' | 'rascunho' | 'enviada' | 'nao_respondida';
export type ItemLista = {
  empresa_id: string;
  empresa: string;
  obra_id: string | null;
  obra: string | null;
  bloco: string;
  bloco_nome: string;
  peso: number;
  situacao: SituacaoItem;
  editavel: boolean;
  ate: string;
  nota: number | null;
  atualizada_em: string | null;
  enviada_em: string | null;
  iniciada_por: string | null;
  enviada_por: string | null;
  media: number | null;
  meses_media: number | null;
  faixa: string | null;
  tipos: string[];
};
export type Mes = { competencia: string; prazo: string; aberta: boolean };
export type Lista = {
  area: Area;
  ativa: boolean;
  competencias: Mes[];
  competencia: string | null;
  abertura: string | null;
  prazo: string | null;
  aberta: boolean | null;
  itens: ItemLista[];
};

export type Resposta = { nota?: number | null; na?: boolean; comentario?: string };
export type PlanoItem = { chave: string; o_que: string; responsavel: string; prazo: string | null };
export type Formulario = {
  competencia: string;
  prazo: string;
  editavel: boolean;
  empresa: string;
  empresa_id: string;
  obra: string | null;
  obra_id: string | null;
  bloco: { codigo: string; nome: string; descricao: string; area: Area; peso: number };
  perguntas: Pergunta[];
  escala: NivelEscala[];
  tolerancia: { codigo: string; texto: string }[];
  resposta: {
    situacao: 'rascunho' | 'enviada';
    respostas: Record<string, Resposta>;
    tolerancia: string[];
    observacao: string | null;
    nota: number | null;
    iniciada_por: string | null;
    atualizada_por: string | null;
    atualizada_em: string;
    enviada_por: string | null;
    enviada_em: string | null;
  } | null;
  contexto: {
    resultado_anterior: { media: number | null; meses_media: number; faixa: string | null; faixa_nome: string | null } | null;
    nota_anterior: number | null;
    pendencias_portal: number;
    ncs_abertas: number;
    automatico: Record<string, { nota: number; detalhe: string }> | null;
    plano: { situacao: string; itens: PlanoItem[]; melhorias: string | null; enviado_em: string | null; competencia: string } | null;
  };
};

export type Ponto = { chave: string; bloco: string; bloco_nome: string; area: Area; obra: string | null; pergunta: string; nota: number; comentario: string | null };
export type Plano = {
  id: string;
  situacao: 'rascunho' | 'enviado' | 'aceito' | 'devolvido';
  itens: PlanoItem[];
  melhorias: string | null;
  enviado_em: string | null;
  conferido_em: string | null;
  motivo_devolucao: string | null;
};
export type LinhaRanking = {
  empresa_id: string;
  empresa: string;
  tipos: string[];
  situacao_fornecedor: string;
  obras: { obra_id: string; obra: string; nota: number | null; blocos: Record<string, number | null> }[] | null;
  nota: number | null;
  media: number | null;
  meses_media: number;
  faixa: Faixa | null;
  tolerancia_zero: boolean;
  nota_anterior: number | null;
  faixa_anterior: string | null;
  critico: boolean;
  decisao: { decisao: Decisao; justificativa: string; decidida_em: string; decidida_por: string | null } | null;
  plano: { id: string; situacao: Plano['situacao']; enviado_em: string | null } | null;
};
export type Decisao = 'bloquear' | 'manter' | 'mais_um_mes';
export const NOME_DECISAO: Record<Decisao, string> = {
  bloquear: 'Bloqueado para novos contratos',
  manter: 'Mantido com justificativa',
  mais_um_mes: 'Mais um mês com o plano de ação',
};
export type Painel = {
  ativa: boolean;
  pode_decidir: boolean;
  competencias: Mes[];
  competencia: string | null;
  prazo: string | null;
  aberta: boolean | null;
  blocos: { codigo: string; nome: string; area: Area; peso: number }[] | null;
  faixas: Faixa[];
  reabrir_dias: number;
  ranking: LinhaRanking[];
  media_anterior: number | null;
  pendencias: { area: Area; respondidas: number; pendentes: number; nao_respondidas: number }[];
  nao_respondidas: { empresa_id: string; empresa: string; obra_id: string | null; obra: string | null; bloco: string; bloco_nome: string; area: Area; pode_reabrir: boolean }[];
  planos: (Plano & { empresa_id: string; empresa: string; competencia: string; enviado_por: string | null; pontos: Ponto[] })[];
};
export type Historico = {
  empresa: string;
  situacao_fornecedor: string;
  meses: {
    competencia: string;
    prazo: string;
    nota: number | null;
    media: number | null;
    meses_media: number;
    faixa: Faixa | null;
    tolerancia_zero: boolean;
    obras: { obra: string; nota: number | null; blocos: Record<string, number | null> }[] | null;
    respostas: {
      bloco: string; area: Area; obra: string | null; situacao: string; nota: number | null; observacao: string | null; tolerancia: string[];
      comentarios: { pergunta: string; nota: number | null; comentario: string }[] | null; enviada_por: string | null; enviada_em: string | null;
    }[] | null;
    plano: Omit<Plano, 'id'> | null;
    decisao: LinhaRanking['decisao'];
  }[];
};
export type MeuResultado = {
  competencias: string[];
  competencia: string | null;
  empresas: {
    empresa_id: string;
    empresa: string;
    nota: number | null;
    media: number | null;
    meses_media: number;
    faixa: Faixa | null;
    nota_anterior: number | null;
    obras: { obra: string; nota: number | null; blocos: { codigo: string; nome: string; peso: number; area: string; nota: number | null }[] }[] | null;
    observacoes: { obra: string | null; area: string; texto: string }[] | null;
    pontos: Ponto[];
    plano_obrigatorio: boolean;
    plano_prazo: string;
    plano: Plano | null;
  }[];
};

// ---------------------------------------------------------------- Formatação

export const nota = (v: number | null | undefined) => (v === null || v === undefined ? '-' : Number(v).toLocaleString('pt-BR', { minimumFractionDigits: 1, maximumFractionDigits: 1 }));
const MESES = ['janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro'];
export function nomeMes(competencia: string | null | undefined, curto = false): string {
  if (!competencia) return '-';
  const [a, m] = competencia.slice(0, 7).split('-').map(Number);
  const n = MESES[m - 1];
  return curto ? `${n.slice(0, 3)}/${String(a).slice(2)}` : `${n[0].toUpperCase()}${n.slice(1)} de ${a}`;
}
export const textoMedia = (meses: number | null | undefined) => (meses && meses > 0 ? `média de ${meses} ${meses === 1 ? 'mês' : 'meses'}` : 'sem média ainda');

// ---------------------------------------------------------------- Chamadas

async function rpc<T>(nome: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(nome, args);
  if (error) throw error;
  return data as T;
}

export const lerContador = () => rpc<Contador>('avaliacao_contador');
export const lerConfig = () => rpc<DadosConfig>('avaliacao_config');
export const salvarConfig = (dados: ConfigAvaliacao) => rpc<ConfigAvaliacao>('salvar_config_avaliacao', { p_dados: dados });
export const publicarConfig = (observacao: string) => rpc<{ versao: number; vale_desde: string | null }>('publicar_config_avaliacao', { p_observacao: observacao });
export const ativar = (ativa: boolean, inicio: string | null) => rpc<SituacaoAvaliacao>('ativar_avaliacao', { p_ativa: ativa, p_inicio: inicio });
export const lerLista = (competencia?: string | null) => rpc<Lista>('avaliacao_lista', { p_competencia: competencia ?? null });
export const lerFormulario = (competencia: string, empresa: string, obra: string | null, bloco: string) =>
  rpc<Formulario>('avaliacao_formulario', { p_competencia: competencia, p_empresa: empresa, p_obra: obra, p_bloco: bloco });
export const salvarAvaliacao = (f: { competencia: string; empresa: string; obra: string | null; bloco: string; respostas: Record<string, Resposta>; tolerancia: string[]; observacao: string; enviar: boolean }) =>
  rpc<{ id: string; situacao: string; nota: number | null }>('salvar_avaliacao', {
    p_competencia: f.competencia, p_empresa: f.empresa, p_obra: f.obra, p_bloco: f.bloco,
    p_respostas: f.respostas, p_tolerancia: f.tolerancia, p_observacao: f.observacao, p_enviar: f.enviar,
  });
export const lerPainel = (competencia?: string | null, obra?: string | null, tipo?: string | null) =>
  rpc<Painel>('avaliacao_painel', { p_competencia: competencia ?? null, p_obra: obra ?? null, p_tipo: tipo ?? null });
export const lerHistorico = (empresa: string) => rpc<Historico>('avaliacao_historico_fornecedor', { p_empresa: empresa });
export const reabrir = (competencia: string, empresa: string, obra: string | null, bloco: string, motivo: string) =>
  rpc<string>('reabrir_avaliacao', { p_competencia: competencia, p_empresa: empresa, p_obra: obra, p_bloco: bloco, p_motivo: motivo });
export const decidirCritico = (empresa: string, competencia: string, decisao: Decisao, justificativa: string) =>
  rpc<void>('decidir_fornecedor_critico', { p_empresa: empresa, p_competencia: competencia, p_decisao: decisao, p_justificativa: justificativa });
export const lerMeuResultado = (competencia?: string | null) => rpc<MeuResultado>('avaliacao_meu_resultado', { p_competencia: competencia ?? null });
export const salvarPlano = (empresa: string, competencia: string, itens: PlanoItem[], melhorias: string, enviar: boolean) =>
  rpc<{ id: string; situacao: string }>('salvar_plano_acao', { p_empresa: empresa, p_competencia: competencia, p_itens: itens, p_melhorias: melhorias, p_enviar: enviar });
export const conferirPlano = (plano: string, aceitar: boolean, motivo: string) =>
  rpc<void>('conferir_plano_acao', { p_plano: plano, p_aceitar: aceitar, p_motivo: motivo });
