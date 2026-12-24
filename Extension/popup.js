const STRINGS = {
  en: {
    connected: "Connected to Tidemarks",
    connectedDetail: "Ready to sync bookmarks locally via the official bookmarks API.",
    waiting: "Waiting for Tidemarks app",
    waitingDetail: "Open the Tidemarks macOS app to connect.",
    syncNow: "Sync Now",
    syncSent: "Sync requested...",
    reconnect: "Reconnect",
    support: "♥ Support Tidemarks",
  },
  es: {
    connected: "Conectado con Tidemarks",
    connectedDetail: "Listo para sincronizar marcadores localmente con la API oficial.",
    waiting: "Esperando la app Tidemarks",
    waitingDetail: "Abre la app Tidemarks en macOS para conectar.",
    syncNow: "Sincronizar",
    syncSent: "Sincronizando...",
    reconnect: "Reconectar",
    support: "♥ Apoyar Tidemarks",
  },
};

function detectDefaultLang() {
  try {
    const ui = (chrome.i18n.getUILanguage() || "en").toLowerCase();
    return ui.startsWith("es") ? "es" : "en";
  } catch (_) {
    return "en";
  }
}

let currentLang = localStorage.getItem("tidemarks_lang") || detectDefaultLang();
let lastStatusRes = null;

const syncBtn = document.getElementById("syncNow");
const reconnectBtn = document.getElementById("reconnect");
const supportLink = document.getElementById("supportLink");
const langToggle = document.getElementById("langToggle");

function applyLanguage() {
  const T = STRINGS[currentLang] || STRINGS.en;
  syncBtn.textContent = T.syncNow;
  reconnectBtn.textContent = T.reconnect;
  supportLink.textContent = T.support;
  langToggle.textContent = currentLang === "es" ? "EN" : "ES";
  if (lastStatusRes) render(lastStatusRes);
}

function render(res) {
  lastStatusRes = res;
  const T = STRINGS[currentLang] || STRINGS.en;
  const dot = document.getElementById("dot");
  const status = document.getElementById("status");
  const detail = document.getElementById("detail");
  const extId = document.getElementById("extId");
  extId.textContent = (res && res.extensionId) || "";
  if (res && res.connected) {
    dot.className = "dot ok";
    status.textContent = T.connected;
    detail.textContent = T.connectedDetail;
    syncBtn.disabled = false;
  } else {
    dot.className = "dot err";
    status.textContent = T.waiting;
    detail.textContent = (res && res.lastError) || T.waitingDetail;
    syncBtn.disabled = true;
  }
}

applyLanguage();
chrome.runtime.sendMessage({ type: "status" }, render);

langToggle.addEventListener("click", () => {
  currentLang = currentLang === "es" ? "en" : "es";
  localStorage.setItem("tidemarks_lang", currentLang);
  applyLanguage();
});

reconnectBtn.addEventListener("click", () => {
  chrome.runtime.sendMessage({ type: "reconnect" }, render);
});

syncBtn.addEventListener("click", () => {
  const T = STRINGS[currentLang] || STRINGS.en;
  syncBtn.disabled = true;
  syncBtn.textContent = T.syncSent;
  chrome.runtime.sendMessage({ type: "syncNow" }, () => {
    setTimeout(() => {
      syncBtn.textContent = (STRINGS[currentLang] || STRINGS.en).syncNow;
      syncBtn.disabled = false;
    }, 1500);
  });
});
