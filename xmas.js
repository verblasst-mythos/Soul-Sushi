/* Soul Sushi – Weihnachtsdeko: Lichterkette, Schnee, Countdown */
(function () {
  const g = document.createElement('div'); g.className = 'xm-garland'; g.setAttribute('aria-hidden', 'true');
  const cols = ['#ff5a47', '#f5c77e', '#4fd18b', '#7fb2ff'];
  for (let i = 0; i < 24; i++) { const l = document.createElement('i'); l.style.setProperty('--c', cols[i % 4]); l.style.setProperty('--d', (i % 6) * .4 + 's'); g.appendChild(l); }
  if (!document.body.classList.contains('xm-lite')) document.body.appendChild(g);

  if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
    const s = document.createElement('div'); s.className = 'xm-snow'; s.setAttribute('aria-hidden', 'true');
    const n = innerWidth < 700 ? 40 : 75;
    for (let i = 0; i < n; i++) {
      const f = document.createElement('span'); f.textContent = i % 3 ? '•' : '❄';
      f.style.left = Math.random() * 100 + '%'; f.style.fontSize = 8 + Math.random() * 12 + 'px';
      f.style.animationDuration = 9 + Math.random() * 10 + 's'; f.style.animationDelay = -Math.random() * 15 + 's';
      f.style.setProperty('--x', (Math.random() * 80 - 40) + 'px'); s.appendChild(f);
    }
    document.body.appendChild(s);
  }

  // Countdown bis Heiligabend 18:00 (Ortszeit des Besuchers)
  const el = document.getElementById('xmCount');
  if (el) {
    const end = new Date(2026, 11, 24, 18, 0, 0).getTime();
    const tick = () => {
      let d = Math.max(0, end - Date.now()); const day = Math.floor(d / 864e5); d %= 864e5;
      const h = Math.floor(d / 36e5); d %= 36e5; const m = Math.floor(d / 6e4), sec = Math.floor(d % 6e4 / 1e3);
      el.innerHTML = [[day, 'Tage'], [h, 'Std'], [m, 'Min'], [sec, 'Sek']].map(([v, l]) => `<div><b>${String(v).padStart(2, '0')}</b><small>${l}</small></div>`).join('');
    };
    tick(); setInterval(tick, 1000);
  }
  const gr = document.createElement('div'); gr.className = 'xm-ground'; gr.setAttribute('aria-hidden', 'true'); document.body.appendChild(gr);

  // Schnee-Decke auf alle Kacheln (auch dynamisch gerenderte)
  const SEL = '.pf-door,.pf-tile,.pf-stat,.pf-card,.dish-card,.vip-card,.about-tile,.news-card,.job-card,.team-card,.xm-teaser,.xm-mini span';
  let queued = false;
  function cap() {
    queued = false;
    document.querySelectorAll(SEL).forEach(el => {
      if (el.querySelector(':scope > .xm-cap')) return;
      if (getComputedStyle(el).position === 'static') el.style.position = 'relative';
      const c = document.createElement('i'); c.className = 'xm-cap'; c.setAttribute('aria-hidden', 'true');
      el.insertBefore(c, el.firstChild);
    });
  }
  const queue = () => { if (!queued) { queued = true; requestAnimationFrame(cap); } };
  new MutationObserver(queue).observe(document.body, { childList: true, subtree: true });
  queue();
})();
