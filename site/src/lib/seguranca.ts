import { supabase } from './supabase';

// Segurança da obra: máquinas (ficha mensal), alojamentos (vistoria NR-18) e locadoras de equipamentos.
// As regras de quem vê e quem altera estão no banco (migrações 032 a 034).

export type Fornecedor = { id: string; nome: string; ativo_na_obra: boolean };
export type Locadora = { id: string; nome: string; cnpj: string | null; telefone: string | null; ativo: boolean };
export type Modelo = { codigo: string; grupo: 'maquina' | 'alojamento' | 'canteiro'; nome: string; itens: string[]; versao: number; ativo: boolean; atualizado_em: string };

export type DiaFicha = {
  statuses: ('ok' | 'nc' | 'na' | null)[];
  operador: string;
  observacao: string;
  fotos: string[];
  assinatura: string | null;
};
export type Ficha = {
  id: string;
  maquina_id: string;
  competencia: string;
  itens: string[];
  dias: Record<string, DiaFicha>;
  fechamento: { operador_nome: string; tst_nome: string; operador_assinatura?: string | null; tst_assinatura?: string | null } | null;
  fechada_em: string | null;
  fotos_excluidas_em: string | null;
  origem: string;
  modelo_versao: number | null;
};
export type Maquina = {
  id: string;
  obra_id: string;
  modelo_codigo: string;
  identificacao: string;
  empresa_id: string | null;
  locadora_id: string | null;
  empresa_a_vincular: string | null;
  ativo: boolean;
  fichas: Pick<Ficha, 'id' | 'competencia' | 'fechada_em' | 'fotos_excluidas_em'>[];
};

// quarto: só no alojamento na obra (nulo = áreas comuns). auto_na: item do beliche marcado sozinho em quarto sem beliche.
export type ItemVistoria = { texto: string; status: 'sim' | 'nao' | 'na' | null; recomendacao: string; prazo: string | null; fotos: string[]; quarto?: string | null; auto_na?: boolean };
// Morador: empresa e quarto quando escolhido da lista da obra. ausente: não estava na hora. nao_assina: registro
// eletrônico (o código sai na conclusão).
export type Pessoa = {
  colaborador_id?: string | null;
  nome: string;
  cargo?: string;
  assinatura: string | null;
  empresa_id?: string | null;
  empresa?: string | null;
  quarto?: string | null;
  ausente?: boolean;
  nao_assina?: boolean;
  codigo?: string | null;
  registrado_em?: string | null;
};
export type Cama = 'beliche' | 'simples' | 'ambas';
export type Quarto = { nome: string; cama: Cama | '' };
export const NOMES_CAMA: Record<Cama, string> = { beliche: 'Só beliche', simples: 'Só cama simples', ambas: 'Beliche e cama simples' };
export const MODELO_QUARTO = 'alojamento:obra-quarto';
export const MODELO_AREAS_COMUNS = 'alojamento:obra-areas-comuns';
// Mesmas regras do banco (app.seg_item_ocupantes): limpeza e organização vão para as empresas do quarto.
export const itemDosOcupantes = (texto: string) => /(limp|organiz)/i.test(texto);
export const itemDoBeliche = (texto: string) => /beliche/i.test(texto);
export type Vistoria = {
  id: string;
  obra_id: string;
  modelo_codigo: string;
  alojamento_id: string | null;
  data_vistoria: string;
  horario: string | null;
  qtd_funcionarios: number | null;
  itens: ItemVistoria[];
  funcionarios: Pessoa[];
  envolvidos: Pessoa[];
  quartos: Quarto[];
  pontuacao: number | null;
  classificacao: string | null;
  situacao: 'rascunho' | 'concluida';
  concluida_em: string | null;
  fotos_expiram_em: string | null;
  fotos_excluidas_em: string | null;
  origem: string;
  modelo_versao: number | null;
};
export type NaoConformidade = { id: string; vistoria_id: string; situacao: 'aberta' | 'respondida' | 'regularizada' | 'reaberta'; prazo: string; seg_vistorias?: { alojamento_id: string | null } };
// padrao: checklist NR-18 do alojamento inteiro. obra: alojamento da Emais dentro da obra, vistoria por quarto.
export type TipoAlojamento = 'padrao' | 'obra';
export type Alojamento = {
  id: string;
  obra_id: string;
  nome: string;
  endereco: string | null;
  tipo: TipoAlojamento;
  empresa_id: string | null;
  empresa_a_vincular: string | null;
  ativo: boolean;
  vistorias: Pick<Vistoria, 'id' | 'data_vistoria' | 'classificacao' | 'situacao' | 'pontuacao' | 'fotos_expiram_em' | 'fotos_excluidas_em'>[];
};

