// Edge Function shared-character: a ficha compartilhada por link, para quem não
// tem login (2026-12-04). Recebe { token }, pede a shared_character(token) os
// campos permitidos e assina o retrato (1 h). A service_role é injetada pelo
// Supabase no ambiente da função; nunca está no repo nem no navegador.
//
// verify_jwt está desligado em supabase/config.toml: o visitante não tem JWT. A
// autorização é o próprio código do link (122 bits aleatórios).

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

const json = (body: unknown, status: number) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex, nofollow' },
  })

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors })
  if (req.method !== 'POST') return json({ error: 'use POST' }, 405)

  const base = Deno.env.get('SUPABASE_URL')
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!base || !key) return json({ error: 'função sem configuração' }, 500)
  const service = { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' }

  const body = await req.json().catch(() => null)
  const token = body?.token
  if (typeof token !== 'string' || !/^[0-9a-f]{32}$/.test(token)) return json({ error: 'not_found' }, 404)

  const res = await fetch(`${base}/rest/v1/rpc/shared_character`, { method: 'POST', headers: service, body: JSON.stringify({ p_token: token }) })
  if (!res.ok) {
    console.error('shared_character falhou', res.status, await res.text())
    return json({ error: 'não foi possível ler a ficha' }, 502)
  }
  const shared = await res.json()
  if (!shared) return json({ error: 'not_found' }, 404)

  // O caminho assinado volta relativo ao Storage; o navegador põe o endereço público na frente.
  const { portraitPath, ...rest } = shared
  let portrait: string | null = null
  if (portraitPath) {
    const signed = await fetch(`${base}/storage/v1/object/sign/attachments/${portraitPath}`, {
      method: 'POST',
      headers: service,
      body: JSON.stringify({ expiresIn: 3600 }),
    })
    if (signed.ok) portrait = (await signed.json()).signedURL ?? null
    else console.error('retrato não assinado', signed.status)
  }
  return json({ ...rest, portrait }, 200)
})
