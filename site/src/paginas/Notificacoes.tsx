import { useCallback, useEffect, useMemo, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Pagina, Mensagem } from '../componentes/Pagina';
import { Carregando } from '../componentes/Carregando';
import { Dialogo } from '../componentes/Dialogo';
import { mensagemDeErro } from '../lib/supabase';
import { data, diasAte } from '../lib/formato';
import { useSessao } from '../lib/sessao';
import { responderPedidoObra } from '../lib/ajuda';
import { abrirArquivoHomologacao, analisarDocumentoHomologacao, liberarPortal } from '../lib/homologacao';
import { NOMES_TIPO, NOMES_VEZ, abrirAjuda, lerNotificacoes, type Notificacao, type TipoNotificacao } from '../lib/notificacoes';
import { PedirMotivo, RegistrarContrato, type PedidoContrato } from './suprimentos/Dialogos';
import { Conversas } from './admin/Atendimento';
import { Liberacao } from './admin/Liberacao';
import { EditarAssinatura } from './admin/Cobrancas';
import { lerEnvioAutomatico } from '../lib/admin';
import { avaliarNc as gravarAvaliacaoNc, linksDosArquivos } from '../lib/seguranca';
import { Fotos } from './seguranca/comum';
import { guardarAssinatura, lerAssinatura, lerHistoricoCobrancas, type Assinatura, type CobrancaEnviada } from '../lib/cobrancas';

// Notificações: o que espera alguém (liberações, pedidos de obra, Ajuda), para todos os perfis.
// Primeiro o que é com quem está logado; o resto fica em "Acompanhar".

const VISOES = [
  ['comigo', 'Comigo'],
  ['acompanhar', 'Acompanhar'],
  ['todas', 'Todas'],
  ['conversas', 'Conversas da Ajuda'],
  ['cobrancas', 'Cobranças enviadas'],
] as const;
type Visao = (typeof VISOES)[number][0];

const CLASSE_TIPO: Record<TipoNotificacao, string> = {
  validar_sst: 'notif-sst',
  homologacao: 'notif-homologacao',
  registrar_contrato: 'notif-contrato',
  liberar_portal: 'notif-portal',
  aviso_liberacao: 'notif-portal',
  pedido_obra: 'notif-pedido',
  volta_prevista: 'notif-pedido',
  medicao_conferir: 'notif-contrato',
  nc_avaliar: 'notif-sst',
  avaliacao_plano: 'notif-contrato',
  avaliacao_critico: 'notif-sst',
  ajuda: 'notif-ajuda',
};

function haQuanto(iso: string): string {
  const dias = -diasAte(iso.slice(0, 10));
  if (dias <= 0) return 'desde hoje';
  if (dias === 1) return 'desde ontem';
  return `há ${dias} dias`;
}

const linkFicha = (perfil: string | undefined, empresaId: string, ficha?: string) =>
  `${perfil === 'suprimentos' || perfil === 'admin' ? '/fornecedores' : '/'}?empresa=${empresaId}${ficha ? `&ficha=${ficha}` : ''}`;

