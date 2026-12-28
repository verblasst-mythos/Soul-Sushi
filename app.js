
let appState = null;
let cart = [];
let activeCategory = null;
let currentCustomer = null;
let isRegisterMode = false;
let selectedVipTier = '';

document.addEventListener('DOMContentLoaded', async () => {
    const savedCustomer = sessionStorage.getItem('soulSushiCustomer');

    if (savedCustomer) {
        try {
            currentCustomer = JSON.parse(savedCustomer);
            updateCustomerNavUI();
        } catch (err) {
            console.error('Fehler beim Laden des Kundenkontos:', err);
            sessionStorage.removeItem('soulSushiCustomer');
        }
    }

    await fetchAppState();

    if (currentCustomer) {
        await refreshCurrentCustomer();
        notifyVipStatus();
        setInterval(refreshCurrentCustomer, 5 * 60 * 1000);
    }
    setInterval(() => { if (!document.hidden) fetchAppState(); }, 5000);
});

async function fetchAppState() {
    try {
        const res = await fetch('/api/state');

        if (!res.ok) {
            throw new Error('Fehler beim Laden des States');
        }

        appState = await res.json();

        const discordAnchor = document.getElementById('discordInviteAnchor');

        if (discordAnchor) {
            const invite = appState && appState.status
                ? String(appState.status.discordInvite || '').trim()
                : '';

            if (invite && /^https:\/\/(discord\.gg|discord\.com\/invite)\//i.test(invite)) {
                discordAnchor.href = invite;
                discordAnchor.style.display = 'inline-block';
            } else {
                discordAnchor.removeAttribute('href');
                discordAnchor.style.display = 'none';
            }
        }

        if (currentCustomer && appState.customers) {
            const updated = appState.customers.find(
                c => String(c.id) === String(currentCustomer.id)
            );

            if (updated) {
                currentCustomer = updated;
                sessionStorage.setItem(
                    'soulSushiCustomer',
                    JSON.stringify(currentCustomer)
                );
                updateCustomerNavUI();
            }
        }

        renderFrontend();

    } catch (err) {
        console.error('Fehler beim Laden des States:', err);
    }
}

function renderFrontend() {
    if (!appState) return;

    const badge = document.getElementById('shopStatusBadge');
    const statusText = document.getElementById('shopStatusText');
    const heroStatusSpan = document.getElementById('heroStatusSpan');
    const heroActiveStaff = document.getElementById('heroActiveStaff');
    const heroWorkload = document.getElementById('heroWorkload');

    const isOpen = appState.status.isOpen;

    if (badge) {
        badge.className = isOpen
            ? 'status-badge open'
            : 'status-badge closed';
    }

    if (statusText) {
        statusText.textContent = isOpen ? 'GEÖFFNET' : 'GESCHLOSSEN';
    }

    if (heroStatusSpan) {
        heroStatusSpan.textContent = isOpen ? 'GEÖFFNET' : 'GESCHLOSSEN';
        heroStatusSpan.previousElementSibling?.classList.toggle('closed', !isOpen);
    }

    const activeStaffCount = appState.staff.filter(s => s.onDuty).length;

    if (heroActiveStaff) {
        heroActiveStaff.textContent = `${activeStaffCount} im Dienst`;
    }

    if (heroWorkload) {
        heroWorkload.textContent = appState.status.workload;
    }

    renderMenu();
    renderTeam();
    renderNewsAndJobs();
    updateCartCount();
}

// Favoriten werden nur auf diesem Gerät gespeichert
const FAV_TAB = '♡ Favoriten';
let favs = [];
try { favs = JSON.parse(localStorage.getItem('soulFavs') || '[]').map(String); } catch (e) { favs = []; }
let menuSig = '';

const euro = v => Number(v || 0).toFixed(2).replace('.', ',') + ' €';

function dishImage(d) {
    const norm = v => String(v).replace(/\s+/g, ' ').trim().toLowerCase();
    const own = Object.entries(window.SOUL_BILDER || {}).find(([name]) => norm(name) === norm(d.name))?.[1];
    const kanji = { 'Hauptspeisen': '膳', 'Getränke': '茶', 'Nachspeisen': '甘' }[d.category] || '鮨';
    return `<span class="dish-kanji" aria-hidden="true">${kanji}</span>` +
        (own ? `<img src="${escHtml(own)}" alt="${escHtml(d.name)}" loading="lazy" onerror="this.remove()">` : '');
}

function favButton(d) {
    const on = favs.includes(String(d.id));
    return `<button type="button" class="fav-btn${on ? ' on' : ''}" aria-pressed="${on}" aria-label="Favorit: ${escHtml(d.name)}" onclick="toggleFav(${Number(d.id)})">${on ? '♥' : '♡'}</button>`;
}

function toggleFav(id) {
    const k = String(id);
    favs = favs.includes(k) ? favs.filter(f => f !== k) : [...favs, k];
    try { localStorage.setItem('soulFavs', JSON.stringify(favs)); } catch (e) {}
    renderMenu();
}