export const NOMES_STATUS_VISTORIA = { sim: 'Sim', nao: 'Não', na: 'Não se aplica' } as const;
export const NOMES_STATUS_FICHA = { ok: 'Conforme', nc: 'Não conforme', na: 'Não se aplica' } as const;

export async function lerModelos(): Promise<Modelo[]> {
  const { data, error } = await supabase.from('seg_modelos').select('codigo, grupo, nome, itens, versao, ativo, atualizado_em').eq('ativo', true).order('ordem');
  if (error) throw error;
  return (data ?? []) as Modelo[];
}

export async function lerFornecedoresDaObra(obraId: string): Promise<Fornecedor[]> {
  const { data, error } = await supabase.rpc('seg_fornecedores_obra', { p_obra: obraId });
  if (error) throw error;
  return (data ?? []) as Fornecedor[];
}

export async function lerLocadoras(): Promise<Locadora[]> {
  const { data, error } = await supabase.from('seg_locadoras').select('id, nome, cnpj, telefone, ativo').order('nome');
  if (error) throw error;
  return (data ?? []) as Locadora[];
}

export async function salvarLocadora(l: { id?: string; nome: string; cnpj: string; telefone: string; ativo?: boolean }): Promise<Locadora> {
  const linha = { nome: l.nome.trim(), cnpj: l.cnpj.trim() || null, telefone: l.telefone.trim() || null, ativo: l.ativo ?? true };
  const consulta = l.id
    ? supabase.from('seg_locadoras').update(linha).eq('id', l.id)
    : supabase.from('seg_locadoras').insert(linha);
  const { data, error } = await consulta.select('id, nome, cnpj, telefone, ativo').single();
  if (error) {
    if (error.code === '23505') throw new Error('Já existe uma locadora com esse nome.');
    throw error;
  }
  return data as Locadora;
}

export async function lerMaquinas(obras: string | string[]): Promise<Maquina[]> {
  const { data, error } = await supabase
    .from('seg_maquinas')
    .select('id, obra_id, modelo_codigo, identificacao, empresa_id, locadora_id, empresa_a_vincular, ativo, fichas:seg_fichas_maquina(id, competencia, fechada_em, fotos_excluidas_em)')
    .in('obra_id', Array.isArray(obras) ? obras : [obras])
    .order('identificacao');
  if (error) throw error;
  return (data ?? []) as Maquina[];
}

export async function lerFicha(id: string): Promise<Ficha> {
  const { data, error } = await supabase
    .from('seg_fichas_maquina')
    .select('id, maquina_id, competencia, itens, dias, fechamento, fechada_em, fotos_excluidas_em, origem, modelo_versao')
    .eq('id', id)
    .single();
  if (error) throw error;
  return data as Ficha;
}

export async function lerAlojamentos(obras: string | string[]): Promise<Alojamento[]> {
  const { data, error } = await supabase
    .from('seg_alojamentos')
    .select('id, obra_id, nome, endereco, tipo, empresa_id, empresa_a_vincular, ativo, vistorias:seg_vistorias(id, data_vistoria, classificacao, situacao, pontuacao, fotos_expiram_em, fotos_excluidas_em)')
    .in('obra_id', Array.isArray(obras) ? obras : [obras])
    .order('nome');
  if (error) throw error;
  return ((data ?? []) as Alojamento[]).map((a) => ({
    ...a,
    vistorias: [...a.vistorias].sort((x, y) => y.data_vistoria.localeCompare(x.data_vistoria)),
  }));
}

export async function lerNaoConformidadesDaObra(alojamentos: string[]): Promise<NaoConformidade[]> {
  if (!alojamentos.length) return [];
  const { data, error } = await supabase
    .from('seg_nao_conformidades')
    .select('id, vistoria_id, situacao, prazo, seg_vistorias!inner(alojamento_id)')
    .in('seg_vistorias.alojamento_id', alojamentos);
  if (error) throw error;
  return (data ?? []) as unknown as NaoConformidade[];
}

