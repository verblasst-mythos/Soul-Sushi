let appState = null;
let currentUser = null;
let posCart = [];
let uploadedPhotoBase64 = '';
let lastKnownResCount = 0;
let lastKnownOrderCount = 0;

const MANAGEMENT_ONLY_TABS = ['team-photos', 'admin'];

document.addEventListener('DOMContentLoaded', async () => {
    await fetchState();

    if (appState && appState.reservations) {
        lastKnownResCount = appState.reservations.length;
        lastKnownOrderCount = appState.orders.length;
    }

    populateLoginDropdown();
    setInterval(fetchState, 5000);

    const savedUserId = sessionStorage.getItem('soulSushiUserId');

    if (savedUserId && appState && sessionStorage.getItem('soulStaffToken')) {
        const found = appState.staff.find(s => String(s.id) === savedUserId);

        if (found) {
            currentUser = found;
            enterWorkspace();
        }
    }

    const pinInput = document.getElementById('staffPinInput');
    const nameInput = document.getElementById('staffNameInput');

    if (pinInput) {
        pinInput.addEventListener('keydown', (e) => {
            if (e.key === 'Enter') {
                e.preventDefault();
                verifyStaffPin();
            }
        });
    }

    if (nameInput) {
        nameInput.addEventListener('keydown', (e) => {
            if (e.key === 'Enter') {
                e.preventDefault();
                document.getElementById('staffPinInput').focus();
            }
        });
    }
});

async function fetchState() {
    try {
        const res = await fetch('/api/state');
        const newState = await res.json();

        if (!newState || !newState.staff) {
            throw new Error((newState && newState.error) || 'Ungültige Serverantwort');
        }

        checkNewEvents(newState);

        appState = newState;
        populateLoginDropdown();

        if (currentUser) {
            const refreshedUser = appState.staff.find(
                s => String(s.id) === String(currentUser.id)
            );

            if (refreshedUser) currentUser = refreshedUser;

            renderAllViews();
        }

    } catch (err) {
        console.error('Fehler beim Laden:', err);
    }
}

function populateLoginDropdown() {
    // Absichtlich leer: Die Namen der Mitarbeiter werden beim Login nicht vorgeschlagen.
}

function isDeveloperUser(user) {
    return !!user && String(user.role || '').toLowerCase().includes('developer');
}

function isManagementUser(user) {
    if (!user || !appState) return false;
    if (isDeveloperUser(user)) return true;               // Developer sieht und darf alles

    const defaultMgmt = [
        'Geschäftsführung',
        'Manager',
        'Serviceleitung'
    ];

    if (defaultMgmt.includes(user.role)) return true;

    const roleObj = appState.roles.find(r => r.name === user.role);

    return roleObj ? Boolean(roleObj.isManagement) : false;
}

async function verifyStaffPin() {
    const typedName = document.getElementById('staffNameInput').value.trim();
    const pin = document.getElementById('staffPinInput').value.trim();

    if (!typedName || !pin) {
        return showToast('❌ Name und PIN eingeben');
    }

    try {
        const res = await fetch('/api/staff/login', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ name: typedName, pin })
        });

        const data = await res.json();

        if (!res.ok) {
            return showToast('❌ ' + (data.error || 'Login fehlgeschlagen'));
        }

        currentUser = data.member;

        sessionStorage.setItem('soulSushiUserId', currentUser.id);

        document.getElementById('staffPinInput').value = '';
        document.getElementById('staffNameInput').value = '';

        await fetchState();

        const fresh = appState && appState.staff &&
            appState.staff.find(s => String(s.id) === String(currentUser.id));

        if (fresh) currentUser = fresh;

        enterWorkspace();

        showToast(`Willkommen, ${currentUser.name}!`);

    } catch (err) {
        console.error(err);
        showToast('❌ Datenbank nicht erreichbar');
    }
}

function enterWorkspace() {
    document.getElementById('staffLoginScreen').style.display = 'none';
    document.getElementById('staffWorkspace').style.display = 'flex';

    document.getElementById('loggedInUserInfo').textContent =
        `Angemeldet als: ${currentUser.name} · Rang: ${currentUser.role}`;

    const canManage = isManagementUser(currentUser);

    const clockBtn = document.getElementById('tabBtnClock');
    const photosBtn = document.getElementById('tabBtnPhotos');
    const adminBtn = document.getElementById('tabBtnAdmin');

    if (clockBtn) clockBtn.style.display = 'inline-block';
    if (photosBtn) photosBtn.style.display = canManage ? 'inline-block' : 'none';
    if (adminBtn) adminBtn.style.display = canManage ? 'inline-block' : 'none';

    document.getElementById('adminRoleBadge').textContent = currentUser.role;

    renderAllViews();

    switchWorkspaceTab('clock', clockBtn);
}

function logoutStaff() {
    fetch('/api/staff/logout', { method: 'POST' }).catch(() => {});

    currentUser = null;

    sessionStorage.removeItem('soulSushiUserId');

    document.getElementById('staffWorkspace').style.display = 'none';
    document.getElementById('staffLoginScreen').style.display = 'flex';
}

function switchWorkspaceTab(tabId, btn) {
    if (MANAGEMENT_ONLY_TABS.includes(tabId) && !isManagementUser(currentUser)) {
        return showToast('❌ Zugriff nur für die Führungsebene!');
    }

    document.querySelectorAll('.ws-tab').forEach(t => t.classList.remove('active'));
    document.querySelectorAll('.ws-panel').forEach(p => p.classList.remove('active'));

    if (btn) btn.classList.add('active');

    if (tabId === 'advent') loadAdventStaff();
    if (tabId === 'vipchat') { if (isVipBlocked(currentUser)) return showToast('❌ Kein Zugriff auf VIP-Anträge'); loadVipChat(); }
    if (tabId === 'svip') { if (!canEhrenVip(currentUser)) return showToast('❌ Ehren-VIP nur für Manager und Geschäftsführung'); loadSvip(); }

    const target = document.getElementById(`panel-${tabId}`);

    if (target) target.classList.add('active');
}

function switchAdminSub(subId, btn) {
    document.querySelectorAll('.admin-subtab').forEach(t => t.classList.remove('active'));
    document.querySelectorAll('.admin-subpanel').forEach(p => p.classList.remove('active'));

    if (btn) btn.classList.add('active');

    const target = document.getElementById(subId);

    if (target) target.classList.add('active');
}

function closeCustomModal(id) {
    const el = document.getElementById(id);

    if (el) el.classList.remove('open');
}

function getRoleColor(roleName) {
    const r = appState.roles.find(role => role.name === roleName);

    return r ? r.color : '#c82333';
}

function getStaffRevenue(staff) {
    if (!appState || !appState.orders) {
        return { total: 0, day: 0, week: 0, month: 0 };
    }

    const now = new Date();
    const todayStr = now.toISOString().split('T')[0];
    const currentMonth = now.getMonth();
    const currentYear = now.getFullYear();

    let total = 0;
    let day = 0;
    let week = 0;
    let month = 0;

    appState.orders.forEach(o => {
        const isMatch =
            (o.staffId && String(o.staffId) === String(staff.id)) ||
            (o.customer && o.customer.toLowerCase() === staff.name.toLowerCase());

        if (isMatch && o.status !== 'Storniert') {
            const amount = o.total || 0;

            total += amount;

            const oDate = new Date(o.timestamp || Date.now());
            const oDateStr = oDate.toISOString().split('T')[0];

            if (oDateStr === todayStr) day += amount;

            const diffDays = (now - oDate) / (1000 * 60 * 60 * 24);

            if (diffDays <= 7) week += amount;

            if (
                oDate.getMonth() === currentMonth &&
                oDate.getFullYear() === currentYear
            ) {
                month += amount;
            }
        }
    });

    return { total, day, week, month };
}

// ---------- Reservierungen: EIN Raumplan für den gewählten Tag ----------
const resView = { date: null, highlight: [], activeId: null };
let resSig = '';

function resTables(r) {
    return Array.isArray(r.tables) ? r.tables
        : (typeof r.tables === 'string' ? r.tables.split(',').map(x => x.trim()).filter(Boolean) : []);
}

function renderStaffReservations() {
    const box = document.getElementById('staffResList');
    if (!box) return;
    const all = Array.isArray(appState.reservations) ? appState.reservations : [];
    const sig = JSON.stringify([all, resView]);
    if (sig === resSig) return;
    resSig = sig;

    if (!all.length) {
        box.innerHTML = '<p class="rs-empty">Keine offenen Reservierungen.</p>';
        return;
    }

    const dates = [...new Set(all.map(r => String(r.date || '')))].sort();
    if (!dates.includes(resView.date)) {
        const n = new Date(), p = v => String(v).padStart(2, '0');
        const today = n.getFullYear() + '-' + p(n.getMonth() + 1) + '-' + p(n.getDate());
        resView.date = dates.find(d => d >= today) || dates[dates.length - 1];
        resView.highlight = []; resView.activeId = null;
        resSig = JSON.stringify([all, resView]);
    }

    const day = all.filter(r => String(r.date || '') === resView.date)
        .sort((a, b) => String(a.time || '').localeCompare(String(b.time || '')));
    const reserved = [], titles = {};
    day.forEach(r => resTables(r).forEach(t => {
        reserved.push(t);
        titles[t] = (titles[t] ? titles[t] + ' | ' : '') + `${r.time || ''} Uhr · ${r.name || ''} (${r.guests || 1} Pers.)`;
    }));
    const withTable = day.filter(r => resTables(r).length);
    const noTable = day.length - withTable.length;
    const svg = window.FloorPlan && FloorPlan.staticSvg
        ? FloorPlan.staticSvg(reserved, { highlight: resView.highlight, titles, height: 500 }) : '';

    const options = dates.map(d => {
        const c = all.filter(r => String(r.date || '') === d).length;
        return `<option value="${escHtml(d)}"${d === resView.date ? ' selected' : ''}>${escHtml(d ? fmtDate(d) : 'Ohne Datum')} · ${c} ${c === 1 ? 'Reservierung' : 'Reservierungen'}</option>`;
    }).join('');

    const occupancy = withTable.length
        ? withTable.map(r => `<button type="button" class="rs-occ${resView.activeId === String(r.id) ? ' active' : ''}" data-id="${escHtml(String(r.id))}" onclick="showResOnMap(this.dataset.id)">
              <b>${escHtml(resTables(r).join(', '))}</b><span>${escHtml(r.time || '')} Uhr · ${escHtml(r.name || '')}</span></button>`).join('')
        : '<p class="rs-muted">An diesem Tag sind keine Tische gewählt.</p>';

    box.innerHTML = `
        <section class="rs-board">
            <div class="rs-map">${svg}</div>
            <div class="rs-side">
                <div>
                    <label class="field-label" for="resDateSelect">Tag</label>
                    <select id="resDateSelect" onchange="setResDate(this.value)">${options}</select>
                </div>
                <div class="rs-stats">
                    <div><strong>${day.length}</strong><span>${day.length === 1 ? 'Reservierung' : 'Reservierungen'}</span></div>
                    <div><strong>${reserved.length}</strong><span>${reserved.length === 1 ? 'Platz/Tisch belegt' : 'Plätze/Tische belegt'}</span></div>
                </div>
                <div class="rs-occ-list">
                    <span class="field-label">Belegung</span>
                    ${occupancy}
                    ${noTable ? `<p class="rs-muted">${noTable} ${noTable === 1 ? 'Reservierung' : 'Reservierungen'} ohne Tischwahl (automatische Zuweisung).</p>` : ''}
                </div>
                <div class="rs-legend"><span><i class="red"></i>Reserviert</span><span><i class="gold"></i>Ausgewählt</span><span><i class="free"></i>Frei</span></div>
            </div>
        </section>
        <div class="rs-list">${day.map(r => {
            const tables = resTables(r);
            const active = resView.activeId === String(r.id);
            return `
            <article class="rs-card${active ? ' active' : ''}">
                <div class="rs-card-main">
                    <strong>${escHtml(r.name || 'Unbekannter Gast')} · ${escHtml(r.guests || 1)} Personen</strong>
                    <div class="rs-details">
                        <div>🕒 <b>Uhrzeit:</b> ${escHtml(r.time || 'Nicht angegeben')} Uhr</div>
                        <div>📍 <b>Bereich:</b> ${escHtml(r.type || 'Nicht angegeben')}</div>
                        <div>📞 <b>Telefon:</b> ${r.phone ? `<code>${escHtml(r.phone)}</code>` : '<span class="rs-warn">Nicht angegeben</span>'}</div>
                        <div>📝 <b>Anmerkungen:</b> ${r.notes ? escHtml(r.notes) : 'Keine Anmerkungen'}</div>
                        <div>🪑 <b>Tisch:</b> ${tables.length ? escHtml(tables.join(', ')) : 'Automatische Platzzuweisung / kein Tisch ausgewählt'}</div>
                    </div>
                </div>
                <div class="rs-card-actions">
                    <span class="rs-status">${escHtml(r.status || 'Bestätigt')}</span>
                    ${tables.length ? `<button type="button" class="btn-nav-outline" data-id="${escHtml(String(r.id))}" onclick="showResOnMap(this.dataset.id)">${active ? 'Markierung aus' : 'Im Plan zeigen'}</button>` : ''}
                    <button type="button" class="btn-red" data-id="${escHtml(String(r.id))}" onclick="deleteReservation(this.dataset.id)">Löschen</button>
                </div>
            </article>`;
        }).join('')}</div>`;
}

