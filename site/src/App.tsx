import { useEffect, type ReactNode } from 'react';
import { Navigate, Route, Routes, useNavigate } from 'react-router-dom';
import { useSessao, type Perfil } from './lib/sessao';
import { Entrar } from './paginas/Entrar';
import { EsqueciSenha } from './paginas/EsqueciSenha';
import { Atendimento } from './paginas/admin/Atendimento';
import { Notificacoes } from './paginas/Notificacoes';
import { AceitarConvite } from './paginas/AceitarConvite';
import { NovaSenha } from './paginas/NovaSenha';
import { Inicio } from './paginas/Inicio';
import { AcessoBloqueado } from './paginas/AcessoBloqueado';
import { Acessos } from './paginas/admin/Acessos';
import { Analise } from './paginas/admin/Analise';
import { Colaboradores } from './paginas/admin/Colaboradores';
import { OQueFalta } from './paginas/fornecedor/OQueFalta';
import { MeusColaboradores } from './paginas/fornecedor/MeusColaboradores';
import { DocumentosEmpresa } from './paginas/fornecedor/DocumentosEmpresa';
import { Integracao } from './paginas/Integracao';
import { MedicaoFornecedor } from './paginas/fornecedor/Medicao';
import { Medicoes } from './paginas/admin/Medicoes';
import { Indicadores } from './paginas/admin/Indicadores';
import { PainelObra } from './paginas/PainelObra';
import { Seguranca } from './paginas/Seguranca';
import { VistoriaPagina } from './paginas/seguranca/VistoriaPagina';
import { FichaPagina } from './paginas/seguranca/FichaPagina';
import { DiaFicha } from './paginas/seguranca/DiaFicha';
import { TermosAlojamento } from './paginas/seguranca/TermosAlojamento';
import { FormularioPagina } from './paginas/seguranca/Formularios';
import { AlojamentosFornecedor } from './paginas/fornecedor/Alojamentos';
import { Carregando } from './componentes/Carregando';
import { Homologacao } from './paginas/fornecedor/Homologacao';
import { Homologacoes } from './paginas/suprimentos/Homologacoes';
import { Fornecedores } from './paginas/suprimentos/Fornecedores';
import { Configuracao } from './paginas/suprimentos/Configuracao';
import { VerComo } from './paginas/admin/VerComo';
import { PainelSuprimentos } from './paginas/suprimentos/PainelSuprimentos';
import { AvaliacaoFornecedores } from './paginas/avaliacao/AvaliacaoFornecedores';
import { AvaliacaoMensal } from './paginas/fornecedor/AvaliacaoMensal';

export function App() {
  const { recuperandoSenha, sessao } = useSessao();
  const navegar = useNavigate();
  const temSessao = !!sessao;

  // Quem chega pelo link de redefinição ou confirma o código do e-mail vai direto para a tela de nova senha.
  useEffect(() => {
    if (recuperandoSenha && temSessao) navegar('/nova-senha', { replace: true });
  }, [recuperandoSenha, temSessao, navegar]);

  return (
    <Routes>
      <Route path="/entrar" element={<SoForaDoLogin><Entrar /></SoForaDoLogin>} />
      <Route path="/esqueci-senha" element={<SoForaDoLogin><EsqueciSenha /></SoForaDoLogin>} />
      <Route path="/nova-senha" element={<NovaSenha />} />
      <Route path="/acesso" element={<AceitarConvite />} />
      <Route path="/" element={<ComLogin><Inicio /></ComLogin>} />
      <Route path="/painel-obra" element={<SoPerfil perfil={['admin', 'tst', 'engenharia', 'suprimentos']}><PainelObra /></SoPerfil>} />
      <Route path="/homologacao" element={<SoPerfil perfil={['suprimentos', 'fornecedor']}><HomologacaoPorPerfil /></SoPerfil>} />
      <Route path="/homologacao/funil" element={<Navigate to="/painel-suprimentos?aba=funil" replace />} />
      <Route path="/painel-suprimentos" element={<SoPerfil perfil={['suprimentos', 'admin']}><PainelSuprimentos /></SoPerfil>} />
      <Route path="/avaliacao" element={<SoPerfil perfil={['engenharia', 'tst', 'suprimentos', 'fornecedor']}><AvaliacaoPorPerfil /></SoPerfil>} />
      <Route path="/notificacoes" element={<ComLogin><Notificacoes /></ComLogin>} />
      <Route path="/fornecedores" element={<SoPerfil perfil={['suprimentos', 'admin']}><Fornecedores /></SoPerfil>} />
      <Route path="/configuracao" element={<SoPerfil perfil="suprimentos"><Configuracao /></SoPerfil>} />
      <Route path="/fornecedores-acessos" element={<Navigate to="/fornecedores?aba=acessos" replace />} />
      <Route path="/emails" element={<Navigate to="/configuracao?aba=emails" replace />} />
      <Route path="/seguranca" element={<SoPerfil perfil={['admin', 'tst', 'engenharia']}><Seguranca /></SoPerfil>} />
      <Route path="/seguranca/vistoria/:id" element={<SoPerfil perfil={['admin', 'tst']}><VistoriaPagina /></SoPerfil>} />
      <Route path="/seguranca/ficha/:id" element={<SoPerfil perfil={['admin', 'tst']}><FichaPagina /></SoPerfil>} />
      <Route path="/seguranca/formulario/:codigo" element={<SoAdmin><FormularioPagina /></SoAdmin>} />
      <Route path="/seguranca/alojamento/:id/termos" element={<SoPerfil perfil={['admin', 'tst']}><TermosAlojamento /></SoPerfil>} />
      <Route path="/alojamentos" element={<SoPerfil perfil="fornecedor"><AlojamentosFornecedor /></SoPerfil>} />
      <Route path="/seguranca/ficha/:id/dia/:dia" element={<SoPerfil perfil={['admin', 'tst']}><DiaFicha /></SoPerfil>} />
      <Route path="/analise" element={<SoAdmin><Analise /></SoAdmin>} />
      <Route path="/colaboradores" element={<SoPerfil perfil={['admin', 'tst']}><Colaboradores /></SoPerfil>} />
      <Route path="/liberacao" element={<Navigate to="/notificacoes?tipo=aviso_liberacao" replace />} />
      <Route path="/integracoes" element={<SoPerfil perfil={['admin', 'tst']}><Integracao /></SoPerfil>} />
      <Route path="/cobrancas" element={<Navigate to="/notificacoes?tipo=cobranca" replace />} />
      <Route path="/indicadores" element={<SoAdmin><Indicadores /></SoAdmin>} />
      <Route path="/acessos" element={<SoAdmin><Acessos /></SoAdmin>} />
      <Route path="/ver-como" element={<SoMaster><VerComo /></SoMaster>} />
      <Route path="/atendimento" element={<SoAdmin><Atendimento /></SoAdmin>} />
      <Route path="/pendencias" element={<SoPerfil perfil="fornecedor"><OQueFalta /></SoPerfil>} />
      <Route path="/meus-colaboradores" element={<SoPerfil perfil="fornecedor"><MeusColaboradores /></SoPerfil>} />
      <Route path="/documentos-empresa" element={<SoPerfil perfil="fornecedor"><DocumentosEmpresa /></SoPerfil>} />
      <Route path="/medicao" element={<SoPerfil perfil={['admin', 'fornecedor']}><MedicaoPorPerfil /></SoPerfil>} />
      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
  );
}

