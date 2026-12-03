import { Link } from 'react-router-dom';
import { Moldura } from '../componentes/Moldura';

// Endereço dos convites antigos (/acesso?c=...). O convite não leva mais link de entrada: a pessoa cria a senha
// em "Primeiro acesso ou esqueci a senha", com o código que chega só no e-mail dela.
export function AceitarConvite() {
  return (
    <Moldura>
      <div className="formulario">
        <h2>Este link não é mais usado</h2>
        <p className="apoio">
          Para entrar pela primeira vez ou criar uma nova senha, clique no botão abaixo, digite o seu e-mail e use o código
          que vai chegar na sua caixa de entrada.
        </p>
        <Link className="botao" to="/esqueci-senha">Primeiro acesso ou esqueci a senha</Link>
        <p className="sub">Já tem senha? <Link to="/entrar">Entrar no portal</Link></p>
      </div>
    </Moldura>
  );
}