export async function lerVistoria(id: string): Promise<Vistoria> {
  const { data, error } = await supabase
    .from('seg_vistorias')
    .select('id, obra_id, modelo_codigo, alojamento_id, data_vistoria, horario, qtd_funcionarios, itens, funcionarios, envolvidos, quartos, pontuacao, classificacao, situacao, concluida_em, fotos_expiram_em, fotos_excluidas_em, origem, modelo_versao')
    .eq('id', id)
    .single();
  if (error) throw error;
  return data as Vistoria;
}

// Responsável pela máquina: fornecedor da obra, locadora ou Emais (os dois vazios). Escolher tira a pendência
// da importação (o banco limpa empresa_a_vincular quando há fornecedor ou locadora).
export type Responsavel = { tipo: 'emais' } | { tipo: 'fornecedor'; id: string } | { tipo: 'locadora'; id: string };

export async function salvarMaquina(id: string, identificacao: string, r: Responsavel, ativo: boolean) {
  const { error } = await supabase
    .from('seg_maquinas')
    .update({
      identificacao: identificacao.trim(),
      empresa_id: r.tipo === 'fornecedor' ? r.id : null,
      locadora_id: r.tipo === 'locadora' ? r.id : null,
      empresa_a_vincular: null,
      ativo,
    })
    .eq('id', id);
  if (error) {
    if (error.code === '23505') throw new Error('Já existe uma máquina desse tipo com essa identificação nesta obra.');
    throw error;
  }
}

export async function salvarAlojamento(id: string, campos: { nome: string; endereco: string; empresaId: string | null; ativo: boolean; tipo?: TipoAlojamento }) {
  const { error } = await supabase
    .from('seg_alojamentos')
    .update({
      nome: campos.nome.trim(), endereco: campos.endereco.trim() || null, empresa_id: campos.tipo === 'obra' ? null : campos.empresaId, empresa_a_vincular: null, ativo: campos.ativo,
      ...(campos.tipo ? { tipo: campos.tipo } : {}),
    })
    .eq('id', id);
  if (error) {
    if (error.code === '23505') throw new Error('Já existe um alojamento com esse nome nesta obra.');
    throw error;
  }
}

// Fotos e assinaturas ficam na pasta privada "seguranca"; o link vale por 10 minutos.
export async function linksDosArquivos(caminhos: string[]): Promise<Record<string, string>> {
  const unicos = [...new Set(caminhos.filter(Boolean))];
  if (!unicos.length) return {};
  const { data, error } = await supabase.storage.from('seguranca').createSignedUrls(unicos, 600);
  if (error) throw error;
  const saida: Record<string, string> = {};
  (data ?? []).forEach((d) => {
    if (d.path && d.signedUrl) saida[d.path] = d.signedUrl;
  });
  return saida;
}

export function competencia(iso: string): string {
  const [a, m] = iso.split('-');
  const meses = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];
  return `${meses[Number(m) - 1]}/${a}`;
}

// ---------------------------------------------------------------- Preenchimento (TST e administrativo)

export type AlojamentoComObra = Omit<Alojamento, 'vistorias'> & { obra: { nome: string } };
export type MaquinaComObra = Omit<Maquina, 'fichas'> & { obra: { nome: string } };

export async function lerAlojamento(id: string): Promise<AlojamentoComObra> {
  const { data, error } = await supabase
    .from('seg_alojamentos')
    .select('id, obra_id, nome, endereco, tipo, empresa_id, empresa_a_vincular, ativo, obra:obras(nome)')
    .eq('id', id)
    .single();
  if (error) throw error;
  return data as unknown as AlojamentoComObra;
}

export async function lerMaquina(id: string): Promise<MaquinaComObra> {
  const { data, error } = await supabase
    .from('seg_maquinas')
    .select('id, obra_id, modelo_codigo, identificacao, empresa_id, locadora_id, empresa_a_vincular, ativo, obra:obras(nome)')
    .eq('id', id)
    .single();
  if (error) throw error;
  return data as unknown as MaquinaComObra;
}

