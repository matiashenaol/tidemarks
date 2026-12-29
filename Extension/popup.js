const api = typeof browser !== "undefined" ? browser : chrome;

const STRINGS = {
  en: {
    connected: "Connected to Tidemarks",
    connectedDetail: "Ready to sync bookmarks locally via the official bookmarks API.",
    waiting: "Waiting for Tidemarks app",
    waitingDetail: "Open the Tidemarks macOS app to connect, or use Cloud E2EE for Windows/Android.",
    syncNow: "Sync Now",
    syncSent: "Sync requested...",
    reconnect: "Reconnect",
    support: "♥ Support Tidemarks",
    tabMac: "Mac Bridge",
    tabCloud: "Cloud E2EE",
    cloudIntro: "End-to-end encrypted sync (AES-256-GCM) for Windows, Linux, macOS & Firefox Android. Zero Tidemarks servers.",
    lblProvider: "Encrypted Vault Provider",
    signInGoogle: "Sign in with Google",
    signingIn: "Signing in...",
    gdriveConnected: "✓ Google Drive connected",
    signOut: "Sign out",
    lblGistToken: "GitHub Token (gist scope)",
    lblWebdavUrl: "WebDAV Folder URL",
    lblWebdavUser: "Username",
    lblWebdavPass: "Password / App Password",
    lblPassphrase: "Optional Secret Key (extra encryption)",
    passphraseHint: "Saved once — you won't be asked again. Leave empty for quick sync, or set a key to encrypt with AES-256.",
    lblCloudAutoSync: "Auto-sync every 15 min",
    saveSync: "Save & Sync Now",
    syncing: "Syncing...",
    wrongPass: "This vault uses a secret key. Enter the same secret key you used on your other browser.",
  },
  es: {
    connected: "Conectado con Tidemarks",
    connectedDetail: "Listo para sincronizar marcadores localmente con la API oficial.",
    waiting: "Esperando la app Tidemarks",
    waitingDetail: "Abre la app Tidemarks en macOS o usa Cloud E2EE para Windows/Android.",
    syncNow: "Sincronizar",
    syncSent: "Sincronizando...",
    reconnect: "Reconectar",
    support: "♥ Apoyar Tidemarks",
    tabMac: "Puente Mac",
    tabCloud: "Nube E2EE",
    cloudIntro: "Sincronización cifrada (AES-256-GCM) para Windows, Linux, macOS y Firefox Android. Cero servidores de Tidemarks.",
    lblProvider: "Proveedor de bóveda cifrada",
    signInGoogle: "Iniciar sesión con Google",
    signingIn: "Conectando...",
    gdriveConnected: "✓ Google Drive conectado",
    signOut: "Salir",
    lblGistToken: "Token de GitHub (permiso gist)",
    lblWebdavUrl: "URL de carpeta WebDAV",
    lblWebdavUser: "Usuario",
    lblWebdavPass: "Contraseña / App Password",
    lblPassphrase: "Clave secreta opcional (cifrado extra)",
    passphraseHint: "Se guarda 1 sola vez. Déjala vacía para sincronizar directo, o inventa una clave para cifrar tus marcadores.",
    lblCloudAutoSync: "Auto-sincronizar cada 15 min",
    saveSync: "Guardar y sincronizar",
    syncing: "Sincronizando...",
    wrongPass: "Esta bóveda está protegida con clave. Escribe la misma clave que usaste en tu otro navegador.",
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
  $("cloudIntro").textContent = T.cloudIntro;
  $("lblProvider").textContent = T.lblProvider;
  $("btnGoogleSignIn").textContent = T.signInGoogle;
  $("gdriveConnectedTxt").textContent = T.gdriveConnected;
  $("btnGoogleSignOut").textContent = T.signOut;
  $("lblGistToken").textContent = T.lblGistToken;
  $("lblWebdavUrl").textContent = T.lblWebdavUrl;
  $("lblWebdavUser").textContent = T.lblWebdavUser;
  $("lblWebdavPass").textContent = T.lblWebdavPass;
  $("lblPassphrase").textContent = T.lblPassphrase;
  $("passphraseHint").textContent = T.passphraseHint;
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

function renderMacStatus(res) {
  lastStatusRes = res;
  const T = STRINGS[currentLang] || STRINGS.en;
  $("extId").textContent = (res && res.extensionId) || "";
  if (res && res.connected) {
    $("dot").className = "dot ok";
    $("status").textContent = T.connected;
    $("detail").textContent = T.connectedDetail;
    $("syncNow").disabled = false;
  } else {
    $("dot").className = "dot err";
    $("status").textContent = T.waiting;
    $("detail").textContent = (res && res.lastError) || T.waitingDetail;
    $("syncNow").disabled = true;
  }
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
  $("cloudPassphrase").value = cfg.passphrase || "";
  $("cloudAutoSync").checked = !!cfg.enabled;

  const hasGoogleToken = !!(cfg.gdriveToken && cfg.gdriveExpiresAt && Date.now() < cfg.gdriveExpiresAt);
  $("btnGoogleSignIn").classList.toggle("hidden", hasGoogleToken);
  $("gdriveConnectedRow").classList.toggle("hidden", !hasGoogleToken);
  updateProviderVisibility();

  if (cfg.lastError) {
    const T = STRINGS[currentLang] || STRINGS.en;
    showCloudStatus(cfg.lastError === "WRONG_PASSPHRASE" ? T.wrongPass : cfg.lastError, "err");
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
  await requestHostPermissionIfNeeded("gdrive");
  const res = await sendMsg({ type: "cloudGoogleSignIn" });
  $("btnGoogleSignIn").disabled = false;
  $("btnGoogleSignIn").textContent = T.signInGoogle;
  if (res && res.ok) {
    renderCloudConfig(res.config);
    showCloudStatus(T.gdriveConnected, "ok");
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
      passphrase: $("cloudPassphrase").value,
      enabled: $("cloudAutoSync").checked,
      gistToken: $("gistToken").value.trim(),
      webdavUrl,
      webdavUser: $("webdavUser").value.trim(),
      webdavPass: $("webdavPass").value,
    },
  });

  const res = await sendMsg({ type: "cloudSyncNow", interactive: true });
  $("btnCloudSync").disabled = false;
  $("btnCloudSync").textContent = T.saveSync;
  if (res && res.ok) {
    showCloudStatus(`✓ ${res.summary}`, "ok");
  } else {
    const msg = res && res.error === "WRONG_PASSPHRASE" ? T.wrongPass : ((res && res.error) || "Sync failed");
    showCloudStatus(msg, "err");
  }
});
