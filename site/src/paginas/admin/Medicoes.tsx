import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Pagina, Mensagem } from '../../componentes/Pagina';
import { Dialogo } from '../../componentes/Dialogo';
import { AbasMedicao, HistoricoMedicao } from './HistoricoMedicao';
import { Carregando } from '../../componentes/Carregando';
import { DialogoDispensa, type AlvoDispensa } from '../../componentes/DispensaMedicao';
import { mensagemDeErro } from '../../lib/supabase';
import { formatarCnpj } from '../../lib/consultas';
import { data, tamanhoArquivo } from '../../lib/formato';
import { prazoDe } from '../../lib/regras';
import { lerAlocacoes, lerEmpresasSemMensal, type AlocacaoResumo } from '../../lib/admin';
import {
  CHAVES_CONFERENCIA, abrirArquivoMedicao, arquivosAtuais, avaliarItem, baixarArquivoMedicao, baixarMedicao, competenciaPadrao,
  concluirConferencia, conferirColaborador, lerMedicao, lerMedicoes, lerTiposMedicao, lerTodasMedicoes, mesCurto, mesPorExtenso, nomeArquivoMedicao,
  combinarPrazo, desfazerDispensa, rotuloMedicao, seloDeMedicao, rotuloConferencia, rotuloSituacaoColaborador, rotuloStatusItem, seloItem,
  type ChaveConferencia, type DetalheMedicao, type ItemMedicao, type LinhaColaborador, type Marcacao, type Medicao,
  type SituacaoColaborador, type TipoMedicao,
} from '../../lib/medicao';

// Filtro "Todos os meses": medições do portal desde março de 2026.
const TODOS = 'todos';
const INICIO_PAINEL = '2026-03-01';

async function lerDoPainel(competencia: string): Promise<Medicao[]> {
  if (competencia !== TODOS) return lerMedicoes({ competencia });
  return (await lerTodasMedicoes()).filter((m) => m.competencia >= INICIO_PAINEL);
}

// Meses com medição: de março de 2026 (início do controle) até o mês atual.
function mesesDoPainel(): string[] {
  const lista: string[] = [];
  const hoje = new Date();
  for (let d = new Date(hoje.getFullYear(), hoje.getMonth(), 1); d >= new Date(2026, 2, 1); d.setMonth(d.getMonth() - 1)) {
    lista.push(`${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-01`);
  }
  return lista;
}

export function Medicoes() {
  const [params, setParams] = useSearchParams();
  const id = params.get('m');
  const competencia = params.get('mes') ?? competenciaPadrao();
  const doHistorico = params.get('de') === 'historico';
  if (id) return <DetalheAdmin id={id} aoVoltar={() => setParams(doHistorico ? { ver: 'historico' } : { mes: competencia })} />;
  if (params.get('ver') === 'historico') return <HistoricoMedicao />;
  return <Painel competencia={competencia} aoMudarMes={(mes) => setParams({ mes })} />;
}

// ---------------------------------------------------------------- Painel do mês

type Filtro = 'todas' | 'em_analise' | 'pendente' | 'retidas' | 'aprovadas' | 'dispensadas' | 'nao_iniciadas';

type NaoIniciada = { empresa_id: string; empresa: string; obra_id: string; obra: string; liberados: number };

