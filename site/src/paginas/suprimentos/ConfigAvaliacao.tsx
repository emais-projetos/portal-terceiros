import { useCallback, useEffect, useMemo, useState } from 'react';
import { Mensagem } from '../../componentes/Pagina';
import { Carregando } from '../../componentes/Carregando';
import { Dialogo } from '../../componentes/Dialogo';
import { mensagemDeErro } from '../../lib/supabase';
import { data } from '../../lib/formato';
import {
  NOME_AREA, ativar, lerConfig, nomeMes, publicarConfig, salvarConfig,
  type Area, type Bloco, type ConfigAvaliacao as Config, type DadosConfig, type Faixa,
} from '../../lib/avaliacao';

// Configuração > Avaliação de fornecedores: o Suprimentos ativa a avaliação e edita blocos, pesos, perguntas, escala,
// faixas, tolerância zero, calendário e regras. As mudanças ficam em rascunho até publicar uma nova versão.

const AREAS_MANUAIS: Area[] = ['engenharia', 'tst', 'suprimentos'];
const iguais = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);
const copia = <T,>(x: T): T => JSON.parse(JSON.stringify(x)) as T;

function proximoCodigo(prefixo: string, usados: string[]) {
  let n = 1;
  while (usados.includes(`${prefixo}${n}`)) n++;
  return `${prefixo}${n}`;
}

function mesesParaAtivar(ultimo: string | null): { valor: string; nome: string }[] {
  const hoje = new Date();
  const lista: { valor: string; nome: string }[] = [];
  for (let i = -1; i <= 6; i++) {
    const d = new Date(Date.UTC(hoje.getFullYear(), hoje.getMonth() + i, 1));
    const v = d.toISOString().slice(0, 10);
    if (ultimo && v <= ultimo) continue;
    lista.push({ valor: v, nome: nomeMes(v) });
  }
  return lista;
}

