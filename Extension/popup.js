const api = typeof browser !== "undefined" ? browser : chrome;

const STRINGS = {
  en: {
    connected: "Connected to Tidemarks (Mac)",
    connectedCloud: "Connected to Cloud Sync",
    connectedDetail: "Ready to sync bookmarks locally with Safari (iCloud) and your Mac browsers.",
    waiting: "Tidemarks Mac app not open",
    waitingDetail: "Open the Tidemarks macOS app to sync with Safari/iCloud, or switch to Cloud Sync for Windows/Linux.",
    macIntro: "For macOS & iPhone/iPad: syncs this browser locally with Safari (iCloud) via the Tidemarks Mac app.",
    syncNow: "Sync Now",
    syncSent: "Sync requested...",
    reconnect: "Reconnect",
    support: "♥ Support Tidemarks",
    tabMac: "Mac + Safari",
    tabCloud: "Cloud Sync",
    cloudIntro: "For Windows, Linux or Mac (no app needed): merges & syncs bookmarks across your browsers using 1 private file in your own cloud.",
    lblProvider: "Your Private Storage",
    signInGoogle: "Sign in with Google & Sync",
    signingIn: "Signing in & syncing...",
    gdriveConnected: "✓ Google Drive connected",
    signOut: "Sign out",
    lblGistToken: "GitHub Token (gist scope)",
    lblWebdavUrl: "WebDAV Folder URL",
    lblWebdavUser: "Username",
    lblWebdavPass: "Password / App Password",
    lblSyncMode: "Sync Mode",
    optMerge: "Safe Two-Way Merge (Recommended)",
    optPush: "This browser is Master (overwrite cloud)",
    optPull: "Cloud is Master (replace this browser)",
    lblCloudAutoSync: "Auto-sync on changes & every 5 min",
    saveSync: "Sync Now",
    syncing: "Syncing...",
    sessionExpired: "Google session expired — click Sync Now to reconnect.",
  },
  es: {
    connected: "Conectado con Tidemarks (Mac)",
    connectedCloud: "Conectado con Nube privada",
    connectedDetail: "Listo para sincronizar localmente con Safari (iCloud) y tus navegadores del Mac.",
    waiting: "App Tidemarks (Mac) cerrada",
    waitingDetail: "Abre Tidemarks en macOS para sincronizar con Safari/iCloud, o usa Nube privada en Windows/Linux.",
    macIntro: "Para Mac y iPhone/iPad: sincroniza este navegador localmente con Safari (iCloud) usando la app Tidemarks.",
    syncNow: "Sincronizar",
    syncSent: "Sincronizando...",
    reconnect: "Reconectar",
    support: "♥ Apoyar Tidemarks",
    tabMac: "Mac + Safari",
    tabCloud: "Nube privada",
    cloudIntro: "Para Windows, Linux o Mac (sin app): combina y sincroniza tus marcadores entre navegadores en 1 solo archivo dentro de tu propia nube.",
    lblProvider: "Tu almacenamiento privado",
    signInGoogle: "Iniciar sesión con Google y sincronizar",
    signingIn: "Conectando y sincronizando...",
    gdriveConnected: "✓ Google Drive conectado",
    signOut: "Salir",
    lblGistToken: "Token de GitHub (permiso gist)",
    lblWebdavUrl: "URL de carpeta WebDAV",
    lblWebdavUser: "Usuario",
    lblWebdavPass: "Contraseña / App Password",
    lblSyncMode: "Modo de sincronización",
    optMerge: "Fusión bidireccional segura (Recomendado)",
    optPush: "Este navegador es maestro (sobrescribir nube)",
    optPull: "La nube es maestra (reemplazar este navegador)",
    lblCloudAutoSync: "Auto-sincronizar al cambiar y cada 5 min",
    saveSync: "Sincronizar ahora",
    syncing: "Sincronizando...",
    sessionExpired: "Sesión de Google expirada — pulsa Sincronizar ahora para reconectar.",
  },
};

function detectDefaultLang() {
  try {
    const ui = (api.i18n.getUILanguage() || "en").toLowerCase();
    return ui.startsWith("es") ? "es" : "en";
  } catch (_) {
    return "en";
  }
}

function sendMsg(msg) {
  return new Promise((resolve) => {
    try {
      const maybe = api.runtime.sendMessage(msg, (res) => resolve(res));
      if (maybe && typeof maybe.then === "function") maybe.then(resolve, () => resolve(null));
    } catch (_) {
      resolve(null);
    }
  });
}

let currentLang = localStorage.getItem("tidemarks_lang") || detectDefaultLang();
let lastStatusRes = null;
let cloudCfg = null;

const $ = (id) => document.getElementById(id);