export async function criarAlojamento(c: { obraId: string; nome: string; endereco: string; empresaId: string | null; tipo?: TipoAlojamento }): Promise<string> {
  const { data, error } = await supabase
    .from('seg_alojamentos')
    .insert({ obra_id: c.obraId, nome: c.nome.trim(), endereco: c.endereco.trim() || null, empresa_id: c.tipo === 'obra' ? null : c.empresaId, tipo: c.tipo ?? 'padrao' })
    .select('id')
    .single();
  if (error) {
    if (error.code === '23505') throw new Error('Já existe um alojamento com esse nome nesta obra.');
    throw error;
  }
  return data.id as string;
}

// Segurança da obra > Cadastro (administrativo): todos os alojamentos, de todas as obras.
export type AlojamentoCadastro = Omit<Alojamento, 'vistorias'> & { obra: string; empresa: string | null; vistorias: number };

export async function lerCadastroAlojamentos(): Promise<AlojamentoCadastro[]> {
  const { data, error } = await supabase
    .from('seg_alojamentos')
    .select('id, obra_id, nome, endereco, tipo, empresa_id, empresa_a_vincular, ativo, obra:obras(nome), empresa:empresas(razao_social), vistorias:seg_vistorias(count)')
    .order('nome');
  if (error) throw error;
  type Linha = Omit<Alojamento, 'vistorias'> & { obra: { nome: string } | null; empresa: { razao_social: string } | null; vistorias: { count: number }[] };
  return ((data ?? []) as unknown as Linha[]).map((a) => ({
    ...a,
    obra: a.obra?.nome ?? '',
    empresa: a.empresa?.razao_social ?? null,
    vistorias: a.vistorias?.[0]?.count ?? 0,
  }));
}

// Junta um alojamento repetido em outro da mesma obra: as vistorias passam para o destino e o repetido é apagado.
export async function juntarAlojamentos(origem: string, destino: string): Promise<number> {
  const { data, error } = await supabase.rpc('juntar_alojamentos', { p_origem: origem, p_destino: destino });
  if (error) throw error;
  return data as number;
}

export async function criarMaquina(c: { obraId: string; modelo: string; identificacao: string; responsavel: Responsavel }): Promise<string> {
  const { data, error } = await supabase
    .from('seg_maquinas')
    .insert({
      obra_id: c.obraId,
      modelo_codigo: c.modelo,
      identificacao: c.identificacao.trim(),
      empresa_id: c.responsavel.tipo === 'fornecedor' ? c.responsavel.id : null,
      locadora_id: c.responsavel.tipo === 'locadora' ? c.responsavel.id : null,
    })
    .select('id')
    .single();
  if (error) {
    if (error.code === '23505') throw new Error('Esta máquina já está cadastrada na obra. Escolha na lista.');
    throw error;
  }
  return data.id as string;
}

export const novoItem = (texto: string, quarto?: string | null): ItemVistoria => ({ texto, status: null, recomendacao: '', prazo: null, fotos: [], ...(quarto !== undefined ? { quarto } : {}) });

// Alojamento na obra: o formulário é o de quarto (os quartos entram depois, pelo "+ Incluir quarto") e a vistoria
// já nasce com as perguntas das áreas comuns (quarto nulo).
export async function criarVistoria(c: { obraId: string; alojamentoId: string | null; modelo: Modelo; areasComuns?: Modelo; data: string; horario: string; tst: string }): Promise<string> {
  const { data, error } = await supabase
    .from('seg_vistorias')
    .insert({
      modelo_codigo: c.modelo.codigo,
      obra_id: c.obraId,
      alojamento_id: c.alojamentoId,
      data_vistoria: c.data,
      horario: c.horario || null,
      itens: c.areasComuns ? c.areasComuns.itens.map((texto) => novoItem(texto, null)) : c.modelo.itens.map((texto) => novoItem(texto)),
      envolvidos: [{ nome: c.tst, cargo: 'Técnico de Segurança do Trabalho', assinatura: null }],
    })
    .select('id')
    .single();
  if (error) throw error;
  return data.id as string;
}

export type CamposVistoria = Pick<Vistoria, 'data_vistoria' | 'horario' | 'qtd_funcionarios' | 'itens' | 'funcionarios' | 'envolvidos' | 'quartos'>;

