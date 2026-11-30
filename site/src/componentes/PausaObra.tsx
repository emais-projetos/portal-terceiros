import { useEffect, useMemo, useState, type FormEvent } from 'react';
import { Dialogo } from './Dialogo';
import { supabase, mensagemDeErro } from '../lib/supabase';

type MedicaoAberta = { id: string; obra_id: string; obra: string; competencia: string; status: string; em_atraso: boolean };
import { data, hojeIso } from '../lib/formato';
import { mesCurto } from '../lib/medicao';
import { pausarAtuacao, reativarAtuacao, type PausaObra } from '../lib/pausas';
import type { ContratoFornecedor } from '../lib/homologacao';

type ObraDaEmpresa = { id: string; nome: string; pausa?: PausaObra | null };

const NOMES_STATUS: Record<string, string> = {
  aberta: 'não enviada',
  pendente_fornecedor: 'devolvida ao fornecedor',
  enviada: 'em conferência',
  em_analise: 'em conferência',
};

// Pausar: escolhe as obras, a data, a previsão de volta e o motivo; já mostra as medições em aberto do período para dispensar.
export function PausarAtuacao({ aberto, empresaId, empresaNome, obras, obraInicial, aoFechar, aoFeito }: {
  aberto: boolean;
  empresaId: string;
  empresaNome: string;
  obras: ObraDaEmpresa[];
  obraInicial: string | null;
  aoFechar: () => void;
  aoFeito: (msg: string) => Promise<void>;
}) {
  const livres = obras.filter((o) => !o.pausa);
  const [marcadas, setMarcadas] = useState<string[]>([]);
  const [inicio, setInicio] = useState(hojeIso());
  const [volta, setVolta] = useState('');
  const [motivo, setMotivo] = useState('');
  const [medicoes, setMedicoes] = useState<MedicaoAberta[]>([]);
  const [dispensar, setDispensar] = useState<string[]>([]);
  const [enviando, setEnviando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);

  useEffect(() => {
    if (!aberto) return;
    setMarcadas(obraInicial ? [obraInicial] : livres.map((o) => o.id));
    setInicio(hojeIso());
    setVolta('');
    setMotivo('');
    setErro(null);
    supabase.rpc('medicoes_em_aberto_fornecedor', { p_empresa: empresaId }).then(({ data: d, error }) => {
      if (error) setErro(mensagemDeErro(error));
      else setMedicoes((d ?? []) as MedicaoAberta[]);
    });
  }, [aberto]); // eslint-disable-line react-hooks/exhaustive-deps

  // Medições em aberto das obras marcadas, a partir do mês do início da pausa (e as anteriores, que podem ter ficado sem atuação também).
  const doPeriodo = useMemo(
    () => medicoes.filter((m) => marcadas.includes(m.obra_id)),
    [medicoes, marcadas],
  );
  const mesInicio = inicio.slice(0, 7) + '-01';
  useEffect(() => {
    setDispensar(doPeriodo.filter((m) => m.competencia >= mesInicio).map((m) => m.id));
  }, [doPeriodo, mesInicio]);

  const valido = marcadas.length > 0 && !!inicio && motivo.trim().length >= 5 && (!volta || volta > inicio);

  async function enviar(e: FormEvent) {
    e.preventDefault();
    if (!valido) return;
    setEnviando(true);
    setErro(null);
    try {
      await pausarAtuacao({ empresaId, obras: marcadas, inicio, voltaPrevista: volta || null, motivo: motivo.trim(), dispensar });
      await aoFeito(`${empresaNome}: sem atuação em ${marcadas.length === 1 ? obras.find((o) => o.id === marcadas[0])?.nome : `${marcadas.length} obras`}${dispensar.length ? `, ${dispensar.length} medição(ões) dispensada(s)` : ''}.`);
    } catch (er) {
      setErro(mensagemDeErro(er as Error));
    } finally {
      setEnviando(false);
    }
  }

  const todas = livres.length > 1 && marcadas.length === livres.length;
  return (
    <Dialogo aberto={aberto} titulo="Sem atuação na obra" aoFechar={aoFechar}>
      <form className="formulario" onSubmit={enviar}>
        <p className="apoio">
          Enquanto estiver sem atuação, a obra não gera lembrete nem cobrança de medição, aviso de documento vencendo nem cobrança da integração para este fornecedor.
          A volta é feita aqui na ficha, com o cadastro revisado e um contrato novo.
        </p>
        <fieldset className="campo-grupo">
          <legend>Obras</legend>
          {livres.length > 1 && (
            <label className="opcao">
              <input type="checkbox" checked={todas} onChange={(e) => setMarcadas(e.target.checked ? livres.map((o) => o.id) : [])} />
              <span><strong>Todas as obras</strong></span>
            </label>
          )}
          {livres.map((o) => (
            <label key={o.id} className="opcao">
              <input
                type="checkbox"
                checked={marcadas.includes(o.id)}
                onChange={(e) => setMarcadas((m) => (e.target.checked ? [...m, o.id] : m.filter((x) => x !== o.id)))}
              />
              <span>{o.nome}</span>
            </label>
          ))}
        </fieldset>
        <div className="grade-2">
          <label className="campo">
            <span>Sem atuação desde</span>
            <input type="date" value={inicio} required onChange={(e) => setInicio(e.target.value)} />
          </label>
          <label className="campo">
            <span>Previsão de volta (opcional)</span>
            <input type="date" value={volta} min={inicio} onChange={(e) => setVolta(e.target.value)} />
          </label>
        </div>
        <label className="campo">
          <span>Motivo</span>
          <textarea rows={2} value={motivo} maxLength={500} placeholder="Ex.: terraplenagem concluída, volta na etapa de pavimentação" onChange={(e) => setMotivo(e.target.value)} />
        </label>
        <fieldset className="campo-grupo">
          <legend>Medições em aberto destas obras</legend>
          {doPeriodo.length === 0 ? (
            <p className="dica">Nenhuma medição em aberto. Nada a dispensar.</p>
          ) : (
            <>
              <p className="dica">As marcadas ficam dispensadas com o motivo "Sem atuação na obra" e saem da cobrança. Já vêm marcadas as do mês do início em diante.</p>
              {doPeriodo.map((m) => (
                <label key={m.id} className="opcao">
                  <input
                    type="checkbox"
                    checked={dispensar.includes(m.id)}
                    onChange={(e) => setDispensar((l) => (e.target.checked ? [...l, m.id] : l.filter((x) => x !== m.id)))}
                  />
                  <span>
                    {mesCurto(m.competencia)} · {m.obra}
                    <small className="sub">{NOMES_STATUS[m.status] ?? m.status}{m.em_atraso ? ', em atraso' : ''}</small>
                  </span>
                </label>
              ))}
            </>
          )}
        </fieldset>
        {erro && <p className="aviso aviso-erro" role="alert">{erro}</p>}
        <div className="linha-botoes">
          <button className="botao" type="submit" disabled={!valido || enviando}>{enviando ? 'Salvando' : 'Confirmar sem atuação'}</button>
          <button className="botao botao-discreto" type="button" onClick={aoFechar}>Cancelar</button>
        </div>
      </form>
    </Dialogo>
  );
}

