import { useEffect, useState } from 'react';
import type { Assinatura } from '../../lib/cobrancas';

// As cobranças saem pelo envio automático (n8n) e o histórico fica em Notificações > Cobranças enviadas.
// Daqui só sobrou a assinatura dos e-mails, editada no rodapé desse histórico.
export function EditarAssinatura({ atual, aoSalvar }: { atual: Assinatura; aoSalvar: (a: Assinatura) => void }) {
  const [setor, setSetor] = useState(atual.setor);
  const [contato, setContato] = useState(atual.contato);
  useEffect(() => {
    setSetor(atual.setor);
    setContato(atual.contato);
  }, [atual]);
  return (
    <details className="ajuda">
      <summary>Assinatura dos e-mails: {atual.setor}{atual.contato ? `, ${atual.contato}` : ''}</summary>
      <form
        className="em-linha"
        onSubmit={(e) => {
          e.preventDefault();
          aoSalvar({ setor, contato });
        }}
      >
        <label className="campo campo-compacto">
          <span>Setor</span>
          <input type="text" value={setor} onChange={(e) => setSetor(e.target.value)} />
        </label>
        <label className="campo campo-compacto campo-busca">
          <span>E-mail e telefone</span>
          <input type="text" value={contato} onChange={(e) => setContato(e.target.value)} placeholder="gente10@emais.com | (17) 3512-4716" />
        </label>
        <button className="botao botao-secundario" type="submit">Salvar</button>
      </form>
      <p>O nome de quem abre o e-mail entra acima do setor.</p>
    </details>
  );
}
