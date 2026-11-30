import { supabase } from './supabase';

// Sem atuação: o fornecedor fica um tempo sem colaboradores numa obra (entra só em certas etapas).
// Enquanto a obra está pausada para ele, não saem lembrete, notificação e cobrança de medição, aviso de documento
// vencendo nem cobrança da integração dessa obra. A volta é sempre manual, pelo Suprimentos ou pelo administrativo,
// com o cadastro revisado e um contrato novo para a obra.

export type PausaObra = {
  id: string;
  inicio: string;
  volta_prevista: string | null;
  motivo: string;
  por: string | null;
  em: string;
};

export async function pausarAtuacao(dados: { empresaId: string; obras: string[]; inicio: string; voltaPrevista: string | null; motivo: string; dispensar: string[] }) {
  const { error } = await supabase.rpc('pausar_atuacao_obra', {
    p_empresa: dados.empresaId, p_obras: dados.obras, p_inicio: dados.inicio, p_volta_prevista: dados.voltaPrevista,
    p_motivo: dados.motivo, p_dispensar: dados.dispensar,
  });
  if (error) throw error;
}

export async function reativarAtuacao(pausaId: string, contratoId: string) {
  const { error } = await supabase.rpc('reativar_atuacao_obra', { p_pausa: pausaId, p_contrato: contratoId });
  if (error) throw error;
}
