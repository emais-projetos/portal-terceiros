import { useEffect, useMemo, useState } from 'react';
import { Pagina, Mensagem } from '../../componentes/Pagina';
import { Carregando } from '../../componentes/Carregando';
import { mensagemDeErro } from '../../lib/supabase';
import { data } from '../../lib/formato';
import {
  copiarTexto, enviarAviso, gerarAviso, lerAlocacoes, lerAvisos, lerEmailsEmpresas, lerEmailsTst, linkOutlook, marcarAvisoEnviado, reenviarAviso,
  type AlocacaoResumo, type AvisoLiberacao,
} from '../../lib/admin';

const CHAVE_DESTINO = 'portal-terceiros:destinatarios:';

const hora = (iso: string) => new Date(iso).toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', timeZone: 'America/Sao_Paulo' });

// Situação do envio automático do aviso.
function SituacaoEnvio({ av, aoReenviar }: { av: AvisoLiberacao; aoReenviar?: () => void }) {
  if (av.situacao_envio === 'aguardando' || av.situacao_envio === 'enviando')
    return <span className="selo-envio selo-fila">Na fila: o envio automático manda em até 10 minutos</span>;
  if (av.situacao_envio === 'enviado' && av.envio_teste)
    return (
      <span className="selo-envio selo-teste">
        Enviado em modo de teste para {av.envio_para} ({hora(av.enviado_em!)})
        {aoReenviar && <button type="button" className="botao botao-discreto botao-pequeno" onClick={aoReenviar}>Enviar de novo</button>}
      </span>
    );
  if (av.situacao_envio === 'enviado') return <span className="selo-envio selo-ok">Enviado em {hora(av.enviado_em!)}</span>;
  if (av.situacao_envio === 'erro')
    return (
      <span className="selo-envio selo-erro">
        Não saiu: {av.envio_erro}
        {aoReenviar && <button type="button" className="botao botao-discreto botao-pequeno" onClick={aoReenviar}>Tentar de novo</button>}
      </span>
    );
  return av.marcado_enviado_em ? <span className="selo-envio selo-ok">Enviado pelo Outlook em {data(av.marcado_enviado_em)}</span> : <span className="sub">Gerado para o Outlook</span>;
}

function lerDestino(obraId: string): string {
  try {
    return window.localStorage.getItem(CHAVE_DESTINO + obraId) ?? '';
  } catch {
    return '';
  }
}

function guardarDestino(obraId: string, valor: string) {
  try {
    window.localStorage.setItem(CHAVE_DESTINO + obraId, valor);
  } catch {
    // sem armazenamento no navegador: segue sem lembrar
  }
}