function setResDate(d) {
    resView.date = d; resView.highlight = []; resView.activeId = null;
    renderStaffReservations();
}

function showResOnMap(id) {
    const r = (appState.reservations || []).find(x => String(x.id) === String(id));
    if (!r) return;
    if (resView.activeId === String(id)) { resView.activeId = null; resView.highlight = []; }
    else { resView.activeId = String(id); resView.highlight = resTables(r); }
    renderStaffReservations();
    if (resView.activeId) { const m = document.querySelector('.rs-board'); if (m) m.scrollIntoView({ behavior: 'smooth', block: 'nearest' }); }
}

function groupedDiscounts(q) {
    const list = (appState.discounts || []).filter(d =>
        !q || (d.code + ' ' + d.name + ' ' + d.group).toLowerCase().includes(q));
    const groups = {};
    list.forEach(d => { (groups[d.group || 'Sonstiges'] = groups[d.group || 'Sonstiges'] || []).push(d); });
    return groups;
}

function renderDiscountsView(force) {
    const box = document.getElementById('discountsView');
    if (!box || !appState) return;
    const q = ((document.getElementById('discountSearch') || {}).value || '').trim().toLowerCase();
    const sig = JSON.stringify([appState.discounts || [], q]);
    if (!force && box.dataset.sig === sig) return;
    box.dataset.sig = sig;
    const groups = groupedDiscounts(q), names = Object.keys(groups);
    box.innerHTML = names.length ? names.map(g => `<div class="admin-card" style="margin-bottom:16px;"><h4>${escHtml(g)}</h4>
        <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:8px 24px;margin-top:8px;">
        ${groups[g].map(d => `<div style="display:flex;gap:10px;align-items:baseline;"><strong style="min-width:64px;color:var(--lantern,#f0b866);">${escHtml(d.code)}</strong><span>${escHtml(d.name)}</span></div>`).join('')}
        </div></div>`).join('') : '<p class="muted-small">Keine Codes gefunden.</p>';
}

function renderDiscountsAdmin() {
    const box = document.getElementById('adminDiscountsList');
    if (!box) return;
    const list = appState.discounts || [], sig = JSON.stringify(list);
    if (box.dataset.sig === sig) return;
    box.dataset.sig = sig;
    box.innerHTML = list.length ? list.map(d => `<div style="display:flex;justify-content:space-between;gap:10px;padding:8px 0;border-bottom:1px solid var(--line);">
        <div><strong>${escHtml(d.code)}</strong> ${escHtml(d.name)} <small>(${escHtml(d.group || '')})</small></div>
        <div style="display:flex;gap:6px;"><button type="button" class="btn-nav-outline" style="padding:6px 10px;font-size:11px;" onclick="editDiscount('${d.id}')">✏️</button>
        <button type="button" class="btn-nav-outline" style="padding:6px 10px;font-size:11px;" onclick="deleteDiscount('${d.id}')">🗑️</button></div></div>`).join('') : '<p>Keine Codes.</p>';
}

function resetDiscountForm() {
    ['editDiscountId', 'discountCodeInput', 'discountNameInput', 'discountGroupInput'].forEach(i => document.getElementById(i).value = '');
    document.getElementById('discountFormHeading').textContent = 'Code hinzufügen';
}