// Reativar: só com o cadastro revisado e um contrato da obra que comece depois do início da pausa.
export function ReativarAtuacao({ obra, contratos, aoCadastro, aoRegistrarContrato, aoFechar, aoFeito }: {
  obra: ObraDaEmpresa | null;
  contratos: ContratoFornecedor[];
  aoCadastro: () => void;
  aoRegistrarContrato: (obraId: string) => void;
  aoFechar: () => void;
  aoFeito: (msg: string) => Promise<void>;
}) {
  const [revisado, setRevisado] = useState(false);
  const [enviando, setEnviando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  useEffect(() => {
    setRevisado(false);
    setErro(null);
  }, [obra?.id]);
  const pausa = obra?.pausa ?? null;
  const novo = obra && pausa
    ? contratos.find((c) => c.situacao === 'ativo' && c.inicio >= pausa.inicio && c.obras.some((o) => o.id === obra.id))
    : undefined;

  async function enviar(e: FormEvent) {
    e.preventDefault();
    if (!pausa || !novo || !revisado) return;
    setEnviando(true);
    setErro(null);
    try {
      await reativarAtuacao(pausa.id, novo.id);
      await aoFeito(`Atuação reativada em ${obra?.nome}. As cobranças voltam a partir deste mês.`);
    } catch (er) {
      setErro(mensagemDeErro(er as Error));
    } finally {
      setEnviando(false);
    }
  }

  return (
    <Dialogo aberto={!!obra} titulo={obra ? `Reativar em ${obra.nome}` : ''} aoFechar={aoFechar}>
      {pausa && obra && (
        <form className="formulario" onSubmit={enviar}>
          <p className="apoio">
            Sem atuação desde {data(pausa.inicio)}{pausa.volta_prevista ? `, volta prevista para ${data(pausa.volta_prevista)}` : ''}. Motivo: {pausa.motivo}
          </p>
          <ol className="passos-reativar">
            <li className={revisado ? 'feito' : undefined}>
              <strong>Cadastro revisado</strong>
              <span className="sub">Confira contatos, dados bancários e documentos da empresa antes da volta.</span>
              <span className="linha-botoes">
                <button type="button" className="botao botao-secundario botao-pequeno" onClick={aoCadastro}>Abrir o cadastro</button>
              </span>
              <label className="opcao">
                <input type="checkbox" checked={revisado} onChange={(e) => setRevisado(e.target.checked)} />
                <span>Revisei o cadastro do fornecedor</span>
              </label>
            </li>
            <li className={novo ? 'feito' : undefined}>
              <strong>Contrato novo da obra</strong>
              {novo ? (
                <span className="sub">✓ Contrato {novo.numero}, {data(novo.inicio)} a {data(novo.termino)}</span>
              ) : (
                <>
                  <span className="sub">Registre o contrato da nova etapa. Vale um contrato desta obra que comece depois de {data(pausa.inicio)}.</span>
                  <span className="linha-botoes">
                    <button type="button" className="botao botao-secundario botao-pequeno" onClick={() => aoRegistrarContrato(obra.id)}>Registrar contrato</button>
                  </span>
                </>
              )}
            </li>
          </ol>
          <p className="dica">Ao reativar, a medição deste mês volta a ser cobrada. Os colaboradores com documento vencido continuam pendentes para o TST até o fornecedor regularizar.</p>
          {erro && <p className="aviso aviso-erro" role="alert">{erro}</p>}
          <div className="linha-botoes">
            <button className="botao" type="submit" disabled={!revisado || !novo || enviando}>{enviando ? 'Salvando' : 'Reativar na obra'}</button>
            <button className="botao botao-discreto" type="button" onClick={aoFechar}>Cancelar</button>
          </div>
        </form>
      )}
    </Dialogo>
  );
}