// O aviso de liberação abre pelas Notificações (uma por obra e fornecedor com liberados sem aviso).
// Com "fixo", a obra e o fornecedor já vêm escolhidos e a tela vira o conteúdo da janela.
export function Liberacao({ fixo, aoEnviado }: { fixo?: { obra: string; fornecedor: string }; aoEnviado?: () => void } = {}) {
  const [alocacoes, setAlocacoes] = useState<AlocacaoResumo[] | null>(null);
  const [obra, setObra] = useState(fixo?.obra ?? '');
  const [fornecedor, setFornecedor] = useState(fixo?.fornecedor ?? '');
  const [emailsEmpresas, setEmailsEmpresas] = useState<Map<string, string>>(new Map());
  const [emailsTst, setEmailsTst] = useState<string[]>([]);
  const [avisos, setAvisos] = useState<AvisoLiberacao[]>([]);
  const [selecao, setSelecao] = useState<Set<string>>(new Set());
  const [para, setPara] = useState('');
  const [mostrarAvisados, setMostrarAvisados] = useState(false);
  const [aviso, setAviso] = useState<AvisoLiberacao | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);
  const [gerando, setGerando] = useState<'enviar' | 'outlook' | null>(null);

  useEffect(() => {
    lerAlocacoes()
      .then(setAlocacoes)
      .catch((e) => setErro(mensagemDeErro(e)));
    lerEmailsEmpresas().then(setEmailsEmpresas).catch(() => undefined);
  }, []);

  const obras = useMemo(() => {
    const m = new Map<string, { nome: string; liberados: number }>();
    (alocacoes ?? []).forEach((a) => {
      const o = m.get(a.obra_id) ?? { nome: a.obra, liberados: 0 };
      if (a.status === 'liberado') o.liberados += 1;
      m.set(a.obra_id, o);
    });
    return [...m.entries()].sort(([, a], [, b]) => a.nome.localeCompare(b.nome, 'pt-BR'));
  }, [alocacoes]);

  useEffect(() => {
    setSelecao(new Set());
    setAviso(null);
    setOk(null);
    setFornecedor(fixo?.fornecedor ?? '');
    setEmailsTst([]);
    if (!obra) {
      setAvisos([]);
      return;
    }
    lerEmailsTst(obra).then(setEmailsTst).catch(() => undefined);
    lerAvisos(obra)
      .then(setAvisos)
      .catch((e) => setErro(mensagemDeErro(e)));
  }, [obra]);

  // Para: o e-mail cadastrado do fornecedor, os TSTs da obra e os destinatários extras lembrados neste navegador.
  useEffect(() => {
    if (!obra || !fornecedor) return;
    setSelecao(new Set());
    setAviso(null);
    const lista = [emailsEmpresas.get(fornecedor) ?? '', ...emailsTst, ...lerDestino(obra).split(/[;,\s]+/)]
      .map((e) => e.trim().toLowerCase())
      .filter((e) => e.includes('@'));
    setPara([...new Set(lista)].join('; '));
  }, [obra, fornecedor, emailsEmpresas, emailsTst]);

  // Enquanto houver aviso na fila, atualiza a situação a cada 30 segundos.
  const naFila = avisos.some((a) => a.situacao_envio === 'aguardando' || a.situacao_envio === 'enviando');
  useEffect(() => {
    if (!obra || !naFila) return;
    const t = window.setInterval(() => {
      lerAvisos(obra)
        .then((lista) => {
          setAvisos(lista);
          setAviso((atual) => (atual ? lista.find((x) => x.id === atual.id) ?? atual : atual));
        })
        .catch(() => undefined);
    }, 30000);
    return () => window.clearInterval(t);
  }, [obra, naFila]);

  const avisados = useMemo(() => {
    const s = new Map<string, string>();
    avisos.forEach((av) => av.alocacoes.forEach((id) => { if (!s.has(id)) s.set(id, av.gerado_em); }));
    return s;
  }, [avisos]);

  // Fornecedores da obra com liberados (quantos ainda sem aviso).
  const fornecedores = useMemo(() => {
    const m = new Map<string, { nome: string; semAviso: number; total: number }>();
    (alocacoes ?? [])
      .filter((a) => a.obra_id === obra && a.status === 'liberado')
      .forEach((a) => {
        const f = m.get(a.empresa_id) ?? { nome: a.empresa, semAviso: 0, total: 0 };
        f.total += 1;
        if (!avisados.has(a.alocacao_id)) f.semAviso += 1;
        m.set(a.empresa_id, f);
      });
    return [...m.entries()].sort(([, a], [, b]) => b.semAviso - a.semAviso || a.nome.localeCompare(b.nome, 'pt-BR'));
  }, [alocacoes, obra, avisados]);

  const liberados = useMemo(
    () =>
      (alocacoes ?? [])
        .filter((a) => a.obra_id === obra && a.status === 'liberado' && a.empresa_id === fornecedor)
        .filter((a) => mostrarAvisados || !avisados.has(a.alocacao_id))
        .sort((a, b) => (b.validado_tst_em ?? '').localeCompare(a.validado_tst_em ?? '') || a.colaborador.localeCompare(b.colaborador, 'pt-BR')),
    [alocacoes, obra, fornecedor, avisados, mostrarAvisados],
  );

  // Na janela das Notificações, os liberados sem aviso já vêm marcados.
  const [marcouInicio, setMarcouInicio] = useState(false);
  useEffect(() => {
    if (!fixo || marcouInicio || !alocacoes || !obra || !fornecedor) return;
    setSelecao(new Set(liberados.map((a) => a.alocacao_id)));
    setMarcouInicio(true);
  }, [fixo, marcouInicio, alocacoes, obra, fornecedor, liberados]);

  function alternar(id: string) {
    setSelecao((s) => {
      const n = new Set(s);
      if (n.has(id)) n.delete(id);
      else n.add(id);
      return n;
    });
  }

  async function gerar(modo: 'enviar' | 'outlook') {
    setErro(null);
    setOk(null);
    setGerando(modo);
    try {
      // Lembra só os destinatários extras (os do fornecedor e do TST vêm do cadastro).
      const cadastrados = new Set([emailsEmpresas.get(fornecedor) ?? '', ...emailsTst].map((e) => e.trim().toLowerCase()));
      guardarDestino(obra, para.split(/[;,\s]+/).map((e) => e.trim().toLowerCase()).filter((e) => e.includes('@') && !cadastrados.has(e)).join('; '));
      const novo = modo === 'enviar' ? await enviarAviso(obra, [...selecao], para.trim()) : await gerarAviso(obra, [...selecao], para.trim());
      setAviso(novo);
      setAvisos(await lerAvisos(obra));
      setSelecao(new Set());
      if (modo === 'enviar') setOk('Aviso na fila: o envio automático manda o e-mail em até 10 minutos.');
      aoEnviado?.();
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setGerando(null);
    }
  }

  async function reenviar(av: AvisoLiberacao) {
    setErro(null);
    try {
      const novo = await reenviarAviso(av.id);
      setOk('Aviso de volta na fila do envio automático.');
      const lista = await lerAvisos(obra);
      setAvisos(lista);
      if (aviso?.id === av.id) setAviso(novo);
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    }
  }

  async function marcarEnviado(av: AvisoLiberacao) {
    setErro(null);
    try {
      await marcarAvisoEnviado(av.id);
      setOk('Aviso marcado como enviado.');
      const lista = await lerAvisos(obra);
      setAvisos(lista);
      if (aviso?.id === av.id) setAviso(lista.find((x) => x.id === av.id) ?? null);
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    }
  }

  const mensagens = (
    <>
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}
    </>
  );
  const doFornecedor = avisos.filter((av) => av.alocacoes.some((id) => (alocacoes ?? []).some((a) => a.alocacao_id === id && a.empresa_id === fornecedor)));

  if (fixo) {
    return (
      <div className="aviso-janela">
        {mensagens}
        {!alocacoes && !erro && <Carregando />}
      {obra && fornecedor && (
        <div className="aviso-janela-corpo">
          <section>
            <div className="barra-lista">
              <h2 className="bloco-titulo">Liberados {mostrarAvisados ? '' : 'ainda sem aviso'}</h2>
              <label className="opcao">
                <input type="checkbox" checked={mostrarAvisados} onChange={(e) => setMostrarAvisados(e.target.checked)} />
                <span>Mostrar também os já avisados</span>
              </label>
            </div>
            {liberados.length === 0 ? (
              <p className="vazio">Nenhum colaborador liberado {mostrarAvisados ? '' : 'sem aviso '}nesta obra.</p>
            ) : (
              <>
                <div className="linha-botoes">
                  <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => setSelecao(new Set(liberados.map((a) => a.alocacao_id)))}>
                    Marcar todos ({liberados.length})
                  </button>
                  {selecao.size > 0 && (
                    <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => setSelecao(new Set())}>
                      Limpar
                    </button>
                  )}
                </div>
                <ul className="lista-marcar lista-alta">
                  {liberados.map((a) => (
                    <li key={a.alocacao_id}>
                      <label>
                        <input type="checkbox" checked={selecao.has(a.alocacao_id)} onChange={() => alternar(a.alocacao_id)} />
                        <span>
                          {a.colaborador}
                          <small className="sub">
                            {a.empresa}
                            {a.validado_tst_em ? `, liberado em ${data(a.validado_tst_em)}` : ''}
                            {avisados.has(a.alocacao_id) ? `, avisado em ${data(avisados.get(a.alocacao_id))}` : ''}
                          </small>
                        </span>
                      </label>
                    </li>
                  ))}
                </ul>
              </>
            )}
          </section>

          <section>
            <h2 className="bloco-titulo">E-mail</h2>
            <div className="formulario formulario-largo">
              <label className="campo">
                <span>Para</span>
                <input
                  type="text"
                  inputMode="email"
                  placeholder="engenharia.obra@emais.com; tst.obra@emais.com"
                  value={para}
                  onChange={(e) => setPara(e.target.value)}
                />
                <small className="dica">
                  Já vem com o e-mail cadastrado do fornecedor{emailsTst.length ? ' e do TST da obra' : ' (a obra não tem TST cadastrado)'}. Separe com ponto e vírgula; os extras ficam lembrados neste navegador.
                </small>
              </label>
              <div className="linha-botoes">
                <button type="button" className="botao" disabled={selecao.size === 0 || !!gerando} onClick={() => gerar('enviar')}>
                  {gerando === 'enviar' ? 'Enviando' : `Enviar aviso com ${selecao.size} ${selecao.size === 1 ? 'colaborador' : 'colaboradores'}`}
                </button>
                <button type="button" className="botao botao-discreto" disabled={selecao.size === 0 || !!gerando} onClick={() => gerar('outlook')}>
                  {gerando === 'outlook' ? 'Gerando' : 'Gerar para enviar pelo Outlook'}
                </button>
              </div>

              {aviso && (
                <div className="previa-email">
                  <p><SituacaoEnvio av={aviso} aoReenviar={() => reenviar(aviso)} /></p>
                  <p><span className="sub">Para</span> {aviso.destinatarios}</p>
                  <p><span className="sub">Assunto</span> {aviso.assunto}</p>
                  <pre>{aviso.corpo}</pre>
                  <div className="linha-botoes">
                    <a className="botao" href={linkOutlook(aviso.destinatarios ?? '', aviso.assunto, aviso.corpo)}>Abrir no Outlook</a>
                    <button type="button" className="botao botao-secundario" onClick={() => copiarTexto(aviso.corpo).then(() => setOk('Texto copiado.')).catch(() => setErro('O navegador não deixou copiar. Selecione o texto e copie com Ctrl+C.'))}>
                      Copiar texto
                    </button>
                    {!aviso.marcado_enviado_em && !aviso.situacao_envio && (
                      <button type="button" className="botao botao-discreto" onClick={() => marcarEnviado(aviso)}>Marcar como enviado</button>
                    )}
                  </div>
                </div>
              )}
            </div>
          </section>
        </div>
      )}

        {doFornecedor.length > 0 && (
          <details className="ajuda">
            <summary>Avisos anteriores deste fornecedor nesta obra ({doFornecedor.length})</summary>
            <ul className="lista-simples">
              {doFornecedor.map((av) => (
                <li key={av.id}>
                  <span>
                    {data(av.gerado_em)}: {av.alocacoes.length} colaborador(es)
                    <small className="sub"><SituacaoEnvio av={av} aoReenviar={() => reenviar(av)} /></small>
                  </span>
                  <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => setAviso(av)}>Ver e-mail</button>
                </li>
              ))}
            </ul>
          </details>
        )}
      </div>
    );
  }

  return (
    <Pagina
      titulo="Aviso de liberação"
      apoio="Escolha obra e fornecedor, marque os liberados e envie. O e-mail vai ao fornecedor e ao TST da obra."
    >
      {erro && <Mensagem tipo="erro" aoFechar={() => setErro(null)}>{erro}</Mensagem>}
      {ok && <Mensagem tipo="ok" aoFechar={() => setOk(null)}>{ok}</Mensagem>}

      {!alocacoes && !erro && <Carregando />}
      {alocacoes && (
        <div className="filtros">
          <label className="campo">
            <span>Obra</span>
            <select value={obra} onChange={(e) => setObra(e.target.value)}>
              <option value="">Escolha a obra</option>
              {obras.map(([id, o]) => (
                <option key={id} value={id}>{o.nome} ({o.liberados} liberados)</option>
              ))}
            </select>
          </label>
          {obra && (
            <label className="campo">
              <span>Fornecedor</span>
              <select value={fornecedor} onChange={(e) => setFornecedor(e.target.value)}>
                <option value="">Escolha o fornecedor</option>
                {fornecedores.map(([id, f]) => (
                  <option key={id} value={id}>
                    {f.nome} ({f.semAviso ? `${f.semAviso} sem aviso` : `${f.total} já avisados`})
                  </option>
                ))}
              </select>
            </label>
          )}
        </div>
      )}

      {obra && !fornecedor && fornecedores.length === 0 && <p className="vazio">Nenhum colaborador liberado nesta obra.</p>}

      {obra && fornecedor && (
        <div className="duas-colunas">
          <section>
            <div className="barra-lista">
              <h2 className="bloco-titulo">Liberados {mostrarAvisados ? '' : 'ainda sem aviso'}</h2>
              <label className="opcao">
                <input type="checkbox" checked={mostrarAvisados} onChange={(e) => setMostrarAvisados(e.target.checked)} />
                <span>Mostrar também os já avisados</span>
              </label>
            </div>
            {liberados.length === 0 ? (
              <p className="vazio">Nenhum colaborador liberado {mostrarAvisados ? '' : 'sem aviso '}nesta obra.</p>
            ) : (
              <>
                <div className="linha-botoes">
                  <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => setSelecao(new Set(liberados.map((a) => a.alocacao_id)))}>
                    Marcar todos ({liberados.length})
                  </button>
                  {selecao.size > 0 && (
                    <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => setSelecao(new Set())}>
                      Limpar
                    </button>
                  )}
                </div>
                <ul className="lista-marcar lista-alta">
                  {liberados.map((a) => (
                    <li key={a.alocacao_id}>
                      <label>
                        <input type="checkbox" checked={selecao.has(a.alocacao_id)} onChange={() => alternar(a.alocacao_id)} />
                        <span>
                          {a.colaborador}
                          <small className="sub">
                            {a.empresa}
                            {a.validado_tst_em ? `, liberado em ${data(a.validado_tst_em)}` : ''}
                            {avisados.has(a.alocacao_id) ? `, avisado em ${data(avisados.get(a.alocacao_id))}` : ''}
                          </small>
                        </span>
                      </label>
                    </li>
                  ))}
                </ul>
              </>
            )}
          </section>

          <section>
            <h2 className="bloco-titulo">E-mail</h2>
            <div className="formulario formulario-largo">
              <label className="campo">
                <span>Para</span>
                <input
                  type="text"
                  inputMode="email"
                  placeholder="engenharia.obra@emais.com; tst.obra@emais.com"
                  value={para}
                  onChange={(e) => setPara(e.target.value)}
                />
                <small className="dica">
                  Já vem com o e-mail cadastrado do fornecedor{emailsTst.length ? ' e do TST da obra' : ' (a obra não tem TST cadastrado)'}. Separe com ponto e vírgula; os extras ficam lembrados neste navegador.
                </small>
              </label>
              <div className="linha-botoes">
                <button type="button" className="botao" disabled={selecao.size === 0 || !!gerando} onClick={() => gerar('enviar')}>
                  {gerando === 'enviar' ? 'Enviando' : `Enviar aviso com ${selecao.size} ${selecao.size === 1 ? 'colaborador' : 'colaboradores'}`}
                </button>
                <button type="button" className="botao botao-discreto" disabled={selecao.size === 0 || !!gerando} onClick={() => gerar('outlook')}>
                  {gerando === 'outlook' ? 'Gerando' : 'Gerar para enviar pelo Outlook'}
                </button>
              </div>

              {aviso && (
                <div className="previa-email">
                  <p><SituacaoEnvio av={aviso} aoReenviar={() => reenviar(aviso)} /></p>
                  <p><span className="sub">Para</span> {aviso.destinatarios}</p>
                  <p><span className="sub">Assunto</span> {aviso.assunto}</p>
                  <pre>{aviso.corpo}</pre>
                  <div className="linha-botoes">
                    <a className="botao" href={linkOutlook(aviso.destinatarios ?? '', aviso.assunto, aviso.corpo)}>Abrir no Outlook</a>
                    <button type="button" className="botao botao-secundario" onClick={() => copiarTexto(aviso.corpo).then(() => setOk('Texto copiado.')).catch(() => setErro('O navegador não deixou copiar. Selecione o texto e copie com Ctrl+C.'))}>
                      Copiar texto
                    </button>
                    {!aviso.marcado_enviado_em && !aviso.situacao_envio && (
                      <button type="button" className="botao botao-discreto" onClick={() => marcarEnviado(aviso)}>Marcar como enviado</button>
                    )}
                  </div>
                </div>
              )}
            </div>
          </section>
        </div>
      )}

      {obra && avisos.length > 0 && (
        <section className="bloco">
          <h2 className="bloco-titulo">Avisos já gerados nesta obra</h2>
          <div className="tabela-rolagem">
            <table className="tabela tabela-lista tabela-compacta">
              <thead>
                <tr>
                  <th scope="col">Gerado em</th>
                  <th scope="col">Colaboradores</th>
                  <th scope="col">Para</th>
                  <th scope="col">Envio</th>
                  <th scope="col"><span className="sr">Ações</span></th>
                </tr>
              </thead>
              <tbody>
                {avisos.map((av) => (
                  <tr key={av.id}>
                    <th scope="row">{data(av.gerado_em)}</th>
                    <td>{av.alocacoes.length}</td>
                    <td className="quebra">{av.destinatarios || <span className="sub">Não informado</span>}</td>
                    <td><SituacaoEnvio av={av} aoReenviar={() => reenviar(av)} /></td>
                    <td className="acoes">
                      <button type="button" className="botao botao-discreto botao-pequeno" onClick={() => setAviso(av)}>Ver e-mail</button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </Pagina>
  );
}
