'use strict';

const { screens, tones, version } = window.allamaUiContract;
const scenarios = window.allamaPreview;
const palette = new Map(Object.values(tones).map(tone => [tone.terminal, tone.previewColor]));
const byId = id => document.getElementById(id);
const scenario = byId('scenario');
const compare = byId('compare');
const filter = byId('filter');
const routes = new Map();
const main = document.querySelector('main');
const dialog = document.querySelector('dialog');
const sidebar = byId('sidebar');
const toggle = byId('toggle-sidebar');
const mobile = matchMedia('(max-width: 920px)');

function icon(name) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  const use = document.createElementNS(svg.namespaceURI, 'use');
  use.setAttribute('href', '#i-' + name);
  svg.setAttribute('aria-hidden', 'true');
  svg.append(use);
  return svg;
}

function buildMap(id, parent, container) {
  const path = parent ? parent.path + '/' + id : id;
  const screen = screens[id];
  const key = screen.parentScreens ? parent.id + '/' + id : id;
  const group = document.createElement('div');
  const link = document.createElement('a');
  link.textContent = screen.navigationLabel;
  link.dataset.path = path;
  if (!parent || parent.id === 'home') {
    link.prepend(icon(id));
    if (parent) group.className = 'branch';
  }
  group.append(link);
  container.append(group);
  const route = { id, key, path, parent, group, link };
  routes.set(path, route);
  for (const [child, item] of Object.entries(screens)) {
    if (item.parentScreen === id || item.parentScreens?.includes(id)) buildMap(child, route, group);
  }
}

function frame(route, mode = scenario.value) {
  return scenarios[mode].frames[route.key];
}

function display(element, spans) {
  element.replaceChildren(...spans.map(([color, text]) => {
    const span = document.createElement('span');
    span.style.color = palette.get(color);
    span.textContent = text;
    return span;
  }));
  element.classList.toggle('prompt', element.textContent.endsWith(' '));
  element.scrollLeft = 0;
}

function filterMap() {
  const query = filter.value.trim().toLowerCase();
  const matches = new Set();
  const hideDisabled = byId('visibility').getAttribute('aria-pressed') === 'true';
  for (const route of routes.values()) {
    route.link.removeAttribute('data-match');
    if (hideDisabled && !frame(route)) continue;
    const text = frame(route)?.map(span => span[1]).join('') || '';
    if ((route.link.textContent + ' ' + text).toLowerCase().includes(query)) {
      if (query) route.link.dataset.match = '';
      for (let node = route; node; node = node.parent) matches.add(node);
    }
  }
  for (const route of routes.values()) route.group.hidden = !matches.has(route);
  byId('empty').hidden = matches.size > 0;
}

function address(mode, path, other) {
  return '#' + mode + '/' + path + (other ? '?' + other : '');
}

function navigate(mode, route, other) {
  location.hash = address(mode, route.path, other);
}

function resolveRoute() {
  const [target, other] = location.hash.slice(1).split('?');
  const [mode, ...segments] = target.split('/');
  scenario.value = Object.hasOwn(scenarios, mode) ? mode : 'fresh';
  let active = routes.get(segments.join('/')) || routes.get('home');
  while (active.parent && !frame(active)) active = active.parent;
  compare.replaceChildren(new Option('Без сравнения', ''));
  for (const [id, data] of Object.entries(scenarios)) {
    if (id !== scenario.value && frame(active, id)) compare.add(new Option(data.label, id));
  }
  compare.value = other || '';
  if (compare.selectedIndex < 0) compare.selectedIndex = 0;
  byId('compare-label').hidden = compare.options.length < 2;
  const canonical = address(scenario.value, active.path, compare.value);
  if (location.hash !== canonical) history.replaceState(null, '', canonical);

  return active;
}

function renderNavigation(active) {
  const available = [];
  for (const route of routes.values()) {
    const link = route.link;
    if (frame(route)) {
      available.push(route);
      link.href = address(scenario.value, route.path, compare.value);
      link.removeAttribute('aria-disabled');
      link.removeAttribute('title');
    } else {
      link.removeAttribute('href');
      link.setAttribute('aria-disabled', 'true');
      link.title = 'Нет примера в этом сценарии';
    }
    if (active === route) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  }
  const crumbs = byId('screen-path');
  crumbs.replaceChildren();
  for (let node = active; node; node = node.parent) {
    if (node !== active) crumbs.prepend(icon('arrow'));
    const crumb = node.link.cloneNode(false);
    crumb.textContent = node.link.textContent;
    crumbs.prepend(crumb);
  }
  return available;
}