function renderMenu() {
    const tabs = document.getElementById('menuTabsContainer');
    const grid = document.getElementById('menuGridContainer');
    if (!tabs || !grid) return;

    const categories = [...new Set(appState.menu.map(m => m.category))];
    const favDishes = appState.menu.filter(m => favs.includes(String(m.id)));
    if (favDishes.length) categories.push(FAV_TAB);
    if (!categories.includes(activeCategory)) activeCategory = categories[0] || null;
    const dishes = activeCategory === FAV_TAB ? favDishes : appState.menu.filter(m => m.category === activeCategory);

    // Nur neu zeichnen, wenn sich etwas geändert hat (der Stand wird alle 5 s abgefragt)
    const sig = JSON.stringify([categories, activeCategory, dishes, favs]);
    if (sig === menuSig) return;
    menuSig = sig;

    tabs.innerHTML = categories.map(cat => `
        <button type="button" class="btn-nav-outline ${cat === activeCategory ? 'active' : ''}" aria-pressed="${cat === activeCategory}"
            data-cat="${escHtml(cat)}" onclick="selectMenuCategory(this.dataset.cat)">${escHtml(cat)}</button>`).join('');

    grid.innerHTML = dishes.map(d => `
        <article class="dish-card">
            <div class="dish-media">
                <button type="button" class="dish-open" aria-label="Details zu ${escHtml(d.name)}" onclick="openDish(${Number(d.id)})">${dishImage(d)}</button>
                ${favButton(d)}
            </div>
            <div class="dish-top"><h4>${escHtml(d.name)}</h4><strong class="dish-price">${euro(d.price)}</strong></div>
            <p class="dish-desc">${escHtml(d.desc || '')}</p>
            <div class="dish-actions">
                <div class="qty-stepper" role="group" aria-label="Menge ${escHtml(d.name)}">
                    <button type="button" class="qty-btn" aria-label="Weniger" onclick="changeMenuQty(${Number(d.id)}, -1)">−</button>
                    <span class="qty-val" id="menuQty-${Number(d.id)}">${menuQty[d.id] || 1}</span>
                    <button type="button" class="qty-btn" aria-label="Mehr" onclick="changeMenuQty(${Number(d.id)}, 1)">+</button>
                </div>
                <button type="button" class="btn-red" onclick="addToCart(${Number(d.id)}); flyToCart(this)">In den Warenkorb</button>
            </div>
        </article>`).join('');
}

function openDish(id) {
    const d = appState.menu.find(m => m.id === id);
    const box = document.getElementById('dishDetail');
    if (!d || !box) return;
    box.innerHTML = `
        <div class="dish-media">${dishImage(d)}</div>
        <h3 id="dishDetailTitle">${escHtml(d.name)}</h3>
        <p class="dish-desc">${escHtml(d.desc || '')}</p>
        <strong class="dish-price">${euro(d.price)}</strong>
        <div class="dish-actions">
            <div class="qty-stepper" role="group" aria-label="Menge">
                <button type="button" class="qty-btn" aria-label="Weniger" onclick="detailQty(${Number(id)}, -1)">−</button>
                <span class="qty-val" id="detailQtyVal">${menuQty[id] || 1}</span>
                <button type="button" class="qty-btn" aria-label="Mehr" onclick="detailQty(${Number(id)}, 1)">+</button>
            </div>
            <button type="button" class="btn-red" onclick="addToCart(${Number(id)}); closeDish()">In den Warenkorb</button>
        </div>
        <button type="button" class="btn-nav-outline full-width" onclick="closeDish()">Schließen</button>`;
    document.getElementById('dishModal').classList.add('open');
    box.querySelector('.btn-red').focus();
}

function detailQty(id, delta) {
    changeMenuQty(id, delta);
    document.getElementById('detailQtyVal').textContent = menuQty[id];
}

function closeDish() {
    document.getElementById('dishModal').classList.remove('open');
}

