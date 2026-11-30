import { useEffect, useRef, useState } from 'react';
import { mensagemDeErro } from '../lib/supabase';
import { CORES_ETIQUETA, NOMES_COR, definirEtiquetasFornecedor, salvarEtiqueta, type CorEtiqueta, type Etiqueta } from '../lib/etiquetas';

// Selo de uma etiqueta (cor escolhida pelo Suprimentos).
export function SeloEtiqueta({ e }: { e: Etiqueta }) {
  return <span className={`etiqueta etiqueta-${e.cor}`}>{e.nome}</span>;
}

export function EtiquetasDe({ codigos, lista }: { codigos: string[] | undefined; lista: Etiqueta[] }) {
  const es = (codigos ?? []).map((c) => lista.find((x) => x.codigo === c)).filter((x): x is Etiqueta => !!x);
  if (!es.length) return null;
  return (
    <span className="etiquetas">
      {es.map((e) => <SeloEtiqueta key={e.codigo} e={e} />)}
    </span>
  );
}

// Na ficha: as etiquetas do fornecedor e o botão para marcar, desmarcar ou criar uma nova na hora.
export function EditarEtiquetas({ empresaId, marcadas, lista, aoMudar }: {
  empresaId: string;
  marcadas: string[];
  lista: Etiqueta[];
  aoMudar: (msg: string) => Promise<void>;
}) {
  const ref = useRef<HTMLDetailsElement>(null);
  const [sel, setSel] = useState<string[]>(marcadas);
  const [nova, setNova] = useState('');
  const [cor, setCor] = useState<CorEtiqueta>('azul');
  const [salvando, setSalvando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  useEffect(() => setSel(marcadas), [marcadas]);
  useEffect(() => {
    const fechar = (ev: MouseEvent | KeyboardEvent) => {
      const el = ref.current;
      if (!el?.open) return;
      if (ev instanceof KeyboardEvent ? ev.key === 'Escape' : !el.contains(ev.target as Node)) el.open = false;
    };
    document.addEventListener('mousedown', fechar);
    document.addEventListener('keydown', fechar);
    return () => {
      document.removeEventListener('mousedown', fechar);
      document.removeEventListener('keydown', fechar);
    };
  }, []);

  async function salvar() {
    setSalvando(true);
    setErro(null);
    try {
      let codigos = sel;
      if (nova.trim()) codigos = [...sel, await salvarEtiqueta(null, nova.trim(), cor)];
      await definirEtiquetasFornecedor(empresaId, codigos);
      setNova('');
      if (ref.current) ref.current.open = false;
      await aoMudar('Etiquetas salvas.');
    } catch (e) {
      setErro(mensagemDeErro(e as Error));
    } finally {
      setSalvando(false);
    }
  }

  return (
    <span className="etiquetas">
      <EtiquetasDe codigos={marcadas} lista={lista} />
      <details className="menu-etiquetas" ref={ref}>
        <summary className="etiqueta etiqueta-mais" aria-label="Editar etiquetas">{marcadas.length ? 'Etiquetas' : '+ Etiqueta'}</summary>
        <div className="menu-etiquetas-lista">
          <span className="ficha-rotulo">Etiquetas internas (o fornecedor não vê)</span>
          {lista.length === 0 && <span className="dica">Nenhuma etiqueta criada ainda.</span>}
          <div className="opcoes opcoes-empilhadas">
            {lista.map((e) => (
              <label key={e.codigo} className="opcao">
                <input type="checkbox" checked={sel.includes(e.codigo)} onChange={(ev) => setSel((l) => (ev.target.checked ? [...l, e.codigo] : l.filter((x) => x !== e.codigo)))} />
                <SeloEtiqueta e={e} />
              </label>
            ))}
          </div>
          <label className="campo campo-compacto">
            <span>Nova etiqueta</span>
            <input value={nova} maxLength={40} placeholder="Ex.: Preferencial" onChange={(ev) => setNova(ev.target.value)} />
          </label>
          {nova.trim() && (
            <div className="cores-etiqueta" role="group" aria-label="Cor da etiqueta nova">
              {CORES_ETIQUETA.map((c) => (
                <button key={c} type="button" className={`etiqueta etiqueta-${c}`} aria-pressed={cor === c} title={NOMES_COR[c]} onClick={() => setCor(c)}>
                  {cor === c ? '✓ ' : ''}{NOMES_COR[c]}
                </button>
              ))}
            </div>
          )}
          {erro && <p className="aviso aviso-erro" role="alert">{erro}</p>}
          <button type="button" className="botao botao-pequeno" disabled={salvando} onClick={salvar}>{salvando ? 'Salvando' : 'Salvar etiquetas'}</button>
        </div>
      </details>
    </span>
  );
}