async function saveDiscount() {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    const id = document.getElementById('editDiscountId').value;
    const code = document.getElementById('discountCodeInput').value.trim();
    if (!code) return showToast('Code angeben');
    const body = { code, name: document.getElementById('discountNameInput').value.trim(), group: document.getElementById('discountGroupInput').value.trim() };
    await fetch(id ? `/api/discounts/${id}` : '/api/discounts/add', { method: id ? 'PUT' : 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
    resetDiscountForm();
    await fetchState();
    showToast('✅ Gespeichert');
}

function editDiscount(id) {
    const d = (appState.discounts || []).find(x => x.id === id);
    if (!d) return;
    document.getElementById('editDiscountId').value = d.id;
    document.getElementById('discountCodeInput').value = d.code;
    document.getElementById('discountNameInput').value = d.name || '';
    document.getElementById('discountGroupInput').value = d.group || '';
    document.getElementById('discountFormHeading').textContent = 'Code bearbeiten';
}

async function deleteDiscount(id) {
    if (!await showActionConfirm('Code löschen', 'Diesen Rabattcode wirklich löschen?', 'Löschen')) return;
    await fetch(`/api/discounts/${id}`, { method: 'DELETE' });
    await fetchState();
    showToast('🗑️ Gelöscht');
}

function renderAllViews() {
    applyVipAccess();
    if (!appState || !currentUser) return;

    const canManage = isManagementUser(currentUser);

    if (canManage) {
        const activeCount = appState.staff.filter(s => s.onDuty).length;

        document.getElementById('kpiShopStatus').textContent =
            appState.status.isOpen ? 'GEÖFFNET' : 'GESCHLOSSEN';

        document.getElementById('kpiActiveStaff').textContent =
            `${activeCount} / ${appState.staff.length}`;

        document.getElementById('kpiWorkload').textContent =
            appState.status.workload;

        document.getElementById('kpiOpenOrders').textContent =
            appState.orders.filter(o => o.status !== 'Fertig').length;

        const myTitle = document.getElementById('personalClockTitle');
        const mySub = document.getElementById('personalClockSub');
        const myBtn = document.getElementById('personalClockBtn');

        if (currentUser.onDuty) {
            myTitle.textContent = `${currentUser.name} — Du bist EINGESTEMPELT`;
            mySub.textContent = `Aktiv im Dienst seit ${currentUser.clockIn} Uhr (${currentUser.role})`;
            myBtn.textContent = 'JETZT AUSSTEMPELN';
            myBtn.className = 'btn-red';
        } else {
            myTitle.textContent = `${currentUser.name} — Aktuell AUSGESTEMPELT`;
            mySub.textContent = `Bereit für deine Schicht als ${currentUser.role}?`;
            myBtn.textContent = 'JETZT EINSTEMPELN';
            myBtn.className = 'btn-white';
        }

        document.getElementById('clockStaffGrid').innerHTML =
            appState.staff.map(s => `
                <div class="staff-card">
                    <div>
                        <span style="font-size:10px; font-weight:700; color:${getRoleColor(s.role)}; text-transform:uppercase; letter-spacing:1.5px;">${s.role}</span>
                        <strong style="display:block; font-size:16px; margin-top:2px;">${s.name}</strong>
                        <span style="font-size:12px; color:#aaa; display:block; margin-top:4px;">
                            ${s.onDuty ? `🟢 Im Dienst seit ${s.clockIn} Uhr` : '🔴 Ausgestempelt'}
                        </span>
                    </div>
                    <button type="button" class="${s.onDuty ? 'btn-red' : 'btn-white'}" onclick="toggleStaffDuty('${s.id}')">
                        ${s.onDuty ? 'AUSSTEMPELN' : 'EINSTEMPELN'}
                    </button>
                </div>
            `).join('');

        const photoRoleSel = document.getElementById('photoStaffRole');
        const newAccRoleSel = document.getElementById('newAccRole');

        const roleOptions = appState.roles
            .map(r => `<option value="${r.name}">${r.name}</option>`)
            .join('');

        if (photoRoleSel) {
            const cur = photoRoleSel.value;
            photoRoleSel.innerHTML = roleOptions;
            if (cur) photoRoleSel.value = cur;
        }

        if (newAccRoleSel) {
            const cur2 = newAccRoleSel.value;
            newAccRoleSel.innerHTML = roleOptions;
            if (cur2) newAccRoleSel.value = cur2;
        }

        document.getElementById('teamPhotoPreviewGrid').innerHTML =
            appState.staff.map(s => `
                <div class="team-member-card">
                    <div class="team-avatar-wrap">
                        <img src="${s.avatar}" alt="${s.name}">
                        <span class="team-duty-pill">${s.onDuty ? '🟢 IM DIENST' : '⚫ FREI'}</span>
                    </div>
                    <div class="team-member-info">
                        <span class="team-role-tag" style="background:${getRoleColor(s.role)};">${s.role}</span>
                        <h4>${s.name}</h4>
                        <button type="button" class="btn-white full-width" style="margin-top:12px; padding:10px;" onclick="selectStaffForPhoto('${s.id}')">
                            BILD / RANG BEARBEITEN
                        </button>
                    </div>
                </div>
            `).join('');

        // Kundenverwaltung für Geschäftsführung
        const customerListEl = document.getElementById('adminCustomersList');

        if (customerListEl && appState.customers) {
            customerListEl.innerHTML = appState.customers.length === 0
                ? '<p style="color:#888;">Noch keine Kunden registriert.</p>'
                : appState.customers.map(c => `
                    <div class="list-item-card" style="display:flex; justify-content:space-between; align-items:center; gap:15px; margin-bottom:10px; ${c.hasHausverbot ? 'border-color: #c82333; background: rgba(200,35,51,0.05);' : ''}">
                        <div>
                            <strong>${c.username}</strong>
                            <div style="font-size:12px; color:#aaa; margin-top:3px;">Rabatt: ${c.discount || 0}%</div>
                        </div>

                        <div style="display:flex; gap:15px; align-items:center;">
                            <select onchange="updateCustomerStatus('${c.id}', this.value, ${c.isStammkunde}, ${c.hasHausverbot})" style="background:#1f1f1f; color:#fff; border:1px solid rgba(255,255,255,0.2); padding:6px; border-radius:4px;">
                                ${vipTierOptions(c.vipStatus)}
                            </select>

                            <label style="font-size:12px; display:flex; align-items:center; gap:5px; cursor:pointer;">
                                <input type="checkbox" ${c.isStammkunde ? 'checked' : ''} onchange="updateCustomerStatus('${c.id}', '${c.vipStatus}', this.checked, ${c.hasHausverbot})">
                                Stammkunde
                            </label>

                            <label style="font-size:12px; display:flex; align-items:center; gap:5px; cursor:pointer; color: #c82333; font-weight: bold;">
                                <input type="checkbox" ${c.hasHausverbot ? 'checked' : ''} onchange="updateCustomerStatus('${c.id}', '${c.vipStatus}', ${c.isStammkunde}, this.checked)">
                                Hausverbot
                            </label>

                            <button
                                type="button"
                                class="btn-red"
                                style="padding:7px 11px; white-space:nowrap;"
                                onclick="deleteCustomer('${c.id}')">
                                Konto löschen
                            </button>
                        </div>
                    </div>
                `).join('');
        }

        // VIP Anträge Verwaltung
        const vipAppsEl = document.getElementById('adminVipAppsList');

        if (vipAppsEl && isVipBlocked(currentUser)) {
            vipAppsEl.innerHTML = '<p style="color:#888;">Kein Zugriff.</p>';
        } else if (vipAppsEl && appState.vipApplications) {
            vipAppsEl.innerHTML = appState.vipApplications.length === 0
                ? '<p style="color:#888;">Keine offenen VIP-Anträge.</p>'
                : appState.vipApplications.map(app => `
                    <div class="list-item-card" style="display:flex; justify-content:space-between; align-items:center; gap:15px; margin-bottom:10px;">
                        <div>
                            <strong>${app.username}</strong> beantragt
                            <span style="color:var(--gold-role, #d4af37);">${app.tier}</span>
                            <div style="font-size:12px; color:#aaa; margin-top:3px;">
                                Handy: <code>${app.phone}</code> · Status: <strong>${app.status}</strong>
                            </div>
                        </div>

                        <div style="display:flex; gap:6px;">
                            <button type="button" class="btn-white" style="padding:6px 10px; font-size:11px; background:#2ecc71; color:#fff;" onclick="handleVipAppAction('${app.id}', 'Akzeptiert')">Akzeptieren</button>
                            <button type="button" class="btn-white" style="padding:6px 10px; font-size:11px; background:#e67e22; color:#fff;" onclick="handleVipAppAction('${app.id}', 'Warteliste')">Warteliste</button>
                            <button type="button" class="btn-red" style="padding:6px 10px; font-size:11px;" onclick="handleVipAppAction('${app.id}', 'Abgelehnt')">Ablehnen</button>
                            ${app.status === 'Abgelehnt' ? `<button type="button" class="btn-nav-outline" style="padding:6px 10px; font-size:11px;" onclick="deleteVipApp('${app.id}')">🗑️ Löschen</button>` : ''}
                        </div>
                    </div>
                `).join('');
        }

        renderAppointments();
        renderNewsJobsAdmin();
        renderDiscountsAdmin();
        renderVipTiersAdmin();

        document.getElementById('accountsManageList').innerHTML =
            appState.staff.map(s => {
                const rev = getStaffRevenue(s);

                return `
                    <div class="list-item-card" style="flex-direction:column; align-items:flex-start; gap:10px;">
                        <div style="width:100%; display:flex; justify-content:space-between; align-items:center;">
                            <div>
                                <strong>${s.name}</strong>
                                <span style="color:${getRoleColor(s.role)}; font-size:11px; font-weight:700;">[${s.role}]</span>
                                <div style="font-size:12px; color:#888; margin-top:2px;">
                                    PIN: <code>••••</code>
                                    <span style="font-size:11px;">(verschlüsselt)</span>
                                </div>
                            </div>

                            <div style="display:flex; gap:6px;">
                                <button type="button" class="btn-white" style="padding:6px 10px; font-size:11px;" onclick="promptChangePin('${s.id}', '${s.name.replace(/'/g, "\\'")}')">PIN ändern</button>
                                <button type="button" class="btn-red" style="padding:6px 10px; font-size:11px;" onclick="deleteAccount('${s.id}', '${s.name.replace(/'/g, "\\'")}')">Löschen</button>
                            </div>
                        </div>

                        <div style="width:100%; background:rgba(255,255,255,0.03); padding:8px 12px; border-radius:6px; font-size:12px; display:grid; grid-template-columns:repeat(4, 1fr); gap:6px; text-align:center;">
                            <div><span style="color:#aaa; display:block; font-size:10px;">TAG</span><strong>${rev.day.toFixed(2)} €</strong></div>
                            <div><span style="color:#aaa; display:block; font-size:10px;">WOCHE</span><strong>${rev.week.toFixed(2)} €</strong></div>
                            <div><span style="color:#aaa; display:block; font-size:10px;">MONAT</span><strong>${rev.month.toFixed(2)} €</strong></div>
                            <div><span style="color:var(--gold-role, #d4af37); display:block; font-size:10px;">GESAMT</span><strong>${rev.total.toFixed(2)} €</strong></div>
                        </div>
                    </div>
                `;
            }).join('');

        document.getElementById('adminRolesList').innerHTML =
            appState.roles.map(r => `
                <div class="list-item-card">
                    <div>
                        <span style="display:inline-block; width:10px; height:10px; border-radius:50%; background:${r.color}; margin-right:8px;"></span>
                        <strong>${r.name}</strong>
                        <div style="font-size:11px; color:#aaa;">
                            ${r.isManagement ? '🛡️ Führungsebene' : '👤 Standard'}
                        </div>
                    </div>
                    <button type="button" class="btn-nav-outline" onclick="deleteRole('${r.id}')">Löschen</button>
                </div>
            `).join('');

        const catSuggestions = document.getElementById('menuCategorySuggestions');

        if (catSuggestions) {
            const uniqueCats = [...new Set(appState.menu.map(m => m.category))];

            catSuggestions.innerHTML = uniqueCats
                .map(c => `<option value="${c}">`)
                .join('');
        }

        document.getElementById('adminMenuManageList').innerHTML =
            appState.menu.map(m => `
                <div class="list-item-card">
                    <div>
                        <span style="font-size:10px; color:var(--accent-red); font-weight:700;">REITER: ${m.category}</span>
                        <strong style="display:block;">${m.name} — ${m.price.toFixed(2).replace('.', ',')} €</strong>
                        <span style="font-size:11px; color:#888;">${m.desc}</span>
                    </div>

                    <div style="display:flex; gap:6px;">
                        <button type="button" class="btn-white" style="padding:8px 12px;" onclick="editDish('${m.id}')">Bearbeiten</button>
                        <button type="button" class="btn-nav-outline" style="padding:8px 12px;" onclick="deleteDish('${m.id}')">✕</button>
                    </div>
                </div>
            `).join('');

        document.getElementById('workloadSelect').value = appState.status.workload;

        const whInput = document.getElementById('discordWebhookInput');

        if (!whInput.value) {
            whInput.value = appState.status.discordWebhook || '';
        }

        const inviteInput = document.getElementById('discordInviteInput');

        if (inviteInput && !inviteInput.value) {
            inviteInput.value = appState.status.discordInvite || '';
        }
    }

    // Stempeluhr: alle Ränge sehen den Dienststatus, können aber nur sich selbst stempeln.
    const activeCountForAll = appState.staff.filter(s => s.onDuty).length;

    const shopStatus = document.getElementById('kpiShopStatus');
    const activeKpi = document.getElementById('kpiActiveStaff');
    const workloadKpi = document.getElementById('kpiWorkload');
    const ordersKpi = document.getElementById('kpiOpenOrders');

    if (shopStatus) {
        shopStatus.textContent = appState.status.isOpen ? 'GEÖFFNET' : 'GESCHLOSSEN';
    }

    if (activeKpi) {
        activeKpi.textContent = `${activeCountForAll} / ${appState.staff.length}`;
    }

    if (workloadKpi) {
        workloadKpi.textContent = appState.status.workload || '—';
    }

    if (ordersKpi) {
        ordersKpi.textContent = appState.orders.filter(
            o => !['Fertig', 'Archiviert'].includes(o.status)
        ).length;
    }

    const myClockTitle = document.getElementById('personalClockTitle');
    const myClockSub = document.getElementById('personalClockSub');
    const myClockBtn = document.getElementById('personalClockBtn');

    if (myClockTitle && myClockSub && myClockBtn) {
        myClockTitle.textContent =
            `${currentUser.name} — ${currentUser.onDuty ? 'EINGESTEMPELT' : 'AUSGESTEMPELT'}`;

        myClockSub.textContent = currentUser.onDuty
            ? `Im Dienst seit ${currentUser.clockIn} Uhr (${currentUser.role})`
            : `Du bist aktuell nicht im Dienst (${currentUser.role}).`;

        myClockBtn.textContent = currentUser.onDuty
            ? 'JETZT AUSSTEMPELN'
            : 'JETZT EINSTEMPELN';

        myClockBtn.className = currentUser.onDuty ? 'btn-red' : 'btn-white';
    }

    const clockGrid = document.getElementById('clockStaffGrid');

    if (clockGrid) {
        clockGrid.innerHTML = appState.staff.map(s => `
            <div class="staff-card">
                <div>
                    <span style="font-size:10px;font-weight:700;color:${getRoleColor(s.role)};text-transform:uppercase;">${s.role}</span>
                    <strong style="display:block;font-size:16px;margin-top:2px;">${s.name}</strong>
                    <span style="font-size:12px;color:#aaa;">
                        ${s.onDuty ? `🟢 Im Dienst seit ${s.clockIn} Uhr` : '⚫ Nicht im Dienst'}
                    </span>
                </div>

                ${
                    String(s.id) === String(currentUser.id)
                        ? `<button type="button" class="${s.onDuty ? 'btn-red' : 'btn-white'}" onclick="toggleMyOwnClock()">${s.onDuty ? 'AUSSTEMPELN' : 'EINSTEMPELN'}</button>`
                        : (
                            isManagementUser(currentUser)
                                ? `<button type="button" class="${s.onDuty ? 'btn-red' : 'btn-white'}" onclick="toggleStaffDuty('${s.id}')">${s.onDuty ? 'AUSSTEMPELN' : 'EINSTEMPELN'}</button>`
                                : ''
                        )
                }
            </div>
        `).join('');
    }

    const vipReadOnly = document.getElementById('staffVipReadOnlyList');

    if (vipReadOnly) {
        const vipCustomers = (appState.customers || []).filter(
            c => c.vipStatus && c.vipStatus !== 'Kein'
        );

        vipReadOnly.innerHTML = vipCustomers.length
            ? vipCustomers.map(c => `
                <div class="list-item-card">
                    <strong>${c.username}</strong>
                    <span>${c.vipStatus}</span>
                </div>
            `).join('')
            : '<p style="color:#888;">Aktuell sind keine VIP-Kunden eingetragen.</p>';
    }

    const activeOrders = appState.orders.filter(o => o.status !== 'Archiviert');
    const archivedOrders = appState.orders.filter(o => o.status === 'Archiviert');

    document.getElementById('kitchenOrdersGrid').innerHTML =
        activeOrders.length === 0
            ? '<p style="color:#888;">Keine offenen Bestellungen.</p>'
            : activeOrders.map(o => `
                <div class="order-ticket ${o.status === 'Fertig' ? 'done' : ''}">
                    <div style="display:flex; justify-content:space-between; margin-bottom:8px;">
                        <strong>#${o.id} · ${o.table}</strong>
                        <span style="font-size:12px; color:#aaa;">${o.time} Uhr</span>
                    </div>

                    ${orderDeliveryHtml(o)}
                    <ul style="list-style:none; font-size:13px; margin-bottom:14px;">
                        ${o.items.map(i => `<li>• ${i.qty}x ${i.name}</li>`).join('')}
                    </ul>

                    <div style="display:flex; justify-content:space-between; align-items:center;">
                        <strong>${o.total.toFixed(2).replace('.', ',')} €</strong>

                        ${
                            o.status !== 'Fertig'
                                ? `<button type="button" class="btn-red" onclick="markOrderDone('${o.id}')">FERTIG</button>`
                                : `<button type="button" class="btn-nav-outline" onclick="archiveOrder('${o.id}')">INS ARCHIV</button>`
                        }
                    </div>
                </div>
            `).join('');

    const archiveEl = document.getElementById('archivedOrdersGrid');

    if (archiveEl) {
        archiveEl.innerHTML = archivedOrders.length
            ? archivedOrders.map(o => `
                <div class="order-ticket done">
                    <div style="display:flex;justify-content:space-between;">
                        <strong>#${o.id} · ${o.table}</strong>
                        <span>${o.time || ''} Uhr</span>
                    </div>

                    ${orderDeliveryHtml(o)}
                    <p style="font-size:12px;color:#aaa;margin:8px 0;">
                        ${(o.items || []).map(i => `${i.qty}x ${i.name}`).join(' · ')}
                    </p>

                    <strong>${Number(o.total || 0).toFixed(2).replace('.', ',')} €</strong>

                    <button type="button" class="btn-red" style="margin-top:10px;" onclick="deleteArchivedOrder('${o.id}')">
                        ENDGÜLTIG LÖSCHEN
                    </button>
                </div>
            `).join('')
            : '<p style="color:#888;">Das Archiv ist leer.</p>';
    }

    document.getElementById('posMenuGrid').innerHTML =
        appState.menu.map(item => `
            <button type="button" class="pos-btn" onclick="addToPos('${item.id}')">
                <div style="font-weight:600; font-size:13px;">${item.name}</div>
                <div style="color:var(--accent-red); font-size:12px; margin-top:4px;">
                    ${item.price.toFixed(2).replace('.', ',')} €
                </div>
            </button>
        `).join('');

    renderPosTicket();

    renderStaffReservations();

    renderDiscountsView();
}

// =====================================================
// KUNDENKONTO LÖSCHEN – KORRIGIERTE VERSION
// =====================================================

async function deleteCustomer(id) {
    if (!isManagementUser(currentUser)) {
        showToast('❌ Nur die Geschäftsleitung darf Kundenkonten löschen.');
        return;
    }

    const customerId = String(id);

    const customer = (appState.customers || []).find(
        c => String(c.id) === customerId
    );

    if (!customer) {
        showToast('❌ Kunde nicht gefunden.');
        return;
    }

    const username = customer.username || 'Unbekannter Kunde';

    const ok = await showActionConfirm(
        'Kundenkonto endgültig löschen?',
        `Das Konto von ${username} wird dauerhaft gelöscht. Diese Aktion kann nicht rückgängig gemacht werden.`,
        'Ja, endgültig löschen'
    );

    if (!ok) return;

    try {
        showToast('⏳ Kundenkonto wird gelöscht …');

        const res = await fetch(
            `/api/admin/customer/${encodeURIComponent(customerId)}`,
            {
                method: 'DELETE',
                headers: {
                    'Accept': 'application/json'
                },
                cache: 'no-store'
            }
        );

        const result = await res.json().catch(() => ({}));

        if (!res.ok || result.error) {
            throw new Error(
                result.error || `Löschen fehlgeschlagen (HTTP ${res.status})`
            );
        }

        await fetchState();

        const stillExists = (appState.customers || []).some(
            c => String(c.id) === customerId
        );

        if (stillExists) {
            throw new Error(
                'Der Kunde wurde vom Server nicht aus der Kundenliste entfernt.'
            );
        }

        showToast(`✅ Kundenkonto von ${username} wurde gelöscht.`);

    } catch (error) {
        console.error('Kundenkonto löschen:', error);

        showToast(
            '❌ ' + (
                error.message ||
                'Kundenkonto konnte nicht gelöscht werden.'
            )
        );
    }
}

async function updateCustomerStatus(id, vipStatus, isStammkunde, hasHausverbot) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    await fetch(`/api/admin/customer/${id}`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ vipStatus, isStammkunde, hasHausverbot })
    });

    await fetchState();

    showToast('✅ Kundenstatus aktualisiert');
}

