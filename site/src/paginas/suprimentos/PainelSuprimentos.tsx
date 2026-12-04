import { useCallback, useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { Pagina, Mensagem } from '../../componentes/Pagina';
import { Carregando } from '../../componentes/Carregando';
import { Dialogo } from '../../componentes/Dialogo';
import { Barras, Cartao } from '../../componentes/Graficos';
import { mensagemDeErro } from '../../lib/supabase';
import { data } from '../../lib/formato';
import { lerTiposFornecedor, type TipoFornecedor } from '../../lib/tiposFornecedor';
import {
  NOME_AREA, NOME_DECISAO, conferirPlano, decidirCritico, lerHistorico, lerPainel, nomeMes, nota, reabrir, textoMedia,
  type Decisao, type Historico, type LinhaRanking, type Painel,
} from '../../lib/avaliacao';
import { FunilConteudo } from './Funil';

// Painel do Suprimentos: resultado das avaliações mensais (ranking, faixas, ações, pendências e planos de ação) e o funil da homologação.

export function PainelSuprimentos() {
  const [params, setParams] = useSearchParams();
  const aba = params.get('aba') === 'funil' ? 'funil' : 'avaliacao';
  return (
    <Pagina
      titulo="Painel do Suprimentos"
      apoio={aba === 'funil' ? 'Funil da homologação: quantos estão em cada etapa, quanto tempo leva e o que mais volta. Tempos em dias úteis.' : 'Resultado das avaliações mensais dos prestadores de serviço.'}
      abas={
        <nav className="abas abas-botoes" aria-label="Painel do Suprimentos">
          <button type="button" aria-current={aba === 'avaliacao' ? 'page' : undefined} onClick={() => setParams({})}>Avaliação de fornecedores</button>
          <button type="button" aria-current={aba === 'funil' ? 'page' : undefined} onClick={() => setParams({ aba: 'funil' })}>Homologação (funil)</button>
        </nav>
      }
    >
      {aba === 'funil' ? <FunilConteudo /> : <PainelAvaliacao />}
    </Pagina>
  );
}

const tendencia = (atual: number | null, anterior: number | null) => {
  if (atual === null || anterior === null) return <span className="tend-igual">-</span>;
  const d = Math.round((Number(atual) - Number(anterior)) * 10) / 10;
  if (d > 0) return <span className="tend-sobe">▲ {nota(d)}</span>;
  if (d < 0) return <span className="tend-desce">▼ {nota(-d)}</span>;
  return <span className="tend-igual">= 0,0</span>;
};

function PainelAvaliacao() {
  const [mes, setMes] = useState<string | null>(null);
  const [obra, setObra] = useState('');
  const [tipo, setTipo] = useState('');
  const [p, setP] = useState<Painel | null>(null);
  const [tipos, setTipos] = useState<TipoFornecedor[]>([]);
  const [obras, setObras] = useState<[string, string][]>([]);
  const [erro, setErro] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [historico, setHistorico] = useState<string | null>(null);
  const [plano, setPlano] = useState<Painel['planos'][number] | null>(null);
  const [critico, setCritico] = useState<LinhaRanking | null>(null);
  const [reabrindo, setReabrindo] = useState<Painel['nao_respondidas'][number] | null>(null);

  const carregar = useCallback(() => {
    lerPainel(mes, obra || null, tipo || null)
      .then((x) => {
        setP(x);
        if (!obra) setObras([...new Map(x.ranking.flatMap((r) => (r.obras ?? []).map((o) => [o.obra_id, o.obra] as [string, string]))).entries()].sort((a, b) => a[1].localeCompare(b[1])));
      })
      .catch((e) => setErro(mensagemDeErro(e)));
  }, [mes, obra, tipo]);
  useEffect(carregar, [carregar]);
  useEffect(() => {
    lerTiposFornecedor().then(setTipos).catch(() => undefined);
  }, []);

  const avaliados = useMemo(() => (p?.ranking ?? []).filter((r) => r.nota !== null), [p]);
  const media = avaliados.length ? avaliados.reduce((a, r) => a + Number(r.nota), 0) / avaliados.length : null;
  const porFaixa = useMemo(() => (p?.faixas ?? []).map((f) => ({ rotulo: `${f.codigo} ${f.nome}`, valor: avaliados.filter((r) => r.faixa?.codigo === f.codigo).length })), [p, avaliados]);
  const atencao = avaliados.filter((r) => r.faixa?.exige_plano);
  const pendentes = (p?.pendencias ?? []).reduce((a, x) => a + x.pendentes, 0);
  const total = (p?.pendencias ?? []).reduce((a, x) => a + x.pendentes + x.respondidas + x.nao_respondidas, 0);
  const porBloco = (p?.blocos ?? []).map((b) => {
    const v = avaliados.flatMap((r) => (r.obras ?? []).map((o) => o.blocos?.[b.codigo])).filter((n): n is number => n !== null && n !== undefined);
    return { rotulo: `${b.nome} (${NOME_AREA[b.area]})`, valor: v.length ? v.reduce((a, n) => a + Number(n), 0) / v.length : 0, dica: v.length ? `${v.length} avaliações` : 'sem avaliação' };
  });
  const acoes = (p?.ranking ?? []).filter((r) => (r.critico && !r.decisao) || r.tolerancia_zero || (r.faixa?.exige_plano && !p?.aberta && (!r.plano || r.plano.situacao === 'rascunho' || r.plano.situacao === 'devolvido')));
  const blocoPorArea = (r: LinhaRanking, codigo: string) => {
    const v = (r.obras ?? []).map((o) => o.blocos?.[codigo]).filter((n): n is number => n !== null && n !== undefined);
    return v.length ? v.reduce((a, n) => a + Number(n), 0) / v.length : null;
  };

  if (!p) return erro ? <Mensagem tipo="erro">{erro}</Mensagem> : <Carregando />;
  if (!p.competencia) {
    return <p className="vazio">{p.ativa ? 'A avaliação está ativa e o primeiro mês ainda não abriu.' : 'A avaliação mensal ainda não foi ativada. Ative em Configuração > Avaliação de fornecedores.'}</p>;
  }
  return (
    <>
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}
      <div className="filtros">
        <label className="campo">
          <span>Mês</span>
          <select value={p.competencia} onChange={(e) => setMes(e.target.value)}>
            {p.competencias.map((m) => <option key={m.competencia} value={m.competencia}>{nomeMes(m.competencia)}{m.aberta ? ' (em avaliação)' : ''}</option>)}
          </select>
        </label>
        <label className="campo">
          <span>Obra</span>
          <select value={obra} onChange={(e) => setObra(e.target.value)}>
            <option value="">Todas as obras</option>
            {obras.map(([id, nome]) => <option key={id} value={id}>{nome}</option>)}
          </select>
        </label>
        <label className="campo">
          <span>Tipo de fornecedor</span>
          <select value={tipo} onChange={(e) => setTipo(e.target.value)}>
            <option value="">Todos</option>
            {tipos.filter((t) => t.colaboradores).map((t) => <option key={t.codigo} value={t.codigo}>{t.nome}</option>)}
          </select>
        </label>
      </div>
      {p.aberta && <p className="dica">Mês ainda em avaliação até {data(p.prazo)}: as notas são parciais e o fornecedor só vê o resultado depois do prazo.</p>}

      <div className="cartoes">
        <Cartao rotulo="Média geral" valor={nota(media)} apoio={p.media_anterior !== null && media !== null ? `${media >= Number(p.media_anterior) ? 'acima' : 'abaixo'} do mês anterior (${nota(p.media_anterior)})` : 'nota do mês'} />
        <Cartao rotulo="Fornecedores avaliados" valor={String(avaliados.length)} apoio={`de ${p.ranking.length} com atuação no mês`} />
        <Cartao rotulo="Com plano obrigatório" valor={String(atencao.length)} apoio={(p.faixas ?? []).filter((f) => f.exige_plano).map((f) => `${avaliados.filter((r) => r.faixa?.codigo === f.codigo).length} em ${f.codigo}`).join(' e ') || '-'} alerta={atencao.length > 0} />
        <Cartao rotulo="Avaliações pendentes" valor={String(pendentes)} apoio={`de ${total}${p.aberta ? ` · prazo ${data(p.prazo)}` : ''}`} alerta={pendentes > 0} />
      </div>

      <div className="graficos grade-2">
        <Barras titulo={`Fornecedores por faixa (média dos últimos meses)`} formatar={(v) => String(v)} dados={porFaixa} />
        <Barras titulo="Média por bloco no mês" formatar={(v) => nota(v)} dados={porBloco} />
      </div>

      <section className="bloco">
        <h2 className="bloco-titulo">Ranking dos fornecedores</h2>
        {p.ranking.length === 0 ? (
          <p className="vazio">Nenhum fornecedor no filtro escolhido.</p>
        ) : (
          <div className="tabela-rolagem">
            <table className="tabela tabela-lista">
              <thead>
                <tr>
                  <th scope="col" className="num">#</th>
                  <th scope="col">Fornecedor</th>
                  {(p.blocos ?? []).map((b) => <th key={b.codigo} scope="col" className="num">{b.area === 'automatico' ? 'Documental' : NOME_AREA[b.area]}</th>)}
                  <th scope="col" className="num">Nota do mês</th>
                  <th scope="col" className="num">Média</th>
                  <th scope="col">Tendência</th>
                  <th scope="col">Faixa</th>
                </tr>
              </thead>
              <tbody>
                {p.ranking.map((r, i) => (
                  <tr key={r.empresa_id} className="ranking-linha" onClick={() => setHistorico(r.empresa_id)}>
                    <td className="num" data-rotulo="Posição">{r.nota === null ? '-' : i + 1}</td>
                    <th scope="row">
                      <button type="button" className="botao-link">{r.empresa}</button>
                      <small className="sub">{(r.obras ?? []).length} {(r.obras ?? []).length === 1 ? 'obra' : 'obras'}{r.situacao_fornecedor === 'bloqueado' ? ' · bloqueado' : ''}</small>
                    </th>
                    {(p.blocos ?? []).map((b) => {
                      const v = blocoPorArea(r, b.codigo);
                      return (
                        <td key={b.codigo} className="num" data-rotulo={b.area === 'automatico' ? 'Documental' : NOME_AREA[b.area]}>
                          {nota(v)}
                          {r.tolerancia_zero && v === 0 && <small className="sub">tolerância zero</small>}
                        </td>
                      );
                    })}
                    <td className="num" data-rotulo="Nota do mês"><b>{nota(r.nota)}</b></td>
                    <td className="num" data-rotulo="Média" title={textoMedia(r.meses_media)}>{nota(r.media)}</td>
                    <td data-rotulo="Tendência">{tendencia(r.nota, r.nota_anterior)}</td>
                    <td data-rotulo="Faixa">
                      {r.faixa ? <span className={`faixa faixa-${r.faixa.codigo}`}>{r.faixa.codigo}</span> : '-'}
                      {r.critico && <small className="sub texto-alerta">crítico</small>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        <p className="dica">A faixa usa a média dos últimos meses; o ranking vai da maior para a menor média. Clique no fornecedor para ver o histórico mês a mês e os comentários.</p>
      </section>

      {p.planos.length > 0 && (
        <section className="bloco">
          <h2 className="bloco-titulo">Planos de ação para conferir</h2>
          <ul className="lista-simples">
            {p.planos.map((pl) => (
              <li key={pl.id}>
                <span>
                  <strong>{pl.empresa}</strong>: avaliação de {nomeMes(pl.competencia).toLowerCase()}, enviado em {data(pl.enviado_em?.slice(0, 10))}
                  <small className="sub">{pl.itens.length} {pl.itens.length === 1 ? 'ponto' : 'pontos'}{pl.melhorias ? ' e melhorias propostas' : ''}</small>
                </span>
                <button type="button" className="botao botao-pequeno" onClick={() => setPlano(pl)}>Conferir</button>
              </li>
            ))}
          </ul>
        </section>
      )}

      <div className="graficos grade-2 graficos-fim">
        <section className="bloco">
          <h2 className="bloco-titulo">Ações necessárias</h2>
          {acoes.length === 0 ? (
            <p className="vazio">Nenhuma ação pendente.</p>
          ) : (
            <ul className="lista-simples">
              {acoes.map((r) => (
                <li key={r.empresa_id}>
                  <span>
                    <strong>{r.empresa}</strong>:{' '}
                    {r.critico && !r.decisao ? 'faixa crítica por meses seguidos. Decidir: bloquear, manter ou dar mais um mês.'
                      : r.tolerancia_zero ? 'item de tolerância zero no mês.'
                      : `faixa ${r.faixa?.codigo}, plano de ação ${r.plano?.situacao === 'devolvido' ? 'devolvido, aguardando o ajuste' : 'ainda não enviado'}.`}
                  </span>
                  {r.critico && !r.decisao && p.pode_decidir && <button type="button" className="botao botao-pequeno" onClick={() => setCritico(r)}>Decidir</button>}
                </li>
              ))}
            </ul>
          )}
        </section>
        <section className="bloco">
          <h2 className="bloco-titulo">Pendências de avaliação por área</h2>
          <table className="tabela tabela-compacta">
            <thead>
              <tr>
                <th scope="col">Área</th>
                <th scope="col" className="num">Respondidas</th>
                <th scope="col" className="num">Pendentes</th>
                <th scope="col" className="num">Não respondidas</th>
              </tr>
            </thead>
            <tbody>
              {p.pendencias.map((x) => (
                <tr key={x.area}>
                  <th scope="row">{NOME_AREA[x.area]}</th>
                  <td className="num" data-rotulo="Respondidas">{x.respondidas}</td>
                  <td className="num" data-rotulo="Pendentes">{x.pendentes ? <span className="texto-alerta">{x.pendentes}</span> : 0}</td>
                  <td className="num" data-rotulo="Não respondidas">{x.nao_respondidas ? <span className="texto-alerta">{x.nao_respondidas}</span> : 0}</td>
                </tr>
              ))}
            </tbody>
          </table>
          {p.nao_respondidas.length > 0 && (
            <>
              <h3 className="detalhe-subtitulo">Não respondidas no prazo</h3>
              <ul className="lista-simples">
                {p.nao_respondidas.map((n) => (
                  <li key={`${n.empresa_id}-${n.obra_id}-${n.bloco}`}>
                    <span>
                      <strong>{n.empresa}</strong>
                      <small className="sub">{NOME_AREA[n.area]} · {n.bloco_nome}{n.obra ? ` · ${n.obra}` : ''}</small>
                    </span>
                    {n.pode_reabrir && p.pode_decidir && <button type="button" className="botao botao-secundario botao-pequeno" onClick={() => setReabrindo(n)}>Reabrir</button>}
                  </li>
                ))}
              </ul>
              <p className="dica">O Suprimentos pode reabrir até {p.reabrir_dias} dias depois do prazo, com o motivo registrado.</p>
            </>
          )}
        </section>
      </div>

      {historico && <HistoricoFornecedor empresa={historico} aoFechar={() => setHistorico(null)} />}
      {plano && <ConferirPlano plano={plano} pode={p.pode_decidir} aoFechar={() => setPlano(null)} aoConcluir={(m) => { setPlano(null); setOk(m); carregar(); window.dispatchEvent(new Event('notificacoes-mudaram')); }} />}
      {critico && p.competencia && <DecidirCritico linha={critico} competencia={p.competencia} aoFechar={() => setCritico(null)} aoConcluir={(m) => { setCritico(null); setOk(m); carregar(); }} />}
      {reabrindo && p.competencia && <Reabrir item={reabrindo} competencia={p.competencia} aoFechar={() => setReabrindo(null)} aoConcluir={(m) => { setReabrindo(null); setOk(m); carregar(); }} />}
    </>
  );
}

function HistoricoFornecedor({ empresa, aoFechar }: { empresa: string; aoFechar: () => void }) {
  const [h, setH] = useState<Historico | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  useEffect(() => {
    lerHistorico(empresa).then(setH).catch((e) => setErro(mensagemDeErro(e)));
  }, [empresa]);
  return (
    <Dialogo aberto titulo={h?.empresa ?? 'Histórico do fornecedor'} aoFechar={aoFechar} largura="larga">
      {erro && <Mensagem tipo="erro">{erro}</Mensagem>}
      {!h && !erro && <Carregando />}
      {h && (
        <div className="formulario formulario-largo">
          {h.meses.length === 0 && <p className="vazio">Sem avaliação ainda.</p>}
          {h.meses.map((m) => (
            <section key={m.competencia} className="bloco">
              <h3 className="bloco-titulo">
                {nomeMes(m.competencia)}: nota {nota(m.nota)} · média {nota(m.media)} {m.faixa && <span className={`faixa faixa-${m.faixa.codigo}`}>{m.faixa.codigo} {m.faixa.nome}</span>}
              </h3>
              {(m.obras ?? []).length > 1 && <p className="dica">{(m.obras ?? []).map((o) => `${o.obra}: ${nota(o.nota)}`).join(' · ')}</p>}
              <ul className="lista-simples">
                {(m.respostas ?? []).filter((x) => x.situacao === 'enviada').map((x, i) => (
                  <li key={i}>
                    <span>
                      <strong>{NOME_AREA[x.area]}{x.obra ? ` · ${x.obra}` : ''}: {nota(x.nota)}</strong>
                      <small className="sub">por {x.enviada_por ?? '-'} em {data(x.enviada_em?.slice(0, 10))}</small>
                      {(x.comentarios ?? []).map((c, j) => <small key={j} className="sub">Nota {c.nota ?? 'NA'} · {c.pergunta}: "{c.comentario}"</small>)}
                      {x.tolerancia.length > 0 && <small className="sub texto-alerta">Tolerância zero</small>}
                      {x.observacao && <small className="sub">Observação: {x.observacao}</small>}
                    </span>
                  </li>
                ))}
              </ul>
              {m.plano && (
                <p className="dica">
                  Plano de ação: {m.plano.situacao === 'aceito' ? 'aceito' : m.plano.situacao === 'enviado' ? 'enviado, para conferir' : m.plano.situacao === 'devolvido' ? 'devolvido' : 'em rascunho'}
                  {m.plano.itens.length ? ` (${m.plano.itens.map((i) => i.o_que).join('; ')})` : ''}.
                </p>
              )}
              {m.decisao && <p className="dica">Decisão: {NOME_DECISAO[m.decisao.decisao]}, por {m.decisao.decidida_por ?? '-'}. {m.decisao.justificativa}</p>}
            </section>
          ))}
        </div>
      )}
    </Dialogo>
  );
}

function ConferirPlano({ plano, pode, aoFechar, aoConcluir }: { plano: Painel['planos'][number]; pode: boolean; aoFechar: () => void; aoConcluir: (m: string) => void }) {
  const [motivo, setMotivo] = useState('');
  const [devolver, setDevolver] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);
  async function concluir(aceitar: boolean) {
    setOcupado(true);
    setErro(null);
    try {
      await conferirPlano(plano.id, aceitar, motivo);
      aoConcluir(aceitar ? `Plano de ação de ${plano.empresa} aceito.` : `Plano de ação devolvido para ${plano.empresa}, com e-mail.`);
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setOcupado(false);
    }
  }
  return (
    <Dialogo aberto titulo={`Plano de ação: ${plano.empresa}`} aoFechar={aoFechar} largura="larga">
      <div className="formulario formulario-largo">
        {erro && <Mensagem tipo="erro">{erro}</Mensagem>}
        <p className="apoio">Avaliação de {nomeMes(plano.competencia).toLowerCase()}, enviado por {plano.enviado_por ?? '-'} em {data(plano.enviado_em?.slice(0, 10))}.</p>
        <ul className="lista-simples">
          {plano.pontos.map((pt) => {
            const i = plano.itens.find((x) => x.chave === pt.chave);
            return (
              <li key={pt.chave}>
                <span>
                  <strong>{pt.pergunta}</strong> <span className={`faixa ${pt.nota === 0 ? 'faixa-D' : 'faixa-C'}`}>Nota {pt.nota}</span>
                  {pt.comentario && <small className="sub">Emais: "{pt.comentario}"</small>}
                  <small className="sub">{i ? `Plano: ${i.o_que} · responsável ${i.responsavel} · prazo ${data(i.prazo)}` : 'Sem plano para este ponto'}</small>
                </span>
              </li>
            );
          })}
          {plano.melhorias && <li><span><strong>Melhorias propostas:</strong> {plano.melhorias}</span></li>}
        </ul>
        {devolver && (
          <label className="campo">
            <span>O que falta no plano (vai por e-mail ao fornecedor)</span>
            <textarea rows={3} value={motivo} onChange={(e) => setMotivo(e.target.value)} />
          </label>
        )}
        {pode && (
          <div className="linha-botoes">
            {devolver ? (
              <>
                <button type="button" className="botao botao-secundario" onClick={() => setDevolver(false)}>Voltar</button>
                <button type="button" className="botao" disabled={ocupado} onClick={() => concluir(false)}>Devolver ao fornecedor</button>
              </>
            ) : (
              <>
                <button type="button" className="botao botao-secundario" onClick={() => setDevolver(true)}>Devolver para ajuste</button>
                <button type="button" className="botao" disabled={ocupado} onClick={() => concluir(true)}>Aceitar plano</button>
              </>
            )}
          </div>
        )}
      </div>
    </Dialogo>
  );
}

function DecidirCritico({ linha, competencia, aoFechar, aoConcluir }: { linha: LinhaRanking; competencia: string; aoFechar: () => void; aoConcluir: (m: string) => void }) {
  const [decisao, setDecisao] = useState<Decisao>('bloquear');
  const [just, setJust] = useState('');
  const [erro, setErro] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const temPlano = linha.plano?.situacao === 'enviado' || linha.plano?.situacao === 'aceito';
  return (
    <Dialogo aberto titulo={`Fornecedor crítico: ${linha.empresa}`} aoFechar={aoFechar}>
      <form className="formulario" onSubmit={async (e) => {
        e.preventDefault();
        setOcupado(true);
        setErro(null);
        try {
          await decidirCritico(linha.empresa_id, competencia, decisao, just);
          aoConcluir(`Decisão registrada para ${linha.empresa}: ${NOME_DECISAO[decisao].toLowerCase()}.`);
        } catch (x) {
          setErro(mensagemDeErro(x as Error));
        } finally {
          setOcupado(false);
        }
      }}>
        {erro && <Mensagem tipo="erro">{erro}</Mensagem>}
        <p>Média {nota(linha.media)} na faixa {linha.faixa?.codigo} por meses seguidos. A decisão fica no histórico do fornecedor.</p>
        <div className="opcoes-empilhadas">
          <label className="opcao"><input type="radio" name="decisao" checked={decisao === 'bloquear'} onChange={() => setDecisao('bloquear')} /><span><b>Bloquear</b>: não recebe contrato nem obra nova; quem já está em obra continua.</span></label>
          <label className="opcao"><input type="radio" name="decisao" checked={decisao === 'manter'} onChange={() => setDecisao('manter')} /><span><b>Manter com justificativa</b>: por exemplo, único fornecedor do serviço na região.</span></label>
          <label className="opcao"><input type="radio" name="decisao" disabled={!temPlano} checked={decisao === 'mais_um_mes'} onChange={() => setDecisao('mais_um_mes')} /><span><b>Dar mais um mês</b>: só com o plano de ação enviado{temPlano ? '' : ' (ainda não enviado)'}.</span></label>
        </div>
        <label className="campo">
          <span>Justificativa</span>
          <textarea rows={3} required minLength={10} value={just} onChange={(e) => setJust(e.target.value)} />
        </label>
        <div className="linha-botoes">
          <button type="button" className="botao botao-secundario" onClick={aoFechar}>Cancelar</button>
          <button type="submit" className="botao" disabled={ocupado}>Registrar decisão</button>
        </div>
      </form>
    </Dialogo>
  );
}

function Reabrir({ item, competencia, aoFechar, aoConcluir }: { item: Painel['nao_respondidas'][number]; competencia: string; aoFechar: () => void; aoConcluir: (m: string) => void }) {
  const [motivo, setMotivo] = useState('');
  const [erro, setErro] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);
  return (
    <Dialogo aberto titulo="Reabrir avaliação" aoFechar={aoFechar}>
      <form className="formulario" onSubmit={async (e) => {
        e.preventDefault();
        setOcupado(true);
        setErro(null);
        try {
          const ate = await reabrir(competencia, item.empresa_id, item.obra_id, item.bloco, motivo);
          aoConcluir(`Avaliação reaberta até ${data(ate)} para ${NOME_AREA[item.area]}.`);
        } catch (x) {
          setErro(mensagemDeErro(x as Error));
        } finally {
          setOcupado(false);
        }
      }}>
        {erro && <Mensagem tipo="erro">{erro}</Mensagem>}
        <p><b>{item.empresa}</b> · {item.bloco_nome} ({NOME_AREA[item.area]}){item.obra ? ` · ${item.obra}` : ''}</p>
        <label className="campo">
          <span>Motivo da reabertura</span>
          <textarea rows={2} required minLength={5} value={motivo} onChange={(e) => setMotivo(e.target.value)} />
        </label>
        <div className="linha-botoes">
          <button type="button" className="botao botao-secundario" onClick={aoFechar}>Cancelar</button>
          <button type="submit" className="botao" disabled={ocupado}>Reabrir</button>
        </div>
      </form>
    </Dialogo>
  );
}
