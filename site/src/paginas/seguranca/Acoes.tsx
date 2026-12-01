import { useEffect, useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { Carregando } from '../../componentes/Carregando';
import { mensagemDeErro } from '../../lib/supabase';
import { data, diasAte } from '../../lib/formato';
import { lerAcoesSeguranca, type AcaoSeguranca } from '../../lib/seguranca';
import { seloNc } from './NcsVistoria';

type Filtro = 'abertas' | 'respondidas' | 'concluidas' | 'todas';
const FILTROS: [Filtro, string][] = [
  ['abertas', 'Abertas'],
  ['respondidas', 'Respondidas'],
  ['concluidas', 'Concluídas'],
  ['todas', 'Todas'],
];
const passa = (a: AcaoSeguranca, f: Filtro) =>
  f === 'todas' ? true : f === 'abertas' ? a.situacao === 'aberta' || a.situacao === 'reaberta' : f === 'respondidas' ? a.situacao === 'respondida' : a.situacao === 'regularizada';

// Histórico das ações (itens a regularizar das vistorias): abertas, respondidas e concluídas, por obra ou de todas.
// A avaliação das respondidas é feita nas Notificações.
export function AcoesSeguranca({ obraId, todasAsObras }: { obraId: string | null; todasAsObras: boolean }) {
  const [lista, setLista] = useState<AcaoSeguranca[] | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [filtro, setFiltro] = useState<Filtro>('abertas');
  const [busca, setBusca] = useState('');

  useEffect(() => {
    setLista(null);
    lerAcoesSeguranca(obraId).then(setLista).catch((e) => setErro(mensagemDeErro(e as Error)));
  }, [obraId]);

  const contagem = useMemo(() => Object.fromEntries(FILTROS.map(([f]) => [f, (lista ?? []).filter((a) => passa(a, f)).length])), [lista]);
  const vistas = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return (lista ?? [])
      .filter((a) => passa(a, filtro))
      .filter((a) => !t || a.empresa.toLowerCase().includes(t) || a.descricao.toLowerCase().includes(t) || a.local.toLowerCase().includes(t));
  }, [lista, filtro, busca]);

  if (erro) return <p className="aviso aviso-erro">{erro}</p>;
  if (!lista) return <Carregando />;
  return (
    <section className="bloco">
      <div className="filtros-linha">
        <div className="chips" role="group" aria-label="Situação das ações">
          {FILTROS.map(([f, rotulo]) => (
            <button key={f} type="button" className="chip" aria-pressed={filtro === f} onClick={() => setFiltro(f)}>
              {rotulo} <span className="chip-numero">{contagem[f] ?? 0}</span>
            </button>
          ))}
        </div>
        <label className="campo campo-filtro">
          <span className="sr">Buscar</span>
          <input type="search" placeholder="Empresa, alojamento ou item" value={busca} onChange={(e) => setBusca(e.target.value)} />
        </label>
      </div>
      {filtro === 'respondidas' && contagem.respondidas > 0 && (
        <p className="dica">As respondidas são avaliadas em <Link to="/notificacoes?tipo=nc_avaliar">Notificações</Link>: aceitar ou devolver com o motivo.</p>
      )}
      {vistas.length === 0 ? (
        <p className="vazio">Nenhuma ação {filtro === 'todas' ? '' : FILTROS.find(([f]) => f === filtro)?.[1].toLowerCase()} {todasAsObras ? 'nas obras' : 'nesta obra'}.</p>
      ) : (
        <div className="tabela-rolagem">
          <table className="tabela tabela-lista tabela-acoes">
            <thead>
              <tr>
                <th scope="col">Item</th>
                <th scope="col">Onde</th>
                <th scope="col">Quem corrige</th>
                <th scope="col">Situação</th>
              </tr>
            </thead>
            <tbody>
              {vistas.map((a) => {
                const vencido = (a.situacao === 'aberta' || a.situacao === 'reaberta') && diasAte(a.prazo) < 0;
                return (
                  <tr key={a.id}>
                    <th scope="row">
                      {a.descricao}
                      {a.quarto && <small className="sub">{a.quarto}</small>}
                    </th>
                    <td data-rotulo="Onde">
                      <Link className="link-acao" to={`/seguranca/vistoria/${a.vistoria_id}`}>{a.local}</Link>
                      <small className="sub">{todasAsObras ? `${a.obra}, ` : ''}vistoria de {data(a.data_vistoria)}</small>
                    </td>
                    <td data-rotulo="Quem corrige">{a.empresa}</td>
                    <td data-rotulo="Situação">
                      {seloNc(a.situacao, !a.empresa_id)}
                      <small className={`sub${vencido ? ' texto-erro' : ''}`}>Prazo {data(a.prazo)}{vencido ? ' (vencido)' : ''}. Aberta em {data(a.criado_em)}</small>
                      {a.respondida_em && <small className="sub">Respondida em {data(a.respondida_em)}{a.respondida_por ? ` por ${a.respondida_por}` : ''}</small>}
                      {a.situacao === 'regularizada' && a.avaliada_em && <small className="sub">Aceita em {data(a.avaliada_em)}{a.avaliada_por ? ` por ${a.avaliada_por}` : ''}</small>}
                      {a.situacao === 'reaberta' && a.motivo_reabertura && <small className="sub texto-erro">Devolvida: {a.motivo_reabertura}</small>}
                      {a.situacao === 'respondida' && <Link className="link-acao" to="/notificacoes?tipo=nc_avaliar">Avaliar nas Notificações</Link>}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}
