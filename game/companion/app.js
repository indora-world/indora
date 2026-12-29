// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

(() => {
  "use strict";

  const ZONE_COLORS = [
    "#9ea3ad", "#549eff", "#5ccc78", "#ffd14d", "#ff8f3d", "#f2524d", "#b86bf2"
  ];
  const BACKOFF_MS = [1000, 2000, 4000, 8000, 15000];
  const STORAGE_KEY = "indora_companion_token";

  const I18N = {
    en: {
      power: "Power", cadence: "Cadence", hr: "Heart rate", speed: "Speed",
      grade: "Grade", time: "Time", distance: "Distance", gear: "Gear",
      you: "You", climb: "Climb", sprint: "Sprint", partner: "Partner",
      workout: "Workout", free_ride: "Free ride", skip: "Skip",
      ride_controls: "Ride controls", gear_down: "Gear −", gear_up: "Gear +",
      pause_resume: "Pause / Resume", pause: "Pause", resume: "Resume",
      camera: "Camera", music: "Music", smart_home: "Smart home",
      meeting: "Meeting", mute_mic: "Mute mic", unmute_mic: "Unmute mic",
      screenshare: "Screenshare", online_chat: "Online chat", send: "Send",
      tab_metrics: "Metrics", tab_map: "Map", tab_controls: "Controls",
      source: "Free software (AGPL-3.0): source code",
      pair_title: "Pair Companion",
      pair_hint: "Enter the 6-digit PIN shown in Indora Settings or the Pause menu.",
      pair_connect: "Connect",
      err_pin: "Invalid PIN. Check the code in Indora.",
      err_rate: "Too many attempts. Please wait a minute.",
      err_net: "Could not reach Indora on this network.",
      connected: "Connected", connecting: "Connecting…", reconnecting: "Reconnecting…",
      disconnected: "Disconnected", disconnect: "Disconnect", paused: "Paused", waiting: "Ready",
      wakelock_http: "Screen wake-lock is unavailable over HTTP. Adjust phone auto-lock if needed.",
      ha_run: "Run", chat_placeholder: "Message…",
      vol_down: "Volume down", vol_up: "Volume up",
      chat_presets: ["Nice pace!", "Push it!", "Thanks for the draft!", "See you on the climb!"]
    },
    de: {
      power: "Leistung", cadence: "Trittfrequenz", hr: "Herzfrequenz", speed: "Tempo",
      grade: "Steigung", time: "Zeit", distance: "Distanz", gear: "Gang",
      you: "Du", climb: "Anstieg", sprint: "Sprint", partner: "Partner",
      workout: "Workout", free_ride: "Freie Fahrt", skip: "Überspringen",
      ride_controls: "Fahrtsteuerung", gear_down: "Gang −", gear_up: "Gang +",
      pause_resume: "Pause / Weiter", pause: "Pause", resume: "Weiter",
      camera: "Kamera", music: "Musik", smart_home: "Smart Home",
      meeting: "Meeting", mute_mic: "Mikro stumm", unmute_mic: "Mikro an",
      screenshare: "Bildschirm", online_chat: "Online-Chat", send: "Senden",
      tab_metrics: "Werte", tab_map: "Karte", tab_controls: "Steuerung",
      source: "Freie Software (AGPL-3.0): Quellcode",
      pair_title: "Companion koppeln",
      pair_hint: "Gib die 6-stellige PIN aus den Indora-Einstellungen oder dem Pausenmenü ein.",
      pair_connect: "Verbinden",
      err_pin: "Ungültige PIN. Prüfe den Code in Indora.",
      err_rate: "Zu viele Versuche. Bitte eine Minute warten.",
      err_net: "Indora im lokalen Netzwerk nicht erreichbar.",
      connected: "Verbunden", connecting: "Verbinde…", reconnecting: "Verbinde neu…",
      disconnected: "Getrennt", disconnect: "Trennen", paused: "Pausiert", waiting: "Bereit",
      wakelock_http: "Bildschirm-Wachhalter über HTTP nicht verfügbar. Ggf. Auto-Sperre am Handy anpassen.",
      ha_run: "Start", chat_placeholder: "Nachricht…",
      vol_down: "Leiser", vol_up: "Lauter",
      chat_presets: ["Starkes Tempo!", "Weiter so!", "Danke für den Windschatten!", "Bis am Berg!"]
    },
    fr: {
      power: "Puissance", cadence: "Cadence", hr: "Fréquence cardiaque", speed: "Vitesse",
      grade: "Pente", time: "Temps", distance: "Distance", gear: "Braquet",
      you: "Vous", climb: "Côte", sprint: "Sprint", partner: "Meneur",
      workout: "Entraînement", free_ride: "Sortie libre", skip: "Passer",
      ride_controls: "Commandes de sortie", gear_down: "Braquet −", gear_up: "Braquet +",
      pause_resume: "Pause / Reprendre", pause: "Pause", resume: "Reprendre",
      camera: "Caméra", music: "Musique", smart_home: "Maison connectée",
      meeting: "Réunion", mute_mic: "Couper le micro", unmute_mic: "Activer le micro",
      screenshare: "Partage d’écran", online_chat: "Chat en ligne", send: "Envoyer",
      tab_metrics: "Données", tab_map: "Carte", tab_controls: "Commandes",
      source: "Logiciel libre (AGPL-3.0) : code source",
      pair_title: "Associer Companion",
      pair_hint: "Saisissez le code PIN à 6 chiffres affiché dans les paramètres d’Indora ou le menu Pause.",
      pair_connect: "Connecter",
      err_pin: "Code PIN invalide. Vérifiez le code dans Indora.",
      err_rate: "Trop de tentatives. Veuillez patienter une minute.",
      err_net: "Impossible de joindre Indora sur ce réseau.",
      connected: "Connecté", connecting: "Connexion…", reconnecting: "Reconnexion…",
      disconnected: "Déconnecté", disconnect: "Déconnecter", paused: "En pause", waiting: "Prêt",
      wakelock_http: "Le maintien de l’écran allumé n’est pas disponible en HTTP. Ajustez le verrouillage automatique du téléphone si nécessaire.",
      ha_run: "Lancer", chat_placeholder: "Message…",
      vol_down: "Baisser le volume", vol_up: "Monter le volume",
      chat_presets: ["Beau rythme !", "Allez !", "Merci pour l’abri !", "On se retrouve dans la montée !"]
    },
    it: {
      power: "Potenza", cadence: "Cadenza", hr: "Frequenza cardiaca", speed: "Velocità",
      grade: "Pendenza", time: "Tempo", distance: "Distanza", gear: "Rapporto",
      you: "Tu", climb: "Salita", sprint: "Sprint", partner: "Compagno",
      workout: "Allenamento", free_ride: "Pedalata libera", skip: "Salta",
      ride_controls: "Comandi uscita", gear_down: "Rapporto −", gear_up: "Rapporto +",
      pause_resume: "Pausa / Riprendi", pause: "Pausa", resume: "Riprendi",
      camera: "Telecamera", music: "Musica", smart_home: "Smart home",
      meeting: "Riunione", mute_mic: "Disattiva microfono", unmute_mic: "Attiva microfono",
      screenshare: "Condivisione schermo", online_chat: "Chat online", send: "Invia",
      tab_metrics: "Dati", tab_map: "Mappa", tab_controls: "Comandi",
      source: "Software libero (AGPL-3.0): codice sorgente",
      pair_title: "Abbina Companion",
      pair_hint: "Inserisci il PIN a 6 cifre mostrato nelle impostazioni di Indora o nel menu Pausa.",
      pair_connect: "Connetti",
      err_pin: "PIN non valido. Controlla il codice in Indora.",
      err_rate: "Troppi tentativi. Attendi un minuto.",
      err_net: "Impossibile raggiungere Indora su questa rete.",
      connected: "Connesso", connecting: "Connessione…", reconnecting: "Riconnessione…",
      disconnected: "Disconnesso", disconnect: "Disconnetti", paused: "In pausa", waiting: "Pronto",
      wakelock_http: "Impossibile tenere lo schermo acceso su HTTP. Regola il blocco automatico del telefono se necessario.",
      ha_run: "Avvia", chat_placeholder: "Messaggio…",
      vol_down: "Abbassa volume", vol_up: "Alza volume",
      chat_presets: ["Bel passo!", "Spingi!", "Grazie per la scia!", "Ci vediamo in salita!"]
    },
    es: {
      power: "Potencia", cadence: "Cadencia", hr: "Frecuencia cardíaca", speed: "Velocidad",
      grade: "Pendiente", time: "Tiempo", distance: "Distancia", gear: "Marcha",
      you: "Tú", climb: "Subida", sprint: "Esprint", partner: "Compañero",
      workout: "Entrenamiento", free_ride: "Rodaje libre", skip: "Saltar",
      ride_controls: "Controles de ruta", gear_down: "Marcha −", gear_up: "Marcha +",
      pause_resume: "Pausa / Reanudar", pause: "Pausa", resume: "Reanudar",
      camera: "Cámara", music: "Música", smart_home: "Hogar inteligente",
      meeting: "Reunión", mute_mic: "Silenciar micro", unmute_mic: "Activar micro",
      screenshare: "Compartir pantalla", online_chat: "Chat en línea", send: "Enviar",
      tab_metrics: "Datos", tab_map: "Mapa", tab_controls: "Controles",
      source: "Software libre (AGPL-3.0): código fuente",
      pair_title: "Vincular Companion",
      pair_hint: "Introduce el PIN de 6 dígitos que aparece en Ajustes de Indora o en el menú Pausa.",
      pair_connect: "Conectar",
      err_pin: "PIN no válido. Comprueba el código en Indora.",
      err_rate: "Demasiados intentos. Espera un minuto.",
      err_net: "No se pudo conectar con Indora en esta red.",
      connected: "Conectado", connecting: "Conectando…", reconnecting: "Reconectando…",
      disconnected: "Desconectado", disconnect: "Desconectar", paused: "En pausa", waiting: "Listo",
      wakelock_http: "No se puede mantener la pantalla encendida por HTTP. Ajusta el bloqueo automático del móvil si hace falta.",
      ha_run: "Ejecutar", chat_placeholder: "Mensaje…",
      vol_down: "Bajar volumen", vol_up: "Subir volumen",
      chat_presets: ["¡Buen ritmo!", "¡A darle!", "¡Gracias por la rueda!", "¡Nos vemos en la subida!"]
    }
  };

  let lang = "en";
  let token = "";
  let ws = null;
  let retryIdx = 0;
  let retryTimer = null;
  let routeData = null;
  let routeVer = -1;
  let lastSnap = null;
  let wakeLock = null;
  let mediaVol = 50;

  const $ = (id) => document.getElementById(id);

  function t(key) {
    return (I18N[lang] && I18N[lang][key]) || I18N.en[key] || key;
  }

  function applyLang(nextLang) {
    const code = (nextLang || "").slice(0, 2).toLowerCase();
    const clean = I18N[code] ? code : "en";
    if (clean === lang && $("chat-presets").childElementCount > 0) return;
    lang = clean;
    document.documentElement.lang = lang;
    document.querySelectorAll("[data-i18n]").forEach((el) => {
      const k = el.getAttribute("data-i18n");
      if (k) el.textContent = t(k);
    });
    $("btn-unpair").title = t("disconnect");
    $("btn-unpair").setAttribute("aria-label", t("disconnect"));
    $("chat-input").placeholder = t("chat_placeholder");
    $("btn-vol-down").setAttribute("aria-label", t("vol_down"));
    $("btn-vol-up").setAttribute("aria-label", t("vol_up"));
    const presets = $("chat-presets");
    presets.innerHTML = "";
    (I18N[lang].chat_presets || I18N.en.chat_presets).forEach((msg) => {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "chip";
      btn.textContent = msg;
      btn.addEventListener("click", () => sendCmd("chat_send", { text: msg }));
      presets.appendChild(btn);
    });
  }

  function setConnState(cls, textKey) {
    $("conn-dot").className = "dot " + cls;
    $("conn-label").setAttribute("data-i18n", textKey);
    $("conn-label").textContent = t(textKey);
  }

  function fmtTime(sec) {
    const s = Math.max(0, Math.floor(sec || 0));
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    const r = s % 60;
    const pad = (n) => (n < 10 ? "0" + n : "" + n);
    return h > 0 ? `${h}:${pad(m)}:${pad(r)}` : `${m}:${pad(r)}`;
  }

  function showPair(errMsg) {
    $("pair-overlay").classList.remove("hidden");
    $("pair-error").textContent = errMsg || "";
  }

  function hidePair() {
    $("pair-overlay").classList.add("hidden");
    $("pair-error").textContent = "";
  }

  async function requestWakeLock() {
    const banner = $("wakelock-banner");
    if (!("wakeLock" in navigator) || !navigator.wakeLock || !window.isSecureContext) {
      banner.textContent = t("wakelock_http");
      banner.classList.remove("hidden");
      return;
    }
    try {
      wakeLock = await navigator.wakeLock.request("screen");
      banner.classList.add("hidden");
    } catch (_e) {
      banner.textContent = t("wakelock_http");
      banner.classList.remove("hidden");
    }
  }

  async function exchangePair(body) {
    try {
      const res = await fetch("/api/pair", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body)
      });
      if (res.status === 429) {
        return { ok: false, error: t("err_rate") };
      }
      if (!res.ok) {
        return { ok: false, error: t("err_pin") };
      }
      const data = await res.json();
      if (!data.token) return { ok: false, error: t("err_pin") };
      token = data.token;
      try { sessionStorage.setItem(STORAGE_KEY, token); } catch (_e) {}
      return { ok: true };
    } catch (_e) {
      return { ok: false, error: t("err_net") };
    }
  }

  async function fetchRoute() {
    if (!token) return;
    try {
      const res = await fetch("/api/route", {
        headers: { "Authorization": "Bearer " + token }
      });
      if (res.status === 401) {
        revokeSession();
        return;
      }
      if (res.ok) {
        routeData = await res.json();
        routeVer = routeData.version ?? routeVer;
        drawMap();
      }
    } catch (_e) {}
  }

  function revokeSession() {
    token = "";
    try { sessionStorage.removeItem(STORAGE_KEY); } catch (_e) {}
    if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
    if (ws) { try { ws.close(); } catch (_e) {} ws = null; }
    setConnState("err", "disconnected");
    showPair("");
  }

  function connectWs() {
    if (!token) {
      showPair("");
      return;
    }
    if (ws) { try { ws.close(); } catch (_e) {} ws = null; }
    setConnState("warn", retryIdx > 0 ? "reconnecting" : "connecting");
    const proto = location.protocol === "https:" ? "wss:" : "ws:";
    const url = `${proto}//${location.host}/ws?token=${encodeURIComponent(token)}`;
    const sock = new WebSocket(url);
    let opened = false;
    ws = sock;
    sock.onopen = () => {
      opened = true;
      retryIdx = 0;
      hidePair();
      setConnState("ok", "connected");
      fetchRoute();
      requestWakeLock();
    };
    sock.onmessage = (ev) => {
      let msg = null;
      try { msg = JSON.parse(ev.data); } catch (_e) { return; }
      if (!msg || typeof msg !== "object") return;
      if (msg.t === "telemetry" && msg.data) {
        applySnapshot(msg.data);
      } else if (msg.t === "route_changed") {
        routeVer = msg.version ?? -1;
        fetchRoute();
      }
    };
    sock.onclose = (ev) => {
      if (ws !== sock) return;      // closed here, for another one or for good
      ws = null;
      if (ev.code === 4401) {
        revokeSession();
        return;
      }
      if (!token) return;
      if (!opened) fetchRoute();    // refused or not reachable? That answer says so (401 after a restart of the game).
      const delay = BACKOFF_MS[Math.min(retryIdx, BACKOFF_MS.length - 1)];
      retryIdx += 1;
      setConnState("warn", "reconnecting");
      retryTimer = setTimeout(connectWs, delay);
    };
    sock.onerror = () => {
      // onclose handles reconnect.
    };
  }

  function sendCmd(cmd, args) {
    if (!ws || ws.readyState !== WebSocket.OPEN) return;
    ws.send(JSON.stringify({ t: "cmd", cmd, args: args || {} }));
  }

  function applySnapshot(s) {
    lastSnap = s;
    if (s.lang) applyLang(s.lang);
    const imp = s.units === "imperial";

    // Top bar ride badge
    const badge = $("ride-badge");
    if (s.paused) badge.textContent = t("paused");
    else if (s.waiting) badge.textContent = t("waiting");
    else badge.textContent = "";

    // Page 1: Metrics
    $("m-power").textContent = Math.round(s.power_w || 0);
    const z = Math.max(0, Math.min(6, s.zone || 0));
    const zCol = ZONE_COLORS[z];
    $("power-card").style.borderColor = zCol;
    $("m-zone").textContent = `Z${z + 1}`;
    $("m-zone").style.color = zCol;

    $("m-cadence").textContent = Math.round(s.cadence_rpm || 0);
    $("m-hr").textContent = (s.hr_bpm && s.hr_bpm > 0) ? Math.round(s.hr_bpm) : "--";

    const spd = imp ? (s.speed_mps || 0) * 2.23694 : (s.speed_mps || 0) * 3.6;
    $("m-speed").textContent = spd.toFixed(1);
    $("u-speed").textContent = imp ? "mph" : "km/h";

    const gr = s.grade_pct || 0;
    $("m-grade").textContent = (gr >= 0 ? "+" : "") + gr.toFixed(1);
    $("m-time").textContent = fmtTime(s.elapsed_s || 0);

    const dist = imp ? (s.distance_m || 0) / 1609.344 : (s.distance_m || 0) / 1000.0;
    $("m-dist").textContent = dist.toFixed(2);
    $("u-dist").textContent = imp ? "mi" : "km";

    if (s.virtual_shifting && s.gear > 0) {
      $("m-gear").textContent = `${s.gear} / ${s.gear_count || 24}`;
      $("m-gear-detail").textContent = s.gear_detail || "";
    } else {
      $("m-gear").textContent = "--";
      $("m-gear-detail").textContent = "";
    }

    // Page 2: Route check & redraw
    if (typeof s.route_version === "number" && s.route_version !== routeVer) {
      routeVer = s.route_version;
      fetchRoute();
    } else {
      drawMap();
    }

    // Page 3: Controls & Workout
    $("workout-btns").classList.toggle("hidden", !s.wo_running);
    if (s.wo_running) {
      $("wo-name").textContent = s.wo_name || t("workout");
      const tw = s.wo_target_w > 0 ? `${s.wo_target_w} W` : "--";
      const biasPct = Math.round((s.wo_bias || 1) * 100);
      $("wo-nums").textContent = `${tw} · ${fmtTime(s.wo_remaining_s || 0)} · ${biasPct}%`;
    } else {
      $("wo-name").textContent = t("free_ride");
      $("wo-nums").textContent = "";
    }
    $("btn-pause").textContent = s.paused ? t("resume") : t("pause");

    // Music
    const media = s.media || {};
    $("media-card").classList.toggle("hidden", !media.available);
    if (media.active && media.title) {
      $("media-track").textContent = media.artist ? `${media.title} — ${media.artist}` : media.title;
    } else {
      $("media-track").textContent = "--";
    }
    $("btn-media-play").textContent = media.playing ? "⏸" : "▶";
    const hasVolume = typeof media.volume === "number";
    $("media-vol-row").classList.toggle("hidden", !hasVolume);
    if (hasVolume) {
      mediaVol = Math.max(0, Math.min(100, Math.round(media.volume)));
      $("media-vol").textContent = `${mediaVol}%`;
    }

    // Smart Home (HA)
    const ha = s.ha || {};
    const haList = Array.isArray(ha.automations) ? ha.automations : [];
    $("ha-card").classList.toggle("hidden", !ha.configured || haList.length === 0);
    renderHaList(haList);

    // Meeting
    const meet = s.meeting || {};
    $("meet-card").classList.toggle("hidden", !meet.connected && !meet.in_meeting && !meet.screenshare_active);
    $("btn-meet-mute").textContent = meet.muted ? t("unmute_mic") : t("mute_mic");
    $("btn-meet-mute").classList.toggle("active-toggle", !!meet.muted);
    $("btn-ss-toggle").classList.toggle("active-toggle", !!meet.screenshare_active);

    // Online Chat
    const online = s.online || {};
    $("chat-card").classList.toggle("hidden", !online.active);
  }

  let lastHaSig = "";
  function renderHaList(items) {
    const sig = items.map((a) => `${a.id}:${a.state}`).join("|");
    if (sig === lastHaSig) return;
    lastHaSig = sig;
    const el = $("ha-list");
    el.innerHTML = "";
    items.slice(0, 8).forEach((a) => {
      const row = document.createElement("div");
      row.className = "ha-item";
      const name = document.createElement("span");
      name.className = "ha-name";
      name.textContent = a.name || a.id;
      const tog = document.createElement("button");
      tog.type = "button";
      tog.className = "ctrl-btn" + (a.state === "on" ? " active-toggle" : "");
      tog.textContent = a.state === "on" ? "ON" : "OFF";
      tog.addEventListener("click", () => sendCmd("ha_toggle", { entity_id: a.id }));
      const run = document.createElement("button");
      run.type = "button";
      run.className = "ctrl-btn";
      run.textContent = t("ha_run");
      run.addEventListener("click", () => sendCmd("ha_trigger", { entity_id: a.id }));
      row.appendChild(name);
      row.appendChild(tog);
      row.appendChild(run);
      el.appendChild(row);
    });
  }

  function fitCanvas(canvas) {
    const rect = canvas.getBoundingClientRect();
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.max(1, Math.floor(rect.width * dpr));
    const h = Math.max(1, Math.floor(rect.height * dpr));
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
    }
    return { ctx: canvas.getContext("2d"), w, h, dpr };
  }

  function drawMap() {
    const r = routeData;
    const s = lastSnap;
    const imp = s && s.units === "imperial";
    $("map-route-name").textContent = (r && r.name) || (s && s.route_name) || "--";
    if (r && r.length_m > 0) {
      const len = imp ? (r.length_m / 1609.344).toFixed(1) + " mi" : (r.length_m / 1000).toFixed(1) + " km";
      const cl = imp ? Math.round((r.climb_m || 0) * 3.28084) + " ft" : Math.round(r.climb_m || 0) + " m";
      $("map-route-meta").textContent = `${len} · ${cl}`;
    }

    // 2D Route Plan Canvas
    const rc = fitCanvas($("route-canvas"));
    rc.ctx.clearRect(0, 0, rc.w, rc.h);
    if (r && Array.isArray(r.plan) && r.plan.length > 1) {
      let minX = Infinity, maxX = -Infinity, minZ = Infinity, maxZ = -Infinity;
      for (const pt of r.plan) {
        if (pt[0] < minX) minX = pt[0];
        if (pt[0] > maxX) maxX = pt[0];
        if (pt[1] < minZ) minZ = pt[1];
        if (pt[1] > maxZ) maxZ = pt[1];
      }
      const pad = 20 * rc.dpr;
      const spanX = Math.max(1, maxX - minX);
      const spanZ = Math.max(1, maxZ - minZ);
      const scale = Math.min((rc.w - pad * 2) / spanX, (rc.h - pad * 2) / spanZ);
      const ox = (rc.w - spanX * scale) * 0.5;
      const oz = (rc.h - spanZ * scale) * 0.5;
      const px = (x) => ox + (x - minX) * scale;
      const pz = (z) => oz + (z - minZ) * scale;

      // Base loop
      rc.ctx.strokeStyle = "rgba(245, 242, 237, 0.45)";
      rc.ctx.lineWidth = 3 * rc.dpr;
      rc.ctx.lineJoin = "round";
      rc.ctx.beginPath();
      r.plan.forEach((pt, idx) => {
        if (idx === 0) rc.ctx.moveTo(px(pt[0]), pz(pt[1]));
        else rc.ctx.lineTo(px(pt[0]), pz(pt[1]));
      });
      rc.ctx.stroke();

      // Segment highlights along plan proportional to lap distance
      if (Array.isArray(r.segments) && r.length_m > 0) {
        const n = r.plan.length - 1;
        r.segments.forEach((seg) => {
          const i0 = Math.max(0, Math.floor((seg.a / r.length_m) * n));
          const i1 = Math.min(n, Math.ceil((seg.b / r.length_m) * n));
          if (i1 <= i0) return;
          rc.ctx.strokeStyle = seg.kind === "climb" ? "#ff8f73" : "#78dbbf";
          rc.ctx.lineWidth = 5 * rc.dpr;
          rc.ctx.beginPath();
          for (let i = i0; i <= i1; i++) {
            const pt = r.plan[i];
            if (i === i0) rc.ctx.moveTo(px(pt[0]), pz(pt[1]));
            else rc.ctx.lineTo(px(pt[0]), pz(pt[1]));
          }
          rc.ctx.stroke();
        });
      }

      // Nearby riders
      if (s && Array.isArray(s.markers)) {
        s.markers.forEach((m) => {
          rc.ctx.fillStyle = m.kind === "partner" ? "#c9b8ff" : (m.kind === "ghost" ? "#dbe6f2" : "#ffffff");
          rc.ctx.beginPath();
          rc.ctx.arc(px(m.x), pz(m.z), 4.5 * rc.dpr, 0, Math.PI * 2);
          rc.ctx.fill();
        });
      }

      // Live rider dot
      if (s && s.riding) {
        rc.ctx.fillStyle = "#ffb554";
        rc.ctx.strokeStyle = "#0a0c13";
        rc.ctx.lineWidth = 2 * rc.dpr;
        rc.ctx.beginPath();
        rc.ctx.arc(px(s.rider_x), pz(s.rider_z), 7 * rc.dpr, 0, Math.PI * 2);
        rc.ctx.fill();
        rc.ctx.stroke();
      }
    }

    // Elevation Profile Canvas
    const ec = fitCanvas($("elev-canvas"));
    ec.ctx.clearRect(0, 0, ec.w, ec.h);
    if (r && Array.isArray(r.profile) && r.profile.length > 1) {
      let minH = Infinity, maxH = -Infinity;
      for (const h of r.profile) {
        if (h < minH) minH = h;
        if (h > maxH) maxH = h;
      }
      const spanH = Math.max(10, maxH - minH);
      const padX = 8 * ec.dpr;
      const padY = 12 * ec.dpr;
      const n = r.profile.length - 1;
      const ex = (i) => padX + (i / n) * (ec.w - padX * 2);
      const ey = (h) => ec.h - padY - ((h - minH) / spanH) * (ec.h - padY * 2);

      ec.ctx.beginPath();
      ec.ctx.moveTo(ex(0), ec.h - padY);
      for (let i = 0; i <= n; i++) {
        ec.ctx.lineTo(ex(i), ey(r.profile[i]));
      }
      ec.ctx.lineTo(ex(n), ec.h - padY);
      ec.ctx.closePath();
      ec.ctx.fillStyle = "rgba(255, 181, 84, 0.16)";
      ec.ctx.fill();

      ec.ctx.strokeStyle = "#ffb554";
      ec.ctx.lineWidth = 2 * ec.dpr;
      ec.ctx.beginPath();
      for (let i = 0; i <= n; i++) {
        if (i === 0) ec.ctx.moveTo(ex(i), ey(r.profile[i]));
        else ec.ctx.lineTo(ex(i), ey(r.profile[i]));
      }
      ec.ctx.stroke();

      // Rider position marker on elevation profile
      if (s && s.riding && r.length_m > 0) {
        const frac = Math.max(0, Math.min(1, (s.lap_dist_m || 0) / r.length_m));
        const idx = Math.min(n, Math.round(frac * n));
        const rx = padX + frac * (ec.w - padX * 2);
        const ry = ey(r.profile[idx]);
        ec.ctx.fillStyle = "#ffb554";
        ec.ctx.beginPath();
        ec.ctx.arc(rx, ry, 5 * ec.dpr, 0, Math.PI * 2);
        ec.ctx.fill();
      }
    }
  }

  function setupNavigation() {
    const pager = $("pager");
    const tabs = Array.from(document.querySelectorAll(".tab-btn"));
    const setActive = (idx) => {
      tabs.forEach((b, i) => b.classList.toggle("active", i === idx));
      if (idx === 1) drawMap();
    };
    tabs.forEach((btn) => {
      btn.addEventListener("click", () => {
        const idx = Number(btn.getAttribute("data-goto")) || 0;
        pager.scrollTo({ left: idx * pager.clientWidth, behavior: "smooth" });
        setActive(idx);
      });
    });
    pager.addEventListener("scroll", () => {
      const idx = Math.round(pager.scrollLeft / Math.max(1, pager.clientWidth));
      setActive(Math.max(0, Math.min(2, idx)));
    });
    window.addEventListener("resize", drawMap);
  }

  function setupControls() {
    document.querySelectorAll("[data-cmd]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const cmd = btn.getAttribute("data-cmd");
        if (cmd) sendCmd(cmd, {});
      });
    });
    $("btn-vol-down").addEventListener("click", () => {
      mediaVol = Math.max(0, mediaVol - 10);
      $("media-vol").textContent = `${mediaVol}%`;
      sendCmd("media_volume", { volume: mediaVol });
    });
    $("btn-vol-up").addEventListener("click", () => {
      mediaVol = Math.min(100, mediaVol + 10);
      $("media-vol").textContent = `${mediaVol}%`;
      sendCmd("media_volume", { volume: mediaVol });
    });
    $("chat-form").addEventListener("submit", (ev) => {
      ev.preventDefault();
      const inp = $("chat-input");
      const text = inp.value.trim().slice(0, 200);
      if (!text) return;
      sendCmd("chat_send", { text });
      inp.value = "";
    });
    $("btn-unpair").addEventListener("click", revokeSession);
    $("pair-form").addEventListener("submit", async (ev) => {
      ev.preventDefault();
      const pin = $("pin-input").value.trim();
      if (!pin) return;
      $("btn-pair").disabled = true;
      const res = await exchangePair({ pin });
      $("btn-pair").disabled = false;
      if (res.ok) {
        $("pin-input").value = "";
        hidePair();
        connectWs();
      } else {
        $("pair-error").textContent = res.error;
      }
    });
  }

  async function init() {
    applyLang(navigator.language || "en");
    setupNavigation();
    setupControls();
    if ("serviceWorker" in navigator) {
      navigator.serviceWorker.register("/sw.js").catch(() => {});
    }
    try {
      const infoRes = await fetch("/api/info");
      if (infoRes.ok) {
        const info = await infoRes.json();
        if (info.lang) applyLang(info.lang);
      }
    } catch (_e) {}

    // Check URL fragment #t=<qr_token> and strip immediately from history.
    const hash = location.hash || "";
    const match = hash.match(/[#&]t=([a-fA-F0-9]+)/);
    if (match && match[1]) {
      try { window.history.replaceState(null, "", location.pathname + location.search); } catch (_e) {}
      const res = await exchangePair({ qr_token: match[1] });
      if (res.ok) {
        hidePair();
        connectWs();
        return;
      }
      showPair(res.error);
      return;
    }

    try { token = sessionStorage.getItem(STORAGE_KEY) || ""; } catch (_e) {}
    if (token) {
      hidePair();
      connectWs();
    } else {
      showPair("");
    }
  }

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible" && token) {
      requestWakeLock();
    }
  });

  init();
})();
