'use strict';

// The model list and links are in the HTML. Search never leaves this page.
const get = id => document.getElementById(id);
const query = get('watch-query');
const filter = get('watch-app');
const clear = get('watch-clear');
const normalize = text => text.toLowerCase().normalize('NFD')
  .replace(/[\u0300-\u036f]/g, '').replace(/\bgarmin\b/g, '')
  .replace(/[^a-z0-9]+/g, ' ').trim();
const watches = [...document.querySelectorAll('.model')].map(item => {
  const words = normalize(item.dataset.name + ' ' + item.id);
  return {item, words, joined: words.replaceAll(' ', ''), apps: item.dataset.apps.split(' ')};
});

function matchWatches() {
  const words = normalize(query.value);
  const parts = words.split(' ');
  const joined = parts.join('');
  const app = filter.value;
  let count = 0;
  let only;
  for (const watch of watches) {
    const {item} = watch;
    const match = (!app || watch.apps.includes(app)) &&
      (watch.joined.includes(joined) || parts.every(part => watch.joined.includes(part)));
    item.hidden = !match;
    item.open = false;
    if (!match) continue;
    only = item;
    count++;
    for (const icon of item.querySelectorAll('[data-icon]')) {
      icon.hidden = Boolean(app && icon.dataset.icon !== app);
    }
    for (const file of item.querySelectorAll('[data-app]')) {
      file.hidden = Boolean(app && file.dataset.app !== app);
    }
  }
  if (count === 1) only.open = true;
  get('watch-empty').hidden = count > 0;
  get('watch-count').textContent = count + (count === 1 ? ' watch profile' : ' watch profiles');
  clear.hidden = !query.value && !filter.value;
}

const params = new URLSearchParams(location.search);
const app = params.get('app');
if (watches.some(w => w.apps.includes(app))) filter.value = app;
query.value = params.get('watch') || '';
query.addEventListener('input', matchWatches);
filter.addEventListener('change', matchWatches);
clear.addEventListener('click', () => {
  query.value = '';
  filter.value = '';
  matchWatches();
  query.focus();
});
matchWatches();
document.querySelector('.lookup').hidden = false;