export function Notificacoes() {
  const { usuario } = useSessao();
  const perfil = usuario?.perfil;
  const [params, setParams] = useSearchParams();
  // O administrativo responde a Ajuda aqui mesmo (Conversas da Ajuda); os outros perfis usam o botão Ajuda.
  const visoes = VISOES.filter(([v]) => (v !== 'conversas' && v !== 'cobrancas') || perfil === 'admin');
  const visao = (visoes.some(([v]) => v === params.get('ver')) ? params.get('ver') : 'comigo') as Visao;
  const tipo = params.get('tipo') ?? '';
  const [lista, setLista] = useState<Notificacao[] | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [ocupado, setOcupado] = useState<string | null>(null);
  const [validar, setValidar] = useState<Notificacao | null>(null);
  const [avaliarNc, setAvaliarNc] = useState<Notificacao | null>(null);
  const [recusar, setRecusar] = useState<Notificacao | null>(null);
  const [contrato, setContrato] = useState<PedidoContrato | null>(null);
  const [avisar, setAvisar] = useState<Notificacao | null>(null);
  const carregar = useCallback(async () => {
    try {
      setLista(await lerNotificacoes());
      window.dispatchEvent(new Event('notificacoes-mudaram'));
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
      setLista([]);
    }
  }, [perfil, usuario?.nome]);

  useEffect(() => {
    carregar();
  }, [carregar]);

  const comigo = (lista ?? []).filter((n) => n.comigo);
  const acompanhar = (lista ?? []).filter((n) => !n.comigo);
  const daVisao = visao === 'comigo' ? comigo : visao === 'acompanhar' ? acompanhar : lista ?? [];
  const tipos = useMemo(() => [...new Set((lista ?? []).map((n) => n.tipo))], [lista]);
  const mostradas = daVisao.filter((n) => !tipo || n.tipo === tipo).sort((a, b) => Number(!!b.urgente) - Number(!!a.urgente) || a.desde.localeCompare(b.desde));

  function mudar(k: string, v: string) {
    const p = new URLSearchParams(params);
    if (v) p.set(k, v);
    else p.delete(k);
    setParams(p, { replace: true });
  }

  async function fazer(chave: string, fn: () => Promise<unknown>, msg: string) {
    setErro(null);
    setOcupado(chave);
    try {
      await fn();
      setOk(msg);
      await carregar();
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setOcupado(null);
    }
  }

  function acoes(n: Notificacao) {
    const ficha = n.empresa_id ? <Link className="botao botao-secundario botao-pequeno" to={linkFicha(perfil, n.empresa_id)}>Abrir ficha</Link> : null;
    if (!n.comigo) return n.tipo === 'ajuda' ? null : perfil === 'admin' || perfil === 'suprimentos' ? ficha : null;
    switch (n.tipo) {
      case 'validar_sst':
        return <button type="button" className="botao botao-pequeno" onClick={() => setValidar(n)}>Validar</button>;
      case 'liberar_portal':
        return (
          <>
            <button type="button" className="botao botao-pequeno" disabled={ocupado === n.chave} onClick={() => fazer(n.chave, () => liberarPortal(n.empresa_id!), `Portal liberado para ${n.empresa}. O e-mail de boas-vindas entrou na fila.`)}>
              {ocupado === n.chave ? 'Liberando' : 'Liberar portal'}
            </button>
            {ficha}
          </>
        );
      case 'registrar_contrato':
      case 'pedido_obra':
        return (
          <>
            <button
              type="button"
              className="botao botao-pequeno"
              onClick={() =>
                setContrato({
                  empresaId: n.empresa_id!, empresaNome: n.empresa ?? '', codigoBp: n.extra?.codigo_bp ?? null, contrato: null,
                  obrasIniciais: n.extra?.obra_id ? [n.extra.obra_id] : n.extra?.obras_ids ?? [], numeroInicial: n.extra?.numero_contrato ?? null,
                  titulo: n.obra ? `Contrato da obra ${n.obra}` : undefined,
                })
              }
            >
              Registrar contrato
            </button>
            {n.tipo === 'pedido_obra' && <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => setRecusar(n)}>Recusar</button>}
            {n.tipo === 'registrar_contrato' && ficha}
          </>
        );
      case 'nc_avaliar':
        return <button type="button" className="botao botao-pequeno" onClick={() => setAvaliarNc(n)}>Avaliar</button>;
      case 'medicao_conferir':
        return <Link className="botao botao-pequeno" to={`/medicao?m=${n.ref}`}>Conferir</Link>;
      case 'volta_prevista':
        return n.empresa_id ? <Link className="botao botao-pequeno" to={linkFicha(perfil, n.empresa_id, 'obras')}>Ver obras</Link> : null;
      case 'avaliacao_plano':
        return perfil === 'fornecedor'
          ? <Link className="botao botao-pequeno" to="/avaliacao">Abrir a avaliação</Link>
          : <Link className="botao botao-pequeno" to="/painel-suprimentos">Conferir no Painel</Link>;
      case 'avaliacao_critico':
        return <Link className="botao botao-pequeno" to="/painel-suprimentos">Decidir no Painel</Link>;
      case 'aviso_liberacao':
        return <button type="button" className="botao botao-pequeno" onClick={() => setAvisar(n)}>Avisar</button>;
      case 'homologacao':
        return <Link className="botao botao-pequeno" to={`/homologacao?empresa=${n.empresa_id}&ficha=homologacao`}>Analisar</Link>;
      case 'ajuda':
        return perfil === 'admin' ? (
          <button type="button" className="botao botao-pequeno" onClick={() => setParams({ ver: 'conversas', c: n.ref ?? '' })}>Responder</button>
        ) : (
          <button type="button" className="botao botao-pequeno" onClick={abrirAjuda}>Abrir a Ajuda</button>
        );
    }
  }

  return (
    <Pagina
      titulo="Notificações"
      apoio={perfil === 'admin' ? 'O que está esperando alguém. Em Conversas da Ajuda você responde quem escreveu.' : 'O que está esperando alguém. Primeiro aparece o que é com você.'}
    >
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}
      {!lista ? (
        <Carregando />
      ) : (
        <>
          {!params.get('email') && (
          <div className="filtros filtros-linha">
            <div className="chips" role="group" aria-label="Ver">
              {visoes.map(([v, nome]) => (
                <button key={v} type="button" className="chip" aria-pressed={visao === v} onClick={() => mudar('ver', v === 'comigo' ? '' : v)}>
                  {nome}
                  {v !== 'conversas' && v !== 'cobrancas' && <span className="chip-numero">{v === 'comigo' ? comigo.length : v === 'acompanhar' ? acompanhar.length : lista.length}</span>}
                </button>
              ))}
            </div>
            {tipos.length > 1 && visao !== 'conversas' && visao !== 'cobrancas' && (
              <label className="campo campo-filtro">
                <span>Tipo</span>
                <select value={tipo} className={tipo ? 'filtro-ativo' : undefined} onChange={(e) => mudar('tipo', e.target.value)}>
                  <option value="">Todos</option>
                  {tipos.map((t) => <option key={t} value={t}>{NOMES_TIPO[t]}</option>)}
                </select>
              </label>
            )}
          </div>
          )}

          {visao === 'conversas' ? (
            <Conversas />
          ) : visao === 'cobrancas' ? (
            <HistoricoCobrancas aoErro={setErro} aoOk={setOk} />
          ) : mostradas.length === 0 ? (
            <p className="vazio">
              {visao === 'comigo' ? 'Nada esperando por você agora.' : 'Nada por aqui.'}
              {visao === 'comigo' && acompanhar.length > 0 && <> Há {acompanhar.length} item(ns) com outras áreas em <button type="button" className="botao-link link-acao" onClick={() => mudar('ver', 'acompanhar')}>Acompanhar</button>.</>}
            </p>
          ) : (
            <ul className="notificacoes">
              {mostradas.map((n) => (
                <li key={n.chave} className={`notificacao ${CLASSE_TIPO[n.tipo]}${n.comigo ? ' notificacao-comigo' : ''}`}>
                  <div className="notificacao-corpo">
                    <span className="notificacao-tipo">{NOMES_TIPO[n.tipo]}{n.urgente ? <span className="selo selo-mini selo-doc-vencido notificacao-urgente">Urgente</span> : null}</span>
                    <strong>{n.titulo}</strong>
                    {n.detalhe && <span className="notificacao-detalhe">{n.detalhe}</span>}
                    <span className="sub">
                      {[n.empresa && n.tipo !== 'ajuda' ? n.empresa : null, n.obra, haQuanto(n.desde)].filter(Boolean).join(' · ')}
                    </span>
                  </div>
                  <div className="notificacao-lado">
                    <span className={`notificacao-vez${n.comigo ? ' vez-comigo' : ''}`}>{n.comigo ? 'Com você' : `Com: ${NOMES_VEZ[n.vez]}`}</span>
                    <span className="linha-botoes">{acoes(n)}</span>
                  </div>
                </li>
              ))}
            </ul>
          )}
        </>
      )}

      <AvaliarNc
        n={avaliarNc}
        aoFechar={() => setAvaliarNc(null)}
        aoFeito={async (msg) => {
          setAvaliarNc(null);
          setOk(msg);
          await carregar();
          window.dispatchEvent(new Event('notificacoes-mudaram'));
        }}
      />
      <ValidarSst
        n={validar}
        aoFechar={() => setValidar(null)}
        aoAprovar={async (n) => {
          await analisarDocumentoHomologacao(n.ref!, true);
          setValidar(null);
          setOk(`${n.extra?.documento ?? 'Documento'} de ${n.empresa} validado. O Suprimentos já pode seguir com a homologação.`);
          await carregar();
        }}
        aoDevolver={async (n, motivo) => {
          await analisarDocumentoHomologacao(n.ref!, false, motivo);
          setValidar(null);
          setOk(`${n.extra?.documento ?? 'Documento'} devolvido para ${n.empresa} corrigir.`);
          await carregar();
        }}
      />
      <Dialogo aberto={!!avisar} titulo={avisar ? `Aviso de liberação: ${avisar.empresa ?? ''}` : ''} largura="larga" aoFechar={() => setAvisar(null)}>
        {avisar?.extra?.obra_id && avisar.empresa_id && (
          <>
            <p className="apoio">{avisar.obra}: o e-mail vai ao fornecedor e ao TST da obra.</p>
            <Liberacao fixo={{ obra: avisar.extra.obra_id, fornecedor: avisar.empresa_id }} aoEnviado={carregar} />
          </>
        )}
      </Dialogo>
      <PedirMotivo
        aberto={!!recusar}
        titulo={recusar ? `Recusar: ${recusar.obra ?? ''}` : ''}
        apoio="O motivo vai para o fornecedor na Ajuda."
        botao="Recusar pedido"
        aoFechar={() => setRecusar(null)}
        aoConfirmar={async (m) => {
          if (!recusar?.ref) return;
          await responderPedidoObra(recusar.ref, false, m);
          setRecusar(null);
          setOk('Pedido recusado. O fornecedor recebeu o motivo na Ajuda.');
          await carregar();
        }}
      />
      <RegistrarContrato
        pedido={contrato}
        aoFechar={() => setContrato(null)}
        aoRegistrar={async (msg) => {
          setContrato(null);
          setOk(msg);
          await carregar();
        }}
      />
    </Pagina>
  );
}