export async function gravarVistoria(id: string, c: CamposVistoria) {
  const { error, count } = await supabase
    .from('seg_vistorias')
    .update({ data_vistoria: c.data_vistoria, horario: c.horario || null, qtd_funcionarios: c.qtd_funcionarios, itens: c.itens, funcionarios: c.funcionarios, envolvidos: c.envolvidos, quartos: c.quartos }, { count: 'exact' })
    .eq('id', id);
  if (error) throw error;
  if (count === 0) throw new Error('A vistoria não está mais em edição. Recarregue a página.');
}

export async function concluirVistoria(id: string): Promise<{ classificacao: string | null }> {
  const { data, error } = await supabase.rpc('concluir_vistoria_seg', { p_vistoria: id });
  if (error) throw error;
  return data as { classificacao: string | null };
}

export async function reabrirVistoria(id: string, motivo: string) {
  const { error } = await supabase.rpc('reabrir_vistoria_seg', { p_vistoria: id, p_motivo: motivo });
  if (error) throw error;
}

export async function excluirRascunho(id: string) {
  const { error, count } = await supabase.from('seg_vistorias').delete({ count: 'exact' }).eq('id', id);
  if (error) throw error;
  if (count === 0) throw new Error('Só dá para excluir vistoria em edição.');
}

export async function abrirFicha(maquinaId: string, dia: string): Promise<string> {
  const { data, error } = await supabase.rpc('abrir_ficha_maquina', { p_maquina: maquinaId, p_competencia: dia });
  if (error) throw error;
  return data as string;
}

export async function salvarDiaFicha(fichaId: string, dia: number, dados: Omit<DiaFicha, 'statuses'> & { statuses: string[] } | null) {
  const { error } = await supabase.rpc('salvar_dia_ficha', { p_ficha: fichaId, p_dia: dia, p_dados: dados });
  if (error) throw error;
}

export async function fecharFicha(fichaId: string, f: { operador_nome: string; operador_assinatura: string | null; tst_nome: string; tst_assinatura: string | null }) {
  const { error } = await supabase.rpc('fechar_ficha_maquina', { p_ficha: fichaId, p_fechamento: f });
  if (error) throw error;
}

export type ColaboradorAtivo = { id: string; nome: string; funcao: string | null };
export type MoradorObra = ColaboradorAtivo & { empresa_id: string; empresa: string };

// Colaboradores liberados na obra (de uma empresa, ou de todas no alojamento da Emais), para marcar como moradores.
export async function lerMoradoresObra(obraId: string, empresaId: string | null): Promise<MoradorObra[]> {
  const { data, error } = await supabase.rpc('seg_moradores_obra', { p_obra: obraId, p_empresa: empresaId });
  if (error) throw error;
  return (data ?? []) as MoradorObra[];
}

// Quartos das vistorias anteriores do alojamento na obra: nomes para sugerir e quem estava em cada um.
export async function lerQuartosAnteriores(alojamentoId: string, menosVistoria: string): Promise<{ nome: string; cama: Quarto['cama']; moradores: Pessoa[] }[]> {
  const { data, error } = await supabase
    .from('seg_vistorias')
    .select('id, data_vistoria, quartos, funcionarios')
    .eq('alojamento_id', alojamentoId)
    .neq('id', menosVistoria)
    .order('data_vistoria', { ascending: false })
    .limit(12);
  if (error) throw error;
  const vistos = new Map<string, { nome: string; cama: Quarto['cama']; moradores: Pessoa[] }>();
  for (const v of (data ?? []) as Pick<Vistoria, 'quartos' | 'funcionarios'>[]) {
    for (const q of v.quartos ?? []) {
      const chave = q.nome.trim().toLowerCase();
      if (!chave || vistos.has(chave)) continue;
      vistos.set(chave, {
        nome: q.nome.trim(),
        cama: q.cama,
        moradores: (v.funcionarios ?? []).filter((p) => p.quarto === q.nome),
      });
    }
  }
  return [...vistos.values()].sort((a, b) => a.nome.localeCompare(b.nome, 'pt-BR', { numeric: true }));
}

export async function colaboradoresAtivos(empresaId: string): Promise<ColaboradorAtivo[]> {
  const { data, error } = await supabase.rpc('colaboradores_ativos_empresa', { p_empresa: empresaId });
  if (error) throw error;
  return (data ?? []) as ColaboradorAtivo[];
}