function applyLanguage() {
  const T = STRINGS[currentLang] || STRINGS.en;
  $("syncNow").textContent = T.syncNow;
  $("reconnect").textContent = T.reconnect;
  $("supportLink").textContent = T.support;
  $("langToggle").textContent = currentLang === "es" ? "EN" : "ES";
  $("tabMac").textContent = T.tabMac;
  $("tabCloud").textContent = T.tabCloud;
  $("macIntro").textContent = T.macIntro;
  $("cloudIntro").textContent = T.cloudIntro;
  $("lblProvider").textContent = T.lblProvider;
  $("btnGoogleSignIn").textContent = T.signInGoogle;
  $("gdriveConnectedTxt").textContent = T.gdriveConnected;
  $("btnGoogleSignOut").textContent = T.signOut;
  $("lblGistToken").textContent = T.lblGistToken;
  $("lblWebdavUrl").textContent = T.lblWebdavUrl;
  $("lblWebdavUser").textContent = T.lblWebdavUser;
  $("lblWebdavPass").textContent = T.lblWebdavPass;
  $("lblSyncMode").textContent = T.lblSyncMode;
  $("optMerge").textContent = T.optMerge;
  $("optPush").textContent = T.optPush;
  $("optPull").textContent = T.optPull;
  $("lblCloudAutoSync").textContent = T.lblCloudAutoSync;
  $("btnCloudSync").textContent = T.saveSync;
  if (lastStatusRes) renderMacStatus(lastStatusRes);
}

function switchTab(which) {
  const isCloud = which === "cloud";
  $("tabMac").classList.toggle("active", !isCloud);
  $("tabCloud").classList.toggle("active", isCloud);
  $("panelMac").classList.toggle("active", !isCloud);
  $("panelCloud").classList.toggle("active", isCloud);
  localStorage.setItem("tidemarks_tab", which);
}

function updateHeaderStatus() {
  const T = STRINGS[currentLang] || STRINGS.en;
  const macOk = !!(lastStatusRes && lastStatusRes.connected);
  const cloudOk = !!(cloudCfg && cloudCfg.enabled && (
    (cloudCfg.provider === "gdrive" && cloudCfg.gdriveToken) ||
    (cloudCfg.provider === "gist" && cloudCfg.gistToken) ||
    (cloudCfg.provider === "webdav" && cloudCfg.webdavUrl)
  ));
  if (macOk) {
    $("dot").className = "dot ok";
    $("status").textContent = T.connected;
  } else if (cloudOk) {
    $("dot").className = "dot ok";
    $("status").textContent = T.connectedCloud;
  } else {
    $("dot").className = "dot err";
    $("status").textContent = T.waiting;
  }
}

function renderMacStatus(res) {
  lastStatusRes = res;
  const T = STRINGS[currentLang] || STRINGS.en;
  $("extId").textContent = (res && res.extensionId) || "";
  if (res && res.connected) {
    $("detail").textContent = T.connectedDetail;
    $("syncNow").disabled = false;
  } else {
    $("detail").textContent = (res && res.lastError) || T.waitingDetail;
    $("syncNow").disabled = true;
  }
  updateHeaderStatus();
}

function updateProviderVisibility() {
  const p = $("cloudProvider").value;
  $("boxGdrive").classList.toggle("hidden", p !== "gdrive");
  $("boxGist").classList.toggle("hidden", p !== "gist");
  $("boxWebdav").classList.toggle("hidden", p !== "webdav");
}

function showCloudStatus(text, kind = "") {
  const el = $("cloudStatus");
  if (!text) {
    el.className = "cloud-status hidden";
    el.textContent = "";
    return;
  }
  el.className = "cloud-status" + (kind ? ` ${kind}` : "");
  el.textContent = text;
}

function renderCloudConfig(cfg) {
  if (!cfg) return;
  cloudCfg = cfg;
  $("cloudProvider").value = cfg.provider || "gdrive";
  $("gistToken").value = cfg.gistToken || "";
  $("webdavUrl").value = cfg.webdavUrl || "";
  $("webdavUser").value = cfg.webdavUser || "";
  $("webdavPass").value = cfg.webdavPass || "";
  $("cloudAutoSync").checked = !!cfg.enabled;

  const hasGoogleAccount = !!(cfg.gdriveEmail || (cfg.gdriveToken && cfg.gdriveExpiresAt && Date.now() < cfg.gdriveExpiresAt));
  $("btnGoogleSignIn").classList.toggle("hidden", hasGoogleAccount);
  $("gdriveConnectedRow").classList.toggle("hidden", !hasGoogleAccount);
  updateProviderVisibility();
  updateHeaderStatus();

  if (cfg.lastError) {
    const T = STRINGS[currentLang] || STRINGS.en;
    showCloudStatus(cfg.lastError === "GOOGLE_SESSION_EXPIRED" ? T.sessionExpired : cfg.lastError, "err");
  } else if (cfg.lastSyncSummary) {
    const stamp = cfg.lastSyncAt ? new Date(cfg.lastSyncAt).toLocaleTimeString() : "";
    showCloudStatus(`✓ ${cfg.lastSyncSummary}${stamp ? " · " + stamp : ""}`, "ok");
  }
}