function Painel({ competencia, aoMudarMes }: { competencia: string; aoMudarMes: (mes: string) => void }) {
  const [medicoes, setMedicoes] = useState<Medicao[] | null>(null);
  const [alocacoes, setAlocacoes] = useState<AlocacaoResumo[] | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [filtro, setFiltro] = useState<Filtro>('todas');
  const [busca, setBusca] = useState('');
  const [selecaoNI, setSelecaoNI] = useState<Set<string>>(new Set());
  const [dispensa, setDispensa] = useState<AlvoDispensa[] | null>(null);

  useEffect(() => {
    setMedicoes(null);
    setSelecaoNI(new Set());
    lerDoPainel(competencia)
      .then(setMedicoes)
      .catch((e) => setErro(mensagemDeErro(e)));
  }, [competencia]);

  useEffect(() => {
    Promise.all([lerAlocacoes(), lerEmpresasSemMensal()])
      .then(([l, semMensal]) => setAlocacoes(l.filter((a) => !semMensal.has(a.empresa_id))))
      .catch((e) => setErro(mensagemDeErro(e)));
  }, []);

  // Empresa com colaborador liberado na obra e sem medição no mês (nem no controle anterior, sem obra).
  const naoIniciadas = useMemo<NaoIniciada[]>(() => {
    if (!medicoes || !alocacoes || competencia === TODOS) return [];
    const comMedicao = new Set(medicoes.map((m) => `${m.empresa_id}|${m.obra_id ?? ''}`));
    const semObra = new Set(medicoes.filter((m) => !m.obra_id).map((m) => m.empresa_id));
    const pares = new Map<string, NaoIniciada>();
    for (const a of alocacoes) {
      if (a.status !== 'liberado') continue;
      const chave = `${a.empresa_id}|${a.obra_id}`;
      if (comMedicao.has(chave) || semObra.has(a.empresa_id)) continue;
      const p = pares.get(chave) ?? { empresa_id: a.empresa_id, empresa: a.empresa, obra_id: a.obra_id, obra: a.obra, liberados: 0 };
      p.liberados += 1;
      pares.set(chave, p);
    }
    return [...pares.values()].sort((x, y) => x.empresa.localeCompare(y.empresa, 'pt-BR'));
  }, [medicoes, alocacoes, competencia]);

  const contagem = useMemo(() => {
    const l = medicoes ?? [];
    return {
      todas: l.length,
      em_analise: l.filter((m) => m.status === 'em_analise').length,
      pendente: l.filter((m) => m.status === 'pendente_fornecedor' || m.status === 'aberta').length,
      retidas: l.filter((m) => m.retida).length,
      aprovadas: l.filter((m) => m.status === 'aprovada' && !m.dispensada_em).length,
      dispensadas: l.filter((m) => m.dispensada_em).length,
      nao_iniciadas: naoIniciadas.length,
      no_prazo: l.filter((m) => m.entregue_no_prazo).length,
      // Dispensada não conta na entrega no prazo: não havia o que entregar.
      a_entregar: l.filter((m) => !m.dispensada_em).length,
    };
  }, [medicoes, naoIniciadas]);

  const visiveis = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return (medicoes ?? [])
      .filter((m) => {
        if (filtro === 'em_analise') return m.status === 'em_analise';
        if (filtro === 'pendente') return m.status === 'pendente_fornecedor' || m.status === 'aberta';
        if (filtro === 'retidas') return m.retida;
        if (filtro === 'aprovadas') return m.status === 'aprovada' && !m.dispensada_em;
        if (filtro === 'dispensadas') return !!m.dispensada_em;
        return filtro === 'todas';
      })
      .filter((m) => !t || m.empresa.toLowerCase().includes(t) || (m.obra ?? '').toLowerCase().includes(t))
      // Fila do mais antigo para o mais novo, como na integração: mês trabalhado e, dentro dele, a ordem de envio.
      .sort(
        (a, b) =>
          ordemPainel(a) - ordemPainel(b) ||
          a.competencia.localeCompare(b.competencia) ||
          (a.enviada_em ?? a.primeiro_envio_em ?? '9999').localeCompare(b.enviada_em ?? b.primeiro_envio_em ?? '9999') ||
          a.empresa.localeCompare(b.empresa, 'pt-BR'),
      );
  }, [medicoes, filtro, busca]);

  const naoIniciadasVisiveis = naoIniciadas.filter((n) => {
    const t = busca.trim().toLowerCase();
    return !t || n.empresa.toLowerCase().includes(t) || n.obra.toLowerCase().includes(t);
  });

  const carregando = !medicoes || !alocacoes;

  return (
    <Pagina
      titulo="Medição mensal"
      apoio="Conferência do F.48 enviado por obra, até o dia 25 do mês seguinte ao trabalhado."
      abas={<AbasMedicao atual="mes" />}
    >
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}

      <div className="filtros">
        <label className="campo">
          <span>Mês trabalhado</span>
          <select value={competencia} onChange={(e) => aoMudarMes(e.target.value)}>
            <option value={TODOS}>Todos os meses</option>
            {mesesDoPainel().map((c) => (
              <option key={c} value={c}>{mesPorExtenso(c)}</option>
            ))}
          </select>
        </label>
        <label className="campo campo-busca">
          <span>Buscar</span>
          <input type="search" placeholder="Empresa ou obra" value={busca} onChange={(e) => setBusca(e.target.value)} />
        </label>
      </div>

      {carregando && !erro && <Carregando />}

      {!carregando && (
        <>
          <div className="chips chips-filtro" role="group" aria-label="Filtrar medições">
            {(
              [
                ['todas', 'Todas', contagem.todas],
                ['em_analise', 'Para conferir', contagem.em_analise],
                ['pendente', 'Com o fornecedor', contagem.pendente],
                ['retidas', 'Retidas', contagem.retidas],
                ['aprovadas', 'Aprovadas', contagem.aprovadas],
                ['dispensadas', 'Dispensadas', contagem.dispensadas],
                ['nao_iniciadas', 'Não começaram', contagem.nao_iniciadas],
              ] as [Filtro, string, number][]
            ).map(([f, rotulo, n]) => (
              <button key={f} type="button" className="chip" aria-pressed={filtro === f} onClick={() => setFiltro(f)}>
                {rotulo} <span className="chip-numero">{n}</span>
              </button>
            ))}
          </div>
          <p className="dica">
            {competencia === TODOS
              ? `Todos os meses desde ${mesPorExtenso(INICIO_PAINEL)}, do mais antigo para o mais novo. Entregues no prazo: ${contagem.no_prazo} de ${contagem.a_entregar}.`
              : `Prazo de ${mesPorExtenso(competencia)}: ${data(prazoDe(competencia))}. Entregues no prazo: ${contagem.no_prazo} de ${contagem.a_entregar}.`}
            {contagem.dispensadas > 0 && ` ${contagem.dispensadas} ${contagem.dispensadas === 1 ? 'dispensada' : 'dispensadas'}, fora da conta.`}
          </p>

          {filtro !== 'nao_iniciadas' && (
            <section className="bloco">
              <div className="tabela-rolagem">
                <table className="tabela tabela-lista tabela-densa tabela-medicao">
                  <thead>
                    <tr>
                      <th scope="col">Empresa</th>
                      <th scope="col">Obra</th>
                      {competencia === TODOS && <th scope="col">Mês</th>}
                      <th scope="col">Situação</th>
                      <th scope="col">Entrega</th>
                      <th scope="col">O que falta</th>
                      <th scope="col">Cobrança</th>
                      <th scope="col"><span className="sr">Abrir</span></th>
                    </tr>
                  </thead>
                  <tbody>
                    {visiveis.length === 0 && (
                      <tr>
                        <td colSpan={competencia === TODOS ? 8 : 7} className="vazio-linha">Nenhuma medição neste filtro.</td>
                      </tr>
                    )}
                    {visiveis.map((m) => (
                      <tr key={m.id}>
                        <th scope="row">
                          {m.empresa}
                          <small className="sub">{formatarCnpj(m.cnpj)}{!m.email_cobranca && <span className="texto-alerta"> · sem e-mail</span>}</small>
                        </th>
                        <td className="num quebra" data-rotulo="Obra">{m.obra ?? <span className="sub">Sem obra (planilha)</span>}</td>
                        {competencia === TODOS && <td className="num" data-rotulo="Mês">{mesCurto(m.competencia)}</td>}
                        <td className="num" data-rotulo="Situação">
                          <span className={`selo selo-mini ${seloDeMedicao(m)}`}>{rotuloMedicao(m)}</span>
                          {m.dispensada_em && <small className="sub" title={m.motivo_dispensa ?? ''}>{m.motivo_dispensa}</small>}
                          {m.retida && <small className="sub texto-erro">retida</small>}
                          {m.em_atraso && <small className="sub texto-alerta">em atraso, até {data(m.prazo_combinado && m.prazo_combinado > m.tolerancia ? m.prazo_combinado : m.tolerancia).slice(0, 5)}</small>}
                          {m.prazo_combinado && m.status !== 'aprovada' && <small className="sub">combinado até {data(m.prazo_combinado).slice(0, 5)}</small>}
                        </td>
                        <td className="num" data-rotulo="Entrega">
                          {m.dispensada_em ? <span className="sub">Dispensada em {data(m.dispensada_em)}</span> : m.primeiro_envio_em ? data(m.primeiro_envio_em) : <span className="sub">Não enviada</span>}
                          {m.primeiro_envio_em && <small className={m.entregue_no_prazo ? 'sub' : 'sub texto-alerta'}>{m.entregue_no_prazo ? 'no prazo' : 'fora do prazo'}</small>}
                        </td>
                        <td className="num quebra" data-rotulo="O que falta">{oQueFalta(m)}</td>
                        <td className="num" data-rotulo="Cobrança">
                          {m.ultima_cobranca_em ? (
                            <Link className="link-acao" title="Ver o e-mail em Notificações > Cobranças enviadas" to={`/notificacoes?ver=cobrancas&busca=${encodeURIComponent(m.empresa)}`}>{data(m.ultima_cobranca_em)}</Link>
                          ) : <span className="sub">Nenhuma</span>}
                        </td>
                        <td className="acoes">
                          <Link className={m.status === 'em_analise' ? 'botao botao-pequeno' : 'botao botao-secundario botao-pequeno'} to={`/medicao?m=${m.id}&mes=${competencia}`}>
                            {m.status === 'em_analise' ? 'Conferir' : 'Abrir'}
                          </Link>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          )}

          {filtro === 'nao_iniciadas' && (
            <section className="bloco">
              <p className="apoio">
                Empresas com liberados na obra que não começaram a medição de {mesPorExtenso(competencia)}. Se não atuou no mês, use Dispensar com o motivo.
              </p>
              {naoIniciadasVisiveis.length > 0 && (
                <div className="barra-lista">
                  <span className="dica">
                    {selecaoNI.size > 0 ? `${selecaoNI.size} ${selecaoNI.size === 1 ? 'selecionada' : 'selecionadas'}` : 'Marque as empresas para dispensar de uma vez com o mesmo motivo.'}
                  </span>
                  <button
                    type="button"
                    className="botao botao-secundario botao-pequeno"
                    disabled={selecaoNI.size === 0}
                    onClick={() =>
                      setDispensa(
                        naoIniciadas
                          .filter((n) => selecaoNI.has(`${n.empresa_id}|${n.obra_id}`))
                          .map((n) => ({ empresa_id: n.empresa_id, empresa: n.empresa, obra_id: n.obra_id, obra: n.obra, competencia })),
                      )
                    }
                  >
                    Dispensar selecionadas
                  </button>
                </div>
              )}
              <div className="tabela-rolagem">
                <table className="tabela tabela-lista tabela-compacta">
                  <thead>
                    <tr>
                      <th scope="col"><span className="sr">Marcar</span></th>
                      <th scope="col">Empresa</th>
                      <th scope="col">Obra</th>
                      <th scope="col">Liberados hoje</th>
                      <th scope="col"><span className="sr">Dispensar</span></th>
                    </tr>
                  </thead>
                  <tbody>
                    {naoIniciadasVisiveis.length === 0 && (
                      <tr>
                        <td colSpan={5} className="vazio-linha">Todas as empresas com liberados já começaram ou foram dispensadas.</td>
                      </tr>
                    )}
                    {naoIniciadasVisiveis.map((n) => {
                      const chave = `${n.empresa_id}|${n.obra_id}`;
                      return (
                        <tr key={chave}>
                          <td>
                            <input
                              type="checkbox"
                              aria-label={`Marcar ${n.empresa}`}
                              checked={selecaoNI.has(chave)}
                              onChange={() =>
                                setSelecaoNI((s0) => {
                                  const novo = new Set(s0);
                                  if (novo.has(chave)) novo.delete(chave);
                                  else novo.add(chave);
                                  return novo;
                                })
                              }
                            />
                          </td>
                          <th scope="row">{n.empresa}</th>
                          <td>{n.obra}</td>
                          <td>{n.liberados}</td>
                          <td className="acoes">
                            <button
                              type="button"
                              className="botao botao-secundario botao-pequeno"
                              onClick={() => setDispensa([{ empresa_id: n.empresa_id, empresa: n.empresa, obra_id: n.obra_id, obra: n.obra, competencia }])}
                            >
                              Dispensar
                            </button>
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            </section>
          )}
        </>
      )}

      <DialogoDispensa
        alvos={dispensa}
        aoFechar={() => setDispensa(null)}
        aoDispensar={async (n, falhas) => {
          setDispensa(null);
          setSelecaoNI(new Set());
          setOk(`${n === 1 ? 'Medição dispensada' : `${n} medições dispensadas`}. O fornecedor vê o motivo no portal e a pendência saiu da cobrança.`);
          if (falhas.length) setErro(`Não dispensadas: ${falhas.join(' · ')}`);
          setMedicoes(await lerDoPainel(competencia));
        }}
      />

    </Pagina>
  );
}



function ordemPainel(m: Medicao): number {
  if (m.status === 'em_analise') return 0;
  if (m.retida) return 1;
  if (m.status === 'pendente_fornecedor') return 2;
  if (m.status === 'aberta') return 3;
  return 4;
}

function oQueFalta(m: Medicao): string {
  if (m.status === 'aprovada') return '';
  const partes: string[] = [];
  if (m.itens_em_analise > 0) partes.push(`${m.itens_em_analise} para conferir`);
  if (m.itens_devolvidos > 0) partes.push(`${m.itens_devolvidos} devolvidos`);
  const naoEnviados = m.itens_pendentes - m.itens_devolvidos;
  if (naoEnviados > 0) partes.push(`${naoEnviados} não enviados`);
  if (m.colaboradores_pendentes > 0) partes.push(`${m.colaboradores_pendentes} colab. com pendência`);
  return partes.join(', ');
}


// ---------------------------------------------------------------- Conferência de uma medição

const CICLO: (Marcacao | undefined)[] = [undefined, 'ok', 'pendente', 'na'];
const SIMBOLO: Record<Marcacao, string> = { ok: 'OK', pendente: 'Pend.', na: 'N/A' };

function DetalheAdmin({ id, aoVoltar }: { id: string; aoVoltar: () => void }) {
  const [detalhe, setDetalhe] = useState<DetalheMedicao | null>(null);
  const [tipos, setTipos] = useState<TipoMedicao[] | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState<string | null>(null);
  const [devolvendo, setDevolvendo] = useState<{ item: ItemMedicao; tipo: TipoMedicao } | null>(null);
  const [baixando, setBaixando] = useState(false);
  const [dispensa, setDispensa] = useState<AlvoDispensa[] | null>(null);

  const carregar = useCallback(async () => {
    try {
      setDetalhe(await lerMedicao(id));
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    }
  }, [id]);

  useEffect(() => {
    carregar();
    lerTiposMedicao().then(setTipos).catch((e) => setErro(mensagemDeErro(e)));
  }, [carregar]);

  async function executar(chave: string, acao: () => Promise<void>, sucesso?: string) {
    setErro(null);
    setOk(null);
    setOcupado(chave);
    try {
      await acao();
      await carregar();
      if (sucesso) setOk(sucesso);
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setOcupado(null);
    }
  }

  // Marcação de um colaborador: atualiza na tela na hora e grava em seguida.
  async function marcar(l: LinhaColaborador, conferencia: LinhaColaborador['conferencia'], situacao?: SituacaoColaborador) {
    setErro(null);
    setDetalhe((d) => d && { ...d, colaboradores: d.colaboradores.map((x) => (x.id === l.id ? { ...x, conferencia, situacao: situacao ?? x.situacao } : x)) });
    try {
      await conferirColaborador(l.id, conferencia, situacao);
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
      await carregar();
    }
  }

  async function marcarTudoOk() {
    if (!detalhe) return;
    setOcupado('tudo');
    setErro(null);
    try {
      const alvo = detalhe.colaboradores.filter((l) => l.situacao === 'trabalhou');
      await Promise.all(
        alvo.map((l) => {
          const c = { ...l.conferencia };
          CHAVES_CONFERENCIA.forEach((k) => {
            if (c[k] !== 'na') c[k] = 'ok';
          });
          return conferirColaborador(l.id, c);
        }),
      );
      setOk(`${alvo.length} colaboradores marcados como OK. Ajuste quem tiver pendência.`);
      await carregar();
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setOcupado(null);
    }
  }

  if (!detalhe || !tipos) {
    return (
      <Pagina titulo="Medição mensal">
        {erro ? <Mensagem tipo="erro">{erro}</Mensagem> : <Carregando />}
      </Pagina>
    );
  }

  const { medicao: m, itens, colaboradores: linhas } = detalhe;
  const itemPorTipo = new Map(itens.map((i) => [i.tipo_codigo, i]));
  const emAnalise = itens.filter((i) => i.status === 'em_analise').length;
  const totalArquivos = itens.reduce((n, i) => n + arquivosAtuais(i).filter((a) => !a.apagado_em).length, 0);
  const daPlanilha = m.origem === 'migracao';
  const dispensada = !!m.dispensada_em;

  return (
    <Pagina
      titulo={`${m.empresa}, ${mesCurto(m.competencia)}`}
      apoio={`${m.obra ? `Obra ${m.obra}` : 'Controle anterior, sem obra'}. Medição de ${mesPorExtenso(m.competencia)}, entrega até ${data(m.prazo)}.`}
      acoes={
        <span className="linha-botoes">
          {m.status !== 'aprovada' && m.obra_id && (
            <button
              type="button"
              className="botao botao-secundario"
              onClick={() => setDispensa([{ empresa_id: m.empresa_id, empresa: m.empresa, obra_id: m.obra_id!, obra: m.obra ?? '', competencia: m.competencia }])}
            >
              Dispensar medição
            </button>
          )}
          <button type="button" className="botao botao-discreto" onClick={aoVoltar}>
            Voltar ao painel
          </button>
        </span>
      }
    >
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}

      {dispensada && (
        <div className="aviso aviso-ok barra-lista">
          <span>
            <span className="selo selo-doc-dispensado">Dispensada</span> em {data(m.dispensada_em)}{m.dispensada_por ? ` por ${m.dispensada_por}` : ''}.
            {m.motivo_dispensa && <> Motivo: {m.motivo_dispensa}</>}
          </span>
          <button
            type="button"
            className="botao botao-secundario botao-pequeno"
            disabled={ocupado === 'desfazer'}
            onClick={async () => {
              if (!window.confirm('Desfazer a dispensa? A medição volta a ser cobrada do fornecedor.')) return;
              setErro(null);
              setOcupado('desfazer');
              try {
                const r = await desfazerDispensa(m.id);
                if (r === 'apagada') {
                  aoVoltar();
                  return;
                }
                await carregar();
                setOk('Dispensa desfeita. A medição voltou para a situação anterior e entra de novo na cobrança.');
              } catch (e) {
                setErro(mensagemDeErro(e as Error));
              } finally {
                setOcupado(null);
              }
            }}
          >
            Desfazer dispensa
          </button>
        </div>
      )}

      <dl className="ficha caixa">
        <div>
          <dt>Situação</dt>
          <dd>
            <span className={`selo ${seloDeMedicao(m)}`}>{rotuloMedicao(m)}</span>
            {m.retida && <span className="texto-erro"> retida</span>}
            {m.em_atraso && <span className="texto-alerta"> em atraso</span>}
          </dd>
        </div>
        <div>
          <dt>Primeiro envio</dt>
          <dd>{m.primeiro_envio_em ? `${data(m.primeiro_envio_em)}, ${m.entregue_no_prazo ? 'no prazo' : 'fora do prazo'}` : 'Não enviada'}</dd>
        </div>
        <div>
          <dt>Última conferência</dt>
          <dd>{m.ultima_analise_em ? `${data(m.ultima_analise_em)}${m.conferente ? `, ${m.conferente}` : ''}` : 'Nenhuma'}</dd>
        </div>
        <div>
          <dt>CNPJ</dt>
          <dd>{formatarCnpj(m.cnpj)}</dd>
        </div>
        <div>
          <dt>E-mail de cobrança</dt>
          <dd>{m.email_cobranca ?? 'Não cadastrado'}</dd>
        </div>
        <div>
          <dt>Última cobrança automática</dt>
          <dd>{m.ultima_cobranca_em ? <Link className="link-acao" to={`/notificacoes?ver=cobrancas&busca=${encodeURIComponent(m.empresa)}`}>{data(m.ultima_cobranca_em)}</Link> : 'Nenhuma'}</dd>
        </div>
        {m.observacao && (
          <div>
            <dt>Observação</dt>
            <dd>{m.observacao}</dd>
          </div>
        )}
      </dl>

      {m.status !== 'aprovada' && (
        <PrazoCombinado
          medicao={m}
          aoSalvar={(dataIso, obs) =>
            executar('combinado', () => combinarPrazo(m.id, dataIso, obs), dataIso ? `Data combinada registrada: ${data(dataIso)}. A retenção espera até essa data.` : 'Data combinada removida.')
          }
        />
      )}

      {daPlanilha && <p className="aviso aviso-ok">Medição trazida da planilha de controle. Os arquivos dela estão no SharePoint, não no portal.</p>}

      <section className="bloco">
        <div className="barra-lista">
          <h2 className="bloco-titulo">Documentos</h2>
          {totalArquivos > 0 && (
            <span className="filtros-acao">
              <button
                type="button"
                className="botao botao-pequeno"
                disabled={baixando}
                onClick={async () => {
                  setBaixando(true);
                  setErro(null);
                  try {
                    const n = await baixarMedicao(detalhe, (f, t) => setOk(`Baixando ${f} de ${t} arquivos`));
                    setOk(`${n} ${n === 1 ? 'arquivo baixado' : 'arquivos baixados'} num ZIP, já com o nome padronizado. O prazo de 30 dias para apagar começa agora.`);
                    await carregar();
                  } catch (e) {
                    setErro(mensagemDeErro(e as Error));
                  } finally {
                    setBaixando(false);
                  }
                }}
              >
                {baixando ? 'Preparando ZIP' : `Baixar todos (${totalArquivos})`}
              </button>
              <small className="dica">Nome dos arquivos: AAAAMM_documento_empresa</small>
            </span>
          )}
        </div>
        <div className="tabela-rolagem">
          <table className="tabela tabela-lista">
            <thead>
              <tr>
                <th scope="col">Item</th>
                <th scope="col">Situação</th>
                <th scope="col">Arquivo</th>
                <th scope="col"><span className="sr">Ações</span></th>
              </tr>
            </thead>
            <tbody>
              {tipos.map((t) => {
                const item = itemPorTipo.get(t.codigo);
                if (!item) return null;
                const arquivos = arquivosAtuais(item);
                const ativos = arquivos.filter((a) => !a.apagado_em);
                return (
                  <tr key={t.codigo}>
                    <th scope="row">
                      {t.item}. {t.nome}
                      {t.coletivo && <small className="sub">Conferido por colaborador</small>}
                    </th>
                    <td>
                      <span className={`selo ${seloItem[item.status]}`}>{rotuloStatusItem[item.status]}</span>
                      {item.status === 'devolvido' && item.motivo_devolucao && <small className="sub texto-erro">{item.motivo_devolucao}</small>}
                      {item.justificativa && <small className="sub">Não se aplica: {item.justificativa}</small>}
                    </td>
                    <td>
                      {arquivos.length === 0 && <span className="sub">{item.justificativa ? '' : 'Sem arquivo'}</span>}
                      {arquivos.map((a) => (
                        <div key={a.id} className="arquivo">
                          {a.apagado_em ? (
                            <span className="sub">{a.nome_original} (apagado)</span>
                          ) : (
                            <>
                              <button type="button" className="link-botao" title={a.nome_original} onClick={() => abrirArquivoMedicao(a.caminho).catch((e) => setErro(mensagemDeErro(e)))}>
                                {nomeArquivoMedicao(m, item, a, ativos.indexOf(a) + 1, ativos.length)}
                              </button>
                              <small className="sub">
                                {tamanhoArquivo(a.tamanho_bytes)}, enviado em {data(a.enviado_em)}
                                {a.baixado_em ? `, baixado em ${data(a.baixado_em)}` : ''}
                              </small>
                              <button
                                type="button"
                                className="botao botao-discreto botao-pequeno"
                                onClick={() => executar(a.id, () => baixarArquivoMedicao(m, item, a))}
                              >
                                Baixar
                              </button>
                            </>
                          )}
                        </div>
                      ))}
                      {item.versao > 1 && <small className="sub">Envio nº {item.versao}</small>}
                    </td>
                    <td className="acoes">
                      {!dispensada && item.status === 'em_analise' && (
                        <>
                          <button
                            type="button"
                            className="botao botao-pequeno"
                            disabled={ocupado === item.id}
                            onClick={() => executar(item.id, () => avaliarItem(item.id, true), `${t.nome}: ${item.justificativa ? 'não se aplica confirmado' : 'aprovado'}.`)}
                          >
                            {item.justificativa ? 'Aceitar' : 'Aprovar'}
                          </button>
                          <button type="button" className="botao botao-secundario botao-pequeno" disabled={ocupado === item.id} onClick={() => setDevolvendo({ item, tipo: t })}>
                            Devolver
                          </button>
                        </>
                      )}
                      {!dispensada && (item.status === 'aprovado' || item.status === 'nao_aplica') && !daPlanilha && (
                        <button type="button" className="botao botao-discreto botao-pequeno" disabled={ocupado === item.id} onClick={() => setDevolvendo({ item, tipo: t })}>
                          Devolver
                        </button>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </section>

      <section className="bloco">
        <div className="barra-lista">
          <h2 className="bloco-titulo">
            Conferência por colaborador <span className="sub">{linhas.length}</span>
          </h2>
          {linhas.length > 0 && (
            <button type="button" className="botao botao-secundario botao-pequeno" disabled={ocupado === 'tudo'} onClick={marcarTudoOk}>
              Marcar tudo OK
            </button>
          )}
        </div>
        <p className="dica">Clique na célula para alternar: vazio, OK, pendente, N/A. Cada clique grava na hora.</p>
        <div className="tabela-rolagem">
          <table className="tabela tabela-compacta tabela-conferencia">
            <thead>
              <tr>
                <th scope="col">Colaborador</th>
                <th scope="col">Situação</th>
                {CHAVES_CONFERENCIA.map((k) => (
                  <th key={k} scope="col">{rotuloConferencia[k]}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {linhas.length === 0 && (
                <tr>
                  <td colSpan={2 + CHAVES_CONFERENCIA.length} className="vazio-linha">O fornecedor ainda não informou os colaboradores do mês.</td>
                </tr>
              )}
              {linhas.map((l) => (
                <tr key={l.id}>
                  <th scope="row">
                    {l.nome}
                    {!l.colaborador_id && <small className="sub">fora do cadastro do portal</small>}
                    {l.observacao && <small className="sub">{l.observacao}</small>}
                  </th>
                  <td>
                    <select aria-label={`Situação de ${l.nome}`} value={l.situacao} onChange={(e) => marcar(l, l.conferencia, e.target.value as SituacaoColaborador)}>
                      {(Object.keys(rotuloSituacaoColaborador) as SituacaoColaborador[]).map((s) => (
                        <option key={s} value={s}>{rotuloSituacaoColaborador[s]}</option>
                      ))}
                    </select>
                  </td>
                  {CHAVES_CONFERENCIA.map((k) => {
                    const v = l.conferencia[k];
                    return (
                      <td key={k}>
                        <button
                          type="button"
                          className={`marca marca-${v ?? 'vazia'}`}
                          aria-label={`${rotuloConferencia[k]} de ${l.nome}: ${v ? SIMBOLO[v] : 'sem marcação'}`}
                          onClick={() => {
                            const proximo = CICLO[(CICLO.indexOf(v) + 1) % CICLO.length];
                            const c: Partial<Record<ChaveConferencia, Marcacao>> = { ...l.conferencia };
                            if (proximo) c[k] = proximo;
                            else delete c[k];
                            marcar(l, c);
                          }}
                        >
                          {v ? SIMBOLO[v] : ''}
                        </button>
                      </td>
                    );
                  })}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {!dispensada && (!daPlanilha || m.status !== 'aprovada') ? (
        <section className="bloco zona-final">
          <p className="apoio">
            {emAnalise > 0
              ? `Faltam ${emAnalise} ${emAnalise === 1 ? 'item' : 'itens'} para conferir antes de concluir.`
              : 'Ao concluir, aprova se nada faltar; se faltar, volta para o fornecedor. O e-mail sai sozinho pelo envio automático.'}
          </p>
          <div className="linha-botoes">
            <button
              type="button"
              className="botao"
              disabled={emAnalise > 0 || ocupado === 'concluir'}
              onClick={() =>
                executar('concluir', async () => {
                  const novo = await concluirConferencia(m.id);
                  setOk(novo === 'aprovada'
                    ? 'Medição aprovada. O e-mail de aprovação entrou no envio automático.'
                    : 'Conferência concluída. A medição voltou para o fornecedor, e o e-mail com as pendências entrou no envio automático.');
                })
              }
            >
              Concluir conferência
            </button>
          </div>
        </section>
      ) : null}

      <DialogoDispensa
        alvos={dispensa}
        aoFechar={() => setDispensa(null)}
        aoDispensar={async () => {
          setDispensa(null);
          await carregar();
          setOk('Medição dispensada. O fornecedor vê o motivo no portal e a pendência saiu da cobrança.');
        }}
      />

      <Devolucao
        alvo={devolvendo}
        aoFechar={() => setDevolvendo(null)}
        aoDevolver={(motivo) => {
          const d = devolvendo!;
          setDevolvendo(null);
          executar(d.item.id, () => avaliarItem(d.item.id, false, motivo), `${d.tipo.nome} devolvido ao fornecedor.`);
        }}
      />

    </Pagina>
  );
}

// Quando o fornecedor responde à notificação com uma data, ela fica registrada e a retenção espera.
function PrazoCombinado({ medicao: m, aoSalvar }: { medicao: Medicao; aoSalvar: (dataIso: string | null, obs: string | null) => void }) {
  const [dataIso, setDataIso] = useState(m.prazo_combinado ?? '');
  const [obs, setObs] = useState(m.prazo_combinado_obs ?? '');
  useEffect(() => {
    setDataIso(m.prazo_combinado ?? '');
    setObs(m.prazo_combinado_obs ?? '');
  }, [m.prazo_combinado, m.prazo_combinado_obs]);
  return (
    <form
      className="caixa em-linha prazo-combinado"
      onSubmit={(e) => {
        e.preventDefault();
        aoSalvar(dataIso || null, obs.trim() || null);
      }}
    >
      <label className="campo campo-data">
        <span>Data combinada com o fornecedor</span>
        <input type="date" value={dataIso} min={m.prazo} onChange={(e) => setDataIso(e.target.value)} />
      </label>
      <label className="campo campo-busca">
        <span>Como foi combinado</span>
        <input type="text" value={obs} placeholder="Ex.: respondeu o e-mail em 27/10, contador envia até 05/11" onChange={(e) => setObs(e.target.value)} />
      </label>
      <button className="botao botao-secundario" type="submit" disabled={dataIso === (m.prazo_combinado ?? '') && obs === (m.prazo_combinado_obs ?? '')}>
        Salvar
      </button>
      <small className="dica">
        Tolerância padrão: {data(m.tolerancia)}. Com data combinada, a retenção e o aviso à obra esperam até essa data.
      </small>
    </form>
  );
}

const MOTIVOS = ['Arquivo ilegível ou cortado', 'Falta colaborador da lista', 'Documento de outro mês', 'Falta assinatura', 'Falta comprovante de pagamento'];

function Devolucao({ alvo, aoFechar, aoDevolver }: { alvo: { item: ItemMedicao; tipo: TipoMedicao } | null; aoFechar: () => void; aoDevolver: (m: string) => void }) {
  const [motivo, setMotivo] = useState('');
  useEffect(() => setMotivo(''), [alvo]);

  function enviar(e: FormEvent) {
    e.preventDefault();
    if (motivo.trim()) aoDevolver(motivo.trim());
  }

  return (
    <Dialogo aberto={!!alvo} titulo="Devolver item" aoFechar={aoFechar}>
      {alvo && (
        <form className="formulario formulario-largo" onSubmit={enviar}>
          <p className="apoio">
            {alvo.tipo.item}. {alvo.tipo.nome}. O fornecedor vê o motivo na medição e envia de novo.
          </p>
          <div className="chips" role="group" aria-label="Motivos comuns">
            {MOTIVOS.map((x) => (
              <button key={x} type="button" className="chip" onClick={() => setMotivo(x)}>
                {x}
              </button>
            ))}
          </div>
          <label className="campo">
            <span>Motivo da devolução</span>
            <textarea rows={3} value={motivo} onChange={(e) => setMotivo(e.target.value)} />
          </label>
          <div className="linha-botoes">
            <button className="botao" type="submit" disabled={!motivo.trim()}>Devolver ao fornecedor</button>
            <button className="botao botao-discreto" type="button" onClick={aoFechar}>Cancelar</button>
          </div>
        </form>
      )}
    </Dialogo>
  );
}