// Foto ou assinatura na pasta privada. O caminho já diz de quem é (vistoria/<id>/..., ficha/<id>/...).
export async function enviarImagem(caminho: string, arquivo: Blob) {
  const { error } = await supabase.storage.from('seguranca').upload(caminho, arquivo, { contentType: arquivo.type || 'image/jpeg', upsert: false });
  if (error) throw new Error(`Não foi possível enviar a imagem: ${error.message}`);
  return caminho;
}

// Celular tira foto de 4 a 12 MB; reduzimos para no máximo 1600 px e JPEG, o que dá algo entre 200 e 500 KB.
export async function comprimirFoto(arquivo: File, lado = 1600): Promise<Blob> {
  const url = URL.createObjectURL(arquivo);
  try {
    const img = await new Promise<HTMLImageElement>((ok, falha) => {
      const i = new Image();
      i.onload = () => ok(i);
      i.onerror = () => falha(new Error('Arquivo de imagem inválido.'));
      i.src = url;
    });
    const escala = Math.min(1, lado / Math.max(img.naturalWidth, img.naturalHeight));
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(img.naturalWidth * escala);
    canvas.height = Math.round(img.naturalHeight * escala);
    canvas.getContext('2d')!.drawImage(img, 0, 0, canvas.width, canvas.height);
    return await new Promise<Blob>((ok, falha) => canvas.toBlob((b) => (b ? ok(b) : falha(new Error('Não foi possível ler a foto.'))), 'image/jpeg', 0.8));
  } finally {
    URL.revokeObjectURL(url);
  }
}

export function itensRespondidos(itens: { status: string | null }[]) {
  return itens.filter((i) => i.status).length;
}

// Mesma regra de app.seg_nota (planilha NR-18), para mostrar a nota antes de concluir.
export function notaPrevia(itens: { status: string | null }[]) {
  const sim = itens.filter((i) => i.status === 'sim').length;
  const aplicaveis = itens.filter((i) => i.status === 'sim' || i.status === 'nao').length;
  if (!aplicaveis) return null;
  const f = sim / aplicaveis;
  return { pontuacao: f, classificacao: f <= 0.3 ? 'Péssimo' : f <= 0.5 ? 'Ruim' : f <= 0.7 ? 'Regular' : f < 1 ? 'Bom' : 'Ótimo' };
}

// ---------------------------------------------------------------- Não conformidades (TST notifica, fornecedor responde, TST avalia)

export type NcCompleta = {
  id: string;
  vistoria_id: string;
  item: number;
  empresa_id: string | null;
  quarto: string | null;
  descricao: string;
  recomendacao: string | null;
  prazo: string;
  situacao: 'aberta' | 'respondida' | 'regularizada' | 'reaberta';
  resposta: string | null;
  resposta_fotos: string[];
  respondida_em: string | null;
  avaliada_em: string | null;
  motivo_reabertura: string | null;
  criado_em: string;
};
const CAMPOS_NC = 'id, vistoria_id, item, empresa_id, quarto, descricao, recomendacao, prazo, situacao, resposta, resposta_fotos, respondida_em, avaliada_em, motivo_reabertura, criado_em';

export const NOMES_SITUACAO_NC = {
  aberta: 'Aguardando o fornecedor',
  respondida: 'Respondida, aguardando avaliação',
  regularizada: 'Regularizada',
  reaberta: 'Não aceita, aguardando o fornecedor',
} as const;

export async function lerNcsDaVistoria(vistoriaId: string): Promise<NcCompleta[]> {
  const { data, error } = await supabase.from('seg_nao_conformidades').select(CAMPOS_NC).eq('vistoria_id', vistoriaId).order('item');
  if (error) throw error;
  return (data ?? []) as NcCompleta[];
}

export async function notificarFornecedor(vistoriaId: string, itens: number[]): Promise<number> {
  const { data, error } = await supabase.rpc('notificar_nao_conformidades', { p_vistoria: vistoriaId, p_itens: itens });
  if (error) throw error;
  return data as number;
}