async function requestHostPermissionIfNeeded(provider, webdavUrl) {
  if (!api.permissions || !api.permissions.request) return true;
  let origins = [];
  if (provider === "gdrive") {
    origins = ["https://www.googleapis.com/*"];
  } else if (provider === "gist") {
    origins = ["https://api.github.com/*"];
  } else if (provider === "webdav" && webdavUrl) {
    try {
      const u = new URL(webdavUrl.trim());
      origins = [`${u.origin}/*`];
    } catch (_) {
      return false;
    }
  }
  if (!origins.length) return true;
  try {
    return await new Promise((resolve) => {
      const maybe = api.permissions.request({ origins }, (granted) => resolve(!!granted));
      if (maybe && typeof maybe.then === "function") maybe.then((g) => resolve(!!g), () => resolve(true));
    });
  } catch (_) {
    return true;
  }
}

// Init
applyLanguage();
switchTab(localStorage.getItem("tidemarks_tab") || "mac");

sendMsg({ type: "status" }).then(renderMacStatus);
sendMsg({ type: "cloudGetConfig" }).then((res) => {
  if (res && res.config) renderCloudConfig(res.config);
});

$("tabMac").addEventListener("click", () => switchTab("mac"));
$("tabCloud").addEventListener("click", () => switchTab("cloud"));
$("cloudProvider").addEventListener("change", updateProviderVisibility);

$("langToggle").addEventListener("click", () => {
  currentLang = currentLang === "es" ? "en" : "es";
  localStorage.setItem("tidemarks_lang", currentLang);
  applyLanguage();
});

$("reconnect").addEventListener("click", () => {
  sendMsg({ type: "reconnect" }).then(renderMacStatus);
});

$("syncNow").addEventListener("click", () => {
  const T = STRINGS[currentLang] || STRINGS.en;
  $("syncNow").disabled = true;
  $("syncNow").textContent = T.syncSent;
  sendMsg({ type: "syncNow" }).then(() => {
    setTimeout(() => {
      $("syncNow").textContent = (STRINGS[currentLang] || STRINGS.en).syncNow;
      $("syncNow").disabled = false;
    }, 1500);
  });
});

$("btnGoogleSignIn").addEventListener("click", async () => {
  const T = STRINGS[currentLang] || STRINGS.en;
  $("btnGoogleSignIn").disabled = true;
  $("btnGoogleSignIn").textContent = T.signingIn;
  showCloudStatus(T.signingIn);
  const res = await sendMsg({ type: "cloudGoogleSignIn" });
  $("btnGoogleSignIn").disabled = false;
  $("btnGoogleSignIn").textContent = T.signInGoogle;
  if (res && res.ok) {
    renderCloudConfig(res.config);
  } else {
    showCloudStatus((res && res.error) || "Sign-in failed", "err");
  }
});

$("btnGoogleSignOut").addEventListener("click", async () => {
  const res = await sendMsg({ type: "cloudGoogleSignOut" });
  if (res && res.ok) {
    renderCloudConfig(res.config);
    showCloudStatus("");
  }
});

$("btnCloudSync").addEventListener("click", async () => {
  const T = STRINGS[currentLang] || STRINGS.en;
  const provider = $("cloudProvider").value;
  const webdavUrl = $("webdavUrl").value.trim();

  $("btnCloudSync").disabled = true;
  $("btnCloudSync").textContent = T.syncing;
  showCloudStatus(T.syncing);

  const granted = await requestHostPermissionIfNeeded(provider, webdavUrl);
  if (!granted) {
    $("btnCloudSync").disabled = false;
    $("btnCloudSync").textContent = T.saveSync;
    showCloudStatus("Host permission was denied.", "err");
    return;
  }

  await sendMsg({
    type: "cloudSaveConfig",
    config: {
      provider,
      passphrase: "",
      enabled: $("cloudAutoSync").checked,
      gistToken: $("gistToken").value.trim(),
      webdavUrl,
      webdavUser: $("webdavUser").value.trim(),
      webdavPass: $("webdavPass").value,
    },
  });

  const mode = $("cloudSyncMode").value || "merge";
  const res = await sendMsg({ type: "cloudSyncNow", interactive: true, mode });
  $("btnCloudSync").disabled = false;
  $("btnCloudSync").textContent = T.saveSync;
  if (res && res.ok) {
    // Always reset one-shot master mode back to safe merge so future syncs never overwrite accidentally
    $("cloudSyncMode").value = "merge";
    showCloudStatus(`✓ ${res.summary}`, "ok");
  } else {
    const errTxt = (res && res.error === "GOOGLE_SESSION_EXPIRED") ? T.sessionExpired : ((res && res.error) || "Sync failed");
    showCloudStatus(errTxt, "err");
  }
});