function flyToCart(from) {
    const to = document.getElementById('cartCount');
    if (!to || !from.animate || matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    const a = from.getBoundingClientRect(), b = to.getBoundingClientRect();
    const dot = document.createElement('i');
    dot.className = 'fly-dot';
    document.body.appendChild(dot);
    dot.animate([
        { transform: `translate(${a.left + a.width / 2}px, ${a.top}px)` },
        { transform: `translate(${b.left}px, ${b.top}px) scale(.4)` }
    ], { duration: 600, easing: 'ease-in' }).onfinish = () => dot.remove();
}

document.addEventListener('keydown', e => {
    if (e.key !== 'Escape') return;
    closeDish();
    closeCartModal();
    closeCustomerAuthModal();
});

const menuQty = {};

function changeMenuQty(id, delta) {
    const q = Math.max(1, Math.min(99, (menuQty[id] || 1) + delta));
    menuQty[id] = q;
    const el = document.getElementById('menuQty-' + id);
    if (el) el.textContent = q;
}

function selectMenuCategory(cat) {
    activeCategory = cat;
    renderMenu();
}

function renderTeam() {
    const teamContainer = document.getElementById('teamGridContainer');

    if (!teamContainer) return;

    teamContainer.innerHTML = appState.staff.map(s => `
        <div class="team-card">
            <div class="team-photo">
                <img
                    src="${escHtml(s.avatar || 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&w=300&q=80')}"
                    alt="${escHtml(s.name)}"
                    loading="lazy"
                >
                <span class="team-duty ${s.onDuty ? 'on' : 'off'}">${s.onDuty ? 'Im Dienst' : 'Frei'}</span>
            </div>
            <div class="team-info">
                <span class="team-role">${escHtml(s.role)}</span>
                <h4>${escHtml(s.name)}</h4>
            </div>
        </div>
    `).join('');
}

function addToCart(id) {
    if (currentCustomer && currentCustomer.hasHausverbot) {
        return showToast('❌ Du hast Hausverbot und kannst keine Bestellung aufgeben.');
    }

    const item = appState.menu.find(m => m.id === id);

    if (!item) return;

    const amount = menuQty[id] || 1;
    const existing = cart.find(c => c.id === id);

    if (existing) {
        existing.qty = Math.min(99, existing.qty + amount);
    } else {
        cart.push({ ...item, qty: amount });
    }

    menuQty[id] = 1;
    const qtyEl = document.getElementById('menuQty-' + id);
    if (qtyEl) qtyEl.textContent = 1;

    updateCartCount();
    showToast(`✅ ${amount}x ${item.name} zum Warenkorb hinzugefügt`);
}

function updateCartCount() {
    const count = cart.reduce((sum, i) => sum + i.qty, 0);
    const el = document.getElementById('cartCount');

    if (el) {
        el.textContent = count;
    }
}

function openCartModal() {
    const modal = document.getElementById('cartModal');
    const list = document.getElementById('cartItemsList');
    const totalEl = document.getElementById('cartModalTotal');

    if (!modal || !list || !totalEl) return;

    let total = 0;

    list.innerHTML = cart.length === 0
        ? '<p class="cart-empty">Dein Warenkorb ist leer.</p>'
        : cart.map(i => {
            total += i.price * i.qty;
            return `
                <div class="cart-row">
                    <div class="cart-name"><strong>${escHtml(i.name)}</strong><span>${euro(i.price)} / Stück</span></div>
                    <strong>${euro(i.price * i.qty)}</strong>
                    <div class="qty-stepper" role="group" aria-label="Menge ${escHtml(i.name)}">
                        <button type="button" class="qty-btn" aria-label="Weniger" onclick="changeCartQty(${Number(i.id)}, -1)">−</button>
                        <span class="qty-val">${i.qty}</span>
                        <button type="button" class="qty-btn" aria-label="Mehr" onclick="changeCartQty(${Number(i.id)}, 1)">+</button>
                    </div>
                    <button type="button" class="cart-remove" aria-label="${escHtml(i.name)} entfernen" onclick="removeFromCart(${Number(i.id)})">Entfernen</button>
                </div>`;
        }).join('');

    const discountPercent = (
        currentCustomer && currentCustomer.discount
    ) ? currentCustomer.discount : 0;

    const finalTotal = total * (1 - discountPercent / 100);

    if (discountPercent > 0) {
        totalEl.innerHTML = `
            <span style="text-decoration: line-through; color: #888; font-size: 13px; margin-right: 8px;">
                ${total.toFixed(2).replace('.', ',')} €
            </span>
            ${finalTotal.toFixed(2).replace('.', ',')} €
            <small style="color: #2ecc71; font-size: 11px;">
                (${discountPercent}% VIP-Rabatt)
            </small>
        `;
    } else {
        totalEl.textContent = `${total.toFixed(2).replace('.', ',')} €`;
    }

    const nameEl = document.getElementById('orderName');
    if (nameEl && !nameEl.value && currentCustomer && currentCustomer.username) nameEl.value = currentCustomer.username;

    modal.classList.add('open');
}

function changeCartQty(id, delta) {
    const item = cart.find(i => i.id === id);
    if (!item) return;
    item.qty += delta;
    if (item.qty <= 0) return removeFromCart(id);
    item.qty = Math.min(99, item.qty);
    updateCartCount();
    openCartModal();
}

function removeFromCart(id) {
    cart = cart.filter(i => i.id !== id);
    updateCartCount();
    openCartModal();
}

function closeCartModal() {
    const modal = document.getElementById('cartModal');

    if (modal) {
        modal.classList.remove('open');
    }
}

async function checkoutOrder() {
    if (currentCustomer && currentCustomer.hasHausverbot) {
        return showToast('❌ Du hast Hausverbot.');
    }

    if (cart.length === 0) {
        return showToast('Warenkorb ist leer');
    }

    const rawTotal = cart.reduce(
        (sum, i) => sum + (i.price * i.qty),
        0
    );

    const discountPercent = (
        currentCustomer && currentCustomer.discount
    ) ? currentCustomer.discount : 0;

    const total = rawTotal * (1 - discountPercent / 100);

    const val = id => ((document.getElementById(id) || {}).value || '').trim();
    const delivery = {
        name: val('orderName'),
        zip: val('orderZip'),
        phone: val('orderPhone'),
        notes: val('orderNotes')
    };

    if (!delivery.name) return showToast('Bitte deinen Namen angeben');
    if (!/^\d{1,10}$/.test(delivery.zip)) return showToast('Bitte eine gültige PLZ angeben');
    if (delivery.phone.replace(/\D/g, '').length < 1) return showToast('Bitte eine Telefonnummer angeben');

    const res = await fetch('/api/orders', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            customer: currentCustomer
                ? currentCustomer.username
                : delivery.name,
            table: 'Lieferung / Abholung',
            delivery,
            items: cart,
            total: total
        })
    });

    if (!res.ok) {
        let msg = 'Bestellung konnte nicht gesendet werden';
        try { msg = (await res.json()).error || msg; } catch (e) {}
        return showToast('❌ ' + msg);
    }

    cart = [];
    updateCartCount();
    ['orderName', 'orderZip', 'orderPhone', 'orderNotes'].forEach(id => {
        const el = document.getElementById(id);
        if (el) el.value = '';
    });
    closeCartModal();
    showToast('🎉 Bestellung erfolgreich abgesendet!');
}

