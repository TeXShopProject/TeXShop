// The colors of the current icon, as in Settings › General. The choice is for this page only.
(() => {
  'use strict';
  const figure = document.querySelector('[data-icon-colors]');
  if (!figure) return;
  const japanese = document.documentElement.lang.toLowerCase().startsWith('ja');
  const label = japanese ? 'アイコンの色' : 'Icon Color';
  const base = 'assets/release-icons/';
  const colors = [
    ['TeXShop-6.02', 'Gray-Green (Default)', 'グレーグリーン（標準）'],
    ['colors/gold', 'Gold', 'ゴールド'],
    ['colors/copper', 'Copper', 'コッパー'],
    ['colors/rose', 'Rose', 'ローズ'],
    ['colors/oxblood', 'Oxblood', 'ワインレッド'],
    ['colors/plum', 'Plum', 'プラム'],
    ['colors/ink-blue', 'Ink Blue', 'インクブルー'],
    ['colors/chalkboard', 'Chalkboard', '黒板'],
  ];
  const light = figure.querySelector('.icon-light');
  const dark = figure.querySelector('.icon-dark');

  const toggle = document.createElement('button');
  toggle.type = 'button';
  toggle.className = 'icon-color-toggle';
  toggle.title = label;
  toggle.setAttribute('aria-label', label);
  toggle.setAttribute('aria-haspopup', 'menu');
  toggle.setAttribute('aria-expanded', 'false');
  toggle.innerHTML = '<svg viewBox="0 0 12 12" aria-hidden="true"><path d="m2.5 4.25 3.5 3.5 3.5-3.5" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>';

  const menu = document.createElement('div');
  menu.className = 'icon-color-menu';
  menu.setAttribute('role', 'menu');
  menu.setAttribute('aria-label', label);
  menu.hidden = true;

  const picture = (source, kind) => {
    const image = document.createElement('img');
    image.className = kind;
    image.src = source;
    image.alt = '';
    image.width = image.height = 32;
    return image;
  };
  const items = colors.map(([file, english, japaneseName], index) => {
    const item = document.createElement('button');
    item.type = 'button';
    item.tabIndex = -1;
    item.setAttribute('role', 'menuitemradio');
    item.setAttribute('aria-checked', String(index === 0));
    const check = document.createElement('span');
    check.className = 'theme-check';
    check.setAttribute('aria-hidden', 'true');
    check.textContent = '✓';
    item.append(check);
    item.addEventListener('click', () => {
      light.src = base + file + '.png';
      dark.src = base + file + '-dark.png';
      items.forEach(other => other.setAttribute('aria-checked', String(other === item)));
      close(true);
    });
    item.append(document.createTextNode(japanese ? japaneseName : english));
    menu.append(item);
    return item;
  });
  // The pictures are read only when the menu is about to be used.
  const load = () => {
    if (menu.querySelector('img')) return;
    items.forEach((item, index) => item.firstChild.after(
      picture(base + colors[index][0] + '.png', 'icon-light'),
      picture(base + colors[index][0] + '-dark.png', 'icon-dark')));
  };

  const place = () => {
    const button = toggle.getBoundingClientRect();
    const margin = 8;
    const width = document.documentElement.clientWidth;
    const height = document.documentElement.clientHeight;
    const left = Math.max(margin, Math.min(button.left, width - menu.offsetWidth - margin));
    let top = button.bottom + 4;
    if (top + menu.offsetHeight > height - margin) {
      // Above the icon, not over it.
      top = Math.max(margin, toggle.parentElement.getBoundingClientRect().top - menu.offsetHeight - 4);
    }
    menu.style.left = left + window.scrollX + 'px';
    menu.style.top = top + window.scrollY + 'px';
  };
  const open = () => {
    load();
    menu.hidden = false;
    place();
    toggle.setAttribute('aria-expanded', 'true');
    items.find(item => item.getAttribute('aria-checked') === 'true').focus({ preventScroll: true });
  };
  const close = focus => {
    if (menu.hidden) return;
    menu.hidden = true;
    toggle.setAttribute('aria-expanded', 'false');
    if (focus) toggle.focus({ preventScroll: true });
  };
  toggle.addEventListener('pointerenter', load);
  toggle.addEventListener('focus', load);
  toggle.addEventListener('click', () => { if (menu.hidden) open(); else close(true); });
  menu.addEventListener('keydown', event => {
    if (event.key === 'Escape') { event.preventDefault(); close(true); }
    else if (event.key === 'Tab') close(true);
    else if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) {
      event.preventDefault();
      const index = items.indexOf(document.activeElement);
      const next = event.key === 'Home' ? 0 : event.key === 'End' ? items.length - 1 : (index + (event.key === 'ArrowDown' ? 1 : -1) + items.length) % items.length;
      items[next].focus();
    }
  });
  document.addEventListener('pointerdown', event => {
    if (!menu.contains(event.target) && !toggle.contains(event.target)) close(false);
  });
  window.addEventListener('resize', () => close(false));
  figure.querySelector('.icon-colors').append(toggle);
  document.body.append(menu);
})();
