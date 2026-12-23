'use strict';
const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'fp_jobnet';
const $ = id => document.getElementById(id);
const T = {
  en: { profile:'Profile', playerId:'Player ID', number:'Phone number', balance:'MobilPay balance', total:'Earned through JobNet',
        payments:'Latest payments', noPayments:'No payments yet', unknown:'Not available', job:'Job', pay:'Pay', every:'{a} kr every {m} min', unpaid:'No salary', next:'Next payment in about {m} min', benefit:'Dagpenge (players without a job)',
        benefitOn:'Pay dagpenge', amount:'Amount (kr)', minutes:'Every (minutes online)', salary:'Salary in kr (0 = no salary)', saved:'Saved', jobs:'Jobs', mine:'My job', admin:'Admin', free:'Available jobs', none:'No jobs yet', noJob:'You have no job. Pick one under Jobs.',
        take:'Take this job', yours:'Your job', leave:'Leave job', full:'Full', closed:'Closed', locked:'Not available to you',
        unlocks:'Unlocks', nothing:'No extra features', taken:'{n} active', slots:'{n}/{m} taken', reset:'Your job is cleared when the server restarts.',
        newJob:'New job', edit:'Edit', name:'Job name', about:'Description', colour:'Colour', max:'Max players (0 = no limit)',
        open:'Players can pick this job', roles:'Only these Discord role IDs (one per line)', aces:'Only these ACE permissions (one per line)',
        everyone:'Leave both empty to let everyone pick it.', save:'Save', cancel:'Cancel', del:'Delete job', sure:'Tap again to delete',
        players:'Players with a job', nobody:'Nobody has a job right now', remove:'Remove', id:'Script id: {id}',
        gone:'That is no longer there', notAllowed:'You are not allowed to do that', cooldown:'Wait {n} s before changing job',
        slow:'Slow down a little', needName:'Give the job a name', tooMany:'The job list is full', noAnswer:'The server did not answer' },
  da: { profile:'Profil', playerId:'Spiller-ID', number:'Telefonnummer', balance:'MobilPay saldo', total:'Tjent via JobNet',
        payments:'Seneste udbetalinger', noPayments:'Ingen udbetalinger endnu', unknown:'Ikke tilgængelig', job:'Job', pay:'Løn', every:'{a} kr hver {m}. min', unpaid:'Ingen løn', next:'Næste udbetaling om ca. {m} min', benefit:'Dagpenge (spillere uden job)',
        benefitOn:'Udbetal dagpenge', amount:'Beløb (kr)', minutes:'Hver (minutter online)', salary:'Løn i kr (0 = ingen løn)', saved:'Gemt', jobs:'Job', mine:'Mit job', admin:'Admin', free:'Ledige job', none:'Ingen job endnu', noJob:'Du har intet job. Vælg et under Job.',
        take:'Vælg dette job', yours:'Dit job', leave:'Forlad job', full:'Fyldt', closed:'Lukket', locked:'Ikke tilgængeligt for dig',
        unlocks:'Låser op for', nothing:'Ingen ekstra funktioner', taken:'{n} aktive', slots:'{n}/{m} optaget', reset:'Dit job nulstilles, når serveren genstarter.',
        newJob:'Nyt job', edit:'Rediger', name:'Jobnavn', about:'Beskrivelse', colour:'Farve', max:'Maks. spillere (0 = ingen grænse)',
        open:'Spillere kan vælge dette job', roles:'Kun disse Discord-rolle-ID’er (én pr. linje)', aces:'Kun disse ACE-tilladelser (én pr. linje)',
        everyone:'Lad begge være tomme, så alle kan vælge det.', save:'Gem ændringer', cancel:'Annuller', del:'Slet job', sure:'Tryk igen for at slette',
        players:'Spillere med job', nobody:'Ingen har et job lige nu', remove:'Fjern', id:'Script-id: {id}',
        gone:'Det findes ikke længere', notAllowed:'Det har du ikke adgang til', cooldown:'Vent {n} sek. før du skifter job',
        slow:'Lidt langsommere', needName:'Giv jobbet et navn', tooMany:'Joblisten er fuld', noAnswer:'Serveren svarede ikke' },
};
const COLOURS = ['#2f6f4f', '#2563a8', '#b7791f', '#b23a3a', '#6b46a8', '#4a5560'];
let lang = 'en', tab = 'jobs', data = null, edit = null, rules = null, busy = false, toastTimer;

