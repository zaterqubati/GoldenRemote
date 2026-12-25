'use strict';
(() => {
const $ = s => document.querySelector(s);
let S = null, tab = 'now', timer = 0, find = '';
const TABS = { now: 'المفتوح الآن', users: 'الموظفون', apps: 'البرامج', events: 'السجل', settings: 'الإعدادات' };
const ERR = {
  login: 'كلمة المرور غير صحيحة.', code: 'رمز التهيئة غير صحيح. انسخه من ملف setup-code.txt.', short: 'اختر كلمة مرور من 10 أحرف على الأقل.', locked: 'محاولات خاطئة كثيرة. انتظر 5 دقائق ثم حاول.',
  name: 'اكتب اسماً لا يزيد على 60 حرفاً.', path: 'اكتب المسار الكامل لملف التشغيل، مثل C:\\Onyx\\Onyx.exe', icon: 'الأيقونة يجب أن تكون صورة PNG أو JPG.', max: 'العدد يجب أن يكون بين 0 و20.',
  account: 'اسم حساب Windows غير صالح.', exists: 'هذا الحساب مضاف من قبل.', missing: 'لم يعد هذا العنصر موجوداً. حدّث الصفحة.', host: 'اكتب اسم الخادم أو عنوانه بدون http.', port: 'المنفذ يجب أن يكون بين 1 و65535.', disk: 'لم يُحفظ التغيير. تأكد من مساحة القرص على الخادم.', net: 'لا يوجد اتصال بالخادم.' };
const KIND = { login: 'دخل', login_failed: 'محاولة دخول فاشلة', open: 'فتح البرنامج', close: 'أُغلق البرنامج', denied: 'طلب برنامجاً غير مسموح', ticket_refused: 'رُفض طلب تشغيل غير صالح', start_failed: 'تعذر تشغيل البرنامج', closed_by_admin: 'أغلقه المدير', admin: 'دخل المدير', admin_failed: 'محاولة دخول فاشلة للإدارة' };
const BAD = new Set(['login_failed', 'denied', 'ticket_refused', 'start_failed', 'admin_failed']);

// every value goes in as text, never as HTML
function h(tag, props = {}, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (v === undefined || v === false) continue;
    if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'class') e.className = v;
    else if (['value', 'checked', 'disabled', 'required'].includes(k)) e[k] = v;
    else e.setAttribute(k, v === true ? '' : v);
  }
  for (const c of kids.flat()) if (c != null && c !== false) e.append(c);
  return e;
}
async function api(path, data) {
  let r;
  try { r = await fetch('api/' + path, data === undefined ? {} : { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Golden': '1' }, body: JSON.stringify(data) }); }
  catch { throw new Error(ERR.net); }
  const j = await r.json().catch(() => ({}));
  if (j.error === 'admin') { gate(false); throw new Error('انتهت الجلسة. ادخل مرة أخرى.'); }
  if (!r.ok) throw new Error(ERR[j.error] || 'لم يكتمل الطلب.');
  return j;
}
let tt; function toast(m) { const t = $('#toast'); t.textContent = m; t.classList.add('on'); clearTimeout(tt); tt = setTimeout(() => t.classList.remove('on'), 3000); }

function icon(a) {
  if (a && a.icon) return h('img', { class: 'icon', src: a.icon, alt: '' });
  const n = a ? a.name : '?', c = ['#1f5f8b', '#7a4b8c', '#23705a', '#93512a', '#4a5a8f', '#80405a'];
  const e = h('span', { class: 'icon', 'aria-hidden': 'true' }, [...n.trim().replace(/^ال(?=.)/, '')][0] || '?');
  e.style.background = c[[...n].reduce((x, y) => x + y.codePointAt(0), 0) % c.length];
  return e;
}
const app = id => S.apps.find(a => a.id === id), user = n => S.users.find(u => u.name === n);
const who = n => user(n)?.display || n, what = id => app(id)?.name || 'برنامج محذوف';
function since(t) { const m = Math.floor((new Date(S.now) - new Date(t)) / 6e4); return m < 1 ? 'منذ أقل من دقيقة' : m < 60 ? `منذ ${m} دقيقة` : `منذ ${Math.floor(m / 60)} ساعة و${m % 60} دقيقة`; }
const head = (t, d, ...b) => h('div', { class: 'top' }, h('div', {}, h('h1', {}, t), d && h('p', {}, d)), ...b);

const VIEW = {
  now() {
    const add = !S.apps.length ? h('button', { class: 'main', onclick: () => editApp() }, 'أضف برنامجاً') : !S.users.length ? h('button', { class: 'main', onclick: () => editUser() }, 'أضف موظفاً') : null;
    const people = new Set(S.running.map(r => r.user)).size;
    return [head('المفتوح الآن', S.running.length ? `البرامج المفتوحة: ${S.running.length}، لدى موظفين عددهم: ${people}.` : ''),
      S.running.length ? h('ul', { class: 'sheet' }, S.running.map(r => h('li', { class: 'row' }, icon(app(r.app)), h('div', { class: 'grow' }, h('p', { class: 'name' }, who(r.user)), h('p', { class: 'sub' }, `${what(r.app)}، ${since(r.since)}`)),
        h('button', { class: 'stop', onclick: () => ask(`إغلاق ${what(r.app)} لدى ${who(r.user)}؟`, 'يُغلق البرنامج فوراً، ويضيع أي عمل لم يحفظه الموظف.', 'إغلاق البرنامج', () => api('close', { id: r.id }), 'أُغلق البرنامج') }, 'إغلاق البرنامج'))))
        : h('div', { class: 'empty' }, h('p', {}, !S.apps.length ? 'لا توجد برامج منشورة. ابدأ بإضافة أول برنامج.' : !S.users.length ? 'لم تُضف موظفين بعد. أضف موظفاً واختر برامجه.' : 'لا يوجد برنامج مفتوح. يظهر هنا كل برنامج يفتحه موظف.'), add)];
  },
  users() {
    const q = find.trim().toLowerCase(), list = S.users.filter(u => !q || u.display.toLowerCase().includes(q) || u.name.includes(q));
    const box = h('ul', { class: 'sheet' }, list.map(u => h('li', { class: u.enabled ? '' : 'off' }, h('div', { class: 'row' }, h('div', { class: 'grow' }, h('p', { class: 'name' }, u.display), h('p', { class: 'sub' }, 'الحساب: ', h('bdi', {}, u.name))), !u.enabled && h('span', { class: 'tag' }, 'موقوف'), h('button', { onclick: () => editUser(u) }, 'تعديل')),
      S.apps.length ? h('div', { class: 'keys', role: 'group', 'aria-label': 'البرامج المسموحة لـ ' + u.display }, S.apps.map(a => { const on = u.apps.includes(a.id); return h('button', { class: 'key', 'aria-pressed': String(on), 'data-k': u.name + '/' + a.id, onclick: () => key(u, a, !on) }, icon(a), a.name); })) : h('p', { class: 'note' }, 'أضف برنامجاً من قسم البرامج لتختاره هنا.'))));
    return [head('الموظفون', 'اضغط اسم البرنامج تحت الموظف لتسمح به أو تمنعه. يُحفظ مباشرة.', h('button', { class: 'main', onclick: () => editUser() }, 'أضف موظفاً')),
      S.users.length > 6 && h('p', {}, h('input', { id: 'find', type: 'search', placeholder: 'ابحث عن موظف', 'aria-label': 'ابحث عن موظف', value: find, oninput: e => { find = e.target.value; draw(); const f = $('#find'); f.focus(); f.setSelectionRange(find.length, find.length); } })),
      S.users.length ? (list.length ? box : h('p', { class: 'empty' }, 'لا يوجد موظف بهذا الاسم.')) : h('div', { class: 'empty' }, h('p', {}, 'أضف كل موظف باسم حسابه في Windows على الخادم. يدخل بكلمة المرور نفسها.'))];
  },
  apps() {
    return [head('البرامج', 'البرامج المثبتة على الخادم والتي يمكن للموظفين فتحها.', h('button', { class: 'main', onclick: () => editApp() }, 'أضف برنامجاً')),
      S.apps.length ? h('ul', { class: 'sheet' }, S.apps.map(a => h('li', { class: 'row' + (a.enabled ? '' : ' off') }, icon(a), h('div', { class: 'grow' }, h('p', { class: 'name' }, a.name), h('p', { class: 'sub' }, h('bdi', { class: 'path' }, a.path)), h('p', { class: 'sub' }, `مسموح لـ ${S.users.filter(u => u.apps.includes(a.id)).length} من ${S.users.length} موظف`)), !a.enabled && h('span', { class: 'tag' }, 'موقوف'), h('button', { onclick: () => editApp(a) }, 'تعديل'))))
        : h('div', { class: 'empty' }, h('p', {}, 'أضف أول برنامج، مثل Onyx Pro، بكتابة مسار ملف تشغيله على الخادم.'))];
  },
  events() {
    const f = new Intl.DateTimeFormat('ar-u-nu-latn', { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
    return [head('السجل', 'آخر 150 حدثاً، الأحدث أولاً.'), S.events.length ? h('ul', { class: 'sheet' }, [...S.events].reverse().map(e => h('li', { class: 'log' + (BAD.has(e.kind) ? ' warn' : '') }, h('time', { datetime: e.time }, f.format(new Date(e.time))),
      h('p', {}, [KIND[e.kind] || e.kind, e.app && what(e.app), e.user && who(e.user), e.ip && `من ${e.ip}`].filter(Boolean).join('، '))))) : h('p', { class: 'empty' }, 'لا توجد أحداث بعد.')];
  },
  settings() {
    const s = S.settings, c = h('input', { value: s.company }), ho = h('input', { value: s.rdpHost, dir: 'ltr', required: true }), po = h('input', { value: s.rdpPort, dir: 'ltr', inputmode: 'numeric', required: true }), er = h('p', { class: 'err', role: 'alert' });
    return [head('الإعدادات'), h('form', { class: 'form', onsubmit: async e => { e.preventDefault(); er.textContent = ''; try { await api('settings', { company: c.value, rdpHost: ho.value, rdpPort: +po.value }); await load(); toast('حُفظت الإعدادات'); } catch (x) { er.textContent = x.message; } } },
      h('label', {}, 'اسم الشركة', c, h('small', {}, 'يظهر للموظفين في نافذة العميل.')), h('label', {}, 'اسم الخادم الذي يتصل به الموظفون', ho, h('small', {}, 'يجب أن يطابق الاسم المكتوب في شهادة الخادم.')), h('label', {}, 'منفذ الجلسات', po), er, h('div', { class: 'acts' }, h('button', { class: 'main' }, 'حفظ الإعدادات')))];
  }
};
async function key(u, a, on) {
  try { await api('user', { ...u, apps: on ? [...u.apps, a.id] : u.apps.filter(x => x !== a.id) }); await load(); toast(on ? `سُمح لـ ${u.display} بفتح ${a.name}` : `مُنع ${u.display} من فتح ${a.name}`); document.querySelector(`[data-k="${CSS.escape(u.name + '/' + a.id)}"]`)?.focus(); }
  catch (x) { toast(x.message); }
}
function dialog(...kids) { const d = $('#dlg'); d.replaceChildren(...kids); if (!d.open) d.showModal(); }
const shut = () => $('#dlg').close();
function ask(title, text, yes, act, done) {
  const er = h('p', { class: 'err', role: 'alert' });
  dialog(h('div', { class: 'acts' }, h('h2', {}, title), h('p', {}, text), er, h('button', { class: 'main stop', onclick: async () => { try { await act(); shut(); await load(); toast(done); } catch (x) { er.textContent = x.message; } } }, yes), h('button', { onclick: shut }, 'تراجع')));
}
function form(title, fields, collect, save, del) {
  const er = h('p', { class: 'err', role: 'alert' });
  dialog(h('form', { onsubmit: async e => { e.preventDefault(); er.textContent = ''; try { await api(save.path, collect()); shut(); await load(); toast(save.done); } catch (x) { er.textContent = x.message; } } }, h('h2', {}, title), ...fields, er,
    h('div', { class: 'acts' }, h('button', { class: 'main' }, save.label), h('button', { type: 'button', onclick: shut }, 'تراجع'), del && h('button', { type: 'button', class: 'quiet stop', onclick: del.run }, del.label))));
}
function editUser(u) {
  const n = h('input', { value: u?.name || '', dir: 'ltr', required: true, disabled: !!u, autocapitalize: 'none', spellcheck: 'false' }), d = h('input', { value: u?.display || '' }), en = h('input', { type: 'checkbox', checked: u ? u.enabled : true });
  form(u ? 'تعديل الموظف' : 'أضف موظفاً', [h('label', {}, 'حساب Windows', n, !u && h('small', {}, 'اسم حسابه على الخادم. يجب أن يكون الحساب موجوداً ومسموحاً له بالدخول عن بُعد.')), h('label', {}, 'اسم الموظف', d), h('label', { class: 'check' }, en, 'مسموح له بالدخول')],
    () => ({ name: n.value, display: d.value, enabled: en.checked, apps: u?.apps || [], new: !u }), { path: 'user', label: u ? 'حفظ التعديل' : 'إضافة الموظف', done: u ? 'حُفظ التعديل' : 'أُضيف الموظف. اختر برامجه الآن.' },
    u && { label: 'حذف الموظف', run: () => ask(`حذف ${u.display}؟`, 'لن يستطيع الدخول بعد الآن. حسابه في Windows وملفاته تبقى كما هي.', 'حذف الموظف', () => api('user/delete', { name: u.name }), 'حُذف الموظف') });
  if (!u) tab !== 'users' && go('users');
}
function editApp(a) {
  let ic = a?.icon || '';
  const n = h('input', { value: a?.name || '', required: true }), p = h('input', { value: a?.path || '', dir: 'ltr', required: true, placeholder: 'C:\\Onyx\\Onyx.exe', spellcheck: 'false' }), g = h('input', { value: a?.args || '', dir: 'ltr', spellcheck: 'false' }), m = h('input', { value: a ? a.maxPerUser : 1, dir: 'ltr', inputmode: 'numeric' }), dc = h('input', { type: 'checkbox', checked: !!a?.docs }), en = h('input', { type: 'checkbox', checked: a ? a.enabled : true }), pic = h('span');
  const show = () => pic.replaceChildren(icon({ name: n.value || '?', icon: ic })); show(); n.addEventListener('input', show);
  const file = h('input', { type: 'file', accept: 'image/png,image/jpeg', onchange: async e => { const f = e.target.files[0]; if (!f) return; try { const b = await createImageBitmap(f), c = h('canvas', { width: 96, height: 96 }), k = Math.min(96 / b.width, 96 / b.height); c.getContext('2d').drawImage(b, (96 - b.width * k) / 2, (96 - b.height * k) / 2, b.width * k, b.height * k); ic = c.toDataURL('image/png'); show(); } catch { toast(ERR.icon); } } });
  form(a ? 'تعديل البرنامج' : 'أضف برنامجاً', [h('label', {}, 'الاسم الذي يراه الموظف', n), h('label', {}, 'مسار ملف التشغيل على الخادم', p), h('label', {}, 'خيارات التشغيل', g, h('small', {}, 'اتركها فارغة إلا إذا طلبها مورّد البرنامج.')), h('label', {}, 'أقصى عدد يفتحه الموظف معاً', m, h('small', {}, 'اكتب 0 لعدد غير محدود.')), h('div', { class: 'row' }, pic, h('label', { class: 'grow' }, 'الأيقونة', file)), h('label', { class: 'check' }, dc, h('span', {}, 'ابدأ من مستندات الموظف', h('br'), h('small', {}, 'فعّلها للبرامج التي تحفظ ملفات، مثل Word. اتركها لبرامج المحاسبة.'))), h('label', { class: 'check' }, en, 'متاح للموظفين')],
    () => ({ id: a?.id || '', name: n.value, path: p.value, args: g.value, icon: ic, docs: dc.checked, maxPerUser: /^\d+$/.test(m.value) ? +m.value : -1, enabled: en.checked }), { path: 'app', label: a ? 'حفظ التعديل' : 'إضافة البرنامج', done: a ? 'حُفظ التعديل' : 'أُضيف البرنامج. اسمح به للموظفين.' },
    a && { label: 'حذف البرنامج', run: () => ask(`حذف ${a.name}؟`, 'يختفي من عند كل الموظفين. البرنامج نفسه يبقى مثبتاً على الخادم.', 'حذف البرنامج', () => api('app/delete', { id: a.id }), 'حُذف البرنامج') });
  if (!a) tab !== 'apps' && go('apps');
}
function drawTabs() {
  $('#company').textContent = S.settings.company || 'Golden Remote';
  $('#tabs').replaceChildren(...Object.entries(TABS).map(([k, v]) => h('button', { 'aria-current': tab === k && 'page', onclick: () => go(k) }, k === 'now' && S.running.length ? `${v} (${S.running.length})` : v)));
}
function draw() {
  drawTabs();
  $('#view').replaceChildren(...VIEW[tab]().filter(Boolean));
}
function go(t) { tab = t; draw(); $('#view').focus({ preventScroll: true }); scrollTo(0, 0); }
async function load() { S = await api('state'); draw(); }
function gate(setup) {
  clearInterval(timer); if ($('#dlg').open) shut(); $('#app').hidden = true; $('#gate').hidden = false; $('#codeRow').hidden = !setup; $('#code').required = setup;
  $('#gateTitle').textContent = setup ? 'أنشئ كلمة مرور المدير' : 'لوحة الإدارة'; $('#pw').autocomplete = setup ? 'new-password' : 'current-password'; $('#pw').value = '';
}
async function enter() {
  await load(); $('#gate').hidden = true; $('#app').hidden = false;
  timer = setInterval(async () => { if (document.hidden || $('#dlg').open ) return; try { S = await api('state'); ['now', 'events'].includes(tab) ? draw() : drawTabs(); } catch (x) { toast(x.message); } }, 4000);
}
$('#login').addEventListener('submit', async e => { e.preventDefault(); const er = $('#login .err'); er.textContent = ''; try { await api('login', { password: $('#pw').value, code: $('#code').value }); await enter(); } catch (x) { er.textContent = x.message; } });
$('#out').addEventListener('click', async () => { try { await api('logout', {}); } catch {} gate(false); });
(async () => { try { const { setup } = await api('hello'); if (setup) return gate(true); try { await enter(); } catch { gate(false); $('#login .err').textContent = ''; } } catch (x) { gate(false); $('#login .err').textContent = x.message; } })();
})();
