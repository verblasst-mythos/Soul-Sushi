/* Soul Sushi – Hauptmenü als Slider (Ziehen, Wischen, Mausrad, Pfeile) */
(function () {
  const nav = document.querySelector('.main-nav');
  if (!nav) return;
  const wrap = document.createElement('div'); wrap.className = 'nav-slider';
  nav.parentNode.insertBefore(wrap, nav);
  const mk = (cls, label, txt) => { const b = document.createElement('button'); b.type = 'button'; b.className = 'nav-arrow ' + cls; b.setAttribute('aria-label', label); b.textContent = txt; return b; };
  const prev = mk('nav-prev', 'Menü nach links', '‹'), next = mk('nav-next', 'Menü nach rechts', '›');
  wrap.append(prev, nav, next);

  const update = () => {
    const max = nav.scrollWidth - nav.clientWidth;
    wrap.classList.toggle('can-prev', nav.scrollLeft > 4);
    wrap.classList.toggle('can-next', nav.scrollLeft < max - 4);
  };
  const step = () => Math.max(160, nav.clientWidth * 0.6);
  prev.addEventListener('click', () => nav.scrollBy({ left: -step() }));
  next.addEventListener('click', () => nav.scrollBy({ left: step() }));
  nav.addEventListener('scroll', update, { passive: true });
  addEventListener('resize', update);

  // Mausrad: senkrechtes Rad scrollt das Menü seitlich (nur wenn es etwas zu scrollen gibt)
  nav.addEventListener('wheel', e => {
    const max = nav.scrollWidth - nav.clientWidth;
    if (max <= 0 || Math.abs(e.deltaY) <= Math.abs(e.deltaX)) return;
    if ((e.deltaY < 0 && nav.scrollLeft <= 0) || (e.deltaY > 0 && nav.scrollLeft >= max)) return;
    e.preventDefault(); nav.scrollLeft += e.deltaY;
  }, { passive: false });

  // Mit der Maus ziehen (Touch scrollt von selbst)
  let down = false, moved = false, startX = 0, startLeft = 0;
  nav.addEventListener('pointerdown', e => { if (e.pointerType !== 'mouse' || e.button !== 0) return; down = true; moved = false; startX = e.clientX; startLeft = nav.scrollLeft; });
  addEventListener('pointermove', e => {
    if (!down) return;
    const dx = e.clientX - startX;
    if (!moved && Math.abs(dx) > 5) { moved = true; wrap.classList.add('dragging'); }
    if (moved) nav.scrollLeft = startLeft - dx;
  });
  addEventListener('pointerup', () => { down = false; wrap.classList.remove('dragging'); });
  nav.addEventListener('click', e => { if (moved) { e.preventDefault(); e.stopPropagation(); moved = false; } }, true);

  // Aktiven Punkt in die Mitte schieben
  const center = () => {
    const a = nav.querySelector('a.current'); if (!a) return;
    nav.scrollTo({ left: a.offsetLeft - (nav.clientWidth - a.offsetWidth) / 2 });
  };
  new MutationObserver(center).observe(nav, { attributes: true, subtree: true, attributeFilter: ['class'] });
  addEventListener('load', () => { center(); update(); });
  update();
})();