async function handleVipAppAction(id, action) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    await fetch(`/api/vip/applications/${id}/action`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ action })
    });

    await fetchState();

    showToast(`✅ Antrag auf „${action}“ gesetzt!`);
}

async function deleteVipApp(id) {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');

    const ok = await showActionConfirm('Antrag löschen?', 'Der abgelehnte Antrag wird dauerhaft entfernt.', 'Ja, löschen');
    if (!ok) return;

    const res = await fetch(`/api/vip/applications/${encodeURIComponent(id)}`, { method: 'DELETE' });
    const data = await res.json().catch(() => ({}));

    if (!res.ok) return showToast('❌ ' + (data.error || 'Löschen fehlgeschlagen'));

    await fetchState();
    showToast('🗑️ Antrag gelöscht');
}

async function deleteRejectedVipApps() {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');

    const count = (appState.vipApplications || []).filter(a => a.status === 'Abgelehnt').length;
    if (!count) return showToast('Keine abgelehnten Anträge vorhanden.');

    const ok = await showActionConfirm('Alle abgelehnten löschen?', `${count} abgelehnte Anträge werden dauerhaft entfernt.`, 'Ja, alle löschen');
    if (!ok) return;

    const res = await fetch('/api/vip/applications-delete-rejected', { method: 'POST' });
    if (!res.ok) return showToast('❌ Löschen fehlgeschlagen');

    await fetchState();
    showToast('🗑️ Abgelehnte Anträge gelöscht');
}

// Termine
let lastApptSig = '';

function orderDeliveryHtml(o) {
    const dl = o && o.delivery;
    if (!dl) return '';
    return `<div style="font-size:12px; line-height:1.6; margin:0 0 12px; padding:8px 10px; border:1px solid rgba(255,255,255,0.12); border-radius:3px;">
        <div>🚚 <b>${escHtml(dl.name || '')}</b> · PLZ <b>${escHtml(dl.zip || '')}</b></div>
        <div>📞 <code>${escHtml(dl.phone || '')}</code></div>
        ${dl.notes ? `<div>📝 ${escHtml(dl.notes)}</div>` : ''}
    </div>`;
}

function defaultVipTiers() {
    return [
        { id: 't1', name: 'Silver VIP', discount: 5 },
        { id: 't2', name: 'Gold VIP', discount: 10 },
        { id: 't3', name: 'Black VIP', discount: 15 }
    ];
}

function vipTierOptions(current) {
    const tiers = Array.isArray(appState.vipTiers) ? appState.vipTiers : defaultVipTiers();
    let html = `<option value="Kein" ${(!current || current === 'Kein') ? 'selected' : ''}>Kein VIP</option>`;
    tiers.forEach(t => {
        html += `<option value="${escHtml(t.name)}" ${current === t.name ? 'selected' : ''}>${escHtml(t.name)} (${Number(t.discount) || 0}%)</option>`;
    });
    return html;
}

function renderVipTiersAdmin() {
    const box = document.getElementById('adminVipTiersList');
    if (!box) return;
    const list = Array.isArray(appState.vipTiers) ? appState.vipTiers : [];
    const sig = JSON.stringify(list);
    if (box.dataset.sig === sig) return;
    box.dataset.sig = sig;
    box.innerHTML = list.length ? list.map(t => `<div style="padding:10px 0;border-bottom:1px solid var(--line);">
        <div style="display:flex;justify-content:space-between;gap:10px;align-items:flex-start;">
            <div>
                <strong>${escHtml(t.name)}</strong> <small>${t.label ? '(' + escHtml(t.label) + ')' : ''}</small><br>
                <small>${escHtml(t.price || 'ohne Preis')} · ${Number(t.discount) || 0} % Rabatt · Farbe: ${escHtml(t.style || 'silver')}</small>
            </div>
            <div style="display:flex;gap:6px;">
                <button type="button" class="btn-nav-outline" style="padding:6px 10px;font-size:11px;" onclick="editVipTier('${escHtml(t.id)}')">✏️</button>
                <button type="button" class="btn-nav-outline" style="padding:6px 10px;font-size:11px;" onclick="deleteVipTier('${escHtml(t.id)}')">🗑️</button>
            </div>
        </div>
        <ul style="margin:6px 0 0 18px;font-size:12px;color:#aaa;">${(t.perks || []).map(x => `<li>${escHtml(x)}</li>`).join('')}</ul>
    </div>`).join('') : '<p>Keine VIP-Stufen.</p>';
}

function resetVipTierForm() {
    ['editVipTierId', 'vipTierNameInput', 'vipTierLabelInput', 'vipTierPriceInput', 'vipTierPerksInput'].forEach(i => document.getElementById(i).value = '');
    document.getElementById('vipTierDiscountInput').value = '0';
    document.getElementById('vipTierStyleInput').value = 'silver';
    document.getElementById('vipTierFormHeading').textContent = 'VIP-Stufe hinzufügen';
}

async function saveVipTier() {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    const id = document.getElementById('editVipTierId').value;
    const name = document.getElementById('vipTierNameInput').value.trim();
    if (!name) return showToast('Bitte einen Namen angeben');
    const body = {
        name,
        label: document.getElementById('vipTierLabelInput').value.trim(),
        price: document.getElementById('vipTierPriceInput').value.trim(),
        discount: String(parseInt(document.getElementById('vipTierDiscountInput').value, 10) || 0),
        style: document.getElementById('vipTierStyleInput').value,
        perks: document.getElementById('vipTierPerksInput').value
    };
    const res = await fetch(id ? `/api/vip-tiers/${id}` : '/api/vip-tiers/add', {
        method: id ? 'PUT' : 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
    });
    if (!res.ok) {
        let msg = 'Konnte nicht gespeichert werden';
        try { msg = (await res.json()).error || msg; } catch (e) {}
        return showToast('❌ ' + msg);
    }
    resetVipTierForm();
    await fetchState();
    showToast('✅ Gespeichert');
}

function editVipTier(id) {
    const t = (appState.vipTiers || []).find(x => x.id === id);
    if (!t) return;
    document.getElementById('editVipTierId').value = t.id;
    document.getElementById('vipTierNameInput').value = t.name || '';
    document.getElementById('vipTierLabelInput').value = t.label || '';
    document.getElementById('vipTierPriceInput').value = t.price || '';
    document.getElementById('vipTierDiscountInput').value = Number(t.discount) || 0;
    document.getElementById('vipTierStyleInput').value = t.style || 'silver';
    document.getElementById('vipTierPerksInput').value = (t.perks || []).join('\n');
    document.getElementById('vipTierFormHeading').textContent = 'VIP-Stufe bearbeiten';
}

async function deleteVipTier(id) {
    if (!await showActionConfirm('VIP-Stufe löschen', 'Alle Kunden dieser Stufe verlieren ihren VIP-Status. Wirklich löschen?', 'Löschen')) return;
    await fetch(`/api/vip-tiers/${id}`, { method: 'DELETE' });
    await fetchState();
    showToast('🗑️ Gelöscht');
}

function escHtml(v) {
    return String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

function renderAppointments() {
    const el = document.getElementById('adminAppointmentsList');
    if (!el) return;

    const list = appState.appointments || [];
    const sig = JSON.stringify(list);

    // Nicht neu zeichnen, wenn sich nichts geändert hat (sonst gehen Eingaben im 5s-Takt verloren)
    if (sig === lastApptSig && el.innerHTML) return;
    lastApptSig = sig;

    const colors = { 'In Bearbeitung': '#aaa', 'Akzeptiert': '#2ecc71', 'Abgelehnt': '#c82333', 'Verschoben': '#e67e22' };

    el.innerHTML = list.length === 0
        ? '<p style="color:#888;">Keine Terminanfragen.</p>'
        : list.map(a => `
            <div class="list-item-card" style="flex-direction:column; align-items:stretch; gap:10px; margin-bottom:10px;">
                <div style="display:flex; justify-content:space-between; gap:10px; flex-wrap:wrap;">
                    <div>
                        <strong>${escHtml(a.name)}</strong>
                        <span style="color:#888; font-size:12px;">(Konto: ${escHtml(a.customerUsername)})</span>
                        <div style="font-size:13px; color:#ccc; margin-top:4px;">${escHtml(a.concern)}</div>
                        <div style="font-size:12px; color:#aaa; margin-top:4px;">
                            📅 ${escHtml(fmtDate(a.date))} · 🕒 ${escHtml(a.time)} · 📞 <code>${escHtml(a.phone)}</code>
                            ${a.origDate ? `<br>Ursprünglich: ${escHtml(fmtDate(a.origDate))} ${escHtml(a.origTime)}` : ''}
                        </div>
                    </div>
                    <strong style="color:${colors[a.status] || '#aaa'};">${escHtml(a.status)}</strong>
                </div>
                <div style="display:flex; gap:6px; flex-wrap:wrap; align-items:center;">
                    <button type="button" class="btn-white" style="padding:6px 10px; font-size:11px; background:#2ecc71; color:#fff;" onclick="appointmentAction('${a.id}', 'Akzeptiert')">Akzeptieren</button>
                    <input type="date" id="apptDate_${a.id}" value="${escHtml(a.date)}" style="width:auto; padding:5px;">
                    <input type="time" id="apptTime_${a.id}" value="${escHtml(a.time)}" style="width:auto; padding:5px;">
                    <button type="button" class="btn-white" style="padding:6px 10px; font-size:11px; background:#e67e22; color:#fff;" onclick="appointmentAction('${a.id}', 'Verschoben')">Verschieben</button>
                    <button type="button" class="btn-red" style="padding:6px 10px; font-size:11px;" onclick="appointmentAction('${a.id}', 'Abgelehnt')">Ablehnen</button>
                    <button type="button" class="btn-nav-outline" style="padding:6px 10px; font-size:11px;" onclick="deleteAppointment('${a.id}')">🗑️</button>
                </div>
            </div>
        `).join('');
}

async function appointmentAction(id, action) {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');

    const body = { action };

    if (action === 'Verschoben') {
        body.date = (document.getElementById(`apptDate_${id}`) || {}).value;
        body.time = (document.getElementById(`apptTime_${id}`) || {}).value;
        if (!body.date || !body.time) return showToast('❌ Neues Datum und Uhrzeit wählen.');
    }

    const res = await fetch(`/api/appointments/${encodeURIComponent(id)}/action`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
    });
    const data = await res.json().catch(() => ({}));

    if (!res.ok) return showToast('❌ ' + (data.error || 'Fehler'));

    await fetchState();
    showToast(`✅ Termin: ${action}`);
}