function openReservationModal() {
    if (currentCustomer && currentCustomer.hasHausverbot) {
        return showToast('❌ Du hast Hausverbot.');
    }

    const modal = document.getElementById('reservationModal');

    initReservationMap();

    if (modal) {
        modal.classList.add('open');
    }
}

function closeReservationModal() {
    const modal = document.getElementById('reservationModal');

    if (modal) {
        modal.classList.remove('open');
    }
}

async function submitReservation(event) {
    event.preventDefault();

    if (currentCustomer && currentCustomer.hasHausverbot) {
        return showToast('❌ Hausverbot');
    }

    const name = document.getElementById('resName').value.trim();
    const guests = parseInt(
        document.getElementById('resGuests').value,
        10
    );

    const date = document.getElementById('resDate').dataset.iso || '';
    const time = document.getElementById('resTime').value.trim();
    const type = document.getElementById('resType').value;
    const phone = document.getElementById('resPhone').value.trim();
    const notes = document.getElementById('resNotes').value.trim();
    const tables = window.FloorPlan ? FloorPlan.selected() : [];

    if (
        !name ||
        !date ||
        !time ||
        !phone ||
        !Number.isInteger(guests) ||
        guests < 1
    ) {
        return showToast('❌ Bitte überprüfe deine Reservierungsdaten.');
    }

    if (tables.length && tables[0].charAt(0) === 'B') {
        const seatsChosen = tables.length;
        if (seatsChosen < guests) {
            return showToast(`❌ Für ${guests} Personen brauchst du ${guests} Barhocker (gewählt: ${seatsChosen}).`);
        }
    }

    try {
        const response = await fetch('/api/reservations', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json'
            },
            body: JSON.stringify({
                name,
                guests,
                date,
                time,
                type,
                phone,
                notes,
                tables
            })
        });

        const result = await response.json();

        if (!response.ok || result.error) {
            throw new Error(
                result.error || 'Reservierung fehlgeschlagen'
            );
        }

        closeReservationModal();
        showToast('📅 Reservierung erfolgreich gesendet!');

        document.getElementById('resName').value = '';
        document.getElementById('resPhone').value = '';
        document.getElementById('resNotes').value = '';
        if (window.resetDatePick) window.resetDatePick('resDate');
        if (window.FloorPlan) FloorPlan.reset();
        updateTakenTables();

    } catch (error) {
        console.error('Reservierungsfehler:', error);
        showToast('❌ Reservierungsfehler: ' + error.message);
    }
}

// VIP Antrag Funktionen

function openVipApplyModal(tier) {
    console.log('VIP-Button geklickt für:', tier);

    if (!currentCustomer) {
        showToast('🔑 Bitte logge dich zuerst ein, um VIP zu beantragen.');
        openCustomerAuthModal();
        return;
    }

    if (currentCustomer.hasHausverbot) {
        showToast('❌ Du hast Hausverbot und kannst keine Anträge stellen.');
        return;
    }

    selectedVipTier = tier;

    const titleEl = document.getElementById('vipApplyTitle');
    const tierEl = document.getElementById('vipApplyTier');
    const modalEl = document.getElementById('vipApplyModal');

    if (titleEl) {
        titleEl.textContent = `${tier} beantragen`;
    }

    if (tierEl) {
        tierEl.value = tier;
    }

    if (modalEl) {
        modalEl.classList.add('open');
    } else {
        console.error('Fehler: #vipApplyModal wurde im HTML nicht gefunden!');
        showToast('❌ Fehler: Modal in HTML nicht gefunden.');
    }
}

function closeVipApplyModal() {
    const modalEl = document.getElementById('vipApplyModal');

    if (modalEl) {
        modalEl.classList.remove('open');
    }
}

