import { useEffect, useState } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { useSessao } from '../lib/sessao';
import { lerNotificacoes, type Notificacao } from '../lib/notificacoes';

const CHAVE = 'portal-balao-medicao-fechado';

function fechados(): string[] {
  try {
    return JSON.parse(sessionStorage.getItem(CHAVE) ?? '[]') as string[];
  } catch {
    return [];
  }
}

// Balão para o fornecedor: medição com tudo enviado, mas sem o clique em "Enviar para conferência".
// Aparece em qualquer tela do portal (menos na própria medição) até ele enviar; fechar esconde só até sair do portal.
export function BalaoMedicao() {
  const { usuario } = useSessao();
  const { pathname, search } = useLocation();
  const [prontas, setProntas] = useState<Notificacao[]>([]);
  const [escondidos, setEscondidos] = useState<string[]>(fechados);
  const ehFornecedor = usuario?.perfil === 'fornecedor';

  useEffect(() => {
    if (!ehFornecedor) return;
    let vivo = true;
    lerNotificacoes()
      .then((l) => vivo && setProntas(l.filter((n) => n.tipo === 'medicao_pronta' && n.comigo)))
      .catch(() => undefined);
    return () => {
      vivo = false;
    };
  }, [ehFornecedor, pathname, search]);

  const aberta = pathname === '/medicao' ? new URLSearchParams(search).get('m') : null;
  const visiveis = prontas.filter((n) => n.ref !== aberta && !escondidos.includes(n.chave));
  if (!ehFornecedor || visiveis.length === 0) return null;
  const n = visiveis[0];

  function fechar() {
    const novos = [...escondidos, n.chave];
    setEscondidos(novos);
    try {
      sessionStorage.setItem(CHAVE, JSON.stringify(novos));
    } catch {
      // sem armazenamento: o balão volta na próxima tela
    }
  }

  return (
    <aside className="balao-medicao" role="status">
      <strong>{n.titulo}</strong>
      <span>
        {n.obra ? `Obra ${n.obra}. ` : ''}Está tudo pronto, falta clicar em "Enviar para conferência" para concluir.
        {visiveis.length > 1 ? ` E mais ${visiveis.length - 1} medição(ões) na mesma situação.` : ''}
      </span>
      <span className="linha-botoes">
        <Link className="botao botao-pequeno" to={`/medicao?m=${n.ref}`}>Abrir e enviar</Link>
        <button type="button" className="botao botao-discreto botao-pequeno" onClick={fechar}>Depois</button>
      </span>
    </aside>
  );
}
