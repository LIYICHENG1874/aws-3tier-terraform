'use strict';
const $ = id => document.getElementById(id);
const modal = document.querySelector('dialog');
const labels = {ALL: 'すべて', OPEN: '未対応', WORKING: '対応中', DONE: '完了'};
const categories = {EBS:'ストレージ', NETWORK:'ネットワーク', IAM:'権限管理', EC2:'サーバー', OTHER:'その他'};
const size = 8;
const stamp = new Intl.DateTimeFormat('ja-JP', {
  timeZone: 'Asia/Tokyo', month: '2-digit', day: '2-digit', hour:'2-digit', minute:'2-digit', hour12:false
});
const format = date => stamp.format(new Date(date));
const code = id => 'REQ-' + String(id).padStart(4, '0');
let session, records = [], filter = 'ALL', page = 0, revision = 0;
function tag(name, value, cls) {
  const el = document.createElement(name);
  if (value != null) el.textContent = value;
  if (cls) el.className = cls;
  return el;
}
function notice(id, value = '') {
  $(id).textContent = value;
  $(id).hidden = !value;
}
function logout() {
  revision++;
  modal.close();
  session = null;
  records = [];
  $('query').value = '';
  filter = 'ALL';
  page = 0;
  $('ticket').reset();
  $('login').reset();
  $('rows').replaceChildren();
  $('detail').replaceChildren();
  $('dashboard').hidden = $('identity').hidden = true;
  $('welcome').hidden = false;
  notice('message');
}
async function api(path, method = 'GET', payload) {
  const headers = {};
  if (session) headers.Authorization = 'Bearer ' + session.token;
  if (payload) headers['Content-Type'] = 'application/json';
  const generation = revision;
  const response = await fetch('/api/' + path, {
    method, headers, body: JSON.stringify(payload), cache:'no-store', signal:AbortSignal.timeout(15000)
  });
  if (generation !== revision) throw new Error('再度ログインしてください。');
  if (response.status === 401 && session) {
    logout();
    throw new Error('セッションが切れました。再度ログインしてください。');
  }
  if (!response.ok) {
    const reasons = {400:'入力内容をご確認ください。',401:'ユーザー名またはパスワードが違います。',
      403:'操作権限がありません。',404:'依頼が見つかりません。',409:'状態が変わりました。一覧を更新してください。'};
    throw new Error(reasons[response.status] || '処理に失敗しました。時間をおいて再度お試しください。');
  }
  return response.json();
}
async function run(button, fn) {
  if (button.disabled) return;
  button.disabled = true;
  notice('message');
  notice('error');
  try { await fn(); }
  catch (err) {
    notice(modal.open ? 'error' : 'message', err instanceof TypeError || err.name === 'TimeoutError'
      ? '通信できません。再送する前に一覧を更新して結果をご確認ください。' : err.message);
  } finally { button.disabled = false; }
}
const badge = status => tag('span', labels[status], 'badge ' + status);
const cell = (content, cls) => {
  const td = tag('td', null, cls);
  td.append(content);
  return td;
};
function render() {
  const q = $('query').value.toLowerCase().trim();
  const matching = records.filter(t => (code(t.id) + ' ' + t.title).toLowerCase().includes(q));
  for (const btn of $('filters').children) {
    const state = btn.dataset.filter;
    btn.setAttribute('aria-pressed', String(filter === state));
    btn.lastChild.textContent = matching.filter(t => state === 'ALL' || t.status === state).length;
  }
  const visible = matching.filter(t => filter === 'ALL' || t.status === filter);
  const n = visible.length;
  page = Math.max(0, Math.min(page, Math.ceil(n / size) - 1));
  const first = page * size;
  $('rows').replaceChildren();
  for (const t of visible.slice(first, first + size)) {
    const tr = tag('tr');
    const link = tag('button', t.title, 'link');
    const subject = cell(link, 'subject');
    subject.append(tag('small', categories[t.category]));
    tr.append(cell(code(t.id),'number'), subject, cell(tag('span',t.environment,'env ' + t.environment)),
      cell(t.requester,'owner'), cell(badge(t.status)), cell(format(t.updatedAt),'date'));
    tr.onclick = () => run(link, async () => show(await api('tickets/' + t.id)));
    $('rows').append(tr);
  }
  notice('empty', n ? '' : records.length ? '条件に一致する依頼がありません。' : 'まだ依頼はありません。');
  $('total').textContent = n ? (first+1) + ' – ' + Math.min(n,first+size) + ' / ' + n + ' 件' : '0 件';
  $('previous').disabled = !page;
  $('next').disabled = first + size >= n;
}
async function reload() {
  records = await api('tickets');
  render();
}
function replace(ticket) {
  const exists = records.some(t => t.id === ticket.id);
  records = [ticket, ...records.filter(t => t.id !== ticket.id)];
  if (!exists) {
    filter = 'ALL';
    page = 0;
    $('query').value = '';
  }
  render();
}
function openPanel(title, create) {
  notice('error');
  $('dialogTitle').textContent = title;
  $('ticket').hidden = !create;
  $('detail').hidden = create;
  if (!modal.open) modal.showModal();
}
function show(data) {
  const t = data.ticket;
  const article = $('detail');
  article.replaceChildren(badge(t.status), tag('h2', t.title),
    tag('small', [categories[t.category], t.environment, t.requester].join('　/　')),
    tag('p', data.details, 'details'), tag('h3','対応履歴'));
  const list = tag('ol',null,'timeline');
  for (const entry of data.history) {
    const li = tag('li');
    li.append(tag('strong', entry.status === 'OPEN' ? '申請' : labels[entry.status]),
      tag('span', entry.actor), tag('time',format(entry.occurredAt) + ' JST'));
    list.append(li);
  }
  article.append(list);
  const next = {OPEN:'WORKING', WORKING:'DONE'}[t.status];
  if (session.role === 'OPERATOR' && next) {
    const btn = tag('button', next === 'WORKING' ? '対応を開始' : '対応を完了', 'primary');
    btn.onclick = () => run(btn, async () => {
      const updated = await api('tickets/' + t.id + '/status','PATCH',{status:next});
      replace(updated.ticket);
      show(updated);
    });
    article.append(btn);
  }
  openPanel(code(t.id), false);
}
for (const [key,label] of Object.entries(categories)) {
  $('ticket').elements.category.add(new Option(label, key));
}
for (const [key,label] of Object.entries(labels)) {
  const button = tag('button',label);
  button.dataset.filter = key;
  button.append(tag('span'));
  button.onclick = () => { filter = key; page = 0; render(); };
  $('filters').append(button);
}
$('login').onsubmit = event => {
  event.preventDefault();
  run(event.submitter, async () => {
    const input = Object.fromEntries(new FormData($('login')));
    const result = await api('auth/login','POST',input);
    session = result;
    $('login').reset();
    $('who').textContent = session.role === 'OPERATOR' ? 'インフラ担当者' : '一般社員';
    $('welcome').hidden = true;
    $('create').hidden = session.role !== 'EMPLOYEE';
    $('dashboard').hidden = $('identity').hidden = false;
    render();
    await reload();
  });
};
$('ticket').onsubmit = event => {
  event.preventDefault();
  run(event.submitter, async () => {
    const result = await api('tickets','POST',Object.fromEntries(new FormData($('ticket'))));
    replace(result.ticket);
    $('ticket').reset();
    show(result);
  });
};
$('create').onclick = () => openPanel('新規依頼',true);
$('dismiss').onclick = () => modal.close();
$('logout').onclick = logout;
$('reload').onclick = () => run($('reload'),reload);
$('query').oninput = () => { page = 0; render(); };
$('previous').onclick = () => { page--; render(); };
$('next').onclick = () => { page++; render(); };