async function submitVipApplication(event) {
    event.preventDefault();

    const phoneInput = document.getElementById('vipApplyPhone');
    const phone = phoneInput ? phoneInput.value.trim() : '';

    if (!phone || !currentCustomer) return;

    try {
        const res = await fetch('/api/vip/apply', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                username: currentCustomer.username,
                phone: phone,
                tier: selectedVipTier
            })
        });

        if (!res.ok) {
            throw new Error('Fehler');
        }

        closeVipApplyModal();

        showToast(
            '🎉 VIP-Antrag erfolgreich eingereicht! Die Leitungsebene wurde informiert.'
        );

        if (phoneInput) {
            phoneInput.value = '';
        }

    } catch (err) {
        console.error('VIP-Antragsfehler:', err);
        showToast('❌ Fehler beim Einreichen.');
    }
}

// VIP-Laufzeit: Anzeige und Erinnerung
const VIP_WARN_DAYS = 7;

function vipDaysLeft(c) {
    if (!c || !c.vipUntil || !c.vipStatus || c.vipStatus === 'Kein') return null;
    return Math.ceil((Number(c.vipUntil) - Date.now()) / 86400000);
}

function renderVipInfo() {
    const row = document.getElementById('profileVipUntilRow');
    const span = document.getElementById('profileVipUntil');
    const note = document.getElementById('profileVipNotice');
    if (!row || !note || !currentCustomer) return;
    const days = vipDaysLeft(currentCustomer);
    row.style.display = days === null ? 'none' : '';
    if (days !== null) span.textContent = new Date(Number(currentCustomer.vipUntil)).toLocaleDateString('de-DE');
    let msg = '';
    if (days !== null && days <= VIP_WARN_DAYS) {
        msg = days <= 1 ? '⏳ Dein VIP läuft heute oder morgen ab.' : `⏳ Dein VIP läuft in ${days} Tagen ab.`;
        msg += ' Beantrage rechtzeitig eine Verlängerung im VIP Club.';
    } else if (currentCustomer.vipExpiredTier) {
        msg = `Dein ${currentCustomer.vipExpiredTier} ist abgelaufen. Im VIP Club kannst du ihn neu beantragen.`;
    }
    note.textContent = msg;
    note.style.display = msg ? '' : 'none';
    renderDashboard();
}

// Kunden-Dashboard: zeigt nur Daten, die das System wirklich liefert
function renderDashboard() {
    const c = currentCustomer;
    const card = document.getElementById('dashCard');
    if (!c || !card) return;
    const set = (id, v) => { const el = document.getElementById(id); if (el) el.textContent = v; };
    const tier = c.vipStatus && c.vipStatus !== 'Kein' ? c.vipStatus : '';
    const names = ['silver', 'gold', 'black'];
    const rank = names.findIndex(x => tier.toLowerCase().startsWith(x));
    const hour = new Date().getHours();
    set('profileUsernameTitle', `${hour < 11 ? 'Guten Morgen' : hour < 18 ? 'Guten Tag' : 'Guten Abend'}, ${c.username}`);
    const honor = tier === 'D’Antonio Special';
    card.className = 'dash-card ' + (honor ? 'dantonio' : names[rank] || (tier ? 'silver' : 'none'));
    set('dashKanji', ['銀', '金', '黒'][rank] || '魂');
    set('dashTier', tier || 'Noch kein VIP');
    set('dashName', c.username);
    set('profileVipBadge', tier || 'Kein VIP');
    set('profileStammBadge', c.isStammkunde ? 'Ja' : 'Nein');
    set('profileDiscount', `${c.discount || 0} %`);
    set('statDiscount', `${c.discount || 0} %`);
    const days = vipDaysLeft(c);
    set('statDays', days === null ? '–' : Math.max(days, 0));
    set('statFavs', appState ? appState.menu.filter(m => favs.includes(String(m.id))).length : 0);

    const perks = document.getElementById('dashPerks');
    const source = (honor || rank >= 0) && document.querySelector(`#vip .vip-card.${honor ? 'dantonio' : names[rank]} .vip-features`);
    perks.innerHTML = source ? source.innerHTML : '<li>Mit VIP erhältst du Rabatte und exklusive Vorteile.</li>';

    document.getElementById('dashLadder').innerHTML = names.map((x, i) => {
        const el = document.querySelector(`#vip .vip-card.${x}`);
        if (!el) return '';
        const name = el.querySelector('h3').textContent;
        const price = el.querySelector('.vip-price').textContent;
        const action = i === rank ? '<em>Deine Stufe</em>'
            : (!honor && i > rank && !c.hasHausverbot ? `<button type="button" class="btn-nav-outline" data-tier="${escHtml(name)}" onclick="closeCustomerAuthModal(); openVipApplyModal(this.dataset.tier)">Beantragen</button>` : '');
        return `<li class="${x}${i === rank ? ' current' : ''}"><span><b>${escHtml(name)}</b><small>${escHtml(price)}</small></span>${action}</li>`;
    }).join('');

    const list = appState ? appState.menu.filter(m => favs.includes(String(m.id))) : [];
    document.getElementById('dashFavs').innerHTML = list.length
        ? list.map(m => `<li><span><b>${escHtml(m.name)}</b><small>${euro(m.price)}</small></span><button type="button" class="btn-nav-outline" onclick="addToCart(${Number(m.id)})">+ Warenkorb</button></li>`).join('')
        : '<li><small>Markiere Gerichte mit ♡, dann erscheinen sie hier.</small></li>';
}