// Histórico das ações (itens a regularizar) da Segurança da obra. obraId nulo = todas as obras do acesso.
export type AcaoSeguranca = {
  id: string; situacao: NcCompleta['situacao']; descricao: string; recomendacao: string | null; quarto: string | null;
  prazo: string; criado_em: string; respondida_em: string | null; avaliada_em: string | null; resposta: string | null;
  motivo_reabertura: string | null; respondida_por: string | null; avaliada_por: string | null;
  empresa_id: string | null; empresa: string; obra_id: string; obra: string; vistoria_id: string; data_vistoria: string; local: string;
};
export async function lerAcoesSeguranca(obraId: string | null): Promise<AcaoSeguranca[]> {
  const { data, error } = await supabase.rpc('acoes_seguranca', { p_obra: obraId });
  if (error) throw error;
  return (Array.isArray(data) ? data : []) as AcaoSeguranca[];
}

export async function avaliarNc(id: string, aprovar: boolean, motivo: string | null) {
  const { error } = await supabase.rpc('avaliar_nao_conformidade', { p_nc: id, p_aprovar: aprovar, p_motivo: motivo });
  if (error) throw error;
}

export async function responderNc(id: string, resposta: string, fotos: string[]) {
  const { error } = await supabase.rpc('responder_nao_conformidade', { p_nc: id, p_resposta: resposta, p_fotos: fotos });
  if (error) throw error;
}

// Fornecedor: alojamentos sob responsabilidade dele (só aparecem as vistorias concluídas) e itens a regularizar.
// ---------------------------------------------------------------- Resumo (engenharia e fornecedor só veem números)
// A vistoria completa (fotos, moradores, assinaturas) fica com o TST e o administrativo; o banco entrega só o resumo.

export type ItemFrequente = { texto: string; qtd: number };
export type BlocoResumo = {
  conformidade: number | null;
  vistorias: number;
  ultima: string | null;
  meses: { mes: string; pct: number | null; qtd: number }[];
  mais_nao: ItemFrequente[];
};
export type AcaoObra = {
  alojamento: string;
  quarto: string | null;
  emais: boolean;
  fornecedor: string;
  descricao: string;
  recomendacao: string | null;
  prazo: string;
  situacao: NcCompleta['situacao'];
};
export type ResumoObra = {
  metas: { alojamento: number; canteiro: number };
  alojamento: BlocoResumo & { por_alojamento: { nome: string; pct: number | null; data: string }[]; alojamentos_ativos: number };
  canteiro: BlocoResumo;
  maquinas: { conformidade: number | null; dias: number; nao_conformes: number; mais_nc: ItemFrequente[] };
  acoes: AcaoObra[];
};

export async function lerResumoObra(obraId: string, desde: string): Promise<ResumoObra> {
  const { data, error } = await supabase.rpc('seg_resumo_obra', { p_obra: obraId, p_desde: desde });
  if (error) throw error;
  return data as ResumoObra;
}

export type AcaoFornecedor = Pick<
  NcCompleta,
  'id' | 'descricao' | 'recomendacao' | 'prazo' | 'situacao' | 'resposta' | 'resposta_fotos' | 'respondida_em' | 'motivo_reabertura' | 'avaliada_em'
> & { alojamento: string; obra: string; quarto?: string | null };
export type ResumoFornecedor = {
  meta: number;
  periodo: BlocoResumo;
  alojamentos: { id: string; nome: string; obra: string; data: string | null; pct: number | null }[];
  acoes: AcaoFornecedor[];
};

export async function lerResumoFornecedor(desde: string): Promise<ResumoFornecedor> {
  const { data, error } = await supabase.rpc('seg_resumo_fornecedor', { p_desde: desde });
  if (error) throw error;
  return data as ResumoFornecedor;
}

// Pendências da Emais (estrutura do alojamento da Emais): a engenharia da obra responde, o TST aceita ou devolve.
export type PendenciaEmais = AcaoFornecedor & { vistoria_id: string; data_vistoria: string; fotos_problema: string[] };

export async function lerPendenciasEmais(obraId: string): Promise<PendenciaEmais[]> {
  const { data, error } = await supabase.rpc('seg_pendencias_emais', { p_obra: obraId });
  if (error) throw error;
  return (data ?? []) as PendenciaEmais[];
}

export async function contarNcsAbertas(): Promise<number> {
  const { count, error } = await supabase.from('seg_nao_conformidades').select('id', { count: 'exact', head: true }).in('situacao', ['aberta', 'reaberta']);
  if (error) throw error;
  return count ?? 0;
}

// ---------------------------------------------------------------- Termo de uso do alojamento

