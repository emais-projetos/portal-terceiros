import { useCallback, useEffect, useState } from 'react';
import { Pagina, Mensagem } from '../../componentes/Pagina';
import { Carregando } from '../../componentes/Carregando';
import { Cartao } from '../../componentes/Graficos';
import { mensagemDeErro } from '../../lib/supabase';
import { data } from '../../lib/formato';
import { lerMeuResultado, nomeMes, nota, salvarPlano, textoMedia, type MeuResultado, type PlanoItem } from '../../lib/avaliacao';

// Fornecedor: resultado da avaliação mensal da Emais (depois do prazo) e o plano de ação para o mês seguinte.

const NOME_PLANO = { rascunho: 'Rascunho', enviado: 'Enviado, em conferência', aceito: 'Aceito pela Emais', devolvido: 'Devolvido para ajuste' } as const;

export function AvaliacaoMensal() {
  const [mes, setMes] = useState<string | null>(null);
  const [r, setR] = useState<MeuResultado | null>(null);
  const [erro, setErro] = useState<string | null>(null);

  const carregar = useCallback(() => {
    lerMeuResultado(mes).then(setR).catch((e) => setErro(mensagemDeErro(e)));
  }, [mes]);
  useEffect(carregar, [carregar]);

  return (
    <Pagina
      titulo="Avaliação mensal"
      apoio="Resultado da avaliação da Emais em cada obra. Use o plano de ação para corrigir ou melhorar os pontos no mês seguinte."
    >
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {!r && !erro && <Carregando />}
      {r && !r.competencia && <p className="vazio">Nenhuma avaliação mensal fechada ainda. O resultado aparece aqui depois do prazo de avaliação da Emais.</p>}
      {r?.competencia && (
        <>
          {r.competencias.length > 1 && (
            <div className="filtros">
              <label className="campo">
                <span>Mês avaliado</span>
                <select value={r.competencia} onChange={(e) => setMes(e.target.value)}>
                  {r.competencias.map((c) => <option key={c} value={c}>{nomeMes(c)}</option>)}
                </select>
              </label>
            </div>
          )}
          {r.empresas.map((e) => <ResultadoEmpresa key={e.empresa_id} e={e} competencia={r.competencia!} varias={r.empresas.length > 1} aoMudar={carregar} />)}
        </>
      )}
    </Pagina>
  );
}

