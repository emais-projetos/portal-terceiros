// Desativada: o convite de acesso não leva mais link de entrada. A pessoa entra pelo endereço do portal, em
// "Primeiro acesso ou esqueci a senha", com o código que chega só no e-mail dela (função enviar-codigo).
// Fica publicada só para responder aos links antigos sem abrir nada.

const cabecalhos = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

Deno.serve((req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cabecalhos });
  return new Response(
    JSON.stringify({ erro: 'Este link não é mais usado. Entre pelo portal em Primeiro acesso ou esqueci a senha.' }),
    { status: 410, headers: { ...cabecalhos, 'Content-Type': 'application/json' } },
  );
});