export type Termo = {
  id: string;
  alojamento_id: string;
  colaborador_id: string | null;
  nome: string;
  funcao: string | null;
  data_ingresso: string | null;
  local: string | null;
  data: string;
  assinatura: string | null;
  representante_nome: string | null;
  representante_assinatura: string | null;
  versao: number;
  criado_em: string;
};

export async function lerTermos(alojamentoId: string): Promise<Termo[]> {
  const { data, error } = await supabase
    .from('seg_termos_alojamento')
    .select('id, alojamento_id, colaborador_id, nome, funcao, data_ingresso, local, data, assinatura, representante_nome, representante_assinatura, versao, criado_em')
    .eq('alojamento_id', alojamentoId)
    .order('criado_em', { ascending: false });
  if (error) throw error;
  return (data ?? []) as Termo[];
}

export async function criarTermo(t: Omit<Termo, 'id' | 'criado_em'>): Promise<Termo> {
  const { data, error } = await supabase
    .from('seg_termos_alojamento')
    .insert(t)
    .select('id, alojamento_id, colaborador_id, nome, funcao, data_ingresso, local, data, assinatura, representante_nome, representante_assinatura, versao, criado_em')
    .single();
  if (error) throw error;
  return data as Termo;
}

// ---------------------------------------------------------------- Canteiro (vistoria sem alojamento)

export type VistoriaResumo = Pick<Vistoria, 'id' | 'modelo_codigo' | 'data_vistoria' | 'classificacao' | 'situacao' | 'fotos_expiram_em' | 'fotos_excluidas_em'>;

export async function lerVistoriasCanteiro(obraId: string): Promise<VistoriaResumo[]> {
  const { data, error } = await supabase
    .from('seg_vistorias')
    .select('id, modelo_codigo, data_vistoria, classificacao, situacao, fotos_expiram_em, fotos_excluidas_em')
    .eq('obra_id', obraId)
    .is('alojamento_id', null)
    .order('data_vistoria', { ascending: false });
  if (error) throw error;
  return (data ?? []) as VistoriaResumo[];
}

export async function nomeDaObra(obraId: string): Promise<string> {
  const { data, error } = await supabase.from('obras').select('nome').eq('id', obraId).single();
  if (error) throw error;
  return data.nome as string;
}

export async function lerModelo(codigo: string): Promise<Modelo | null> {
  const { data, error } = await supabase.from('seg_modelos').select('codigo, grupo, nome, itens, versao, ativo, atualizado_em').eq('codigo', codigo).maybeSingle();
  if (error) throw error;
  return data as Modelo | null;
}

// ---------------------------------------------------------------- Formulários (revisões, só o administrativo altera)

export type Revisao = { id: string; versao: number; nome: string; itens: string[]; ativo: boolean; motivo: string; criado_em: string; autor: { nome: string } | null };

export async function lerTodosModelos(): Promise<Modelo[]> {
  const { data, error } = await supabase.from('seg_modelos').select('codigo, grupo, nome, itens, versao, ativo, atualizado_em').order('grupo').order('ordem');
  if (error) throw error;
  return (data ?? []) as Modelo[];
}

export async function lerRevisoes(codigo: string): Promise<Revisao[]> {
  const { data, error } = await supabase
    .from('seg_modelos_revisoes')
    .select('id, versao, nome, itens, ativo, motivo, criado_em, autor:usuarios(nome)')
    .eq('codigo', codigo)
    .order('versao', { ascending: false });
  if (error) throw error;
  return (data ?? []) as unknown as Revisao[];
}

export async function salvarModelo(m: { codigo: string | null; grupo: Modelo['grupo']; nome: string; itens: string[]; ativo: boolean; motivo: string }) {
  const { data, error } = await supabase.rpc('salvar_modelo_seg', {
    p_codigo: m.codigo, p_grupo: m.grupo, p_nome: m.nome, p_itens: m.itens, p_ativo: m.ativo, p_motivo: m.motivo,
  });
  if (error) throw error;
  return data as { codigo: string; versao: number };
}

export async function contarNcsParaAvaliar(): Promise<number> {
  const { count, error } = await supabase.from('seg_nao_conformidades').select('id', { count: 'exact', head: true }).eq('situacao', 'respondida');
  if (error) throw error;
  return count ?? 0;
}

export const NOMES_GRUPO = { alojamento: 'Alojamento', canteiro: 'Canteiro', maquina: 'Máquina' } as const;