async function deleteAppointment(id) {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');

    const ok = await showActionConfirm('Termin löschen?', 'Der Termin wird auch im Kundenkonto entfernt.', 'Ja, löschen');
    if (!ok) return;

    await fetch(`/api/appointments/${encodeURIComponent(id)}`, { method: 'DELETE' });
    await fetchState();
    showToast('🗑️ Termin gelöscht');
}

async function toggleMyOwnClock() {
    if (currentUser) {
        await toggleStaffDuty(currentUser.id);
    }
}

async function toggleStaffDuty(id) {
    if (!currentUser) return;

    if (
        String(id) !== String(currentUser.id) &&
        !isManagementUser(currentUser)
    ) {
        return showToast('❌ Du kannst nur dich selbst einstempeln.');
    }

    await fetch('/api/staff/toggle', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ id })
    });

    await fetchState();

    showToast('Stempeluhr aktualisiert');
}

function selectStaffForPhoto(id) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const s = appState.staff.find(m => String(m.id) === String(id));

    if (!s) return;

    document.getElementById('editPhotoStaffId').value = s.id;
    document.getElementById('photoFormHeading').textContent = `Bearbeite: ${s.name}`;
    document.getElementById('photoStaffName').value = s.name;
    document.getElementById('photoStaffRole').value = s.role;
    document.getElementById('photoStaffUrl').value = s.avatar;

    uploadedPhotoBase64 = '';
}

async function saveTeamPhotoChanges() {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const id = document.getElementById('editPhotoStaffId').value;

    if (!id) {
        return showToast('Bitte zuerst rechts auf „Bild / Rang bearbeiten“ klicken!');
    }

    const name = document.getElementById('photoStaffName').value.trim();
    const role = document.getElementById('photoStaffRole').value;
    const urlInput = document.getElementById('photoStaffUrl').value.trim();

    const avatar = uploadedPhotoBase64 ||
        (urlInput && urlInput !== '(Neues Bild ausgewählt)' ? urlInput : undefined);

    await fetch(`/api/staff/${id}`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name, role, avatar })
    });

    uploadedPhotoBase64 = '';

    await fetchState();

    showToast(`✅ Bild & Daten von ${name} gespeichert!`);
}

async function createAccount() {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const name = document.getElementById('newAccName').value.trim();
    const role = document.getElementById('newAccRole').value;
    const pin = document.getElementById('newAccPin').value.trim() || '1234';

    if (!name) {
        return showToast('Bitte Namen eingeben');
    }

    await fetch('/api/staff/add', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name, role, pin })
    });

    document.getElementById('newAccName').value = '';
    document.getElementById('newAccPin').value = '';

    await fetchState();

    showToast(`✅ Konto für ${name} angelegt!`);
}

function promptChangePin(id, name) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const modal = document.getElementById('customPinModal');
    const input = document.getElementById('newPinModalInput');

    input.value = '';
    modal.classList.add('open');

    setTimeout(() => input.focus(), 50);

    document.getElementById('pinModalSaveBtn').onclick = async () => {
        const newPin = input.value.trim();

        if (!/^\d{4}$/.test(newPin)) {
            return showToast('❌ Bitte genau 4 Ziffern eingeben');
        }

        const res = await fetch(`/api/staff/${id}`, {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ pin: newPin })
        });

        if (!res.ok) {
            let msg = 'PIN konnte nicht geändert werden';
            try { msg = (await res.json()).error || msg; } catch (e) {}
            return showToast('❌ ' + msg);
        }

        closeCustomModal('customPinModal');

        await fetchState();

        showToast('✅ PIN geändert');
    };
}

function deleteAccount(id, name) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const modal = document.getElementById('customConfirmModal');

    document.getElementById('confirmModalTitle').textContent =
        'Mitarbeiterkonto löschen?';

    document.getElementById('confirmModalMessage').textContent =
        `Das Konto von ${name} wird endgültig entfernt.`;

    document.getElementById('confirmModalActionBtn').textContent =
        'Konto löschen';

    modal.classList.add('open');

    document.getElementById('confirmModalCancelBtn').onclick = () => {
        closeCustomModal('customConfirmModal');
    };

    document.getElementById('confirmModalActionBtn').onclick = async () => {
        await fetch(`/api/staff/${id}`, { method: 'DELETE' });

        closeCustomModal('customConfirmModal');

        await fetchState();

        showToast('🗑️ Konto gelöscht');
    };
}

async function createNewRole() {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const name = document.getElementById('newRoleName').value.trim();
    const color = document.getElementById('newRoleColor').value;
    const isManagement = document.getElementById('newRoleIsManagement').checked;

    if (!name) {
        return showToast('Bitte Rollennamen eingeben');
    }

    await fetch('/api/roles/add', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name, color, isManagement })
    });

    document.getElementById('newRoleName').value = '';
    document.getElementById('newRoleIsManagement').checked = false;

    await fetchState();

    showToast('🎖️ Rolle erstellt');
}

async function deleteRole(id) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    await fetch(`/api/roles/${id}`, { method: 'DELETE' });

    await fetchState();
}

function editDish(id) {
    const d = appState.menu.find(m => String(m.id) === String(id));

    if (!d) return;

    document.getElementById('editDishId').value = d.id;
    document.getElementById('dishFormHeading').textContent = `Bearbeite: ${d.name}`;
    document.getElementById('dishNameInput').value = d.name;
    document.getElementById('dishCatInput').value = d.category;
    document.getElementById('dishPriceInput').value = d.price;
    document.getElementById('dishDescInput').value = d.desc;
}

function renderNewsJobsAdmin() {
    const open = !!(appState.status && appState.status.applicationsOpen);
    const t = document.getElementById('applyStateText');
    if (t) { t.textContent = open ? 'Offen' : 'Geschlossen'; t.className = 'nj-pill ' + (open ? 'open' : 'closed'); }
    const tb = document.getElementById('applyToggleBtn');
    if (tb) tb.textContent = open ? 'Bewerbungen schließen' : 'Bewerbungen öffnen';
    const nl = document.getElementById('adminNewsList'), jl = document.getElementById('adminJobsList');
    const news = (appState.news || []), jobs = (appState.jobs || []);
    const iconBtns = (editFn, delFn, id) => `<div class="nj-item-actions">
            <button type="button" class="nj-icon" title="Bearbeiten" aria-label="Bearbeiten" onclick="${editFn}('${escHtml(String(id))}')">✏️</button>
            <button type="button" class="nj-icon danger" title="Löschen" aria-label="Löschen" onclick="${delFn}('${escHtml(String(id))}')">🗑️</button></div>`;
    if (nl && nl.dataset.sig !== JSON.stringify(news)) {
        nl.dataset.sig = JSON.stringify(news);
        nl.innerHTML = news.length ? news.map(n => `<article class="nj-item">
            <div class="nj-item-main">
                <div class="nj-item-title">${n.pinned ? '<span class="nj-badge pin">📌 Angepinnt</span>' : ''}<strong>${escHtml(n.title)}</strong></div>
                ${n.text ? `<p class="nj-item-text">${escHtml(n.text)}</p>` : ''}
            </div>${iconBtns('editNews', 'deleteNews', n.id)}</article>`).join('')
            : '<p class="nj-empty">Noch keine News veröffentlicht.</p>';
    }
    if (jl && jl.dataset.sig !== JSON.stringify(jobs)) {
        jl.dataset.sig = JSON.stringify(jobs);
        jl.innerHTML = jobs.length ? jobs.map(j => `<article class="nj-item">
            <div class="nj-item-main">
                <div class="nj-item-title"><strong>${escHtml(j.title)}</strong>${j.type ? `<span class="nj-badge">${escHtml(j.type)}</span>` : ''}</div>
                ${j.description ? `<p class="nj-item-text">${escHtml(j.description)}</p>` : ''}
            </div>${iconBtns('editJob', 'deleteJob', j.id)}</article>`).join('')
            : '<p class="nj-empty">Keine Stellen ausgeschrieben.</p>';
    }
    updateNjCounts();
}

function updateNjCounts() {
    document.querySelectorAll('.nj-count[data-for]').forEach(c => {
        const el = document.getElementById(c.dataset.for);
        if (el) c.textContent = el.value.length + ' / ' + el.maxLength;
    });
}
document.addEventListener('input', e => {
    if (e.target && e.target.closest && e.target.closest('.nj-form')) updateNjCounts();
});

function setNjEditing(kind, on) {
    const cancel = document.getElementById(kind + 'CancelBtn');
    if (cancel) cancel.style.display = on ? '' : 'none';
    const form = document.getElementById(kind + 'Form');
    if (form) form.classList.toggle('is-editing', on);
    const save = document.getElementById(kind + 'SaveBtn');
    if (save) save.textContent = on ? 'Änderungen speichern' : (kind === 'news' ? 'Veröffentlichen' : 'Speichern');
    updateNjCounts();
}

function resetNewsForm() {
    ['editNewsId', 'newsTitleInput', 'newsTextInput'].forEach(i => document.getElementById(i).value = '');
    document.getElementById('newsPinnedInput').checked = false;
    document.getElementById('newsFormHeading').textContent = 'News verfassen';
    setNjEditing('news', false);
}

function resetJobForm() {
    ['editJobId', 'jobTitleInput', 'jobTypeInput', 'jobDescInput', 'jobReqInput'].forEach(i => document.getElementById(i).value = '');
    document.getElementById('jobFormHeading').textContent = 'Stelle ausschreiben';
    setNjEditing('job', false);
}

const _json = { 'Content-Type': 'application/json' };

// Anfrage an die Datenbank: Fehler werden nicht mehr verschluckt
async function njRequest(url, method, body) {
    const res = await fetch(url, { method, headers: _json, body: body ? JSON.stringify(body) : undefined });
    let data = null;
    try { data = await res.json(); } catch (e) { /* leere Antwort */ }
    if (!res.ok || (data && data.error)) {
        const msg = (data && data.error) || ('Fehler ' + res.status);
        throw new Error(/Unbekannte Aktion/i.test(msg)
            ? 'Die Datenbank kennt diese Aktion nicht. Bitte supabase_update_termine.sql im Supabase SQL Editor ausführen.'
            : msg);
    }
    return data;
}

