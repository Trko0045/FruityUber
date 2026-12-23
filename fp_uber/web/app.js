'use strict';

const $ = (id) => document.getElementById(id);
const resource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'fp_uber';

const state = {
    view: null,
    car: 1,
    mode: 'drive',
    spot: null,          // pin dropped on the map, world coordinates
    camera: null,        // { x, y, zoom }: picture pixel in the middle, screen pixels per picture pixel
    follow: true,        // camera follows the ride until the player drags or zooms
    stage: '',           // what the camera was last fitted to
    settings: false,     // settings screen open
};

function post(name, body) {
    fetch(`https://${resource}/${name}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body || {}),
    }).catch(() => {});
}

const action = (name, data) => post('action', { name, data });

/* ---------- translation: the English text is the key ---------- */
function t(text, values) {
    const strings = (state.view && state.view.strings) || {};
    let out = strings[text] || text;
    for (const [key, value] of Object.entries(values || {})) out = out.replace(`{${key}}`, value);
    return out;
}

/* ---------- small DOM helper (text is never parsed as HTML) ---------- */
function el(tag, props, ...children) {
    const node = document.createElement(tag);
    Object.assign(node, props || {});
    node.append(...children.filter((child) => child !== null && child !== undefined && child !== false));
    return node;
}

const money = (amount) => `${amount} ${state.view.currency}`;

function carIcon() {
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('viewBox', '0 0 48 24');
    svg.setAttribute('class', 'carside');
    const path = document.createElementNS(ns, 'path');
    path.setAttribute('d', 'M2 17v-5l7-2 6-6h16l8 7 7 2v4h-5a5 5 0 0 0-10 0H19a5 5 0 0 0-10 0zM14 19a3 3 0 1 0 .1 0zM36 19a3 3 0 1 0 .1 0z');
    svg.append(path);
    return svg;
}

function row(icon, title, sub, price, onClick, selected) {
    return el('button', { className: selected ? 'row selected' : 'row', onclick: onClick },
        icon,
        el('span', { className: 'grow' }, el('b', { textContent: title }),
            sub ? el('span', { className: 'muted', textContent: sub }) : null),
        price ? el('span', { className: 'price', textContent: price }) : null);
}

const button = (label, style, onClick) =>
    el('button', { className: style ? `btn ${style}` : 'btn', textContent: label, onclick: onClick });

/* ---------- screens ---------- */
const screens = {
    settings(view) {
        const choose = (title, key, options) => {
            const seg = el('div', { className: 'seg' });
            let chosen = view.prefs[key];
            if (key === 'language' && chosen === 'phone' && !view.phoneLanguage) chosen = view.language;
            for (const [value, label] of options) {
                seg.append(el('button', { className: chosen === value ? 'on' : '', textContent: label,
                    onclick: () => post('pref', { key, value }) }));
            }
            return [el('div', { className: 'muted', textContent: title }), seg];
        };
        const parts = [
            el('h1', { textContent: t('Settings') }),
            // language names are always written in their own language
            ...choose(t('Language'), 'language', [...(view.phoneLanguage ? [['phone', t('Phone')]] : []), ['en', 'English'], ['da', 'Dansk']]),
            ...choose(t('Theme'), 'theme', [['phone', t('Phone')], ['dark', t('Dark')], ['light', t('Light')]]),
        ];
        const preference = (key, label, sub) => {
            const on = view.prefs[key] !== false;
            const node = row(null, t(label), t(sub), null, () => post('pref', { key, value: on ? 'off' : 'on' }));
            node.append(el('span', { className: on ? 'switch on' : 'switch' }));
            return node;
        };
        parts.push(
            preference('safe', 'Safe drop-off', 'Closest safe spot to your destination'),
            preference('curb', 'Stop at the curb', 'Pickup and drop-off at the side of the road'),
            preference('uturn', 'Avoid U-turns', 'The driver goes on and around instead'),
            preference('lane', 'Never the wrong way', 'Starts, drives and stops on the right side'));
        if (view.admin) {
            const toggle = (key, label, sub) => {
                const node = row(null, t(label), t(sub), null, () => action('setting', { key, value: !view.admin[key] }));
                node.append(el('span', { className: view.admin[key] ? 'switch on' : 'switch' }));
                return node;
            };
            parts.push(
                el('div', { className: 'muted', textContent: `${t('Admin')}: ${t('Applies to every ride on the server')}` }),
                toggle('noTunnels', 'No drop-off in tunnels', 'Rides end outside'),
                toggle('noHighways', 'No drop-off on highways', 'Rides end off the highway'));
        }
        parts.push(button(t('Done'), 'primary', () => { state.settings = false; render(); }));
        return [el('div', { className: 'list' }, ...parts)];
    },

    home(view) {
        const parts = [el('h1', { textContent: t('Where to?') })];
        if (state.spot) {
            parts.push(
                el('div', { className: 'muted', textContent: t('Pin dropped. Go there?') }),
                button(t('Set as destination'), 'primary', () => { post('spot', state.spot); state.spot = null; }),
                button(t('Remove pin'), '', () => { state.spot = null; render(); }));
            return parts;
        }
        parts.push(el('div', { className: 'muted', textContent: t('Pick a place, or tap anywhere on the map') }));
        parts.push(button(t('Open game map'), '', () => post('gamemap')));
        const list = el('div', { className: 'list' });
        if (!view.places.some((place) => place.id === 0)) {
            list.append(el('div', { className: 'muted', textContent: t('Tip: a waypoint on your GTA map shows up here.') }));
        }
        for (const place of view.places) {
            list.append(row(el('span', { className: place.id === 0 ? 'dot square' : 'dot' }), t(place.name),
                null, t('from {price}', { price: money(place.price) }), () => action('dest', place.id)));
        }
        parts.push(list);
        return parts;
    },

    offer(view) {
        if (!view.cars.some((car) => car.id === state.car)) state.car = view.cars[0].id;
        const list = el('div', { className: 'list' });
        for (const car of view.cars) {
            list.append(row(carIcon(), car.name, t(car.info), money(car.price),
                () => { state.car = car.id; render(); }, car.id === state.car));
        }
        const modes = el('div', { className: 'seg' });
        for (const [mode, label] of [['drive', t('Drive me there')], ['fast', t('Fast travel')]]) {
            modes.append(el('button', { className: state.mode === mode ? 'on' : '', textContent: label,
                onclick: () => { state.mode = mode; render(); } }));
        }
        return [
            el('div', { className: 'row' },
                el('span', { className: 'dot square' }),
                el('span', { className: 'grow' }, el('span', { className: 'muted', textContent: t('Destination') }),
                    el('b', { textContent: t(view.dest.name) })),
                el('button', { className: 'muted', textContent: t('Change'), onclick: () => action('back') })),
            list,
            modes,
            button(t('Book now'), 'primary', () => action('order', { car: state.car, mode: state.mode })),
        ];
    },

    ride(view) {
        const ride = view.ride;
        const parts = [el('div', null,
            el('h1', { textContent: t(ride.status) }),
            el('div', { className: 'muted', textContent: ride.hint ? t(ride.hint) : t('To {place}', { place: t(ride.dest.name) }) }))];
        if (ride.driver) {
            parts.push(el('div', { className: 'driverCard' },
                el('div', { className: 'avatar', textContent: ride.driverName.charAt(0) }),
                el('div', { className: 'grow', style: 'flex:1' },
                    el('b', { textContent: ride.driverName }),
                    el('div', { className: 'muted', textContent: `\u2605 ${ride.rating}` })),
                el('div', { className: 'right' },
                    el('div', { className: 'muted', textContent: ride.car }),
                    ride.plate ? el('span', { className: 'plate', textContent: ride.plate }) : null)));
        }
        parts.push(el('div', { className: 'row' },
            el('span', { className: 'grow' }, el('span', { className: 'muted', textContent: ride.paid ? t('Paid') : t('Pay when the ride starts') }),
                el('b', { textContent: t('{car} to {place}', { car: ride.car, place: t(ride.dest.name) }) })),
            el('span', { className: 'price', textContent: money(ride.price) })));

        const main = ride.buttons.filter((b) => b.style === 'primary');
        const rest = ride.buttons.filter((b) => b.style !== 'primary' && b.style !== 'danger');
        const danger = ride.buttons.filter((b) => b.style === 'danger');
        const make = (b) => button(t(b.label), b.style, () => action(b.action));
        parts.push(...main.map(make));
        if (rest.length) parts.push(el('div', { className: 'pair' }, ...rest.map(make)));
        parts.push(...danger.map(make));
        return parts;
    },
};

/* ---------- map ---------- */
const toPixel = (point) => ({
    x: state.view.map.originX + point.x / state.view.map.metres,
    y: state.view.map.originY - point.y / state.view.map.metres,
});

const toWorld = (pixel) => ({
    x: (pixel.x - state.view.map.originX) * state.view.map.metres,
    y: (state.view.map.originY - pixel.y) * state.view.map.metres,
});

function mapSize() {
    const box = $('mapbox');
    // the sheet overlaps the bottom edge, and the header the top
    return { width: box.clientWidth, height: box.clientHeight };
}

function toScreen(point) {
    const pixel = toPixel(point), size = mapSize(), camera = state.camera;
    return {
        x: size.width / 2 + (pixel.x - camera.x) * camera.zoom,
        y: size.height / 2 + (pixel.y - camera.y) * camera.zoom,
    };
}

// zoom is kept in "screen pixels per metre" limits so both map pictures behave the same
const zoomLimits = () => ({ min: 0.03 * state.view.map.metres, max: 0.9 * state.view.map.metres });
const clampZoom = (zoom) => Math.min(zoomLimits().max, Math.max(zoomLimits().min, zoom));

function fit(points) {
    const pixels = points.map(toPixel), size = mapSize();
    const xs = pixels.map((p) => p.x), ys = pixels.map((p) => p.y);
    const spanX = Math.max(...xs) - Math.min(...xs), spanY = Math.max(...ys) - Math.min(...ys);
    const closest = 0.35 * state.view.map.metres;
    const zoom = Math.min(closest, (size.width - 80) / Math.max(spanX, 1), (size.height - 120) / Math.max(spanY, 1));
    state.camera = {
        x: (Math.max(...xs) + Math.min(...xs)) / 2,
        y: (Math.max(...ys) + Math.min(...ys)) / 2,
        zoom: clampZoom(zoom),
    };
}

// the points that matter right now (not named "focus": that would replace window.focus, which FiveM calls)
function focusPoints() {
    const view = state.view, ride = view.ride;
    if (view.screen === 'offer') return [view.me, view.dest];
    if (view.screen !== 'ride') return [view.me];
    const points = [];
    if (ride.driver) points.push(ride.driver);
    points.push(ride.phase === 'riding' ? ride.dest : view.me);
    return points;
}

function place(node, point) {
    node.classList.toggle('hidden', !point);
    if (!point) return;
    const at = toScreen(point);
    node.style.left = `${at.x}px`;
    node.style.top = `${at.y}px`;
}

function drawMap(instant) {
    const view = state.view, ride = view.ride;
    if (!state.camera || state.follow) fit(focusPoints());
    const size = mapSize(), camera = state.camera;
    $('world').style.transform =
        `translate(${size.width / 2 - camera.x * camera.zoom}px, ${size.height / 2 - camera.y * camera.zoom}px) scale(${camera.zoom})`;

    const car = ride && ride.driver;
    for (const id of ['pinCar', 'bubble']) $(id).classList.toggle('instant', instant);
    $('pinCar').style.transition = $('bubble').style.transition = instant ? 'none' : '';

    place($('pinMe'), ride && ride.phase === 'riding' ? null : view.me);
    place($('pinDest'), view.dest || (ride && ride.dest) || null);
    place($('pinSpot'), view.screen === 'home' ? state.spot : null);
    place($('pinCar'), car || null);
    if (car) $('carTop').style.transform = `rotate(${-car.h}deg)`; // GTA headings turn anticlockwise

    place($('bubble'), car && ride.minutes ? car : null);
    if (car && ride.minutes) $('bubble').textContent = `${ride.minutes} min \u00b7 ${distance(ride.metres)}`;

    let from = null, to = null;
    if (car && ride.target) { from = car; to = ride.target; }
    else if (view.screen === 'offer') { from = view.me; to = view.dest; }
    $('route').classList.toggle('hidden', !from);
    if (from) {
        const a = toScreen(from), b = toScreen(to), line = $('routeLine');
        line.setAttribute('x1', a.x); line.setAttribute('y1', a.y);
        line.setAttribute('x2', b.x); line.setAttribute('y2', b.y);
    }
    $('recenter').classList.toggle('hidden', state.follow);
}

const distance = (metres) => (metres >= 1000 ? `${(metres / 1000).toFixed(1)} km` : `${metres} m`);

/* ---------- fit the app onto the phone screen ---------- */
// FruityPhone draws its frame as a 420 x 840 picture; the screen inside is 400 x 820 with a 52 corner.
function fitToPhone(layout) {
    const phone = $('phone');
    phone.classList.toggle('inPhone', !!layout);
    if (!layout) {
        phone.style.right = phone.style.bottom = document.documentElement.style.fontSize = '';
        return;
    }
    const unit = (layout.h * window.innerHeight) / 840;
    document.documentElement.style.fontSize = `${(400 * unit) / 23}px`; // the app is 23rem wide
    phone.style.right = `${layout.right * window.innerWidth + 10 * unit}px`;
    phone.style.bottom = `${layout.bottom * window.innerHeight + 10 * unit}px`;
}

/* ---------- render ---------- */
function render() {
    const view = state.view;
    if (!view) return;
    fitToPhone(view.layout);
    $('phone').classList.toggle('dark', view.theme === 'dark');
    $('phone').classList.toggle('light', view.theme === 'light');
    $('phone').style.setProperty('--car', view.service.colour || '#000');
    $('brand').textContent = view.service.name;
    $('balance').textContent = view.balance === undefined || view.balance === null ? '' : t('Balance {amount}', { amount: money(view.balance) });
    $('version').textContent = t('Version {version}', { version: view.version });

    const picture = `img/${view.map[view.theme]}`;
    if ($('map').getAttribute('src') !== picture) $('map').setAttribute('src', picture);

    // keep the list where the player scrolled it
    const before = document.querySelector('#content .list');
    const scroll = before ? before.scrollTop : 0;
    $('content').replaceChildren(...screens[state.settings ? 'settings' : view.screen](view));
    const after = document.querySelector('#content .list');
    if (after) after.scrollTop = scroll;

    const stage = view.screen === 'ride' ? `ride-${view.ride.phase}` : `${view.screen}-${view.dest ? view.dest.name : ''}`;
    const changed = stage !== state.stage;
    if (changed) { state.stage = stage; state.follow = true; }
    drawMap(changed);
}

let toastTimer;
function toast(message) {
    if (!message) return;
    $('toast').textContent = t(message);
    $('toast').classList.remove('hidden');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => $('toast').classList.add('hidden'), 3500);
}

window.addEventListener('message', ({ data }) => {
    if (data.type === 'toast') return toast(data.text);
    if (data.type === 'close') {
        $('phone').classList.add('hidden');
        return;
    }
    if (data.type !== 'open' && data.type !== 'view') return;
    if (data.type === 'open') {
        Object.assign(state, { spot: null, follow: true, stage: '', camera: null, settings: false });
        $('phone').classList.remove('hidden');
    }
    state.view = data.view;
    // Lua drops empty tables, so make sure the lists are always arrays
    for (const key of ['places', 'cars']) if (!Array.isArray(state.view[key])) state.view[key] = [];
    if (state.view.ride && !Array.isArray(state.view.ride.buttons)) state.view.ride.buttons = [];
    render();
    toast(data.view.toast);
});

/* ---------- input ---------- */
$('closeBtn').onclick = () => post('close');
$('settingsBtn').onclick = () => { state.settings = !state.settings; render(); };
$('recenter').onclick = () => { state.follow = true; drawMap(false); };

// the player can walk while the app is open, so keys must never press buttons
window.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') post('close');
    if (event.code === 'Space' || event.key === 'Enter') event.preventDefault();
});

let drag = null;
$('mapbox').addEventListener('pointerdown', (event) => {
    if (!state.camera) return;
    drag = { x: event.clientX, y: event.clientY, camera: { ...state.camera }, moved: false };
    $('mapbox').setPointerCapture(event.pointerId);
});

$('mapbox').addEventListener('pointermove', (event) => {
    if (!drag) return;
    const dx = event.clientX - drag.x, dy = event.clientY - drag.y;
    if (!drag.moved && Math.hypot(dx, dy) < 5) return;
    drag.moved = true;
    state.follow = false;
    state.camera.x = drag.camera.x - dx / drag.camera.zoom;
    state.camera.y = drag.camera.y - dy / drag.camera.zoom;
    drawMap(true);
});

$('mapbox').addEventListener('pointerup', (event) => {
    const clicked = drag && !drag.moved;
    drag = null;
    if (!clicked || state.view.screen !== 'home') return;
    const box = $('mapbox').getBoundingClientRect(), size = mapSize(), camera = state.camera;
    state.spot = toWorld({
        x: camera.x + (event.clientX - box.left - size.width / 2) / camera.zoom,
        y: camera.y + (event.clientY - box.top - size.height / 2) / camera.zoom,
    });
    state.follow = false; // keep the map still under the new pin
    render();
});

$('mapbox').addEventListener('wheel', (event) => {
    if (!state.camera) return;
    state.follow = false;
    state.camera.zoom = clampZoom(state.camera.zoom * (event.deltaY < 0 ? 1.25 : 0.8));
    drawMap(true);
});

window.addEventListener('resize', () => { if (state.view) render(); });

// the map area changes height with the sheet
new ResizeObserver(() => { if (state.view) drawMap(true); }).observe($('mapbox'));