function render() {
  const active = resolveRoute();
  const available = renderNavigation(active);
  document.title = active.link.textContent + ' · ' + scenarios[scenario.value].label + ' · Allama';
  display(byId('terminal'), frame(active));
  byId('second').hidden = !compare.value;
  if (compare.value) {
    byId('second-label').textContent = scenarios[compare.value].label;
    display(byId('comparison'), frame(active, compare.value));
  }
  const index = available.indexOf(active);
  byId('count').textContent = (index + 1) + ' / ' + available.length;
  for (const [id, offset] of [['previous', -1], ['next', 1]]) {
    const adjacent = available[index + offset];
    byId(id).disabled = !adjacent;
    byId(id).onclick = () => navigate(scenario.value, adjacent, compare.value);
  }
  scenario.onchange = () => navigate(scenario.value, active, compare.value);
  compare.onchange = () => navigate(scenario.value, active, compare.value);
  byId('close-compare').onclick = () => {
    compare.focus();
    navigate(scenario.value, active, '');
  };
  filterMap();
  active.link.scrollIntoView({ block: 'nearest' });
  main.scrollTop = 0;
}

function setSidebar(open, moveFocus = true) {
  sidebar.hidden = !open;
  toggle.setAttribute('aria-expanded', String(open));
  main.inert = open && mobile.matches;
  byId('shade').hidden = !main.inert;
  if (moveFocus && main.inert) byId('close-sidebar').focus();
  if (moveFocus && !open) toggle.focus();
  if (open) sidebar.querySelector('[aria-current]')?.scrollIntoView({ block: 'nearest' });
}

toggle.onclick = () => setSidebar(sidebar.hidden);
byId('close-sidebar').onclick = byId('shade').onclick = () => setSidebar(false);
mobile.addEventListener('change', () => setSidebar(!mobile.matches, false));
byId('screens').addEventListener('click', event => {
  if (mobile.matches && event.target.closest('a[href]')) setSidebar(false);
});
byId('visibility').onclick = event => {
  const button = event.currentTarget;
  const hide = button.getAttribute('aria-pressed') !== 'true';
  button.setAttribute('aria-pressed', String(hide));
  button.title = hide ? 'Показать недоступные экраны' : 'Скрыть недоступные экраны';
  filterMap();
};
byId('help').onclick = () => dialog.showModal();

let noticeTimer;
document.querySelectorAll('.copy').forEach(button => {
  button.onclick = async () => {
    const output = byId(button.getAttribute('aria-controls'));
    const notice = byId('notice');
    try {
      await navigator.clipboard.writeText(output.textContent);
      notice.textContent = 'Текст скопирован';
    } catch {
      window.getSelection().selectAllChildren(output);
      notice.textContent = 'Текст выделен. Скопируй его вручную';
    }
    clearTimeout(noticeTimer);
    noticeTimer = setTimeout(() => { notice.textContent = ''; }, 2500);
  };
});

document.addEventListener('keydown', event => {
  if (event.ctrlKey || event.altKey || event.metaKey || dialog.open || event.isComposing) return;
  if (event.target === filter && event.key === 'Escape' && filter.value) {
    event.preventDefault();
    filter.value = '';
    filterMap();
    return;
  }
  if (event.target.tagName === 'SELECT') return;
  if (event.key === 'Escape' && main.inert) setSidebar(false);
  if (event.target === filter) {
    if (event.key === 'Enter') {
      const match = byId('screens').querySelector('a[data-match][href]');
      if (match) {
        match.focus();
        match.click();
      }
    }
    return;
  }
  if (event.key === '/') {
    event.preventDefault();
    setSidebar(true);
    filter.focus();
    filter.select();
  }
  if (event.key === '?') dialog.showModal();
  if (main.inert || event.target.closest('pre')) return;
  if (event.key === 'ArrowLeft') byId('previous').click();
  if (event.key === 'ArrowRight') byId('next').click();
});

setSidebar(!mobile.matches, false);
byId('version').textContent = 'v' + version;
for (const [id, data] of Object.entries(scenarios)) scenario.add(new Option(data.label, id));
buildMap('home', null, byId('screens'));
filter.addEventListener('input', filterMap);
window.addEventListener('hashchange', render);
render();
