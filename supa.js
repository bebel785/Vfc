/* VFC : branchement Supabase, utilisé quand l'appli tourne hors de Claude (ex. GitHub Pages).
   Fournit les mêmes fonctions que la base de Claude : db.collection(), db.doc(), onSnapshot()…
   La configuration (adresse et clé publique du projet) est dans config.js. */
(() => {
  const cfg = window.VFC_SUPABASE || {};
  if (!cfg.url || !cfg.key || /XXX/.test(cfg.url + cfg.key)) return;

  const loadLib = () => window.supabase ? Promise.resolve() : new Promise((ok, ko) => {
    const s = document.createElement('script');
    s.src = 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2';
    s.onload = ok; s.onerror = ko; document.head.appendChild(s);
  });

  const parent = p => p.split('/').slice(0, -1).join('/');
  const last = p => p.split('/').pop();
  const newId = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  const err = e => { const x = new Error(e?.message || 'erreur'); x.code = e?.code === '42501' ? 'invalid_argument' : (e?.code || 'unknown'); return x; };

  const askCode = sb => new Promise(done => {
    const d = document.createElement('dialog');
    d.innerHTML = `<form method="dialog">
      <h2 style="font-size:30px">Code du club</h2>
      <p class="mute">C'est le même code pour tous les membres du club : demandez-le à votre éducateur ou au bureau du VFC. Il n'est demandé qu'une fois par appareil. Ensuite, vous choisirez votre nom de joueur.</p>
      <label for="vfc-code">Code</label>
      <input id="vfc-code" name="code" autocomplete="off" autocapitalize="characters" spellcheck="false" required>
      <p id="vfc-code-msg" role="alert" style="color:#d6453d;min-height:1.5em;margin:8px 0 0"></p>
      <div style="display:flex;justify-content:flex-end;margin-top:12px"><button type="submit">Valider</button></div>
    </form>`;
    document.body.appendChild(d);
    const f = d.querySelector('form'), inp = d.querySelector('input'), msg = d.querySelector('#vfc-code-msg'), btn = d.querySelector('button');
    d.addEventListener('cancel', e => e.preventDefault());
    f.addEventListener('submit', async e => {
      e.preventDefault();
      btn.disabled = true; msg.textContent = '';
      const { data, error } = await sb.rpc('join_club', { code: inp.value });
      btn.disabled = false;
      if (error) { msg.textContent = /too_many/.test(error.message) ? 'Trop d\u2019essais. Réessayez dans une heure.' : 'Vérification impossible. Réessayez.'; return; }
      if (!data) { msg.textContent = 'Code incorrect.'; inp.select(); return; }
      d.close(); d.remove(); done();
    });
    d.showModal(); inp.focus();
  });

  let ready = null;
  window.vfcSupabase = () => ready || (ready = (async () => {
    await loadLib();
    const sb = window.supabase.createClient(cfg.url, cfg.key, { auth: { persistSession: true, autoRefreshToken: true } });
    let { data: { session } } = await sb.auth.getSession();
    if (!session) {
      const r = await sb.auth.signInAnonymously();
      if (r.error) throw r.error;
      session = r.data.session;
    }
    const uid = session.user.id;

    /* Code du club : demandé une seule fois par appareil. */
    const member = await sb.rpc('is_member');
    if (member.error) throw member.error;
    if (!member.data) await askCode(sb);

    /* Un seul canal temps réel ; chaque écouteur recharge ce qui le concerne. */
    const listeners = new Set();
    sb.channel('vfc-docs')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'docs' }, ev => {
        const path = ev.new?.path || ev.old?.path; if (!path) return;
        listeners.forEach(l => l.match(path) && l.refresh());
      })
      .subscribe();
    const listen = (match, load) => {
      let t = null;
      const l = { match, refresh: () => { clearTimeout(t); t = setTimeout(load, 150); } };
      listeners.add(l); load();
      return () => { listeners.delete(l); clearTimeout(t); };
    };

    const meta = { fromCache: false, hasPendingWrites: false };
    const docSnap = (path, row) => ({ id: last(path), exists: !!row, data: () => row ? row.data : undefined, metadata: meta });

    const doc = path => ({
      id: last(path), path,
      async get() { const { data, error } = await sb.from('docs').select('data').eq('path', path).maybeSingle(); if (error) throw err(error); return docSnap(path, data); },
      async set(d) { const { error } = await sb.from('docs').upsert({ path, coll: parent(path), id: last(path), data: d, updated_at: new Date().toISOString() }); if (error) throw err(error); },
      async update(d) {
        /* Réponse à une convocation : passe par set_rsvp, permis à tous les membres. */
        const keys = Object.keys(d || {});
        if (/\/events\/[^/]+$/.test(path) && keys.length === 1 && keys[0] === 'r' && d.r && typeof d.r === 'object') {
          for (const [pid, v] of Object.entries(d.r)) {
            const { error } = await sb.rpc('set_rsvp', { p: path, pid, v: v || '' });
            if (error) throw err(error);
          }
          return;
        }
        const { error } = await sb.rpc('doc_update', { p: path, patch: d }); if (error) throw err(error);
      },
      async delete() { const { error } = await sb.from('docs').delete().eq('path', path); if (error) throw err(error); },
      onSnapshot(cb, onErr) {
        return listen(p => p === path, async () => {
          const { data, error } = await sb.from('docs').select('data').eq('path', path).maybeSingle();
          if (error) { onErr && onErr(err(error)); return; }
          cb(docSnap(path, data));
        });
      }
    });

    const makeColl = (path, order, lim) => {
      const load = async () => {
        const { data, error } = await sb.from('docs').select('id,data').eq('coll', path);
        if (error) throw err(error);
        let rows = data || [];
        if (order) {
          const [f, dir] = order, s = dir === 'desc' ? -1 : 1;
          rows.sort((a, b) => { const x = a.data?.[f], y = b.data?.[f]; return (x > y ? 1 : x < y ? -1 : 0) * s; });
        }
        if (lim) rows = rows.slice(0, lim);
        return { docs: rows.map(r => ({ id: r.id, exists: true, data: () => r.data })), size: rows.length, empty: !rows.length, metadata: meta };
      };
      return {
        path,
        doc: id => doc(path + '/' + id),
        async add(d) { const id = newId(); await doc(path + '/' + id).set(d); return doc(path + '/' + id); },
        orderBy: (f, dir = 'asc') => makeColl(path, [f, dir], lim),
        limit: n => makeColl(path, order, n),
        get: load,
        onSnapshot(cb, onErr) {
          return listen(p => parent(p) === path, async () => {
            try { cb(await load()); } catch (e) { onErr && onErr(e); }
          });
        }
      };
    };

    const db = { doc, collection: p => makeColl(p, null, null) };
    const isAdmin = async () => { const r = await sb.rpc('is_admin'); return !r.error && r.data === true; };
    const user = {
      id: async () => uid,
      can: async k => k === 'admin' ? isAdmin() : true,
      /* Espace dirigeant */
      becomeAdmin: async (code, label) => { const r = await sb.rpc('become_admin', { code, label }); if (r.error) throw err(r.error); return r.data === true; },
      listAdmins: async () => { const r = await sb.rpc('list_admins'); if (r.error) throw err(r.error); return r.data || []; },
      removeAdmin: async target => { const r = await sb.rpc('remove_admin', { target }); if (r.error) throw err(r.error); }
    };
    return { db, user };
  })());
})();
