/* Phase 7 – Ton (standardmäßig aus), Sakura bei Erfolg, Cursor-Punkt. Reine Optik. */
(function () {
  var on = false, ctx = null;
  try { on = localStorage.getItem('soulSound') === '1'; } catch (e) {}
  var calm = window.matchMedia('(prefers-reduced-motion: reduce)');

  function unlock() {
    var AC = window.AudioContext || window.webkitAudioContext;
    if (!on || !AC) return;
    if (!ctx) ctx = new AC();
    if (ctx.state === 'suspended') ctx.resume();
  }
  function tone(freqs, vol) {
    if (!on || !ctx || ctx.state !== 'running') return;
    freqs.forEach(function (f, i) {
      var o = ctx.createOscillator(), g = ctx.createGain(), t = ctx.currentTime + i * 0.14;
      o.frequency.value = f;
      g.gain.setValueAtTime(vol, t);
      g.gain.exponentialRampToValueAtTime(0.001, t + 0.35);
      o.connect(g); g.connect(ctx.destination);
      o.start(t); o.stop(t + 0.36);
    });
  }
  window.soulSound = {
    soft: function () { tone([660], 0.05); },
    alert: function () { tone([784, 1047, 784], 0.15); }
  };

  function petals() {
    if (calm.matches) return;
    for (var i = 0; i < 14; i++) {
      var p = document.createElement('i');
      p.className = 'petal';
      p.setAttribute('aria-hidden', 'true');
      p.style.left = Math.random() * 100 + 'vw';
      p.style.animationDelay = Math.random() * 0.6 + 's';
      document.body.appendChild(p);
      setTimeout(function (el) { el.remove(); }, 3600, p);
    }
  }

  var toast = window.showToast;
  if (typeof toast === 'function') {
    window.showToast = function (msg) {
      toast(msg);
      if (/^(🎉|📅)/u.test(msg)) { petals(); window.soulSound.soft(); }
      else if (/^✅/u.test(msg)) window.soulSound.soft();
    };
  }

  var btn = document.createElement('button');
  btn.type = 'button';
  btn.className = 'sound-toggle';
  function label() {
    btn.textContent = on ? '🔊 Ton an' : '🔇 Ton aus';
    btn.setAttribute('aria-pressed', on ? 'true' : 'false');
  }
  btn.addEventListener('click', function () {
    on = !on;
    try { localStorage.setItem('soulSound', on ? '1' : '0'); } catch (e) {}
    label(); unlock();
    setTimeout(window.soulSound.soft, 50);
  });
  label();
  (document.querySelector('.site-footer, footer') || document.querySelector('.ws-actions') || document.body).appendChild(btn);
  document.addEventListener('pointerdown', unlock);
  document.addEventListener('keydown', unlock);

  if (window.matchMedia('(pointer: fine)').matches && !calm.matches && !document.getElementById('staffWorkspace')) {
    var dot = document.createElement('i');
    dot.className = 'cursor-dot';
    dot.setAttribute('aria-hidden', 'true');
    document.body.appendChild(dot);
    document.addEventListener('pointermove', function (e) {
      dot.style.opacity = '1';
      dot.style.transform = 'translate(' + e.clientX + 'px,' + e.clientY + 'px)';
    }, { passive: true });
  }
})();

/* Firmenlogo: eine lokale Datei logo.png hat Vorrang, sonst das Bild von Imgur. Lädt keins, bleibt 魂. */
(function () {
  var sources = ['logo.png', 'https://i.imgur.com/yOqm5Xc.png'];
  function place(src) {
    document.querySelectorAll('.emblem-badge, .hero-logo i, .vip-brand, .torii i').forEach(function (el) {
      var img = document.createElement('img');
      img.referrerPolicy = 'no-referrer';
      img.src = src;
      img.alt = el.closest('.torii, .vip-brand') ? '' : 'Soul Sushi Logo';
      img.className = 'brand-logo';
      el.textContent = '';
      el.appendChild(img);
      el.classList.add('has-logo');
    });
    var icon = document.querySelector('link[rel="icon"]');
    if (icon) icon.href = src;
  }
  (function next(i) {
    if (i >= sources.length) return;
    var probe = new Image();
    probe.referrerPolicy = 'no-referrer';
    probe.onload = function () { place(sources[i]); };
    probe.onerror = function () { next(i + 1); };
    probe.src = sources[i];
  })(0);
})();