function notifyVipStatus() {
    if (!currentCustomer) return;
    const days = vipDaysLeft(currentCustomer);
    let msg = '';
    let key = '';
    if (days !== null && days <= VIP_WARN_DAYS) {
        msg = `⏳ Dein ${currentCustomer.vipStatus} läuft in ${Math.max(days, 0)} Tag(en) ab. Beantrage rechtzeitig eine Verlängerung.`;
        key = 'warn' + currentCustomer.vipUntil;
    } else if (currentCustomer.vipExpiredTier) {
        msg = `Dein ${currentCustomer.vipExpiredTier} ist abgelaufen.`;
        key = 'exp' + currentCustomer.vipExpiredTier;
    }
    if (!msg) return;
    try {
        if (sessionStorage.getItem('soulSushiVipNote') === key) return;
        sessionStorage.setItem('soulSushiVipNote', key);
    } catch (e) { /* ignorieren */ }
    showToast(msg);
}

// Kundenkonto neu laden (VIP kann inzwischen abgelaufen oder verlängert sein)
async function refreshCurrentCustomer() {
    let pw = '';
    try { pw = sessionStorage.getItem('soulSushiPw') || ''; } catch (e) { /* ignorieren */ }
    if (!currentCustomer || !pw) return;
    try {
        const res = await fetch('/api/customer/login', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ username: currentCustomer.username, password: pw })
        });
        const data = await res.json();
        if (res.ok && data.customer) {
            currentCustomer = data.customer;
            sessionStorage.setItem('soulSushiCustomer', JSON.stringify(currentCustomer));
            updateCustomerNavUI();
            renderVipInfo();
        }
    } catch (e) { /* offline: alten Stand behalten */ }
}

// Kunden-Auth & Profil

function openCustomerAuthModal() {
    if (currentCustomer) {
        document.getElementById('profileUsernameTitle').textContent =
            `Konto: ${currentCustomer.username}`;

        document.getElementById('profileVipBadge').textContent =
            currentCustomer.vipStatus || 'Kein';

        document.getElementById('profileStammBadge').textContent =
            currentCustomer.isStammkunde ? 'Ja' : 'Nein';

        const hvBadge = document.getElementById('profileHausverbotBadge');

        if (currentCustomer.hasHausverbot) {
            hvBadge.textContent = 'JA (HAUSVERBOT AKTIV)';
            hvBadge.style.color = '#c82333';
        } else {
            hvBadge.textContent = 'Nein';
            hvBadge.style.color = '#2ecc71';
        }

        document.getElementById('profileDiscount').textContent =
            `${currentCustomer.discount || 0} %`;

        renderVipInfo();

        document.getElementById('customerProfileModal').classList.add('open');
        refreshCurrentCustomer();

        loadMyAppointments();

    } else {
        document.getElementById('customerAuthModal').classList.add('open');
    }
}

function closeCustomerAuthModal() {
    const authModal = document.getElementById('customerAuthModal');
    const profileModal = document.getElementById('customerProfileModal');

    if (authModal) {
        authModal.classList.remove('open');
    }

    if (profileModal) {
        profileModal.classList.remove('open');
    }
}

function toggleAuthMode() {
    isRegisterMode = !isRegisterMode;

    document.getElementById('authModalTitle').textContent =
        isRegisterMode ? 'Konto registrieren' : 'Anmelden';

    document.getElementById('authSubmitBtn').textContent =
        isRegisterMode ? 'REGISTRIEREN' : 'EINLOGGEN';

    document.getElementById('authSwitchBtn').textContent =
        isRegisterMode
            ? 'Bereits ein Konto? Hier anmelden'
            : 'Noch kein Konto? Hier registrieren';
}

async function handleCustomerAuth(event) {
    event.preventDefault();

    const username = document.getElementById('authUsername').value.trim();
    const password = document.getElementById('authPassword').value.trim();

    const endpoint = isRegisterMode
        ? '/api/customer/register'
        : '/api/customer/login';

    try {
        const res = await fetch(endpoint, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ username, password })
        });

        const data = await res.json();

        if (!res.ok) {
            throw new Error(data.error || 'Fehler');
        }

        currentCustomer = data.customer;

        if (currentCustomer.hasHausverbot) {
            showToast('⚠️ Achtung: Für dieses Konto besteht ein Hausverbot!');
        }

        sessionStorage.setItem(
            'soulSushiCustomer',
            JSON.stringify(currentCustomer)
        );

        try { sessionStorage.setItem('soulSushiPw', password); } catch (e) {}

        closeCustomerAuthModal();
        updateCustomerNavUI();

        showToast(`🎉 Willkommen, ${currentCustomer.username}!`);
        setTimeout(notifyVipStatus, 3000);

    } catch (err) {
        const errEl = document.getElementById('authErrorMsg');

        if (errEl) {
            errEl.textContent = err.message;
            errEl.style.display = 'block';
        }
    }
}