const t = (k, v = {}) => (T[lang][k] || T.en[k] || k).replace(/\{(\w+)\}/g, (_, n) => v[n]);
const list = v => Array.isArray(v) ? v : Object.values(v || {});   // empty Lua tables arrive as {}

// all player and admin text goes in through textContent, never as HTML
function el(tag, cls, text) {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  if (text !== undefined) n.textContent = text;
  return n;
}
function btn(label, cls, fn, off) {
  const b = el('button', 'btn ' + (cls || ''), label);
  b.disabled = !!off;
  b.onclick = fn;
  return b;
}
function toast(text) {
  $('toast').textContent = text;
  $('toast').hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { $('toast').hidden = true; }, 2500);
}
function post(name, body) {
  return fetch(`https://${RES}/${name}`, { method:'POST', body:JSON.stringify(body || {}) }).then(r => r.json());
}
async function req(action, payload) {
  if (busy) return false;
  busy = true;
  let res;
  try { res = await post('req', { action, data:payload }); } catch (e) { res = { err:'noAnswer' }; }
  busy = false;
  if (res.view) data = res.view;
  if (res.err) toast(t(res.err, { n:res.extra }));
  return !res.err;
}

function jobCard(job) {
  const mine = data.mine === job.id;
  const card = el('div', 'card');
  card.style.borderLeftColor = job.colour;
  const h = el('h3', '', job.name);
  h.append(el('span', 'meta', job.slots > 0 ? t('slots', { n:job.taken, m:job.slots }) : t('taken', { n:job.taken })));
  card.append(h, el('p', '', job.about));
  const tags = el('div');
  const labels = list(job.labels);
  tags.append(...(labels.length ? labels : [t('nothing')]).map(l => el('span', 'tag', l)));
  card.append(el('label', '', t('unlocks')), tags);
  card.append(el('label', '', t('pay')), el('span', 'tag', job.pay > 0 ? t('every', { a:job.pay, m:job.payMinutes }) : t('unpaid')));
  if (mine) {
    card.append(btn(t('leave'), 'plain', async () => { await req('leave'); render(); }));
  } else {
    const why = !job.open ? 'closed' : !job.allowed ? 'locked' : job.slots > 0 && job.taken >= job.slots ? 'full' : null;
    // admins may take closed jobs
    const off = why && !(why === 'closed' && data.admin && job.allowed);
    card.append(btn(off ? t(why) : t('take'), '', async () => {
      if (await req('take', { id:job.id })) tab = 'mine';
      render();
    }, off));
  }
  return card;
}

function lines(value) { return value.split(/[\s,]+/).filter(Boolean); }

function editor() {
  const form = el('div', 'card');
  const field = (label, node) => { form.append(el('label', '', label), node); return node; };
  const input = (type, value, max) => {
    const n = el(type === 'area' ? 'textarea' : 'input');
    if (type === 'area') n.rows = 3; else n.type = type;
    n.value = value;
    if (max) n.maxLength = max;
    n.oninput = () => n.onsave(n.value);
    return n;
  };
  const bind = (n, fn) => { n.onsave = fn; return n; };
  const check = (label, on, fn) => {
    const l = el('label', 'check');
    const box = el('input');
    box.type = 'checkbox';
    box.checked = on;
    box.onchange = () => fn(box.checked);
    l.append(box, el('span', '', label));
    return l;
  };

  field(t('name'), bind(input('text', edit.name, 30), v => edit.name = v));
  field(t('about'), bind(input('area', edit.about, 160), v => edit.about = v));
  const sw = el('div', 'swatches');
  COLOURS.forEach(c => {
    const b = el('button', edit.colour === c ? 'on' : '');
    b.style.background = c;
    b.onclick = () => { edit.colour = c; [...sw.children].forEach(x => x.classList.toggle('on', x === b)); };
    sw.append(b);
  });
  field(t('colour'), sw);
  form.append(el('label', '', t('unlocks')));
  list(data.unlocks).forEach(u => form.append(check(u.label, edit.unlocks.includes(u.id), on => {
    edit.unlocks = edit.unlocks.filter(x => x !== u.id);
    if (on) edit.unlocks.push(u.id);
  })));
  field(t('max'), bind(input('number', edit.slots), v => edit.slots = Number(v) || 0));
  field(t('salary'), bind(input('number', edit.pay), v => edit.pay = Number(v) || 0));
  field(t('minutes'), bind(input('number', edit.payMinutes), v => edit.payMinutes = Number(v) || 30));
  form.append(check(t('open'), edit.open, on => edit.open = on));
  field(t('roles'), bind(input('area', edit.roles.join('\n')), v => edit.roles = lines(v)));
  field(t('aces'), bind(input('area', edit.aces.join('\n')), v => edit.aces = lines(v)));
  form.append(el('p', '', t('everyone')));
  if (edit.id) form.append(el('p', '', t('id', { id:edit.id })));
  form.append(btn(t('save'), '', async () => { if (await req('save', edit)) edit = null; render(); }),
              btn(t('cancel'), 'plain', () => { edit = null; render(); }));
  if (edit.id) {
    let armed = false;
    const del = btn(t('del'), 'danger', async () => {
      if (!armed) { armed = true; del.textContent = t('sure'); return; }
      if (await req('delete', { id:edit.id })) edit = null;
      render();
    });
    form.append(del);
  }
  return form;
}