// Validação do PGR, PCMSO (e o que mais estiver marcado como SST) enviado na homologação: o administrativo baixa, confere a vigência e decide.
function ValidarSst({ n, aoFechar, aoAprovar, aoDevolver }: {
  n: Notificacao | null;
  aoFechar: () => void;
  aoAprovar: (n: Notificacao) => Promise<void>;
  aoDevolver: (n: Notificacao, motivo: string) => Promise<void>;
}) {
  const [devolvendo, setDevolvendo] = useState(false);
  const [motivo, setMotivo] = useState('');
  const [enviando, setEnviando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  useEffect(() => {
    setDevolvendo(false);
    setMotivo('');
    setErro(null);
  }, [n]);
  if (!n) return <Dialogo aberto={false} titulo="" aoFechar={aoFechar}>{null}</Dialogo>;
  const x = n.extra ?? {};
  const dias = x.vencimento ? diasAte(x.vencimento) : null;

  async function rodar(fn: () => Promise<void>) {
    setEnviando(true);
    setErro(null);
    try {
      await fn();
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setEnviando(false);
    }
  }

  return (
    <Dialogo aberto={!!n} titulo={`Validar ${x.documento ?? 'documento'}`} aoFechar={aoFechar}>
      <div className="formulario formulario-largo">
        <p className="apoio"><strong>{n.empresa}</strong>, enviado na homologação {haQuanto(n.desde)}.</p>
        <dl className="ficha-pares ficha-pares-2">
          <div><dt>Emissão</dt><dd>{x.data_emissao ? data(x.data_emissao) : '-'}</dd></div>
          <div>
            <dt>Vence</dt>
            <dd className={dias !== null && dias < 30 ? 'texto-alerta' : undefined}>
              {x.vencimento ? data(x.vencimento) : 'Não informado'}
              {dias !== null && <small className="sub">{dias < 0 ? 'Já vencido' : `Faltam ${dias} dias`}{x.validade_dias ? `, vale ${x.validade_dias} dias da emissão` : ''}</small>}
            </dd>
          </div>
        </dl>
        <div className="linha-botoes">
          {(x.arquivos ?? []).map((a, i) => (
            <button key={a.caminho + i} type="button" className="botao botao-secundario botao-pequeno" onClick={() => abrirArquivoHomologacao(a.caminho).catch((e) => setErro(mensagemDeErro(e)))}>
              Baixar {a.nome ?? `arquivo ${i + 1}`}
            </button>
          ))}
        </div>
        <p className="dica">Confira se o documento é da empresa certa, está assinado pelo responsável técnico e está dentro da vigência.</p>
        {devolvendo && (
          <label className="campo">
            <span>O que precisa ser corrigido</span>
            <textarea rows={3} maxLength={1000} value={motivo} onChange={(e) => setMotivo(e.target.value)} />
            <small className="dica">Vai para o fornecedor no portal e no e-mail de correções.</small>
          </label>
        )}
        {erro && <p className="aviso aviso-erro" role="alert">{erro}</p>}
        <div className="linha-botoes">
          {devolvendo ? (
            <>
              <button type="button" className="botao" disabled={enviando || motivo.trim().length < 3} onClick={() => rodar(() => aoDevolver(n, motivo.trim()))}>{enviando ? 'Salvando' : 'Devolver documento'}</button>
              <button type="button" className="botao botao-discreto" onClick={() => setDevolvendo(false)}>Voltar</button>
            </>
          ) : (
            <>
              <button type="button" className="botao" disabled={enviando} onClick={() => rodar(() => aoAprovar(n))}>{enviando ? 'Salvando' : 'Validar documento'}</button>
              <button type="button" className="botao botao-secundario" disabled={enviando} onClick={() => setDevolvendo(true)}>Devolver</button>
            </>
          )}
        </div>
      </div>
    </Dialogo>
  );
}


const NOMES_COBRANCA: Record<string, string> = {
  lembrete_medicao: 'Medição: lembrete do prazo',
  notificacao_medicao: 'Medição: notificação de atraso',
  cobranca_medicao: 'Medição: pagamento retido',
  retencao_obra: 'Aviso de retenção à obra',
  vencimento_documento: 'Documentos vencendo',
  integracao_documentos: 'Integração parada',
  medicao_aprovada: 'Medição aprovada',
  medicao_devolvida: 'Medição devolvida para correção',
  aviso_liberacao: 'Aviso de liberação',
  analise_documentos: 'Análise de documentos concluída',
  analise_aprovada: 'Análise de documentos: tudo aprovado',
  convite_acesso: 'Convite de acesso',
  convite_homologacao: 'Homologação: convite',
  homologacao_correcoes: 'Homologação: correções',
  homologacao_aprovada: 'Homologação aprovada',
  homologacao_reprovada: 'Homologação reprovada',
  portal_liberado: 'Portal liberado',
  certidao_vencida: 'Certidão vencida',
  ajuda: 'Ajuda',
};

// Cobranças enviadas: só histórico. Quem manda é o envio automático (n8n), no calendário de Acessos > Regras.
function HistoricoCobrancas({ aoErro, aoOk }: { aoErro: (m: string) => void; aoOk: (m: string) => void }) {
  const [lista, setLista] = useState<CobrancaEnviada[] | null>(null);
  const [cfg, setCfg] = useState<{ testePara: string; pausado: boolean } | null>(null);
  const [assinatura, setAssinatura] = useState<Assinatura | null>(null);
  // "Ver o e-mail" abre o e-mail numa tela própria (?email=), com Voltar para a lista. ?busca= vem da tela de Medição.
  const [params, setParams] = useSearchParams();
  const [busca, setBusca] = useState(() => params.get('busca') ?? '');
  const [so, setSo] = useState<'todas' | 'erro'>('todas');
  const emailId = params.get('email');
  const abrirEmail = (id: string | null) => {
    const p = new URLSearchParams(params);
    if (id) p.set('email', id);
    else p.delete('email');
    setParams(p);
    window.scrollTo({ top: 0 });
  };
  useEffect(() => {
    lerHistoricoCobrancas(90).then(setLista).catch((e) => { aoErro(mensagemDeErro(e)); setLista([]); });
    lerEnvioAutomatico().then(setCfg).catch(() => setCfg(null));
    lerAssinatura().then(setAssinatura).catch(() => undefined);
  }, [aoErro]);
  if (!lista) return <Carregando />;
  const aberto = emailId ? lista.find((c) => c.id === emailId) ?? null : null;
  if (emailId) return <EmailCobranca c={aberto} aoVoltar={() => abrirEmail(null)} />;
  const termo = busca.trim().toLowerCase();
  const erros = lista.filter((c) => c.situacao === 'erro').length;
  const vistas = lista.filter((c) => (so === 'todas' || c.situacao === 'erro') && (!termo || `${c.titulo} ${c.para ?? ''}`.toLowerCase().includes(termo)));
  return (
    <div className="ficha-coluna">
      {cfg?.pausado && (
        <p className="aviso aviso-alerta">O envio automático está pausado: nenhuma cobrança está saindo. Ele é ligado em Acessos &gt; Regras.</p>
      )}
      {cfg && !cfg.pausado && cfg.testePara && (
        <p className="aviso aviso-info">Modo de teste: as cobranças vão só para {cfg.testePara}, não para os fornecedores.</p>
      )}
      <div className="filtros filtros-linha">
        <label className="campo campo-busca">
          <span>Buscar</span>
          <input type="search" value={busca} placeholder="Fornecedor, obra ou e-mail" onChange={(e) => setBusca(e.target.value)} />
        </label>
        <div className="chips" role="group" aria-label="Mostrar">
          <button type="button" className="chip" aria-pressed={so === 'todas'} onClick={() => setSo('todas')}>Últimos 90 dias <span className="chip-numero">{lista.length}</span></button>
          <button type="button" className="chip" aria-pressed={so === 'erro'} onClick={() => setSo('erro')}>Não saíram <span className="chip-numero">{erros}</span></button>
        </div>
      </div>
      {vistas.length === 0 ? (
        <p className="vazio">{lista.length ? 'Nada neste filtro.' : 'Nenhuma cobrança enviada nos últimos 90 dias.'}</p>
      ) : (
        <div className="tabela-rolagem">
          <table className="tabela tabela-lista tabela-densa tabela-medicao">
            <thead>
              <tr>
                <th scope="col">Para quem</th>
                <th scope="col">Cobrança</th>
                <th scope="col">Quando</th>
                <th scope="col">Situação</th>
              </tr>
            </thead>
            <tbody>
              {vistas.map((c) => (
                <tr key={c.id}>
                  <th scope="row">
                    {c.titulo || '-'}
                    <small className="sub">{c.para || 'sem e-mail'}</small>
                  </th>
                  <td className="num quebra" data-rotulo="Cobrança">
                    {NOMES_COBRANCA[c.tipo] ?? c.tipo}
                    {c.corpo && (
                      <button type="button" className="botao-link link-acao link-email" onClick={() => abrirEmail(c.id)}>
                        Ver o e-mail ›
                      </button>
                    )}
                  </td>
                  <td className="num" data-rotulo="Quando">{data(c.em)}</td>
                  <td className="num" data-rotulo="Situação">
                    <SituacaoCobranca c={c} />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {assinatura && (
        <EditarAssinatura
          atual={assinatura}
          aoSalvar={(a) =>
            guardarAssinatura(a)
              .then(() => {
                setAssinatura(a);
                aoOk('Assinatura atualizada.');
              })
              .catch((e) => aoErro(mensagemDeErro(e)))
          }
        />
      )}
    </div>
  );
}

function SituacaoCobranca({ c }: { c: CobrancaEnviada }) {
  if (c.situacao === 'erro') return <span className="selo selo-mini selo-doc-vencido" title={c.erro ?? undefined}>Não saiu{c.erro ? `: ${c.erro.slice(0, 40)}` : ''}</span>;
  if (c.canal === 'outlook') return <span className="selo selo-mini selo-encerrado">Aberta no Outlook</span>;
  if (c.teste) return <span className="selo selo-mini selo-em_analise">Enviada em teste</span>;
  return <span className="selo selo-mini selo-liberado">Enviada</span>;
}

// Um e-mail de cobrança aberto: assunto, para quem, quando, situação e o texto, como o fornecedor recebe.
function EmailCobranca({ c, aoVoltar }: { c: CobrancaEnviada | null; aoVoltar: () => void }) {
  const voltar = (
    <button type="button" className="link-voltar botao-link ficha-voltar" onClick={aoVoltar}>
      ‹ Voltar para Notificações
    </button>
  );
  if (!c) {
    return (
      <div className="ficha-coluna email-cobranca">
        {voltar}
        <p className="vazio">E-mail não encontrado nos últimos 90 dias.</p>
      </div>
    );
  }
  return (
    <div className="ficha-coluna email-cobranca">
      {voltar}
      <section className="ficha-cartao email-cartao">
        <span className="notificacao-tipo">{NOMES_COBRANCA[c.tipo] ?? c.tipo}</span>
        <h2 className="email-assunto">{(c.assunto ?? 'Sem assunto').replace(/^\[TESTE[^\]]*\]\s*/, '')}</h2>
        <dl className="ficha-pares email-dados">
          <div><dt>Para quem</dt><dd>{c.titulo || '-'}</dd></div>
          <div><dt>E-mail</dt><dd>{c.para || 'sem e-mail'}</dd></div>
          <div><dt>Quando</dt><dd>{new Date(c.em).toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' })}</dd></div>
          <div><dt>Situação</dt><dd><SituacaoCobranca c={c} /></dd></div>
        </dl>
        {c.situacao === 'erro' && c.erro && <p className="aviso aviso-erro">O e-mail não saiu: {c.erro}</p>}
        {c.teste && c.assunto?.startsWith('[TESTE') && <p className="aviso aviso-info">Enviado em modo de teste: foi só para o e-mail de teste, não para o destinatário.</p>}
        <div className="email-corpo">{c.corpo}</div>
      </section>
      <div>
        <button type="button" className="botao botao-secundario" onClick={aoVoltar}>Voltar para Notificações</button>
      </div>
    </div>
  );
}

// Não conformidade respondida: o TST da obra (ou o administrativo) aceita a regularização ou devolve com o motivo.
function AvaliarNc({ n, aoFechar, aoFeito }: { n: Notificacao | null; aoFechar: () => void; aoFeito: (msg: string) => Promise<void> }) {
  const [links, setLinks] = useState<Record<string, string>>({});
  const [devolvendo, setDevolvendo] = useState(false);
  const [motivo, setMotivo] = useState('');
  const [enviando, setEnviando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  useEffect(() => {
    setDevolvendo(false);
    setMotivo('');
    setErro(null);
    setLinks({});
    const fotos = n?.extra?.fotos ?? [];
    if (fotos.length) linksDosArquivos(fotos).then(setLinks).catch(() => undefined);
  }, [n]);
  if (!n) return <Dialogo aberto={false} titulo="" aoFechar={aoFechar}>{null}</Dialogo>;
  const x = n.extra ?? {};

  async function avaliar(aceitar: boolean) {
    setEnviando(true);
    setErro(null);
    try {
      await gravarAvaliacaoNc(n!.ref!, aceitar, aceitar ? null : motivo.trim());
      await aoFeito(aceitar
        ? `Regularização de ${n!.empresa} aceita. A ação fica como concluída no histórico da Segurança da obra.`
        : `Regularização não aceita. O item voltou para ${n!.empresa} com o motivo.`);
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setEnviando(false);
    }
  }

  return (
    <Dialogo aberto titulo="Avaliar não conformidade" aoFechar={aoFechar}>
      <dl className="ficha-pares">
        <div><dt>Obra</dt><dd>{n.obra}</dd></div>
        <div><dt>Onde</dt><dd>{x.local}{x.quarto ? `, ${x.quarto}` : ''}{x.data_vistoria ? ` (vistoria de ${data(x.data_vistoria)})` : ''}</dd></div>
        <div><dt>Quem corrige</dt><dd>{n.empresa}</dd></div>
        <div><dt>Prazo</dt><dd>{x.prazo ? data(x.prazo) : 'Sem prazo'}</dd></div>
      </dl>
      <p><strong>Item:</strong> {x.descricao}</p>
      {x.recomendacao && <p className="sub">Recomendação: {x.recomendacao}</p>}
      <div className="resposta-fornecedor">
        <span className="sub">Resposta em {data(n.desde)}{x.reaberta_antes ? ' (já tinha sido devolvida uma vez)' : ''}</span>
        <p>{x.resposta || 'Sem texto.'}</p>
        <Fotos caminhos={x.fotos ?? []} links={links} />
        {!(x.fotos ?? []).length && <p className="dica">Sem foto na resposta.</p>}
      </div>
      {devolvendo && (
        <label className="campo">
          <span>Por que não aceita</span>
          <textarea rows={3} value={motivo} maxLength={500} placeholder="Ex.: a foto não mostra o aterramento do chuveiro do alojamento 02" onChange={(e) => setMotivo(e.target.value)} />
        </label>
      )}
      {erro && <p className="aviso aviso-erro" role="alert">{erro}</p>}
      <div className="linha-botoes">
        {devolvendo ? (
          <>
            <button type="button" className="botao" disabled={enviando || motivo.trim().length < 5} onClick={() => avaliar(false)}>{enviando ? 'Enviando' : 'Devolver ao responsável'}</button>
            <button type="button" className="botao botao-discreto" onClick={() => setDevolvendo(false)}>Voltar</button>
          </>
        ) : (
          <>
            <button type="button" className="botao" disabled={enviando} onClick={() => avaliar(true)}>{enviando ? 'Salvando' : 'Aceitar regularização'}</button>
            <button type="button" className="botao botao-secundario" disabled={enviando} onClick={() => setDevolvendo(true)}>Não aceitar</button>
            {x.vistoria_id && <Link className="botao botao-discreto" to={`/seguranca/vistoria/${x.vistoria_id}`}>Ver vistoria</Link>}
          </>
        )}
      </div>
    </Dialogo>
  );
}