async function toggleApplications() {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    const next = !(appState.status && appState.status.applicationsOpen);
    try {
        const status = await njRequest('/api/status', 'POST', { applicationsOpen: next });
        if (!status || status.applicationsOpen !== next) {
            throw new Error('Die Datenbank hat die Bewerbungsphase nicht übernommen. Bitte supabase_update_termine.sql im Supabase SQL Editor ausführen.');
        }
    } catch (err) {
        return showToast('❌ ' + err.message);
    }
    await fetchState();
    showToast(next ? '✅ Bewerbungsphase offen' : '✅ Bewerbungsphase geschlossen');
}

async function saveNews() {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    const id = document.getElementById('editNewsId').value;
    const title = document.getElementById('newsTitleInput').value.trim();
    if (!title) return showToast('Titel angeben');
    const body = { title, text: document.getElementById('newsTextInput').value.trim(), pinned: document.getElementById('newsPinnedInput').checked };
    try { await njRequest(id ? `/api/news/${id}` : '/api/news/add', id ? 'PUT' : 'POST', body); }
    catch (err) { return showToast('❌ ' + err.message); }
    resetNewsForm();
    await fetchState();
    showToast('✅ Gespeichert');
}

function editNews(id) {
    const n = (appState.news || []).find(x => x.id === id);
    if (!n) return;
    document.getElementById('editNewsId').value = n.id;
    document.getElementById('newsTitleInput').value = n.title;
    document.getElementById('newsTextInput').value = n.text || '';
    document.getElementById('newsPinnedInput').checked = !!n.pinned;
    document.getElementById('newsFormHeading').textContent = 'News bearbeiten';
    setNjEditing('news', true);
    document.getElementById('newsForm').scrollIntoView({ behavior: 'smooth', block: 'center' });
}

async function deleteNews(id) {
    if (!await showActionConfirm('News löschen', 'Diese News wirklich löschen?', 'Löschen')) return;
    try { await njRequest(`/api/news/${id}`, 'DELETE'); }
    catch (err) { return showToast('❌ ' + err.message); }
    await fetchState();
    showToast('🗑️ Gelöscht');
}

async function saveJob() {
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    const id = document.getElementById('editJobId').value;
    const title = document.getElementById('jobTitleInput').value.trim();
    if (!title) return showToast('Stellenbezeichnung angeben');
    const body = { title, type: document.getElementById('jobTypeInput').value.trim(),
        description: document.getElementById('jobDescInput').value.trim(), requirements: document.getElementById('jobReqInput').value.trim() };
    try { await njRequest(id ? `/api/jobs/${id}` : '/api/jobs/add', id ? 'PUT' : 'POST', body); }
    catch (err) { return showToast('❌ ' + err.message); }
    resetJobForm();
    await fetchState();
    showToast('✅ Gespeichert');
}

function editJob(id) {
    const j = (appState.jobs || []).find(x => x.id === id);
    if (!j) return;
    document.getElementById('editJobId').value = j.id;
    document.getElementById('jobTitleInput').value = j.title;
    document.getElementById('jobTypeInput').value = j.type || '';
    document.getElementById('jobDescInput').value = j.description || '';
    document.getElementById('jobReqInput').value = j.requirements || '';
    document.getElementById('jobFormHeading').textContent = 'Stelle bearbeiten';
    setNjEditing('job', true);
    document.getElementById('jobForm').scrollIntoView({ behavior: 'smooth', block: 'center' });
}

async function deleteJob(id) {
    if (!await showActionConfirm('Stelle löschen', 'Diese Stellenausschreibung wirklich löschen?', 'Löschen')) return;
    try { await njRequest(`/api/jobs/${id}`, 'DELETE'); }
    catch (err) { return showToast('❌ ' + err.message); }
    await fetchState();
    showToast('🗑️ Gelöscht');
}

async function saveDish() {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const id = document.getElementById('editDishId').value;
    const name = document.getElementById('dishNameInput').value.trim();
    const category = document.getElementById('dishCatInput').value.trim() || 'Allgemein';
    const price = document.getElementById('dishPriceInput').value;
    const desc = document.getElementById('dishDescInput').value.trim();

    if (!name || !price) {
        return showToast('Name und Preis angeben');
    }

    if (id) {
        await fetch(`/api/menu/${id}`, {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ name, category, price, desc })
        });
    } else {
        await fetch('/api/menu/add', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ name, category, price, desc })
        });
    }

    await fetchState();

    showToast('✅ Gespeichert');
}

async function deleteDish(id) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    await fetch(`/api/menu/${id}`, { method: 'DELETE' });

    await fetchState();
}

async function deleteReservation(id) {
    await fetch(`/api/reservations/${id}`, { method: 'DELETE' });

    await fetchState();

    showToast('🗑️ Reservierung gelöscht');
}

function addToPos(id) {
    const item = appState.menu.find(i => String(i.id) === String(id));
    const existing = posCart.find(c => String(c.id) === String(id));

    if (existing) {
        existing.qty++;
    } else {
        posCart.push({ ...item, qty: 1 });
    }

    renderPosTicket();
}

function setPosQty(id, value) {
    const item = posCart.find(i => String(i.id) === String(id));

    if (!item) return;

    const qty = Math.max(1, Math.min(999, Math.floor(Number(value) || 1)));

    item.qty = qty;

    renderPosTicket();
}

function removePosItem(id) {
    posCart = posCart.filter(item => String(item.id) !== String(id));

    renderPosTicket();
}

function renderPosTicket() {
    let total = 0;

    document.getElementById('posItemsList').innerHTML =
        posCart.map(i => {
            total += i.price * i.qty;

            return `
                <div style="display:flex; justify-content:space-between; align-items:center; gap:10px; font-size:13px; margin:8px 0;">
                    <span style="flex:1;">
                        ${i.name}
                        <small style="display:block;color:#999;">
                            ${Number(i.price).toFixed(2).replace('.', ',')} € / Stück
                        </small>
                    </span>

                    <label style="display:flex;align-items:center;gap:6px;">
                        Anzahl
                        <input aria-label="Anzahl ${i.name}" type="number" min="1" max="999" value="${i.qty}" onchange="setPosQty('${i.id}', this.value)" style="width:64px;padding:7px;background:#181818;color:#fff;border:1px solid #555;border-radius:6px;">
                    </label>

                    <strong style="min-width:75px;text-align:right;">
                        ${(i.price * i.qty).toFixed(2).replace('.', ',')} €
                    </strong>

                    <button
                        type="button"
                        aria-label="${i.name} vom Bon entfernen"
                        title="Vom Bon entfernen"
                        onclick="removePosItem('${i.id}')"
                        style="border:1px solid #8b3434;background:#351b1b;color:#ffb4b4;border-radius:7px;padding:7px 10px;cursor:pointer;font-size:16px;line-height:1;">
                        ✕
                    </button>
                </div>
            `;
        }).join('');

    document.getElementById('posTotal').textContent =
        `${total.toFixed(2).replace('.', ',')} €`;
}

async function submitPosOrder() {
    if (posCart.length === 0) return;

    const table = document.getElementById('posTableInput').value || 'Tisch';

    const total = posCart.reduce(
        (s, i) => s + i.price * i.qty,
        0
    );

    await fetch('/api/orders', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            staffId: currentUser ? currentUser.id : null,
            customer: currentUser ? currentUser.name : 'POS',
            table,
            items: posCart,
            total
        })
    });

    posCart = [];

    showToast('✅ Bon gesendet');

    await fetchState();
}

function showActionConfirm(title, message, actionLabel) {
    return new Promise(resolve => {
        const modal = document.getElementById('customConfirmModal');

        if (!modal) {
            return resolve(window.confirm(`${title}\n${message}`));
        }

        const titleEl = document.getElementById('confirmModalTitle');
        const messageEl = document.getElementById('confirmModalMessage');
        const actionBtn = document.getElementById('confirmModalActionBtn');
        const cancelBtn = document.getElementById('confirmModalCancelBtn');

        if (!titleEl || !messageEl || !actionBtn || !cancelBtn) {
            return resolve(window.confirm(`${title}\n${message}`));
        }

        titleEl.textContent = title;
        messageEl.textContent = message;
        actionBtn.textContent = actionLabel;

        modal.classList.add('open');

        const finish = value => {
            modal.classList.remove('open');
            actionBtn.onclick = null;
            cancelBtn.onclick = null;
            resolve(value);
        };

        actionBtn.onclick = () => finish(true);
        cancelBtn.onclick = () => finish(false);
    });
}

async function archiveOrder(id) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const ok = await showActionConfirm(
        `Bestellung #${id} archivieren?`,
        'Die Bestellung wird aus der Live-Küche ins Archiv verschoben.',
        'Ins Archiv'
    );

    if (!ok) return;

    const res = await fetch(`/api/orders/${id}/archive`, {
        method: 'POST'
    });

    if (!res.ok) {
        const e = await res.json();
        return showToast(e.error || 'Archivieren fehlgeschlagen');
    }

    await fetchState();

    showToast('Bestellung archiviert');
}

async function deleteArchivedOrder(id) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const ok = await showActionConfirm(
        `Bestellung #${id} endgültig löschen?`,
        'Diese Aktion kann nicht rückgängig gemacht werden.',
        'Endgültig löschen'
    );

    if (!ok) return;

    const res = await fetch(`/api/orders/${id}`, {
        method: 'DELETE'
    });

    if (!res.ok) {
        const e = await res.json();
        return showToast(e.error || 'Löschen fehlgeschlagen');
    }

    await fetchState();

    showToast('Archivierte Bestellung gelöscht');
}

async function markOrderDone(id) {
    await fetch(`/api/orders/${id}/status`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ status: 'Fertig' })
    });

    await fetchState();
}

async function toggleShopOpen() {
    if (!currentUser) return;

    const res = await fetch('/api/shop/toggle', {
        method: 'POST'
    });

    if (!res.ok) {
        const e = await res.json();
        return showToast(e.error || 'Status konnte nicht geändert werden');
    }

    await fetchState();

    showToast(
        appState.status.isOpen
            ? 'Der Laden ist jetzt geöffnet.'
            : 'Der Laden ist jetzt geschlossen.'
    );
}

async function changeWorkload(workload) {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    await fetch('/api/status', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ workload })
    });

    await fetchState();
}

async function saveWebhook() {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const discordWebhook =
        document.getElementById('discordWebhookInput').value;

    await fetch('/api/status', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ discordWebhook })
    });

    showToast('Webhook gespeichert');
}

async function saveDiscordInvite() {
    if (!isManagementUser(currentUser)) {
        return showToast('❌ Nur Führungsebene');
    }

    const discordInvite =
        document.getElementById('discordInviteInput').value.trim();

    if (
        discordInvite &&
        !/^https:\/\/(discord\.gg|discord\.com\/invite)\//i.test(discordInvite)
    ) {
        return showToast('Bitte einen gültigen Discord-Einladungslink eingeben.');
    }

    const res = await fetch('/api/status', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ discordInvite })
    });

    if (!res.ok) {
        return showToast('Discord-Link konnte nicht gespeichert werden');
    }

    await fetchState();

    showToast('Discord-Einladungslink gespeichert');
}

function showToast(msg) {
    const t = document.getElementById('toast');

    if (!t) return;

    t.textContent = msg;
    t.style.display = 'block';

    setTimeout(() => {
        t.style.display = 'none';
    }, 4000);
}

// ===== Team-Meldungen: alle neuen Ereignisse sammeln sich in EINER Liste (kein ständiges Aufpoppen) =====
let notifList = [];
let notifSeq = 0;
let lastBeep = 0;
const baseTitle = document.title;

function beep() {
    try {
        const ctx = new (window.AudioContext || window.webkitAudioContext)();
        const o = ctx.createOscillator(), g = ctx.createGain();
        o.connect(g); g.connect(ctx.destination); o.frequency.value = 880; g.gain.value = 0.08;
        o.start(); setTimeout(() => { o.stop(); ctx.close(); }, 260);
    } catch (e) { /* ohne Ton weitermachen */ }
}

