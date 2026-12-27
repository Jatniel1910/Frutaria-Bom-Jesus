// Liga o app ao banco de dados (Supabase): login, leitura, gravação e avisos ao vivo.
(() => {
  const cfg = window.CONFIG || {}, pronto = !!(cfg.url && cfg.chave);
  const sb = window.SUPA_TESTE || (pronto ? window.supabase.createClient(cfg.url, cfg.chave) : null);
  let eu = null, pessoas = {}, entrou, jaEntrou = new Promise(r => entrou = r);
  const erro = e => { const m = String(e?.message || e), rede = /fetch|network|load failed|timeout/i.test(m) || e?.status >= 500; return Object.assign(new Error(m), { code: rede ? 'unavailable' : 'invalid_argument' }) };
  const rpc = async (f, a) => { let r; try { r = await sb.rpc(f, a) } catch (e) { throw erro(e) } if (r.error) throw erro(r.error); return r.data };
  const col = c => c === 'visitas' ? 'usuarios' : c;
  const ler = async c => (await rpc('ler', { c: col(c) })) || [];
  const foto = l => ({ metadata: { fromCache: false }, size: l.length, empty: !l.length, docs: l.map(x => ({ id: x.id, exists: true, data: () => x.dados })) });

  const ouvintes = new Map();
  function busca(c) {
    const o = ouvintes.get(c); if (!o) return;
    if (o.indo) { o.denovo = true; return } o.indo = true;
    ler(c).then(l => { const s = JSON.stringify(l); if (s !== o.ult) { o.ult = s; o.dados = l; for (const f of o.fs) f(foto(l)) } }).catch(() => {}).finally(() => { o.indo = false; if (o.denovo) { o.denovo = false; busca(c) } });
  }
  const tudo = () => { for (const c of ouvintes.keys()) busca(c) };
  function ouve(c, f) {
    let o = ouvintes.get(c); if (!o) ouvintes.set(c, o = { fs: new Set(), ult: null }); o.fs.add(f);
    if (o.dados) setTimeout(() => o.fs.has(f) && f(foto(o.dados)), 0); busca(c);
    return () => { o.fs.delete(f); if (!o.fs.size) ouvintes.delete(c) };
  }
  const parte = p => { const i = p.lastIndexOf('/'); return [p.slice(0, i), p.slice(i + 1)] };
  const doc = p => {
    const [c, i] = parte(p), g = async (modo, d) => { await rpc('gravar', { c: col(c), i, modo, d: d ?? null }); busca(c) };
    return { id: i, path: p, set: d => g('set', d), update: d => g('update', d), delete: () => g('delete'),
      get: async () => { const x = (await ler(c)).find(y => y.id === i); return { id: i, exists: !!x, data: () => x?.dados, metadata: { fromCache: false } } } };
  };
  const db = { doc, collection: c => ({ get: async () => foto(await ler(c)), onSnapshot: f => ouve(col(c), f), doc: i => doc(c + '/' + i) }) };
  const nivel = p => p?.dono ? 'dono' : p?.admin ? 'admin' : '';
  const user = {
    id: async () => eu, isOwner: async () => !!nivel(pessoas[eu]), dono: () => !!pessoas[eu]?.dono, nivel: i => nivel(pessoas[i]),
    profiles: async ids => Object.fromEntries([].concat(ids).map(i => [i, { id: i, name: pessoas[i]?.nome || '' }])),
    fazAdmin: async (i, sim) => { await rpc('definir_admin', { alvo: i, sim }); await carrega() },
    recarrega: async () => { await carrega(); busca('usuarios'); busca('acessos') },
    novaSenha: (i, senha) => rpc('nova_senha', { alvo: i, senha })
  };
  async function carrega() { pessoas = Object.fromEntries((await ler('usuarios')).map(x => [x.id, x.dados])) }

  window.claude = { use: async n => { await jaEntrou; return n === 'db' ? db : n === 'user' ? user : null } };

  // versão nova: ao abrir, atualiza sozinho; com o app em uso, só avisa, para não perder o que foi digitado
  const ir = v => location.replace(location.pathname + '?v=' + v);
  async function versao(abrindo) {
    let v; try { v = (await (await fetch('versao.json?t=' + Date.now(), { cache: 'no-store' })).json()).versao } catch (e) { return }
    if (!v || !window.VERSAO || v <= window.VERSAO) return;
    let foi = ''; try { foi = sessionStorage.versao || ''; sessionStorage.versao = v } catch (e) { foi = v }
    if (abrindo && foi !== v) return ir(v);
    const b = document.getElementById('nova'); if (b) { b.hidden = false; document.getElementById('novab').onclick = () => ir(v) }
  }
  addEventListener('DOMContentLoaded', () => { versao(true); setInterval(() => { if (!document.hidden) versao() }, 300000); document.addEventListener('visibilitychange', () => { if (!document.hidden) versao() }) });

  // tela de entrada
  addEventListener('DOMContentLoaded', async () => {
    const $ = i => document.getElementById(i), tela = $('login');
    const fala = t => { $('lerro').textContent = t || '' };
    if (!sb) { $('lform').hidden = true; $('lcfg').hidden = false; return }
    let novo = false;
    const modo = () => { $('lnome').hidden = !novo; $('lt').textContent = novo ? 'Criar conta' : 'Entrar'; $('lb').textContent = novo ? 'Criar conta' : 'Entrar'; $('ltroca').textContent = novo ? 'Já tenho conta' : 'Criar minha conta'; $('ls').autocomplete = novo ? 'new-password' : 'current-password'; fala() };
    $('ltroca').onclick = () => { novo = !novo; modo() };
    const abrir = async id => {
      eu = id; let falhou = false;
      try { await carrega() } catch (e) { falhou = true }
      if (falhou || !pessoas[eu]) { eu = null; fala('Não foi possível abrir seus dados. Confira a internet e tente de novo.'); return }
      tela.hidden = true; $('sair').hidden = false; entrou();
      const antes = nivel(pessoas[eu]);
      ouve('usuarios', q => { pessoas = Object.fromEntries(q.docs.map(x => [x.id, x.data()])); if (nivel(pessoas[eu]) !== antes) location.reload() });
      try { sb.channel('pulso').on('postgres_changes', { event: '*', schema: 'public', table: 'pulso' }, p => { const c = p.new?.colecao; if (c) busca(c); else tudo() }).subscribe() } catch (e) {}
      setInterval(() => { if (!document.hidden) tudo() }, 25000);
      document.addEventListener('visibilitychange', () => { if (!document.hidden) tudo() }); addEventListener('online', tudo);
    };
    $('lform').onsubmit = async e => {
      e.preventDefault(); const email = $('le').value.trim(), password = $('ls').value, nome = $('ln').value.trim();
      if (novo && !nome) return fala('Informe seu nome.'); if (!email || !password) return fala('Informe o e-mail e a senha.'); if (novo && password.length < 8) return fala('Use uma senha com 8 letras ou números, no mínimo.');
      $('lb').disabled = true; fala();
      try {
        const r = novo ? await sb.auth.signUp({ email, password, options: { data: { nome } } }) : await sb.auth.signInWithPassword({ email, password });
        if (r.error) { const m = r.error.message || ''; fala(/invalid login/i.test(m) ? 'E-mail ou senha errados.' : /already/i.test(m) ? 'Este e-mail já tem conta. Toque em Já tenho conta.' : /confirm/i.test(m) ? 'Confirme o e-mail antes de entrar.' : /rate|many/i.test(m) ? 'Muitas tentativas. Espere alguns minutos.' : /password/i.test(m) ? 'Escolha uma senha mais forte.' : /email/i.test(m) ? 'Confira o e-mail.' : 'Não foi possível entrar. Confira a internet e tente de novo.') }
        else if (!r.data?.session) fala('Conta criada. Confirme pelo e-mail que você recebeu e depois entre.');
        else { $('ls').value = ''; await abrir(r.data.session.user.id) }
      } catch (x) { fala('Não foi possível entrar. Confira a internet e tente de novo.') }
      $('lb').disabled = false;
    };
    $('sair').onclick = async () => { try { await sb.auth.signOut() } catch (e) {} try { for (const k of ['carts', 'emp', 'rk', 'vdig']) localStorage.removeItem(k) } catch (e) {} location.reload() };
    modo();
    try { const { data } = await sb.auth.getSession(); if (data?.session) await abrir(data.session.user.id) } catch (e) {}
  });
})();