export function ConfigAvaliacao() {
  const [d, setD] = useState<DadosConfig | null>(null);
  const [cfg, setCfg] = useState<Config | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const [blocoAberto, setBlocoAberto] = useState<string | null>(null);
  const [publicar, setPublicar] = useState(false);
  const [obsPublicar, setObsPublicar] = useState('');
  const [ativando, setAtivando] = useState(false);
  const [mesInicio, setMesInicio] = useState('');
  const [pausando, setPausando] = useState(false);

  const carregar = useCallback(() => {
    lerConfig()
      .then((x) => {
        setD(x);
        setCfg(copia(x.rascunho.dados));
        setBlocoAberto((b) => b ?? x.rascunho.dados.blocos[0]?.codigo ?? null);
      })
      .catch((e) => setErro(mensagemDeErro(e)));
  }, []);
  useEffect(carregar, [carregar]);

  const editavel = !!d?.pode_editar;
  const naoSalvo = !!d && !!cfg && !iguais(cfg, d.rascunho.dados);
  const difereVigente = !!d && !iguais(d.rascunho.dados, d.vigente.dados);
  const soma = (cfg?.blocos ?? []).reduce((a, b) => a + (Number(b.peso) || 0), 0);
  const bloco = cfg?.blocos.find((b) => b.codigo === blocoAberto) ?? null;
  const opcoesInicio = useMemo(() => mesesParaAtivar(d?.situacao.ultimo_mes ?? null), [d]);

  function mudar(f: (c: Config) => void) {
    setCfg((c) => {
      if (!c) return c;
      const n = copia(c);
      f(n);
      return n;
    });
  }
  function mudarBloco(codigo: string, f: (b: Bloco) => void) {
    mudar((c) => {
      const b = c.blocos.find((x) => x.codigo === codigo);
      if (b) f(b);
    });
  }

  async function executar(acao: () => Promise<unknown>, sucesso: string) {
    setOcupado(true);
    setErro(null);
    setOk(null);
    try {
      await acao();
      setOk(sucesso);
      carregar();
      return true;
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
      return false;
    } finally {
      setOcupado(false);
    }
  }

  if (!d || !cfg) return erro ? <Mensagem tipo="erro">{erro}</Mensagem> : <Carregando />;
  const s = d.situacao;

  return (
    <>
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}

      <section className={`bloco${s.ativa ? '' : ' bloco-destaque'}`}>
        <h2 className="bloco-titulo">Situação da avaliação</h2>
        {s.ativa ? (
          <div className="em-linha linha-situacao">
            <p>
              <span className="selo selo-liberado">Ativa</span> desde a avaliação de <b>{nomeMes(s.inicio).toLowerCase()}</b>
              {s.ativada_por && `, ativada por ${s.ativada_por} em ${data(s.ativada_em?.slice(0, 10))}`}.
              Cada mês abre no dia {d.vigente.dados.calendario.abre_dia} do mês seguinte, com prazo até o dia {d.vigente.dados.calendario.prazo_dia}.
            </p>
            {editavel && <button type="button" className="botao botao-secundario" onClick={() => setPausando(true)}>Pausar avaliação</button>}
          </div>
        ) : (
          <div className="em-linha linha-situacao">
            <p>
              <span className="selo selo-encerrado">{s.pausada_em ? 'Pausada' : 'Não ativada'}</span>{' '}
              {s.pausada_em
                ? `Pausada por ${s.pausada_por ?? '-'} em ${data(s.pausada_em.slice(0, 10))}. Nenhum mês novo abre até ativar de novo.`
                : 'Nada roda antes da ativação. Revise o formulário abaixo, publique e ative escolhendo o primeiro mês a ser avaliado.'}
            </p>
            {editavel && (
              <button type="button" className="botao" onClick={() => { setMesInicio(opcoesInicio[1]?.valor ?? opcoesInicio[0]?.valor ?? ''); setAtivando(true); }}>
                Ativar avaliação
              </button>
            )}
          </div>
        )}
      </section>

      <div className="aviso aviso-alerta">
        <span>
          Versão em uso: <b>v{d.vigente.versao}</b>, publicada em {data(d.vigente.publicada_em.slice(0, 10))}{d.vigente.publicada_por ? ` por ${d.vigente.publicada_por}` : ''}.
          {' '}Uma versão nova vale {d.proxima_vigencia ? `a partir da avaliação de ${nomeMes(d.proxima_vigencia).toLowerCase()}` : 'desde o primeiro mês avaliado'}; meses já abertos mantêm a versão em que foram respondidos.
          {difereVigente && ' Há mudanças salvas em rascunho, ainda não publicadas.'}
        </span>
      </div>

      {editavel && (
        <div className="em-linha barra-config">
          <button type="button" className="botao botao-secundario" disabled={ocupado || !naoSalvo} onClick={() => executar(() => salvarConfig(cfg), 'Rascunho salvo.')}>
            Salvar rascunho
          </button>
          <button type="button" className="botao botao-secundario" disabled={ocupado || (!naoSalvo && !difereVigente)} onClick={() => setCfg(copia(d.vigente.dados))}>
            Voltar à versão em uso
          </button>
          <button type="button" className="botao" disabled={ocupado || naoSalvo || !difereVigente} onClick={() => { setObsPublicar(''); setPublicar(true); }}
            title={naoSalvo ? 'Salve o rascunho antes de publicar' : undefined}>
            Publicar nova versão
          </button>
          {naoSalvo && <span className="texto-alerta">Mudanças não salvas</span>}
        </div>
      )}

      <section className="bloco">
        <h2 className="bloco-titulo">Blocos, pesos e quem avalia</h2>
        <div className="tabela-rolagem">
          <table className="tabela tabela-lista">
            <thead>
              <tr>
                <th scope="col">Bloco</th>
                <th scope="col">Quem avalia</th>
                <th scope="col" className="num">Peso (%)</th>
                <th scope="col" className="num">Itens</th>
                <th scope="col"><span className="sr">Ações</span></th>
              </tr>
            </thead>
            <tbody>
              {cfg.blocos.map((b) => (
                <tr key={b.codigo} className={b.codigo === blocoAberto ? 'linha-selecionada' : undefined}>
                  <th scope="row">
                    <input className="campo-tabela" disabled={!editavel} value={b.nome} aria-label="Nome do bloco" onChange={(e) => mudarBloco(b.codigo, (x) => { x.nome = e.target.value; })} />
                    <input className="campo-tabela campo-sub" disabled={!editavel} value={b.descricao} placeholder="Descrição" aria-label="Descrição do bloco" onChange={(e) => mudarBloco(b.codigo, (x) => { x.descricao = e.target.value; })} />
                  </th>
                  <td data-rotulo="Quem avalia">
                    {b.area === 'automatico' ? (
                      'Calculado pelo portal'
                    ) : (
                      <select disabled={!editavel} value={b.area} aria-label="Quem avalia" onChange={(e) => mudarBloco(b.codigo, (x) => { x.area = e.target.value as Area; })}>
                        {AREAS_MANUAIS.map((a) => <option key={a} value={a}>{NOME_AREA[a]}</option>)}
                      </select>
                    )}
                  </td>
                  <td className="num" data-rotulo="Peso (%)">
                    <input className="campo-numero" type="number" min={0} max={100} disabled={!editavel} value={b.peso} aria-label="Peso"
                      onChange={(e) => mudarBloco(b.codigo, (x) => { x.peso = Math.max(0, Math.min(100, Math.round(Number(e.target.value) || 0))); })} />
                  </td>
                  <td className="num" data-rotulo="Itens">
                    {b.area === 'automatico' ? `${(b.indicadores ?? []).filter((i) => i.ativo).length} indicadores` : `${(b.perguntas ?? []).filter((p) => p.ativa).length} perguntas`}
                  </td>
                  <td className="acoes">
                    <button type="button" className="botao botao-secundario botao-pequeno" onClick={() => setBlocoAberto(b.codigo)}>
                      {b.area === 'automatico' ? 'Indicadores' : 'Perguntas'}
                    </button>
                    {editavel && b.area !== 'automatico' && cfg.blocos.filter((x) => x.area !== 'automatico').length > 1 && (
                      <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => mudar((c) => {
                        c.blocos = c.blocos.filter((x) => x.codigo !== b.codigo);
                        if (c.tolerancia_zero.bloco === b.codigo) c.tolerancia_zero.bloco = null;
                      })}>
                        Remover
                      </button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr>
                <th scope="row">Total</th>
                <td />
                <td className="num" data-rotulo="Total"><b className={soma === 100 ? 'peso-total' : 'texto-alerta'}>{soma}%</b></td>
                <td />
                <td />
              </tr>
            </tfoot>
          </table>
        </div>
        <p className="dica">
          A soma precisa dar 100%. Peso 0 desliga o bloco. Bloco sem resposta no mês tem o peso dividido entre os demais.
          Engenharia e TST avaliam cada fornecedor em cada obra; o Suprimentos avalia uma vez por fornecedor.
        </p>
        {editavel && cfg.blocos.length < 8 && (
          <button type="button" className="botao botao-secundario botao-pequeno" onClick={() => {
            const codigo = proximoCodigo('bloco', cfg.blocos.map((x) => x.codigo));
            mudar((c) => { c.blocos.push({ codigo, nome: 'Novo bloco', descricao: '', area: 'engenharia', peso: 0, perguntas: [{ codigo: 'p1', grupo: '', texto: '', ativa: true }] }); });
            setBlocoAberto(codigo);
          }}>
            + Novo bloco
          </button>
        )}
      </section>

      {bloco && (
        <section className="bloco">
          <h2 className="bloco-titulo">
            {bloco.area === 'automatico' ? 'Indicadores' : 'Perguntas'} do bloco {bloco.nome} <small className="sub">({bloco.area === 'automatico' ? 'calculado pelo portal' : NOME_AREA[bloco.area]})</small>
          </h2>
          {bloco.area === 'automatico' ? (
            <>
              <div className="opcoes-empilhadas">
                {(bloco.indicadores ?? []).map((i) => (
                  <label key={i.codigo} className="opcao">
                    <input type="checkbox" disabled={!editavel} checked={i.ativo} onChange={(e) => mudarBloco(bloco.codigo, (x) => { x.indicadores!.find((y) => y.codigo === i.codigo)!.ativo = e.target.checked; })} />
                    <span>{i.nome}</span>
                  </label>
                ))}
              </div>
              <p className="dica">
                O portal calcula no dia em que o mês abre: documentos e integração pela proporção de colaboradores liberados em dia;
                mensal trabalhista do mês anterior com 10 no prazo, 7 na tolerância, 4 depois e 0 sem envio. A nota do bloco é a média dos indicadores ligados.
              </p>
            </>
          ) : (
            <>
              <div className="tabela-rolagem">
                <table className="tabela tabela-lista">
                  <thead>
                    <tr>
                      <th scope="col">#</th>
                      <th scope="col">Pergunta</th>
                      <th scope="col">Grupo</th>
                      <th scope="col">Ativa</th>
                      <th scope="col"><span className="sr">Ações</span></th>
                    </tr>
                  </thead>
                  <tbody>
                    {(bloco.perguntas ?? []).map((p, i) => {
                      const publicada = !!d.vigente.dados.blocos.find((x) => x.codigo === bloco.codigo)?.perguntas?.some((y) => y.codigo === p.codigo);
                      return (
                        <tr key={p.codigo}>
                          <td className="num" data-rotulo="#">{i + 1}</td>
                          <th scope="row">
                            <textarea className="campo-tabela" rows={2} disabled={!editavel} value={p.texto} aria-label="Texto da pergunta"
                              onChange={(e) => mudarBloco(bloco.codigo, (x) => { x.perguntas![i].texto = e.target.value; })} />
                          </th>
                          <td data-rotulo="Grupo">
                            <input className="campo-tabela" disabled={!editavel} value={p.grupo} aria-label="Grupo" list={`grupos-${bloco.codigo}`}
                              onChange={(e) => mudarBloco(bloco.codigo, (x) => { x.perguntas![i].grupo = e.target.value; })} />
                          </td>
                          <td data-rotulo="Ativa">
                            <input type="checkbox" disabled={!editavel} checked={p.ativa} aria-label="Pergunta ativa"
                              onChange={(e) => mudarBloco(bloco.codigo, (x) => { x.perguntas![i].ativa = e.target.checked; })} />
                          </td>
                          <td className="acoes">
                            {editavel && i > 0 && (
                              <button type="button" className="botao botao-discreto botao-pequeno" aria-label="Subir" onClick={() => mudarBloco(bloco.codigo, (x) => {
                                const l = x.perguntas!;
                                [l[i - 1], l[i]] = [l[i], l[i - 1]];
                              })}>↑</button>
                            )}
                            {editavel && !publicada && (
                              <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => mudarBloco(bloco.codigo, (x) => { x.perguntas!.splice(i, 1); })}>
                                Remover
                              </button>
                            )}
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
                <datalist id={`grupos-${bloco.codigo}`}>
                  {[...new Set((bloco.perguntas ?? []).map((p) => p.grupo).filter(Boolean))].map((g) => <option key={g} value={g} />)}
                </datalist>
              </div>
              <p className="dica">Pergunta já publicada não é apagada, só desativada, para manter o histórico das avaliações antigas.</p>
              {editavel && (
                <button type="button" className="botao botao-secundario botao-pequeno" onClick={() => mudarBloco(bloco.codigo, (x) => {
                  const l = x.perguntas ?? (x.perguntas = []);
                  l.push({ codigo: proximoCodigo(x.codigo.slice(0, 1), l.map((y) => y.codigo)), grupo: l[l.length - 1]?.grupo ?? '', texto: '', ativa: true });
                })}>
                  + Nova pergunta
                </button>
              )}
            </>
          )}
        </section>
      )}

      <div className="grade-2 grade-config">
        <section className="bloco">
          <h2 className="bloco-titulo">Escala de notas</h2>
          <div className="tabela-rolagem">
            <table className="tabela tabela-compacta">
              <thead>
                <tr>
                  <th scope="col" className="num">Nota</th>
                  <th scope="col">Descrição</th>
                  <th scope="col">Pede comentário</th>
                </tr>
              </thead>
              <tbody>
                {cfg.escala.map((e, i) => (
                  <tr key={e.valor}>
                    <td className="num" data-rotulo="Nota"><b>{e.valor}</b></td>
                    <th scope="row">
                      <input className="campo-tabela" disabled={!editavel} value={e.nome} aria-label={`Descrição da nota ${e.valor}`} onChange={(x) => mudar((c) => { c.escala[i].nome = x.target.value; })} />
                    </th>
                    <td data-rotulo="Pede comentário">
                      <input type="checkbox" disabled={!editavel} checked={e.comentario} aria-label="Comentário obrigatório" onChange={(x) => mudar((c) => { c.escala[i].comentario = x.target.checked; })} />
                    </td>
                  </tr>
                ))}
                <tr>
                  <td className="num" data-rotulo="Nota"><b>NA</b></td>
                  <th scope="row">Não se aplica</th>
                  <td data-rotulo="Pede comentário">Sai da conta</td>
                </tr>
              </tbody>
            </table>
          </div>
          <p className="dica">Os valores 10, 7, 4 e 0 são fixos para manter as notas comparáveis entre os meses.</p>
        </section>

        <section className="bloco">
          <h2 className="bloco-titulo">Tolerância zero</h2>
          <label className="campo">
            <span>Item marcado zera o bloco</span>
            <select disabled={!editavel} value={cfg.tolerancia_zero.bloco ?? ''} onChange={(e) => mudar((c) => { c.tolerancia_zero.bloco = e.target.value || null; })}>
              <option value="">Nenhum (desligado)</option>
              {cfg.blocos.filter((b) => b.area !== 'automatico').map((b) => <option key={b.codigo} value={b.codigo}>{b.nome} ({NOME_AREA[b.area]})</option>)}
            </select>
          </label>
          <ul className="lista-config">
            {cfg.tolerancia_zero.itens.map((t, i) => (
              <li key={t.codigo}>
                <input className="campo-tabela" disabled={!editavel} value={t.texto} aria-label="Item de tolerância zero" onChange={(e) => mudar((c) => { c.tolerancia_zero.itens[i].texto = e.target.value; })} />
                {editavel && <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => mudar((c) => { c.tolerancia_zero.itens.splice(i, 1); })}>Remover</button>}
              </li>
            ))}
          </ul>
          {editavel && (
            <button type="button" className="botao botao-secundario botao-pequeno" onClick={() => mudar((c) => {
              c.tolerancia_zero.itens.push({ codigo: proximoCodigo('t', c.tolerancia_zero.itens.map((x) => x.codigo)), texto: '' });
            })}>
              + Incluir item
            </button>
          )}
          <p className="dica">Quem avalia o bloco marca o item e descreve o que aconteceu na observação. O fornecedor vê o item nos pontos a corrigir.</p>
        </section>
      </div>

      <section className="bloco">
        <h2 className="bloco-titulo">Faixas e consequências</h2>
        <div className="tabela-rolagem">
          <table className="tabela tabela-lista">
            <thead>
              <tr>
                <th scope="col">Faixa</th>
                <th scope="col">Nome</th>
                <th scope="col" className="num">A partir de</th>
                <th scope="col">O que acontece</th>
                <th scope="col">Plano obrigatório</th>
                <th scope="col">Crítica</th>
                <th scope="col"><span className="sr">Ações</span></th>
              </tr>
            </thead>
            <tbody>
              {cfg.faixas.map((f, i) => (
                <tr key={i}>
                  <td data-rotulo="Faixa">
                    <input className="campo-letra" maxLength={1} disabled={!editavel} value={f.codigo} aria-label="Letra da faixa"
                      onChange={(e) => mudar((c) => { c.faixas[i].codigo = e.target.value.toUpperCase().replace(/[^A-Z]/g, ''); })} />
                  </td>
                  <th scope="row">
                    <input className="campo-tabela" disabled={!editavel} value={f.nome} aria-label="Nome da faixa" onChange={(e) => mudar((c) => { c.faixas[i].nome = e.target.value; })} />
                  </th>
                  <td className="num" data-rotulo="A partir de">
                    <input className="campo-numero" type="number" min={0} max={10} step={0.5} disabled={!editavel || i === cfg.faixas.length - 1} value={f.minimo} aria-label="Nota mínima"
                      onChange={(e) => mudar((c) => { c.faixas[i].minimo = Number(e.target.value); })} />
                  </td>
                  <td data-rotulo="O que acontece">
                    <textarea className="campo-tabela" rows={2} disabled={!editavel} value={f.acao} aria-label="O que acontece" onChange={(e) => mudar((c) => { c.faixas[i].acao = e.target.value; })} />
                  </td>
                  <td data-rotulo="Plano obrigatório">
                    <input type="checkbox" disabled={!editavel} checked={f.exige_plano} aria-label="Plano obrigatório" onChange={(e) => mudar((c) => { c.faixas[i].exige_plano = e.target.checked; })} />
                  </td>
                  <td data-rotulo="Crítica">
                    <input type="checkbox" disabled={!editavel} checked={f.critica} aria-label="Faixa crítica" onChange={(e) => mudar((c) => { c.faixas[i].critica = e.target.checked; })} />
                  </td>
                  <td className="acoes">
                    {editavel && cfg.faixas.length > 2 && i < cfg.faixas.length - 1 && (
                      <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => mudar((c) => { c.faixas.splice(i, 1); })}>Remover</button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <p className="dica">
          A faixa usa a média dos últimos {cfg.calendario.media_meses} meses. A última faixa sempre começa em 0.
          Faixa crítica por {cfg.critico.meses_seguidos} {cfg.critico.meses_seguidos === 1 ? 'mês' : 'meses seguidos'}: o portal avisa o Suprimentos, que decide entre bloquear, manter com justificativa ou dar mais um mês.
        </p>
        {editavel && cfg.faixas.length < 6 && (
          <button type="button" className="botao botao-secundario botao-pequeno" onClick={() => mudar((c) => {
            const usadas = c.faixas.map((x) => x.codigo);
            const letra = 'ABCDEFGH'.split('').find((l) => !usadas.includes(l)) ?? 'Z';
            const nova: Faixa = { codigo: letra, nome: 'Nova faixa', minimo: Math.min(9.5, (c.faixas[0]?.minimo ?? 8) + 0.5), acao: '', exige_plano: false, critica: false };
            c.faixas.unshift(nova);
          })}>
            + Nova faixa
          </button>
        )}
      </section>

      <section className="bloco">
        <h2 className="bloco-titulo">Calendário e regras</h2>
        <div className="grade-campos">
          <NumeroConfig rotulo="Mês abre no dia (do mês seguinte)" valor={cfg.calendario.abre_dia} min={1} max={28} editavel={editavel} aoMudar={(v) => mudar((c) => { c.calendario.abre_dia = v; })} />
          <NumeroConfig rotulo="Lembrete por e-mail no dia" valor={cfg.calendario.lembrete_dia} min={1} max={28} editavel={editavel} aoMudar={(v) => mudar((c) => { c.calendario.lembrete_dia = v; })} />
          <NumeroConfig rotulo="Prazo de resposta até o dia" valor={cfg.calendario.prazo_dia} min={1} max={28} editavel={editavel} aoMudar={(v) => mudar((c) => { c.calendario.prazo_dia = v; })} />
          <NumeroConfig rotulo="Reabrir até quantos dias depois do prazo" valor={cfg.calendario.reabrir_dias} min={0} max={15} editavel={editavel} aoMudar={(v) => mudar((c) => { c.calendario.reabrir_dias = v; })} />
          <NumeroConfig rotulo="Média dos últimos (meses)" valor={cfg.calendario.media_meses} min={1} max={12} editavel={editavel} aoMudar={(v) => mudar((c) => { c.calendario.media_meses = v; })} />
          <NumeroConfig rotulo="Prazo do plano de ação (dias depois do prazo)" valor={cfg.plano.prazo_dias} min={5} max={90} editavel={editavel} aoMudar={(v) => mudar((c) => { c.plano.prazo_dias = v; })} />
          <NumeroConfig rotulo="Lembrete do plano (dias antes do prazo)" valor={cfg.plano.lembrete_dias_antes} min={0} max={30} editavel={editavel} aoMudar={(v) => mudar((c) => { c.plano.lembrete_dias_antes = v; })} />
          <label className="campo">
            <span>Pontos do plano de ação: notas até</span>
            <select disabled={!editavel} value={cfg.plano.pontos_ate} onChange={(e) => mudar((c) => { c.plano.pontos_ate = Number(e.target.value) as 0 | 4 | 7; })}>
              <option value={0}>0 (só falha crítica)</option>
              <option value={4}>4 (não atende e falha crítica)</option>
              <option value={7}>7 (inclui as ressalvas)</option>
            </select>
          </label>
          <NumeroConfig rotulo="Faixa crítica por quantos meses seguidos" valor={cfg.critico.meses_seguidos} min={1} max={6} editavel={editavel} aoMudar={(v) => mudar((c) => { c.critico.meses_seguidos = v; })} />
        </div>
        <p className="dica">
          Plano de ação: obrigatório nas faixas marcadas, opcional nas demais; o Suprimentos confere nas Notificações ou no Painel.
          Avaliação não respondida no prazo pode ser reaberta pelo Suprimentos, com motivo, dentro do limite acima.
        </p>
      </section>

      <section className="bloco">
        <h2 className="bloco-titulo">Versões publicadas</h2>
        <div className="tabela-rolagem">
          <table className="tabela tabela-compacta">
            <thead>
              <tr>
                <th scope="col">Versão</th>
                <th scope="col">Vale a partir de</th>
                <th scope="col">Publicada</th>
                <th scope="col">O que mudou</th>
              </tr>
            </thead>
            <tbody>
              {d.versoes.map((v) => (
                <tr key={v.versao}>
                  <th scope="row">v{v.versao}</th>
                  <td data-rotulo="Vale a partir de">{v.vale_desde <= '2000-01-01' ? 'Primeiro mês avaliado' : nomeMes(v.vale_desde)}</td>
                  <td data-rotulo="Publicada">{data(v.publicada_em.slice(0, 10))}{v.publicada_por ? `, ${v.publicada_por}` : ''}</td>
                  <td data-rotulo="O que mudou">{v.observacao ?? '-'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      <Dialogo aberto={publicar} titulo="Publicar nova versão do formulário" aoFechar={() => setPublicar(false)}>
        <form className="formulario" onSubmit={async (e) => {
          e.preventDefault();
          if (await executar(() => publicarConfig(obsPublicar), 'Nova versão publicada.')) setPublicar(false);
        }}>
          <p>
            A versão nova vale {d.proxima_vigencia ? `a partir da avaliação de ${nomeMes(d.proxima_vigencia).toLowerCase()}` : 'desde o primeiro mês avaliado'}.
            Os meses que já abriram continuam com a versão em que foram respondidos.
          </p>
          <label className="campo">
            <span>O que mudou</span>
            <textarea rows={3} required minLength={5} value={obsPublicar} onChange={(e) => setObsPublicar(e.target.value)} />
          </label>
          <div className="linha-botoes">
            <button type="button" className="botao botao-secundario" onClick={() => setPublicar(false)}>Cancelar</button>
            <button type="submit" className="botao" disabled={ocupado}>Publicar</button>
          </div>
        </form>
      </Dialogo>

      <Dialogo aberto={ativando} titulo="Ativar a avaliação de fornecedores" aoFechar={() => setAtivando(false)}>
        <form className="formulario" onSubmit={async (e) => {
          e.preventDefault();
          if (await executar(() => ativar(true, mesInicio), 'Avaliação ativada.')) setAtivando(false);
        }}>
          <label className="campo">
            <span>Primeiro mês a ser avaliado</span>
            <select value={mesInicio} onChange={(e) => setMesInicio(e.target.value)}>
              {opcoesInicio.map((m) => <option key={m.valor} value={m.valor}>{m.nome}</option>)}
            </select>
          </label>
          <p className="dica">
            A avaliação de {nomeMes(mesInicio).toLowerCase()} abre no dia {d.vigente.dados.calendario.abre_dia} do mês seguinte, com prazo até o dia {d.vigente.dados.calendario.prazo_dia}.
            Entram os prestadores de serviço com colaborador liberado ou medição na obra no mês. Engenharia, TST e Suprimentos recebem o lembrete por e-mail no dia {d.vigente.dados.calendario.lembrete_dia}.
            {difereVigente && ' Atenção: há mudanças em rascunho que ainda não foram publicadas.'}
          </p>
          <div className="linha-botoes">
            <button type="button" className="botao botao-secundario" onClick={() => setAtivando(false)}>Cancelar</button>
            <button type="submit" className="botao" disabled={ocupado || !mesInicio}>Ativar</button>
          </div>
        </form>
      </Dialogo>

      <Dialogo aberto={pausando} titulo="Pausar a avaliação de fornecedores" aoFechar={() => setPausando(false)}>
        <div className="formulario">
          <p>Com a avaliação pausada, nenhum mês novo abre. Os meses já abertos continuam até o prazo e os resultados ficam guardados. Para voltar, ative de novo escolhendo o próximo mês.</p>
          <div className="linha-botoes">
            <button type="button" className="botao botao-secundario" onClick={() => setPausando(false)}>Cancelar</button>
            <button type="button" className="botao" disabled={ocupado} onClick={async () => { if (await executar(() => ativar(false, null), 'Avaliação pausada.')) setPausando(false); }}>
              Pausar
            </button>
          </div>
        </div>
      </Dialogo>
    </>
  );
}

function NumeroConfig({ rotulo, valor, min, max, editavel, aoMudar }: { rotulo: string; valor: number; min: number; max: number; editavel: boolean; aoMudar: (v: number) => void }) {
  return (
    <label className="campo">
      <span>{rotulo}</span>
      <input type="number" min={min} max={max} disabled={!editavel} value={valor} onChange={(e) => aoMudar(Math.round(Number(e.target.value) || 0))} />
    </label>
  );
}