function showTeamPopup(eyebrow, title, text) {
    notifList.unshift({ id: ++notifSeq, eyebrow, title, text, at: new Date() });
    renderNotifList();
    const modal = document.getElementById('centerNotificationModal');
    if (modal) modal.classList.add('open');
    // höchstens ein Signalton alle 3 Sekunden, auch wenn mehrere Meldungen gleichzeitig kommen
    if (Date.now() - lastBeep > 3000) { lastBeep = Date.now(); beep(); }
}

function renderNotifList() {
    const box = document.getElementById('notifList');
    if (!box) return;
    const n = notifList.length;
    document.title = n ? `🔔 (${n}) ` + baseTitle : baseTitle;
    const head = document.getElementById('notifCount');
    if (head) head.textContent = n === 1 ? '1 neue Meldung' : n + ' neue Meldungen';
    box.innerHTML = notifList.map(it => `
        <div class="notif-item">
            <button type="button" class="notif-x" title="Entfernen" onclick="dismissNotif(${it.id})">×</button>
            <div class="notif-eyebrow">${escHtml(it.eyebrow)} · ${it.at.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })} Uhr</div>
            <div class="notif-title">${escHtml(it.title)}</div>
            <div class="notif-text">${escHtml(it.text)}</div>
        </div>`).join('');
}

function dismissNotif(id) {
    notifList = notifList.filter(x => x.id !== id);
    if (!notifList.length) return closeCenterNotification();
    renderNotifList();
}

function showCenterAlert(text) {
    showTeamPopup('🚨 NEUE RESERVIERUNG EINGETROFFEN 🚨', 'Tisch-Reservierung', text);
}

function closeCenterNotification() {
    const modal = document.getElementById('centerNotificationModal');
    if (modal) modal.classList.remove('open');
    notifList = [];
    document.title = baseTitle;
}

// Erkennt neue Einträge (Reservierung, Bestellung, Terminanfrage, alter VIP-Antrag) an ihrer ID
let seenEvt = null;
function evtKey(x) { return String(x && x.id != null ? x.id : JSON.stringify(x)); }
function checkNewEvents(state) {
    const defs = [
        ['reservations', '🚨 NEUE RESERVIERUNG EINGETROFFEN 🚨', 'Tisch-Reservierung', r =>
            `Name: ${r.name}\nPersonen: ${r.guests} Gäste\nWann: ${fmtDate(r.date)} um ${r.time} Uhr\nBereich: ${r.type}${r.tables && r.tables.length ? '\nTisch: ' + r.tables.join(', ') : ''}\nTelefon: ${r.phone || 'Nicht angegeben'}\nAnmerkungen: ${r.notes || 'Keine'}`],
        ['orders', '🛒 NEUE BESTELLUNG 🛒', 'Bestellung', o => `Bestellung #${o.id}\nTisch/Ort: ${o.table}`],
        ['appointments', '📅 NEUE TERMINANFRAGE 📅', 'Terminanfrage', a =>
            `Name: ${a.name} (Konto: ${a.customerUsername})\nAnliegen: ${a.concern}\nWunschtermin: ${fmtDate(a.date)} um ${a.time}\nTelefon: ${a.phone || '–'}`],
        ['vipApplications', '👑 VIP-ANTRAG (ALTES SYSTEM) 👑', 'VIP-Antrag', v => `${v.username} beantragt ${v.tier}\nHandy: ${v.phone}`]
    ];
    const cur = {};
    defs.forEach(([key]) => { cur[key] = new Set((state[key] || []).map(evtKey)); });
    if (seenEvt && currentUser) {
        defs.forEach(([key, eyebrow, title, fmt]) => {
            if (key === 'vipApplications' && isVipBlocked(currentUser)) return;
            (state[key] || []).filter(x => !seenEvt[key].has(evtKey(x))).reverse()
                .forEach(x => showTeamPopup(eyebrow, title, fmt(x)));
        });
    }
    // Ohne Anmeldung merken wir uns den Stand nicht neu: so erscheinen Neuigkeiten direkt nach dem Login
    if (!seenEvt || currentUser) seenEvt = cur;
}

// 2026-11-17 -> 17.11.2026
function fmtDate(iso) {
    var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(iso || ''));
    return m ? m[3] + '.' + m[2] + '.' + m[1] : String(iso || '');
}


// ===== Adventskalender: Gewinne einsehen und einlösen (alle Mitarbeiter) =====
let adventStaffData = { claims: [], prizes: [], today: 0 };

async function loadAdventStaff() {
    const box = document.getElementById('adventStaffClaims');
    if (box) box.innerHTML = '<p style="color:#888;">Lade …</p>';
    try {
        const res = await fetch('/api/staff/advent', { method: 'POST' });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Fehler');
        adventStaffData = data;
        renderAdventStaff();
    } catch (err) {
        if (box) box.innerHTML = '<p style="color:#e8574a;">' + escHtml(err.message) + '<br>Wurde supabase_advent.sql schon ausgeführt?</p>';
    }
}

function renderAdventStaff() {
    const box = document.getElementById('adventStaffClaims');
    if (!box) return;
    const q = ((document.getElementById('adventSearch') || {}).value || '').trim().toLowerCase();
    const claims = (adventStaffData.claims || []).filter(c =>
        !q || String(c.username).toLowerCase().includes(q) || String(c.code).toLowerCase().includes(q));
    const open = claims.filter(c => !c.redeemedAt).length;
    const info = document.getElementById('adventStaffInfo');
    if (info) info.textContent = `${claims.length} geöffnete Türchen · ${open} Gewinn(e) noch nicht eingelöst. Heute ist Türchen ${adventStaffData.today >= 1 && adventStaffData.today <= 24 ? adventStaffData.today : '–'}.`;
    box.innerHTML = claims.length ? claims.map(c => `
        <div class="admin-list-item" style="display:flex;justify-content:space-between;align-items:center;gap:12px;padding:12px 0;border-bottom:1px solid rgba(255,255,255,.08);">
            <div>
                <strong>${escHtml(c.username)}</strong> · Türchen ${c.day}
                <div style="color:#f5c77e;">${escHtml(c.title)}</div>
                ${/VIP/.test(c.title) && !c.redeemedAt ? '<div class="muted-small" style="color:#f5c77e;">👑 Manager/Geschäftsführung: Tab „Ehren-VIP“, Stufe „Silber VIP“, 7 Tage eintragen (endet automatisch, nur Manager/Geschäftsführung).</div>' : ''}
                <div class="muted-small">Code <strong>${escHtml(c.code)}</strong> · geöffnet ${new Date(c.openedAt).toLocaleString('de-DE')}${c.redeemedAt ? ' · eingelöst ' + new Date(c.redeemedAt).toLocaleString('de-DE') : ''}</div>
            </div>
            <button type="button" class="${c.redeemedAt ? 'btn-nav-outline' : 'btn-red'}" onclick="redeemAdvent(${Number(c.id)}, ${c.redeemedAt ? 'false' : 'true'})">${c.redeemedAt ? 'Zurücknehmen' : 'Einlösen'}</button>
        </div>`).join('') : '<p style="color:#888;">Keine passenden Einträge.</p>';

    const pb = document.getElementById('adventStaffPrizes');
    if (pb) pb.innerHTML = (adventStaffData.prizes || []).map(p =>
        `<div style="padding:6px 0;border-bottom:1px solid rgba(255,255,255,.06);"><strong>${['', 'Gewöhnlich', 'Ungewöhnlich', 'Selten', 'Legendär'][p.tier] || ''}</strong> · ${escHtml(p.title)} <span class="muted-small">– ${escHtml(p.descr)} · ${p.chance} %${p.minDay > 1 ? ' · ab ' + p.minDay + '. Dez.' : ''}</span></div>`).join('');
}

async function redeemAdvent(id, redeemed) {
    try {
        const res = await fetch('/api/staff/advent/redeem', {
            method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ id, redeemed })
        });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Fehler');
        showToast(redeemed ? '✅ Gewinn eingelöst' : '↩️ Einlösung zurückgenommen');
        loadAdventStaff();
    } catch (err) { showToast('❌ ' + err.message); }
}


// ===== Ehren-VIP: nur Mitarbeiter vergeben (nicht käuflich) =====
let svipData = [];

function svipPreset() {
    const silver = document.getElementById('svipTier').value === 'Silber VIP';
    document.getElementById('svipDiscount').value = silver ? 5 : 15;
    document.getElementById('svipDays').value = silver ? '7' : '0';
}

async function loadSvip() {
    if (!canEhrenVip(currentUser)) return showToast('❌ Ehren-VIP nur für Manager und Geschäftsführung');
    const dl = document.getElementById('svipCustomers');
    if (dl) dl.innerHTML = (appState.customers || []).map(c => `<option value="${escHtml(c.username)}"></option>`).join('');
    const box = document.getElementById('svipList');
    if (box) box.innerHTML = '<p style="color:#888;">Lade …</p>';
    try {
        const res = await fetch('/api/staff/svip', { method: 'POST' });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Fehler');
        svipData = data.grants || [];
        renderSvip();
    } catch (err) {
        if (box) box.innerHTML = '<p style="color:#e8574a;">' + escHtml(err.message) + '<br>Wurde supabase_special_vip.sql schon ausgeführt?</p>';
    }
}

function renderSvip() {
    const box = document.getElementById('svipList');
    if (!box) return;
    box.innerHTML = svipData.length ? svipData.map(g => `
        <div style="display:flex;justify-content:space-between;align-items:center;gap:12px;padding:12px 0;border-bottom:1px solid rgba(255,255,255,.08);${g.active ? '' : 'opacity:.55;'}">
            <div>
                <strong>${escHtml(g.username)}</strong> · ${escHtml(g.tier)} · ${Number(g.discount)} %
                <div class="muted-small">${g.active ? '✅ aktiv' : (g.revokedAt ? '⛔ entzogen' : '⌛ abgelaufen')} · vergeben von ${escHtml(g.grantedBy || '–')} am ${new Date(g.grantedAt).toLocaleDateString('de-DE')} · ${g.expiresAt ? 'bis ' + new Date(g.expiresAt).toLocaleDateString('de-DE') : 'unbefristet'}</div>
            </div>
            ${g.active ? `<button type="button" class="btn-nav-outline" onclick="revokeSvip(${Number(g.id)})">Entziehen</button>` : ''}
        </div>`).join('') : '<p style="color:#888;">Noch kein Ehren-VIP vergeben.</p>';
}

async function grantSvip() {
    if (!canEhrenVip(currentUser)) return showToast('❌ Ehren-VIP nur für Manager und Geschäftsführung');
    const typed = document.getElementById('svipUser').value.trim();
    if (!typed) return showToast('Bitte einen Kunden angeben');
    const known = (appState.customers || []).find(c => String(c.username).toLowerCase() === typed.toLowerCase());
    if (!known) return showToast('❌ Kein Kunde mit diesem Namen gefunden');
    try {
        const res = await fetch('/api/staff/svip/grant', {
            method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                username: known.username,
                tier: document.getElementById('svipTier').value,
                discount: document.getElementById('svipDiscount').value,
                days: document.getElementById('svipDays').value,
                by: currentUser ? currentUser.name : ''
            })
        });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Fehler');
        document.getElementById('svipUser').value = '';
        showToast('👑 VIP an ' + known.username + ' vergeben');
        loadSvip();
    } catch (err) { showToast('❌ ' + err.message); }
}

async function revokeSvip(id) {
    if (!canEhrenVip(currentUser)) return showToast('❌ Ehren-VIP nur für Manager und Geschäftsführung');
    if (!await showActionConfirm('VIP entziehen?', 'Der Kunde verliert dieses VIP sofort.', 'Entziehen')) return;
    try {
        const res = await fetch('/api/staff/svip/revoke', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ id }) });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Fehler');
        showToast('↩️ VIP entzogen');
        loadSvip();
    } catch (err) { showToast('❌ ' + err.message); }
}