function customerLogout() {
    currentCustomer = null;

    sessionStorage.removeItem('soulSushiCustomer');

    try { sessionStorage.removeItem('soulSushiPw'); } catch (e) {}

    closeCustomerAuthModal();
    updateCustomerNavUI();

    showToast('Erfolgreich abgemeldet');
}

function updateCustomerNavUI() {
    const btn = document.getElementById('customerNavBtn');

    if (btn) {
        if (currentCustomer) {
            const label = currentCustomer.hasHausverbot
                ? '🚫 (Hausverbot)'
                : (
                    currentCustomer.vipStatus &&
                    currentCustomer.vipStatus !== 'Kein'
                        ? currentCustomer.vipStatus
                        : 'Kunde'
                );

            btn.textContent =
                `👤 ${currentCustomer.username} (${label})`;

            btn.style.borderColor = currentCustomer.hasHausverbot
                ? '#c82333'
                : '#2ecc71';

            btn.style.color = currentCustomer.hasHausverbot
                ? '#c82333'
                : '#2ecc71';

        } else {
            btn.textContent = '🔑 Kunden-Login';
            btn.style.borderColor = '';
            btn.style.color = '';
        }
    }
}

function showToast(msg) {
    const t = document.getElementById('toast');

    if (!t) return;

    t.textContent = msg;
    t.style.display = 'block';

    setTimeout(() => {
        t.style.display = 'none';
    }, 3500);
}


// Termine

function customerPw() {
    try { return sessionStorage.getItem('soulSushiPw') || ''; } catch (e) { return ''; }
}

function escHtml(v) {
    return String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

function applyForJob(title) {
    openAppointmentModal();
    const modal = document.getElementById('appointmentModal');
    const concern = document.getElementById('apptConcern');
    if (modal && modal.classList.contains('open') && concern) {
        concern.value = `Bewerbung: ${title}`;
    }
}

function openAppointmentModal(event) {
    if (event) event.preventDefault();

    if (!currentCustomer) {
        showToast('🔑 Bitte logge dich zuerst ein, um einen Termin zu vereinbaren.');
        openCustomerAuthModal();
        return;
    }

    if (currentCustomer.hasHausverbot) {
        showToast('❌ Du hast Hausverbot und kannst keine Termine anfragen.');
        return;
    }

    const nameEl = document.getElementById('apptName');
    if (nameEl && !nameEl.value && currentCustomer) nameEl.value = currentCustomer.username;

    document.getElementById('appointmentModal').classList.add('open');
}

function closeAppointmentModal() {
    document.getElementById('appointmentModal').classList.remove('open');
}

async function submitAppointment(event) {
    event.preventDefault();

    const body = {
        name: document.getElementById('apptName').value.trim(),
        concern: document.getElementById('apptConcern').value.trim(),
        date: document.getElementById('apptDateInput').dataset.iso || '',
        time: document.getElementById('apptTimeInput').value,
        phone: document.getElementById('apptPhone').value.trim()
    };

    if (!currentCustomer) {
        closeAppointmentModal();
        showToast('🔑 Bitte logge dich zuerst ein.');
        openCustomerAuthModal();
        return;
    }

    body.username = currentCustomer.username;
    body.password = customerPw();

    try {
        const res = await fetch('/api/appointments', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(body)
        });
        const data = await res.json();

        if (!res.ok) throw new Error(data.error || 'Fehler');

        closeAppointmentModal();
        event.target.reset();
        if (window.resetDatePick) window.resetDatePick('apptDateInput');

        showToast('📅 Termin angefragt – Status siehst du in deinem Kundenkonto.');
    } catch (err) {
        showToast('❌ ' + err.message);
    }
}

async function loadMyAppointments() {
    const box = document.getElementById('profileAppointments');
    if (!box || !currentCustomer) return;

    box.innerHTML = '<p style="color:#888; font-size:13px;">Lade …</p>';

    try {
        const res = await fetch('/api/appointments/mine', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ username: currentCustomer.username, password: customerPw() })
        });
        const data = await res.json();

        if (!res.ok) throw new Error(data.error || 'Fehler');

        const colors = { 'In Bearbeitung': '#a3a2b0', 'Akzeptiert': '#86b99a', 'Abgelehnt': '#e8574a', 'Verschoben': '#f0b866' };
        const list = data.appointments || [];
        const stat = document.getElementById('statAppts');
        if (stat) stat.textContent = list.length;

        box.innerHTML = list.length === 0
            ? '<p style="color:#888; font-size:13px;">Noch keine Termine.</p>'
            : list.map(a => `
                <div style="background: rgba(241,233,218,.04); border: 1px solid rgba(241,233,218,.1); border-radius: 3px; padding: 10px 12px; margin-bottom: 8px; font-size: 13px;">
                    <div style="display:flex; justify-content:space-between; gap:10px;">
                        <strong>${escHtml(a.concern)}</strong>
                        <strong style="color:${colors[a.status] || '#aaa'}; white-space:nowrap;">${escHtml(a.status)}</strong>
                    </div>
                    <div style="color:#aaa; margin-top:4px;">${a.status === 'Verschoben'
                        ? `Verschoben auf <strong style="color:#f0b866;">📅 ${escHtml(fmtDate(a.date))} · 🕒 ${escHtml(a.time)}</strong><br>vorher: ${escHtml(fmtDate(a.origDate))} ${escHtml(a.origTime)}`
                        : `📅 ${escHtml(fmtDate(a.date))} · 🕒 ${escHtml(a.time)}`}</div>
                </div>
            `).join('');
    } catch (err) {
        box.innerHTML = `<p style="color:#c82333; font-size:13px;">${escHtml(err.message)}</p>`;
    }
}

