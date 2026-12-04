// Notificações: tudo o que está esperando alguém, num lugar só e para todos os perfis.
// O banco monta a lista (minhas_notificacoes) já filtrada pelo que cada perfil pode ver; "comigo" marca o que é para quem está logado agir.
import { supabase } from './supabase';

export type TipoNotificacao = 'validar_sst' | 'homologacao' | 'registrar_contrato' | 'liberar_portal' | 'aviso_liberacao' | 'pedido_obra' | 'volta_prevista' | 'medicao_conferir' | 'nc_avaliar' | 'avaliacao_plano' | 'avaliacao_critico' | 'ajuda';
export type Vez = 'admin' | 'suprimentos' | 'fornecedor' | 'voce';

export type Notificacao = {
  chave: string;
  tipo: TipoNotificacao;
  titulo: string;
  detalhe: string | null;
  empresa_id: string | null;
  empresa: string | null;
  obra: string | null;
  desde: string;
  vez: Vez;
  comigo: boolean;
  urgente?: boolean;
  ref: string | null;
  extra: {
    documento?: string;
    data_emissao?: string | null;
    vencimento?: string | null;
    validade_dias?: number | null;
    arquivos?: { caminho: string; nome?: string }[];
    obra_id?: string;
    numero_contrato?: string | null;
    codigo_bp?: string | null;
    obras_ids?: string[];
    colaboradores?: number;
    remetente?: string;
    perfil?: string;
    // Não conformidade respondida (Segurança da obra)
    vistoria_id?: string;
    data_vistoria?: string;
    local?: string;
    quarto?: string | null;
    descricao?: string;
    recomendacao?: string | null;
    prazo?: string;
    resposta?: string | null;
    fotos?: string[];
    reaberta_antes?: boolean;
  } | null;
};

export const NOMES_TIPO: Record<TipoNotificacao, string> = {
  validar_sst: 'Validar documento de SST',
  homologacao: 'Homologação para analisar',
  registrar_contrato: 'Registrar contrato',
  liberar_portal: 'Liberar portal',
  aviso_liberacao: 'Aviso de liberação',
  pedido_obra: 'Pedido de obra',
  volta_prevista: 'Volta prevista',
  medicao_conferir: 'Medição para conferir',
  nc_avaliar: 'Não conformidade para avaliar',
  avaliacao_plano: 'Plano de ação da avaliação',
  avaliacao_critico: 'Fornecedor crítico',
  ajuda: 'Ajuda',
};

export const NOMES_VEZ: Record<Vez, string> = {
  admin: 'Administrativo',
  suprimentos: 'Suprimentos',
  fornecedor: 'Fornecedor',
  voce: 'Você',
};

export async function lerNotificacoes(): Promise<Notificacao[]> {
  const { data, error } = await supabase.rpc('minhas_notificacoes');
  if (error) throw error;
  return (data ?? []) as Notificacao[];
}

export async function contarNotificacoes(): Promise<number> {
  return (await lerNotificacoes()).filter((n) => n.comigo).length;
}

// Abre o painel da Ajuda (canto da tela) de qualquer lugar do portal.
export function abrirAjuda() {
  window.dispatchEvent(new CustomEvent('portal-abrir-ajuda'));
}