function profilePage(page) {
  const me = data.me;
  if (!me) return;
  const kr = n => n === undefined || n === null ? t('unknown') : `${n.toLocaleString('da-DK')} kr`;
  const job = list(data.jobs).find(j => j.id === data.mine);
  const card = el('div', 'card');
  card.append(el('h3', '', me.name));
  const rows = [[t('playerId'), me.id], [t('number'), me.number || t('unknown')], [t('job'), job ? job.name : '-'],
                [t('balance'), kr(me.balance)], [t('total'), kr(me.total)]];
  rows.forEach(([label, value]) => {
    const r = el('div', 'row line');
    r.append(el('span', 'meta', label), el('b', '', String(value)));
    card.append(r);
  });
  page.append(card, el('h2', '', t('payments')));
  const paid = list(me.payments);
  if (!paid.length) page.append(el('div', 'card', t('noPayments')));
  paid.forEach(p => {
    const r = el('div', 'card row');
    const left = el('span', '', p.note);
    left.append(el('br'), el('span', 'meta', new Date(p.time * 1000).toLocaleString('da-DK', { day:'2-digit', month:'2-digit', hour:'2-digit', minute:'2-digit' })));
    r.append(left, el('b', '', `+${kr(p.amount)}`));
    page.append(r);
  });
}

function benefitCard() {
  if (!rules) rules = { ...data.dagpenge };
  const card = el('div', 'card');
  const box = el('input');
  box.type = 'checkbox';
  box.checked = rules.on;
  box.onchange = () => { rules.on = box.checked; };
  const on = el('label', 'check');
  on.append(box, el('span', '', t('benefitOn')));
  card.append(on);
  for (const key of ['amount', 'minutes']) {
    const n = el('input');
    n.type = 'number';
    n.value = rules[key];
    n.oninput = () => { rules[key] = Number(n.value); };
    card.append(el('label', '', t(key)), n);
  }
  card.append(btn(t('save'), '', async () => {
    if (await req('savePay', rules)) { rules = null; toast(t('saved')); }
    render();
  }));
  return card;
}

function adminPage(page) {
  if (edit) return page.append(editor());
  page.append(btn(t('newJob'), '', () => {
    edit = { name:'', about:'', colour:COLOURS[0], slots:0, open:true, pay:0, payMinutes:30, unlocks:[], roles:[], aces:[] };
    render();
  }), el('h2', '', t('jobs')));
  list(data.jobs).forEach(job => {
    const card = el('div', 'card row');
    card.style.borderLeftColor = job.colour;
    card.append(el('span', '', job.name + (job.open ? '' : ` (${t('closed')})`)), btn(t('edit'), 'plain', () => {
      edit = { id:job.id, name:job.name, about:job.about, colour:job.colour, slots:job.slots, open:job.open, pay:job.pay, payMinutes:job.payMinutes,
               unlocks:[...list(job.unlocks)], roles:[...list(job.roles)], aces:[...list(job.aces)] };
      render();
    }));
    page.append(card);
  });
  page.append(el('h2', '', t('benefit')), benefitCard());
  page.append(el('h2', '', t('players')));
  const players = list(data.players);
  if (!players.length) page.append(el('div', 'card', t('nobody')));
  players.forEach(p => {
    const job = list(data.jobs).find(j => j.id === p.job);
    const card = el('div', 'card row');
    card.append(el('span', '', `[${p.src}] ${p.name}: ${job ? job.name : p.job}`),
                btn(t('remove'), 'danger', async () => { await req('kick', { src:p.src }); render(); }));
    page.append(card);
  });
}