// ===== Zugriff auf VIP-Anträge: Azubi, Kellner und Köche dürfen sie weder sehen noch bearbeiten (auch nicht den Chat) =====
const VIP_BLOCKED_WORDS = ['azubi', 'kellner', 'koch'];   // Teil des Rangnamens, Groß/Klein egal (trifft z. B. auch „Sushi-Koch“)
function isVipBlocked(user) {
    if (!user) return true;
    if (isDeveloperUser(user) || isManagementUser(user)) return false;   // Developer und Führungsebene dürfen immer
    const r = String(user.role || '').toLowerCase();
    return VIP_BLOCKED_WORDS.some(w => r.includes(w));
}
// Ehren-VIP (nicht käuflich) darf nur Manager und Geschäftsführung/-leitung vergeben, sehen und entziehen
const EHREN_VIP_WORDS = ['manager', 'geschäftsführung', 'geschäftsleitung'];
function canEhrenVip(user) {
    if (!user) return false;
    if (isDeveloperUser(user)) return true;
    const r = String(user.role || '').toLowerCase();
    return EHREN_VIP_WORDS.some(w => r.includes(w));
}
function applyVipAccess() {
    const btn = document.getElementById('tabBtnVipChat');
    if (btn) btn.style.display = isVipBlocked(currentUser) ? 'none' : '';
    const sb = document.getElementById('tabBtnSvip');
    if (sb) sb.style.display = canEhrenVip(currentUser) ? '' : 'none';
}

// ===== VIP-Anträge mit Chat (Team) =====
let vipChat = [];
let vipChatSig = '';
let vipChatSeen = null;      // { requests:Set, msgs:Set } – für Popups
let vipChatBusy = false;

async function fetchVipChat() {
    const res = await fetch('/api/staff/vipchat', { method: 'POST' });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || 'Fehler');
    return data.requests || [];
}

async function loadVipChat() {
    if (isVipBlocked(currentUser)) return showToast('❌ Kein Zugriff auf VIP-Anträge');
    const box = document.getElementById('vipChatList');
    try {
        vipChat = await fetchVipChat();
        vipChatSig = '';
        renderVipChat();
    } catch (err) {
        if (box) box.innerHTML = '<p style="color:#e8574a;">' + escHtml(err.message) + '<br>Wurde supabase_vip_chat.sql schon ausgeführt?</p>';
    }
}

// läuft im Hintergrund (alle 8 s) und meldet neue Anträge / Kunden-Nachrichten per Popup
async function pollVipChat() {
    if (!currentUser || isVipBlocked(currentUser) || vipChatBusy || document.hidden) return;
    vipChatBusy = true;
    try {
        const list = await fetchVipChat();
        const reqs = new Set(list.map(r => r.id));
        const msgs = new Set();
        list.forEach(r => r.messages.forEach(m => msgs.add(m.id)));
        if (vipChatSeen) {
            list.filter(r => !vipChatSeen.requests.has(r.id)).reverse().forEach(r =>
                showTeamPopup('👑 NEUER VIP-ANTRAG 👑', 'VIP-Antrag', `${r.username} beantragt ${r.tier}\nHandy: ${r.phone}\n\nChat im Tab „💬 VIP-Anträge“ öffnen.`));
            list.forEach(r => r.messages.filter(m => m.sender === 'customer' && !vipChatSeen.msgs.has(m.id) && vipChatSeen.requests.has(r.id))
                .forEach(m => showTeamPopup('💬 NEUE VIP-NACHRICHT 💬', r.username, `${m.body}\n\n(Antrag #${r.id}, ${r.tier})`)));
        }
        vipChatSeen = { requests: reqs, msgs };
        vipChat = list;
        const open = list.filter(r => r.status === 'Offen' || r.status === 'Warteliste').length;
        const badge = document.getElementById('vipChatBadge');
        if (badge) { badge.style.display = open ? 'inline-block' : 'none'; badge.textContent = open; }
        if (document.getElementById('panel-vipchat') && document.getElementById('panel-vipchat').classList.contains('active')) renderVipChat();
    } catch (e) { /* SQL evtl. noch nicht eingespielt: still bleiben */ }
    vipChatBusy = false;
}
setInterval(pollVipChat, 8000);

function renderVipChat() {
    const box = document.getElementById('vipChatList');
    if (!box) return;
    if (isVipBlocked(currentUser)) { box.innerHTML = '<p style="color:#888;">Kein Zugriff.</p>'; return; }
    const sig = JSON.stringify(vipChat.map(r => [r.id, r.status, r.messages.length]));
    if (sig === vipChatSig && box.innerHTML) return;
    vipChatSig = sig;
    const drafts = {};
    box.querySelectorAll('input[data-vcreq]').forEach(i => drafts[i.dataset.vcreq] = i.value);
    const colors = { Offen: '#f5c77e', Akzeptiert: '#2ecc71', Warteliste: '#e67e22', Abgelehnt: '#c82333' };
    const mgmt = isManagementUser(currentUser);
    box.innerHTML = vipChat.length ? vipChat.map(r => {
        const cust = (appState.customers || []).find(c => String(c.username).toLowerCase() === String(r.username).toLowerCase());
        const needsGrant = mgmt && r.status === 'Akzeptiert' && cust && cust.vipStatus !== r.tier;
        return `<div class="list-item-card" style="flex-direction:column;align-items:stretch;gap:10px;margin-bottom:14px;">
            <div style="display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap;">
                <div><strong>${escHtml(r.username)}</strong> beantragt <span style="color:#d4af37;">${escHtml(r.tier)}</span>
                    <div style="font-size:12px;color:#aaa;margin-top:3px;">Antrag #${r.id} · 📞 <code>${escHtml(r.phone)}</code> · ${new Date(r.createdAt).toLocaleString('de-DE')}${r.decidedBy ? ' · entschieden von ' + escHtml(r.decidedBy) : ''}</div></div>
                <strong style="color:${colors[r.status] || '#aaa'};">${escHtml(r.status)}</strong>
            </div>
            <div data-vcmsgs="${r.id}" style="max-height:260px;overflow-y:auto;display:flex;flex-direction:column;gap:6px;padding:8px;background:rgba(255,255,255,.03);border-radius:8px;">
                ${r.messages.map(m => `<div style="max-width:85%;padding:7px 11px;border-radius:12px;font-size:13px;white-space:pre-wrap;word-break:break-word;${m.sender === 'customer' ? 'align-self:flex-start;background:rgba(255,255,255,.08);' : m.sender === 'team' ? 'align-self:flex-end;background:rgba(200,35,51,.28);' : 'align-self:center;color:#888;font-size:12px;'}"><div style="font-size:10px;opacity:.6;">${escHtml(m.author || '')}</div>${escHtml(m.body)}</div>`).join('')}
            </div>
            <div style="display:flex;gap:8px;"><input type="text" maxlength="1000" style="flex:1;" placeholder="Nachricht an ${escHtml(r.username)} …" data-vcreq="${r.id}" value="${escHtml(drafts[r.id] || '')}" onkeydown="if(event.key==='Enter')sendVipChat(${r.id})"><button type="button" class="btn-red" onclick="sendVipChat(${r.id})">Senden</button></div>
            ${mgmt ? `<div style="display:flex;gap:6px;flex-wrap:wrap;">
                <button type="button" class="btn-white" style="padding:6px 10px;font-size:11px;background:#2ecc71;color:#fff;" onclick="decideVip(${r.id}, 'Akzeptiert')">Akzeptieren</button>
                <button type="button" class="btn-white" style="padding:6px 10px;font-size:11px;background:#e67e22;color:#fff;" onclick="decideVip(${r.id}, 'Warteliste')">Warteliste</button>
                <button type="button" class="btn-red" style="padding:6px 10px;font-size:11px;" onclick="decideVip(${r.id}, 'Abgelehnt')">Ablehnen</button>
                ${r.status === 'Abgelehnt' ? `<button type="button" class="btn-nav-outline" style="padding:6px 10px;font-size:11px;" onclick="deleteVipRequest(${r.id})">🗑️ Löschen</button>` : ''}
                ${needsGrant ? `<button type="button" class="btn-nav-outline" style="padding:6px 10px;font-size:11px;" onclick="grantVipFromRequest(${r.id})">👑 ${escHtml(r.tier)} jetzt beim Kunden eintragen</button>` : ''}
            </div>` : ''}
        </div>`;
    }).join('') : '<p style="color:#888;">Noch keine VIP-Anträge.</p>';
    box.querySelectorAll('[data-vcmsgs]').forEach(m => m.scrollTop = m.scrollHeight);
}

async function sendVipChat(id) {
    if (isVipBlocked(currentUser)) return showToast('❌ Kein Zugriff auf VIP-Anträge');
    const inp = document.querySelector(`input[data-vcreq="${id}"]`);
    if (!inp || !inp.value.trim()) return;
    try {
        const res = await fetch('/api/staff/vipchat/send', { method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ requestId: id, body: inp.value.trim(), by: currentUser ? currentUser.name : '' }) });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Fehler');
        inp.value = '';
        await loadVipChat();
    } catch (err) { showToast('❌ ' + err.message); }
}

async function decideVip(id, status) {
    if (isVipBlocked(currentUser)) return showToast('❌ Kein Zugriff auf VIP-Anträge');
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    try {
        const res = await fetch('/api/staff/vipchat/decide', { method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ requestId: id, status, by: currentUser ? currentUser.name : '' }) });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Fehler');
        showToast(`✅ Antrag auf „${status}“ gesetzt`);
        await loadVipChat();
        if (status === 'Akzeptiert') {
            const r = vipChat.find(x => x.id === id);
            if (r && await showActionConfirm('VIP jetzt eintragen?', `${r.tier} direkt beim Kunden ${r.username} eintragen?`, 'Eintragen')) grantVipFromRequest(id);
        }
    } catch (err) { showToast('❌ ' + err.message); }
}

async function deleteVipRequest(id) {
    if (isVipBlocked(currentUser)) return showToast('❌ Kein Zugriff auf VIP-Anträge');
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    const ok = await showActionConfirm('Antrag löschen?', 'Der abgelehnte Antrag samt Chat wird dauerhaft entfernt.', 'Ja, löschen');
    if (!ok) return;
    try {
        const res = await fetch('/api/staff/vipchat/delete', { method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ requestId: id }) });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Löschen fehlgeschlagen');
        showToast('🗑️ Antrag gelöscht');
        await loadVipChat();
    } catch (err) { showToast('❌ ' + err.message); }
}

async function deleteRejectedVipRequests() {
    if (isVipBlocked(currentUser)) return showToast('❌ Kein Zugriff auf VIP-Anträge');
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    const count = vipChat.filter(r => r.status === 'Abgelehnt').length;
    if (!count) return showToast('Keine abgelehnten Anträge vorhanden.');
    const ok = await showActionConfirm('Alle abgelehnten löschen?', `${count} abgelehnte Anträge samt Chat werden dauerhaft entfernt.`, 'Ja, alle löschen');
    if (!ok) return;
    try {
        const res = await fetch('/api/staff/vipchat/delete', { method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ onlyRejected: true }) });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Löschen fehlgeschlagen');
        showToast('🗑️ Abgelehnte Anträge gelöscht');
        await loadVipChat();
    } catch (err) { showToast('❌ ' + err.message); }
}

async function grantVipFromRequest(id) {
    if (isVipBlocked(currentUser)) return showToast('❌ Kein Zugriff auf VIP-Anträge');
    if (!isManagementUser(currentUser)) return showToast('❌ Nur Führungsebene');
    const r = vipChat.find(x => x.id === id);
    const c = r && (appState.customers || []).find(x => String(x.username).toLowerCase() === String(r.username).toLowerCase());
    if (!c) return showToast('❌ Kundenkonto nicht gefunden');
    await updateCustomerStatus(c.id, r.tier, c.isStammkunde, c.hasHausverbot);
    vipChatSig = '';
    renderVipChat();
}
