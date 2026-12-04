import { useCallback, useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { Pagina, Mensagem } from '../../componentes/Pagina';
import { Carregando } from '../../componentes/Carregando';
import { Cartao } from '../../componentes/Graficos';
import { mensagemDeErro } from '../../lib/supabase';
import { data, diasAte } from '../../lib/formato';
import {
  NOME_AREA, lerFormulario, lerLista, nomeMes, nota, salvarAvaliacao, textoMedia,
  type Formulario, type ItemLista, type Lista, type Resposta, type SituacaoItem,
} from '../../lib/avaliacao';

// Avaliação mensal de fornecedores para quem avalia: engenharia e TST (cada fornecedor em cada obra sua) e o
// Suprimentos (uma vez por fornecedor). A lista do mês e o formulário do bloco da área.

const NOME_SITUACAO: Record<SituacaoItem, string> = {
  pendente: 'Pendente',
  rascunho: 'Rascunho',
  enviada: 'Avaliada',
  nao_respondida: 'Não respondida',
};
const SELO_SITUACAO: Record<SituacaoItem, string> = {
  pendente: 'selo-pendente_fornecedor',
  rascunho: 'selo-em_analise',
  enviada: 'selo-liberado',
  nao_respondida: 'selo-encerrado',
};

type Aba = 'avaliar' | 'avaliadas';

export function AvaliacaoFornecedores() {
  const [params, setParams] = useSearchParams();
  const aberto = params.get('empresa') && params.get('bloco') && params.get('mes')
    ? { empresa: params.get('empresa')!, obra: params.get('obra'), bloco: params.get('bloco')!, mes: params.get('mes')! }
    : null;
  const voltar = () => setParams(aberto ? { mes: aberto.mes } : {});
  if (aberto) return <FormularioBloco {...aberto} aoVoltar={voltar} />;
  return <ListaDoMes mes={params.get('mes')} aoAbrir={(i, mes) => setParams({ mes, empresa: i.empresa_id, bloco: i.bloco, ...(i.obra_id ? { obra: i.obra_id } : {}) })} aoMudarMes={(mes) => setParams(mes ? { mes } : {})} />;
}

function ListaDoMes({ mes, aoAbrir, aoMudarMes }: { mes: string | null; aoAbrir: (i: ItemLista, mes: string) => void; aoMudarMes: (mes: string | null) => void }) {
  const [lista, setLista] = useState<Lista | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [aba, setAba] = useState<Aba>('avaliar');
  const [obra, setObra] = useState('');

  useEffect(() => {
    setLista(null);
    lerLista(mes).then(setLista).catch((e) => setErro(mensagemDeErro(e)));
  }, [mes]);

  const obras = useMemo(() => [...new Map((lista?.itens ?? []).filter((i) => i.obra_id).map((i) => [i.obra_id!, i.obra!])).entries()].sort((a, b) => a[1].localeCompare(b[1])), [lista]);
  const filtrados = useMemo(() => (lista?.itens ?? []).filter((i) => !obra || i.obra_id === obra), [lista, obra]);
  const paraAvaliar = filtrados.filter((i) => i.situacao !== 'enviada');
  const avaliadas = filtrados.filter((i) => i.situacao === 'enviada');
  const visiveis = aba === 'avaliar' ? paraAvaliar : avaliadas;
  const notas = avaliadas.map((i) => i.nota).filter((n): n is number => n !== null);
  const mediaArea = notas.length ? notas.reduce((a, b) => a + Number(b), 0) / notas.length : null;
  const area = lista?.area;
  const pendentesAbertas = paraAvaliar.filter((i) => i.editavel).length;

  return (
    <Pagina
      titulo="Avaliação de fornecedores"
      apoio={
        area === 'suprimentos'
          ? 'Avaliação mensal dos prestadores de serviço. O Suprimentos responde o bloco comercial, uma vez por fornecedor.'
          : `Avaliação mensal dos prestadores de serviço das suas obras. ${area ? `A área ${NOME_AREA[area]} responde o bloco dela.` : ''}`
      }
      abas={
        lista?.competencia ? (
          <nav className="abas abas-botoes" aria-label="Avaliações">
            <button type="button" aria-current={aba === 'avaliar' ? 'page' : undefined} onClick={() => setAba('avaliar')}>
              Para avaliar ({paraAvaliar.length})
            </button>
            <button type="button" aria-current={aba === 'avaliadas' ? 'page' : undefined} onClick={() => setAba('avaliadas')}>
              Avaliadas ({avaliadas.length})
            </button>
          </nav>
        ) : undefined
      }
    >
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {!lista && !erro && <Carregando />}
      {lista && !lista.competencia && (
        <p className="vazio">
          {lista.ativa
            ? 'A avaliação está ativa e o primeiro mês ainda não abriu. Você recebe um e-mail quando houver fornecedores para avaliar.'
            : 'A avaliação mensal de fornecedores ainda não foi ativada pelo Suprimentos.'}
        </p>
      )}
      {lista?.competencia && (
        <>
          <div className="filtros">
            <label className="campo">
              <span>Mês avaliado</span>
              <select value={lista.competencia} onChange={(e) => aoMudarMes(e.target.value)}>
                {lista.competencias.map((m) => (
                  <option key={m.competencia} value={m.competencia}>{nomeMes(m.competencia)}{m.aberta ? ' (aberta)' : ''}</option>
                ))}
              </select>
            </label>
            {obras.length > 1 && (
              <label className="campo">
                <span>Obra</span>
                <select value={obra} onChange={(e) => setObra(e.target.value)}>
                  <option value="">Todas as obras</option>
                  {obras.map(([id, nome]) => <option key={id} value={id}>{nome}</option>)}
                </select>
              </label>
            )}
          </div>

          <div className="cartoes">
            <Cartao rotulo="Para avaliar" valor={String(pendentesAbertas)} apoio={`de ${filtrados.length} ${filtrados.length === 1 ? 'avaliação' : 'avaliações'} no mês`} alerta={pendentesAbertas > 0} />
            <Cartao
              rotulo="Prazo"
              valor={data(lista.prazo)}
              apoio={lista.aberta ? (diasAte(lista.prazo!) === 0 ? 'termina hoje' : `faltam ${diasAte(lista.prazo!)} dias`) : 'prazo encerrado'}
            />
            <Cartao rotulo={`Média ${area === 'suprimentos' ? 'do Suprimentos' : 'da sua área'} no mês`} valor={nota(mediaArea)} apoio={notas.length ? `nas ${notas.length} já avaliadas` : 'nenhuma avaliada ainda'} />
          </div>

          <section className="bloco">
            <h2 className="bloco-titulo">{aba === 'avaliar' ? 'Fornecedores para avaliar' : 'Avaliações enviadas'} em {nomeMes(lista.competencia).toLowerCase()}</h2>
            {visiveis.length === 0 ? (
              <p className="vazio">{aba === 'avaliar' ? 'Nenhuma avaliação pendente.' : 'Nenhuma avaliação enviada ainda.'}</p>
            ) : (
              <div className="tabela-rolagem">
                <table className="tabela tabela-lista">
                  <thead>
                    <tr>
                      <th scope="col">Fornecedor</th>
                      {area !== 'suprimentos' && <th scope="col">Obra</th>}
                      <th scope="col">Situação</th>
                      <th scope="col" className="num">Nota do bloco</th>
                      <th scope="col" className="num">Média anterior</th>
                      <th scope="col"><span className="sr">Ação</span></th>
                    </tr>
                  </thead>
                  <tbody>
                    {visiveis.map((i) => (
                      <tr key={`${i.empresa_id}-${i.obra_id}-${i.bloco}`}>
                        <th scope="row">
                          {i.empresa}
                          <small className="sub">{i.bloco_nome}</small>
                        </th>
                        {area !== 'suprimentos' && <td data-rotulo="Obra">{i.obra}</td>}
                        <td data-rotulo="Situação">
                          <span className={`selo ${SELO_SITUACAO[i.situacao]}`}>{NOME_SITUACAO[i.situacao]}</span>
                          {i.situacao === 'rascunho' && i.iniciada_por && <small className="sub">por {i.iniciada_por}</small>}
                          {i.situacao === 'enviada' && i.enviada_por && <small className="sub">por {i.enviada_por}, {data(i.enviada_em?.slice(0, 10))}</small>}
                          {i.situacao !== 'enviada' && i.editavel && i.ate !== lista.prazo && <small className="sub">reaberta até {data(i.ate)}</small>}
                        </td>
                        <td className="num" data-rotulo="Nota do bloco">{nota(i.nota)}</td>
                        <td className="num" data-rotulo="Média anterior">
                          {i.media !== null ? <span className={`faixa faixa-${i.faixa ?? 'X'}`} title={textoMedia(i.meses_media)}>{nota(i.media)}</span> : '-'}
                        </td>
                        <td className="acoes">
                          <button type="button" className={`botao botao-pequeno${i.editavel ? '' : ' botao-secundario'}`} onClick={() => aoAbrir(i, lista.competencia!)}>
                            {!i.editavel ? 'Ver' : i.situacao === 'rascunho' ? 'Continuar' : i.situacao === 'enviada' ? 'Revisar' : 'Avaliar'}
                          </button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
            <p className="dica">
              Entram os prestadores de serviço com colaborador liberado ou medição na obra no mês. Obra marcada como sem atuação não aparece.
              Depois do prazo, a avaliação pendente fica como não respondida e o peso do bloco é dividido entre os demais.
            </p>
          </section>
        </>
      )}
    </Pagina>
  );
}

function FormularioBloco({ mes, empresa, obra, bloco, aoVoltar }: { mes: string; empresa: string; obra: string | null; bloco: string; aoVoltar: () => void }) {
  const [f, setF] = useState<Formulario | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [respostas, setRespostas] = useState<Record<string, Resposta>>({});
  const [tolerancia, setTolerancia] = useState<string[]>([]);
  const [observacao, setObservacao] = useState('');
  const [comentar, setComentar] = useState<Record<string, boolean>>({});
  const [ocupado, setOcupado] = useState(false);

  const carregar = useCallback(() => {
    lerFormulario(mes, empresa, obra, bloco)
      .then((x) => {
        setF(x);
        setRespostas(x.resposta?.respostas ?? {});
        setTolerancia(x.resposta?.tolerancia ?? []);
        setObservacao(x.resposta?.observacao ?? '');
      })
      .catch((e) => setErro(mensagemDeErro(e)));
  }, [mes, empresa, obra, bloco]);
  useEffect(carregar, [carregar]);

  const grupos = useMemo(() => {
    const m = new Map<string, Formulario['perguntas']>();
    (f?.perguntas ?? []).forEach((p) => m.set(p.grupo || '', [...(m.get(p.grupo || '') ?? []), p]));
    return [...m.entries()];
  }, [f]);
  const pedeComentario = (v: number | null | undefined) => !!f?.escala.find((e) => e.valor === v)?.comentario;
  const respondidas = (f?.perguntas ?? []).filter((p) => respostas[p.codigo]?.na || typeof respostas[p.codigo]?.nota === 'number');
  const valores = respondidas.map((p) => respostas[p.codigo]?.nota).filter((n): n is number => typeof n === 'number');
  const parcial = tolerancia.length ? 0 : valores.length ? valores.reduce((a, b) => a + b, 0) / valores.length : null;
  const editavel = !!f?.editavel;

  function marcar(codigo: string, r: Resposta) {
    setRespostas((x) => ({ ...x, [codigo]: { ...r, comentario: x[codigo]?.comentario } }));
  }

  async function gravar(enviar: boolean) {
    if (!f) return;
    setOcupado(true);
    setErro(null);
    setOk(null);
    try {
      const r = await salvarAvaliacao({ competencia: mes, empresa, obra: f.obra_id, bloco, respostas, tolerancia, observacao, enviar });
      if (enviar) {
        setOk(`Avaliação enviada. Nota do bloco: ${nota(r.nota)}.`);
        window.dispatchEvent(new Event('notificacoes-mudaram'));
      } else setOk('Rascunho salvo.');
      carregar();
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setOcupado(false);
    }
  }

  const voltar = (
    <button type="button" className="link-voltar botao-link" onClick={aoVoltar}>
      Voltar para a lista
    </button>
  );
  if (!f) {
    return (
      <Pagina titulo="Avaliação de fornecedores" voltar={voltar}>
        {erro ? <Mensagem tipo="erro">{erro}</Mensagem> : <Carregando />}
      </Pagina>
    );
  }
  const ctx = f.contexto;
  return (
    <Pagina
      titulo={f.empresa}
      voltar={voltar}
      apoio={`${f.obra ? `Obra ${f.obra}` : 'Todas as obras'} · ${nomeMes(f.competencia)} · ${f.bloco.nome} (peso ${f.bloco.peso}%)`}
      acoes={
        editavel ? (
          <>
            {f.resposta?.situacao !== 'enviada' && <button type="button" className="botao botao-secundario" disabled={ocupado} onClick={() => gravar(false)}>Salvar rascunho</button>}
            <button type="button" className="botao" disabled={ocupado} onClick={() => gravar(true)}>{f.resposta?.situacao === 'enviada' ? 'Enviar de novo' : 'Enviar avaliação'}</button>
          </>
        ) : undefined
      }
    >
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}

      <div className="resumo-aval">
        <span>
          Média anterior
          <b>{ctx.resultado_anterior?.media !== null && ctx.resultado_anterior?.media !== undefined
            ? <span className={`faixa faixa-${ctx.resultado_anterior.faixa ?? 'X'}`}>{nota(ctx.resultado_anterior.media)} · {ctx.resultado_anterior.faixa}</span>
            : 'sem avaliação'}</b>
        </span>
        <span>Mês anterior neste bloco<b>{nota(ctx.nota_anterior)}</b></span>
        <span>Pendências no portal<b>{ctx.pendencias_portal ? `${ctx.pendencias_portal} colaborador(es) com documento pendente` : 'nenhuma'}</b></span>
        <span>Não conformidades abertas<b>{ctx.ncs_abertas}</b></span>
        <span>Prazo<b>{data(f.prazo)}</b></span>
      </div>

      {ctx.plano && ctx.plano.itens.length + (ctx.plano.melhorias ? 1 : 0) > 0 && (
        <section className="bloco bloco-destaque">
          <h2 className="bloco-titulo">Plano de ação do fornecedor <small className="sub">(avaliação de {nomeMes(ctx.plano.competencia).toLowerCase()})</small></h2>
          <p className="dica">Confira se o que o fornecedor prometeu foi feito antes de dar a nota.</p>
          <ul className="lista-simples">
            {ctx.plano.itens.map((i) => (
              <li key={i.chave}>
                <span>
                  <strong>{i.o_que}</strong>
                  <small className="sub">Responsável: {i.responsavel} · prazo {data(i.prazo)}</small>
                </span>
              </li>
            ))}
            {ctx.plano.melhorias && <li><span><strong>Melhorias propostas:</strong> {ctx.plano.melhorias}</span></li>}
          </ul>
        </section>
      )}

      <div className="aviso aviso-alerta">
        <span>
          <b>Como dar a nota:</b> {f.escala.map((e) => `${e.valor} ${e.nome}`).join(' · ')} · NA Não se aplica (sai da conta).
          {f.escala.some((e) => e.comentario) && ` Notas ${f.escala.filter((e) => e.comentario).map((e) => e.valor).join(' e ')} pedem comentário.`}
        </span>
      </div>

      {grupos.map(([grupo, perguntas]) => (
        <section key={grupo} className="bloco">
          {grupo && <h2 className="bloco-titulo">{grupo}</h2>}
          <ol className="lista-itens">
            {perguntas.map((p) => {
              const r = respostas[p.codigo];
              const n = r?.na ? null : r?.nota;
              const exige = pedeComentario(n);
              const mostrar = exige || comentar[p.codigo] || !!r?.comentario;
              const numero = (f.perguntas.findIndex((x) => x.codigo === p.codigo) ?? 0) + 1;
              return (
                <li key={p.codigo} className={`item-inspecao${n === 0 || n === 4 ? ' item-inspecao-nao' : ''}${!r?.na && typeof n !== 'number' ? ' item-inspecao-aberto' : ''}`}>
                  <p className="item-inspecao-texto">
                    <span className="item-inspecao-numero">{numero}</span>
                    {p.texto}
                  </p>
                  <div className="escolha-nota" role="radiogroup" aria-label={`Nota da pergunta ${numero}`}>
                    {f.escala.map((e) => (
                      <button key={e.valor} type="button" role="radio" disabled={!editavel} aria-checked={!r?.na && n === e.valor} className={`nota-${e.valor}`} onClick={() => marcar(p.codigo, { nota: e.valor })}>
                        {e.valor}
                        <small>{e.nome}</small>
                      </button>
                    ))}
                    <button type="button" role="radio" disabled={!editavel} aria-checked={!!r?.na} className="nota-na" onClick={() => marcar(p.codigo, { na: true })}>
                      NA
                      <small>Não se aplica</small>
                    </button>
                  </div>
                  {mostrar ? (
                    <label className="campo">
                      <span>Comentário{exige ? ' (obrigatório)' : ''}</span>
                      <textarea
                        rows={2}
                        disabled={!editavel}
                        value={r?.comentario ?? ''}
                        onChange={(e) => setRespostas((x) => ({ ...x, [p.codigo]: { ...x[p.codigo], comentario: e.target.value } }))}
                      />
                    </label>
                  ) : (
                    editavel && (
                      <button type="button" className="botao botao-discreto botao-pequeno item-comentar" onClick={() => setComentar((x) => ({ ...x, [p.codigo]: true }))}>
                        Comentar
                      </button>
                    )
                  )}
                </li>
              );
            })}
          </ol>
        </section>
      ))}

      {f.tolerancia.length > 0 && (
        <section className="bloco">
          <h2 className="bloco-titulo">Tolerância zero</h2>
          <p className="dica">Marque só se aconteceu no mês. Qualquer item marcado zera este bloco e precisa ser descrito na observação.</p>
          <div className="opcoes-empilhadas">
            {f.tolerancia.map((t) => (
              <label key={t.codigo} className="opcao">
                <input
                  type="checkbox"
                  disabled={!editavel}
                  checked={tolerancia.includes(t.codigo)}
                  onChange={(e) => setTolerancia((x) => (e.target.checked ? [...x, t.codigo] : x.filter((c) => c !== t.codigo)))}
                />
                <span>{t.texto}</span>
              </label>
            ))}
          </div>
        </section>
      )}

      <section className="bloco">
        <label className="campo">
          <span>Observação para o fornecedor{tolerancia.length ? ' (obrigatória: descreva o item de tolerância zero)' : ' (opcional)'}</span>
          <textarea rows={3} disabled={!editavel} value={observacao} onChange={(e) => setObservacao(e.target.value)} />
        </label>
        <p className="dica">
          Nota do bloco até aqui: <b>{nota(parcial)}</b> ({respondidas.length} de {f.perguntas.length} respondidas; o NA sai da conta).
          A nota final do fornecedor junta os blocos das outras áreas e os indicadores calculados pelo portal.
          {f.resposta?.enviada_em && ` Enviada por ${f.resposta.enviada_por ?? '-'} em ${data(f.resposta.enviada_em.slice(0, 10))}.`}
          {!editavel && ' O prazo terminou: a avaliação está só para consulta.'}
        </p>
        {editavel && (
          <div className="em-linha">
            {f.resposta?.situacao !== 'enviada' && <button type="button" className="botao botao-secundario" disabled={ocupado} onClick={() => gravar(false)}>Salvar rascunho</button>}
            <button type="button" className="botao" disabled={ocupado} onClick={() => gravar(true)}>{f.resposta?.situacao === 'enviada' ? 'Enviar de novo' : 'Enviar avaliação'}</button>
          </div>
        )}
      </section>
    </Pagina>
  );
}