function renderNewsAndJobs() {
    const news = (appState.news || []).slice().sort((a, b) =>
        (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0) || Number(b.createdAt || 0) - Number(a.createdAt || 0));
    const nSec = document.getElementById('news'), nGrid = document.getElementById('newsGrid');
    if (nSec && nGrid) {
        nSec.hidden = news.length === 0;
        const sig = JSON.stringify(news);
        if (nGrid.dataset.sig !== sig) {
            nGrid.dataset.sig = sig;
            nGrid.innerHTML = news.map(n => {
                const d = n.createdAt ? new Date(Number(n.createdAt)).toLocaleDateString('de-DE') : '';
                return `<article class="news-card${n.pinned ? ' pinned' : ''}">
                    <div class="news-meta">${n.pinned ? '📌 Angepinnt' : escHtml(d)}</div>
                    <h3>${escHtml(n.title)}</h3>
                    <p>${escHtml(n.text).replace(/\n/g, '<br>')}</p></article>`;
            }).join('');
        }
    }
    const open = !!(appState.status && appState.status.applicationsOpen);
    const banner = document.getElementById('applyBanner'), jGrid = document.getElementById('jobsGrid');
    const invite = String((appState.status && appState.status.discordInvite) || '').trim();
    const jobs = appState.jobs || [];
    if (banner) {
        banner.className = 'apply-banner ' + (open ? 'open' : 'closed');
        banner.innerHTML = open
            ? '<strong>Bewerbungsphase offen</strong><span>Wir suchen Verstärkung – bewirb dich jetzt.</span>'
            : '<strong>Bewerbungsphase geschlossen</strong><span>Aktuell nehmen wir keine Bewerbungen an. Schau bald wieder vorbei.</span>';
    }
    if (jGrid) {
        const sig = JSON.stringify([jobs, open, invite]);
        if (jGrid.dataset.sig === sig) return;
        jGrid.dataset.sig = sig;
        jGrid.innerHTML = jobs.length ? jobs.map(j => `<article class="job-card">
            <div class="news-meta">${escHtml(j.type || '')}</div>
            <h3>${escHtml(j.title)}</h3>
            ${j.description ? `<p>${escHtml(j.description).replace(/\n/g, '<br>')}</p>` : ''}
            ${j.requirements ? `<h4>Voraussetzungen</h4><p>${escHtml(j.requirements).replace(/\n/g, '<br>')}</p>` : ''}
            ${open
                ? `<button type="button" class="btn-red" data-job="${escHtml(j.title)}" onclick="applyForJob(this.dataset.job)">Jetzt bewerben</button>`
                : '<span class="job-hint">Bewerbung aktuell nicht möglich</span>'}
        </article>`).join('') : '<p class="job-hint">Derzeit sind keine Stellen ausgeschrieben.</p>';
    }
}

// 2026-11-17 -> 17.11.2026
function fmtDate(iso) {
    var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(iso || ''));
    return m ? m[3] + '.' + m[2] + '.' + m[1] : String(iso || '');
}


// Raumplan der Reservierung

let resMapReady = false;
let takenReq = 0;

function initReservationMap() {
    if (resMapReady || !window.FloorPlan) return;
    const box = document.getElementById('resMap');
    if (!box) return;
    resMapReady = true;

    FloorPlan.init(box, function () {
        // Bereich folgt dem gewählten Tisch
        const type = document.getElementById('resType');
        const area = FloorPlan.areaOfSelection();
        if (type) {
            if (area) { type.value = area; type.disabled = true; }
            else { type.disabled = false; }
        }
    });

    ['resDate', 'resTime', 'resGuests'].forEach(id => {
        const el = document.getElementById(id);
        if (el) {
            el.addEventListener('change', updateTakenTables);
            el.addEventListener('input', updateTakenTables);
        }
    });

    updateTakenTables();
}

async function updateTakenTables() {
    if (!window.FloorPlan) return;

    const date = document.getElementById('resDate').dataset.iso || '';
    const time = document.getElementById('resTime').value.trim();

    if (!date || !time) return FloorPlan.setTaken([], false);

    const mine = ++takenReq;

    try {
        const res = await fetch('/api/tables/taken', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ date, time })
        });
        const data = await res.json();

        if (mine !== takenReq) return; // neuere Anfrage läuft

        FloorPlan.setTaken(res.ok ? (data.taken || []) : [], true);
    } catch (err) {
        if (mine === takenReq) FloorPlan.setTaken([], true);
    }
}
