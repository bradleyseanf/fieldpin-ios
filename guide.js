'use strict';

const byId = id => document.getElementById(id);
const pages = [...document.querySelectorAll('main article')];
const nav = document.querySelectorAll('nav a');
const choice = byId('choice');

function showDownloads() {
  for (const panel of document.querySelectorAll('[data-download]')) {
    panel.hidden = panel.dataset.download !== choice.value;
    panel.querySelector('details').open = false;
  }
  byId('phone').hidden = choice.value === 'thermlet';
}

function showPage() {
  const page = pages.find(item => '#' + item.id === location.hash) || pages[0];
  const tab = page.id === 'workout' ? 'wayloom' : page.id;
  for (const item of pages) item.hidden = item !== page;
  for (const link of nav) {
    if (link.hash === '#' + tab) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  }
  document.title = page.querySelector('h1').textContent + ' | Fieldpin for Garmin watches';
  choice.value = page.id;
  showDownloads();
}

function wireGallery(gallery) {
  let view = '0', scene = '0';
  const previews = [...gallery.querySelectorAll('figure')];
  const controls = gallery.querySelectorAll('button');
  const scenes = gallery.querySelectorAll('button[data-scene]');
  for (const group of gallery.querySelectorAll('[role="group"]')) group.hidden = false;

  for (const button of controls) {
    button.addEventListener('click', () => {
      view = button.dataset.view ?? view;
      scene = button.dataset.scene ?? scene;
      for (const option of controls) {
        const match = option.dataset.view === view || option.dataset.scene === scene;
        option.setAttribute('aria-pressed', String(match));
      }
      for (const preview of previews) {
        const row = preview.dataset.view === view;
        preview.hidden = !row || preview.dataset.scene !== scene;
        if (!preview.hidden) gallery.querySelector('.note').textContent = preview.dataset.note;
        if (row && scenes.length) {
          const thumb = scenes[Number(preview.dataset.scene)].querySelector('img');
          thumb.src = preview.querySelector('img').src;
        }
      }
    });
  }
}

// Native links and inline installation instructions still work without JavaScript.
if (typeof HTMLDialogElement !== 'undefined' && HTMLDialogElement.prototype.showModal) {
  for (const dialog of document.querySelectorAll('dialog')) {
    dialog.close();
    const close = dialog.querySelector('.close');
    close.hidden = false;
    close.addEventListener('click', () => dialog.close());
    dialog.addEventListener('click', event => {
      if (event.target !== dialog) return;
      const r = dialog.getBoundingClientRect();
      if (event.clientX < r.left || event.clientX > r.right ||
          event.clientY < r.top || event.clientY > r.bottom) dialog.close();
    });
  }
  for (const trigger of document.querySelectorAll('[data-dialog]')) {
    trigger.hidden = false;
    trigger.addEventListener('click', () => {
      if (trigger.dataset.dialog === 'install') {
        choice.value = pages.find(item => !item.hidden).id;
        showDownloads();
      }
      const dialog = byId(trigger.dataset.dialog);
      dialog.showModal();
      dialog.scrollTop = 0;
    });
  }
  for (const link of document.querySelectorAll('.case')) {
    link.setAttribute('aria-haspopup', 'dialog');
    link.addEventListener('click', event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      byId('large').src = link.href;
      byId('large').alt = link.querySelector('img').alt;
      byId('caption').textContent = link.dataset.caption;
      byId('big').showModal();
    });
  }
  for (const gallery of document.querySelectorAll('.gallery')) wireGallery(gallery);
  for (const fallback of document.querySelectorAll('.fallback')) fallback.hidden = true;
  choice.parentElement.hidden = false;
  choice.addEventListener('change', showDownloads);
  window.addEventListener('hashchange', () => {
    const focusHeading = document.activeElement?.classList.contains('related');
    showPage();
    if (focusHeading) pages.find(item => !item.hidden).querySelector('h1').focus({preventScroll: true});
  });
  showPage();
}