function render() {
  if (!data) return;
  if (!data.admin && tab === 'admin') { tab = 'jobs'; edit = null; }
  $('lang').textContent = lang === 'da' ? 'EN' : 'DA';
  $('tabs').replaceChildren(...['jobs', 'mine', 'profile', ...(data.admin ? ['admin'] : [])].map(name => {
    const b = el('button', tab === name ? 'on' : '', t(name));
    b.onclick = async () => {
      tab = name; edit = null; rules = null; render(); $('page').scrollTop = 0;
      if ((name === 'mine' || name === 'profile') && !busy) { await req('list'); render(); }
    };
    return b;
  }));
  const page = $('page');
  const top = page.scrollTop;
  page.replaceChildren();
  const jobs = list(data.jobs);
  if (tab === 'jobs') {
    page.append(el('h2', '', t('free')));
    if (!jobs.length) page.append(el('div', 'card', t('none')));
    jobs.forEach(j => page.append(jobCard(j)));
  } else if (tab === 'mine') {
    page.append(el('h2', '', t('yours')));
    const job = jobs.find(j => j.id === data.mine);
    page.append(job ? jobCard(job) : el('div', 'card', t('noJob')));
    const d = data.dagpenge;
    if (!job && d.on && d.amount > 0) page.append(el('div', 'card', `Dagpenge: ${t('every', { a:d.amount, m:d.minutes })}`));
    if (data.nextPay !== undefined) page.append(el('div', 'card', t('next', { m:Math.max(1, Math.ceil(data.nextPay / 60)) })));
    page.append(el('p', 'meta', t('reset')));
  } else if (tab === 'profile') {
    profilePage(page);
  } else {
    adminPage(page);
  }
  page.scrollTop = top;
}

function place(layout) {
  const s = $('screen');
  s.classList.toggle('dark', layout.theme !== 'light');
  const h = layout.h || 0.7;
  const scale = h * window.innerHeight / 840;
  const right = layout.h ? layout.right : 0.02;
  const bottom = layout.h ? layout.bottom : 0.02;
  s.style.right = `${right * window.innerWidth + 10 * scale}px`;
  s.style.bottom = `${bottom * window.innerHeight + 10 * scale}px`;
  s.style.transform = `scale(${scale})`;
}

// the game hides the screen once the phone is back on its home page
function close() { post('close').catch(() => { $('screen').hidden = true; }); }

window.addEventListener('message', async e => {
  const m = e.data || {};
  if (m.type === 'open') {
    lang = T[m.locale] ? m.locale : 'en';
    tab = 'jobs'; edit = null; rules = null; data = null; busy = false;
    $('page').replaceChildren(); $('tabs').replaceChildren();
    place(m.layout || {});
    $('screen').hidden = false;
    await req('list');
    render();
  } else if (m.type === 'toast') {
    toast(String(m.text));
  } else if (m.type === 'close') {
    $('screen').hidden = true;
  } else if (m.type === 'refresh' && !$('screen').hidden && !edit && !busy) {
    setTimeout(async () => { if (!busy && !edit) { await req('list'); render(); } }, 300);
  }
});
$('x').onclick = close;
$('lang').onclick = () => { lang = lang === 'da' ? 'en' : 'da'; post('locale', { locale:lang }).catch(() => {}); render(); };
document.addEventListener('keydown', e => {
  if ($('screen').hidden) return;
  const typing = /^(INPUT|TEXTAREA)$/.test(e.target.tagName) && e.target.type !== 'checkbox';
  if (e.key === 'Escape' || (e.key === 'Backspace' && !typing)) close();
});