function ResultadoEmpresa({ e, competencia, varias, aoMudar }: { e: MeuResultado['empresas'][number]; competencia: string; varias: boolean; aoMudar: () => void }) {
  const inicial = () => Object.fromEntries(e.pontos.map((p) => [p.chave, e.plano?.itens.find((i) => i.chave === p.chave) ?? { chave: p.chave, o_que: '', responsavel: '', prazo: null }]));
  const [itens, setItens] = useState<Record<string, PlanoItem>>(inicial);
  const [melhorias, setMelhorias] = useState(e.plano?.melhorias ?? '');
  const [erro, setErro] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const editavel = !e.plano || e.plano.situacao === 'rascunho' || e.plano.situacao === 'devolvido';
  const situacaoPlano = e.plano && e.plano.situacao !== 'rascunho' ? NOME_PLANO[e.plano.situacao] : e.plano_obrigatorio ? 'Pendente' : 'Opcional';

  async function gravar(enviar: boolean) {
    setOcupado(true);
    setErro(null);
    setOk(null);
    try {
      await salvarPlano(e.empresa_id, competencia, Object.values(itens), melhorias, enviar);
      setOk(enviar ? 'Plano de ação enviado. A Emais confere e acompanha na avaliação do mês seguinte.' : 'Rascunho salvo.');
      window.dispatchEvent(new Event('notificacoes-mudaram'));
      aoMudar();
    } catch (x) {
      setErro(mensagemDeErro(x as Error));
    } finally {
      setOcupado(false);
    }
  }

  return (
    <>
      {varias && <h2 className="secao-titulo">{e.empresa}</h2>}
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}
      <div className="cartoes">
        <Cartao rotulo={`Nota de ${nomeMes(competencia).split(' ')[0].toLowerCase()}`} valor={nota(e.nota)} apoio={e.nota_anterior !== null ? `mês anterior: ${nota(e.nota_anterior)}` : 'primeiro mês avaliado'} alerta={!!e.faixa?.exige_plano} />
        <Cartao
          rotulo="Média dos últimos meses"
          valor={nota(e.media)}
          apoio={<>{e.faixa && <span className={`faixa faixa-${e.faixa.codigo}`}>{e.faixa.codigo} {e.faixa.nome}</span>} <span>{textoMedia(e.meses_media)}</span></>}
          alerta={!!e.faixa?.exige_plano}
        />
        <Cartao
          rotulo="Plano de ação"
          valor={situacaoPlano}
          apoio={e.plano_obrigatorio ? `obrigatório nesta faixa · envie até ${data(e.plano_prazo)}` : 'opcional nesta faixa'}
          alerta={e.plano_obrigatorio && (!e.plano || e.plano.situacao === 'rascunho' || e.plano.situacao === 'devolvido')}
        />
      </div>
      {e.faixa?.acao && <p className="dica">Faixa {e.faixa.codigo}: {e.faixa.acao}</p>}

      {(e.obras ?? []).map((o) => (
        <section key={o.obra} className="bloco">
          <h2 className="bloco-titulo">Notas por bloco <small className="sub">Obra {o.obra}</small></h2>
          <div className="tabela-rolagem">
            <table className="tabela tabela-lista">
              <thead>
                <tr>
                  <th scope="col">Bloco</th>
                  <th scope="col">Quem avaliou</th>
                  <th scope="col" className="num">Peso</th>
                  <th scope="col" className="num">Nota</th>
                </tr>
              </thead>
              <tbody>
                {o.blocos.map((b) => (
                  <tr key={b.codigo}>
                    <th scope="row">{b.nome}</th>
                    <td data-rotulo="Quem avaliou">{b.area}</td>
                    <td className="num" data-rotulo="Peso">{b.peso}%</td>
                    <td className="num" data-rotulo="Nota">{b.nota === null ? 'não avaliado' : nota(b.nota)}</td>
                  </tr>
                ))}
              </tbody>
              <tfoot>
                <tr>
                  <th scope="row">Nota da obra</th>
                  <td />
                  <td />
                  <td className="num" data-rotulo="Nota"><b>{nota(o.nota)}</b></td>
                </tr>
              </tfoot>
            </table>
          </div>
          <p className="dica">Bloco não avaliado no mês sai da conta, e o peso dele é dividido entre os demais.</p>
        </section>
      ))}

      {(e.observacoes ?? []).length > 0 && (
        <section className="bloco">
          <h2 className="bloco-titulo">Observações da Emais</h2>
          <ul className="lista-simples">
            {e.observacoes!.map((x, i) => (
              <li key={i}><span><strong>{x.area}{x.obra ? ` · ${x.obra}` : ''}:</strong> {x.texto}</span></li>
            ))}
          </ul>
        </section>
      )}

      <section className="bloco">
        <h2 className="bloco-titulo">Pontos a corrigir e plano de ação</h2>
        {e.plano?.situacao === 'devolvido' && e.plano.motivo_devolucao && (
          <div className="aviso aviso-erro"><span><b>Devolvido pela Emais:</b> {e.plano.motivo_devolucao}</span></div>
        )}
        {e.plano?.situacao === 'aceito' && <div className="aviso aviso-ok"><span>Plano aceito pela Emais em {data(e.plano.conferido_em?.slice(0, 10))}.</span></div>}
        <p className="dica">
          {e.pontos.length
            ? 'Aparecem as perguntas com nota baixa e os comentários da Emais. Para cada ponto, diga o que será feito, quem é o responsável e até quando. A Emais acompanha na avaliação do mês seguinte.'
            : 'Nenhum ponto com nota baixa neste mês. Se quiser, proponha melhorias.'}
        </p>
        <div className="pontos-plano">
          {e.pontos.map((p) => {
            const i = itens[p.chave];
            return (
              <div key={p.chave} className="ponto-plano">
                <div className="ponto-plano-cabecalho">
                  <strong>{p.pergunta}</strong>
                  <span className={`faixa ${p.nota === 0 ? 'faixa-D' : 'faixa-C'}`}>Nota {p.nota} · {p.area === 'engenharia' ? 'Engenharia' : p.area === 'tst' ? 'Segurança do trabalho' : 'Suprimentos'}</span>
                </div>
                {(p.obra || p.bloco_nome) && <small className="sub">{[p.bloco_nome, p.obra && `obra ${p.obra}`].filter(Boolean).join(' · ')}</small>}
                {p.comentario && <p className="resposta-fornecedor">"{p.comentario}"</p>}
                <div className="plano-linha">
                  <label className="campo">
                    <span>O que será feito</span>
                    <textarea rows={2} disabled={!editavel} value={i?.o_que ?? ''} onChange={(x) => setItens((m) => ({ ...m, [p.chave]: { ...m[p.chave], o_que: x.target.value } }))} />
                  </label>
                  <label className="campo">
                    <span>Responsável</span>
                    <input disabled={!editavel} value={i?.responsavel ?? ''} onChange={(x) => setItens((m) => ({ ...m, [p.chave]: { ...m[p.chave], responsavel: x.target.value } }))} />
                  </label>
                  <label className="campo">
                    <span>Prazo</span>
                    <input type="date" disabled={!editavel} value={i?.prazo ?? ''} onChange={(x) => setItens((m) => ({ ...m, [p.chave]: { ...m[p.chave], prazo: x.target.value || null } }))} />
                  </label>
                </div>
              </div>
            );
          })}
        </div>
        <label className="campo">
          <span>Melhorias que a empresa quer propor (opcional)</span>
          <textarea rows={2} disabled={!editavel} value={melhorias} onChange={(x) => setMelhorias(x.target.value)} />
        </label>
        {editavel ? (
          <div className="em-linha">
            <button type="button" className="botao botao-secundario" disabled={ocupado} onClick={() => gravar(false)}>Salvar rascunho</button>
            <button type="button" className="botao" disabled={ocupado} onClick={() => gravar(true)}>Enviar plano de ação</button>
          </div>
        ) : (
          <p className="dica">Plano enviado em {data(e.plano?.enviado_em?.slice(0, 10))}.</p>
        )}
      </section>
    </>
  );
}