function ComLogin({ children }: { children: ReactNode }) {
  const { situacao } = useSessao();
  if (situacao === 'carregando') return <Carregando />;
  if (situacao === 'fora') return <Navigate to="/entrar" replace />;
  if (situacao === 'sem_cadastro' || situacao === 'inativo') return <AcessoBloqueado motivo={situacao} />;
  return <>{children}</>;
}

// As telas também são protegidas no banco; aqui só evitamos mostrar a tela a quem não é do perfil.
function SoPerfil({ perfil, children }: { perfil: Perfil | Perfil[]; children: ReactNode }) {
  const { usuario, homologacao } = useSessao();
  const aceitos = Array.isArray(perfil) ? perfil : [perfil];
  // Fornecedor ainda na homologação só vê a tela da homologação (na entrada do portal).
  const travado = usuario?.perfil === 'fornecedor' && homologacao === 'fechado';
  return (
    <ComLogin>
      {usuario && aceitos.includes(usuario.perfil) && !travado ? children : <Navigate to="/" replace />}
    </ComLogin>
  );
}

// Avaliação mensal: quem avalia (engenharia, TST, Suprimentos) e o fornecedor, que vê o resultado e responde o plano de ação.
function AvaliacaoPorPerfil() {
  const { usuario } = useSessao();
  return usuario?.perfil === 'fornecedor' ? <AvaliacaoMensal /> : <AvaliacaoFornecedores />;
}

function HomologacaoPorPerfil() {
  const { usuario } = useSessao();
  return usuario?.perfil === 'suprimentos' ? <Homologacoes /> : <Homologacao />;
}

// A mesma rota serve aos dois perfis: o fornecedor envia, o administrativo confere.
function MedicaoPorPerfil() {
  const { usuario } = useSessao();
  return usuario?.perfil === 'admin' ? <Medicoes /> : <MedicaoFornecedor />;
}

// "Ver como": só o administrativo master, fora de uma visualização ou demonstração.
function SoMaster({ children }: { children: ReactNode }) {
  const { master } = useSessao();
  return <SoPerfil perfil="admin">{master ? children : <Navigate to="/" replace />}</SoPerfil>;
}

function SoAdmin({ children }: { children: ReactNode }) {
  return <SoPerfil perfil="admin">{children}</SoPerfil>;
}

function SoForaDoLogin({ children }: { children: ReactNode }) {
  const { situacao, recuperandoSenha } = useSessao();
  if (situacao === 'carregando') return <Carregando />;
  if (situacao !== 'fora' && !recuperandoSenha) return <Navigate to="/" replace />;
  return <>{children}</>;
}
