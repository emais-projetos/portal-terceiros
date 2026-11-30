import { supabase } from './supabase';

// Etiquetas livres dos fornecedores (ex.: "Preferencial", "Só emergência"): uso interno do Suprimentos e do administrativo,
// o fornecedor não vê. Criadas na ficha ou em Configuração > Etiquetas, e usadas como filtro na lista de fornecedores.

export const CORES_ETIQUETA = ['verde', 'azul', 'roxo', 'laranja', 'vermelho', 'cinza'] as const;
export type CorEtiqueta = (typeof CORES_ETIQUETA)[number];
export const NOMES_COR: Record<CorEtiqueta, string> = { verde: 'Verde', azul: 'Azul', roxo: 'Roxo', laranja: 'Laranja', vermelho: 'Vermelho', cinza: 'Cinza' };

export type Etiqueta = { codigo: string; nome: string; cor: CorEtiqueta; fornecedores?: number };

let cache: Etiqueta[] | null = null;

export async function lerEtiquetas(novo = false): Promise<Etiqueta[]> {
  if (cache && !novo) return cache;
  const { data, error } = await supabase.rpc('lista_etiquetas_fornecedor');
  if (error) throw error;
  cache = (data ?? []) as Etiqueta[];
  return cache;
}

// Cria (codigo null) ou altera nome e cor. Devolve o código.
export async function salvarEtiqueta(codigo: string | null, nome: string, cor: CorEtiqueta): Promise<string> {
  const { data, error } = await supabase.rpc('salvar_etiqueta_fornecedor', { p_codigo: codigo, p_nome: nome, p_cor: cor });
  cache = null;
  if (error) throw error;
  return data as string;
}

export async function removerEtiqueta(codigo: string): Promise<number> {
  const { data, error } = await supabase.rpc('remover_etiqueta_fornecedor', { p_codigo: codigo });
  cache = null;
  if (error) throw error;
  return (data as number) ?? 0;
}

export async function definirEtiquetasFornecedor(empresaId: string, etiquetas: string[]) {
  const { error } = await supabase.rpc('definir_etiquetas_fornecedor', { p_empresa: empresaId, p_etiquetas: etiquetas });
  cache = null;
  if (error) throw error;
}
