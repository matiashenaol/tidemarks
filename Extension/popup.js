const isES = (navigator.language || "").toLowerCase().startsWith("es");
const T = {
  connected: isES ? "Conectado a Tidemarks" : "Connected to Tidemarks",
  connectedDetail: isES
    ? "Listo para sincronizar marcadores localmente usando la API oficial."
    : "Ready to sync bookmarks locally via the official bookmarks API.",
  waiting: isES ? "Esperando a Tidemarks" : "Waiting for Tidemarks app",
  waitingDetail: isES
    ? "Abre la app Tidemarks en tu Mac para conectar."
    : "Open the Tidemarks macOS app to connect.",
  syncNow: isES ? "Sincronizar" : "Sync Now",
  syncSent: isES ? "Sincronizando..." : "Sync requested...",
  reconnect: isES ? "Reconectar" : "Reconnect",
  support: isES ? "♥ Apoyar Tidemarks" : "♥ Support Tidemarks",
};

const syncBtn = document.getElementById("syncNow");
const reconnectBtn = document.getElementById("reconnect");
const supportLink = document.getElementById("supportLink");
syncBtn.textContent = T.syncNow;
reconnectBtn.textContent = T.reconnect;
supportLink.textContent = T.support;

function render(res) {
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

chrome.runtime.sendMessage({ type: "status" }, render);

reconnectBtn.addEventListener("click", () => {
  chrome.runtime.sendMessage({ type: "reconnect" }, render);
});

syncBtn.addEventListener("click", () => {
  syncBtn.disabled = true;
  syncBtn.textContent = T.syncSent;
  chrome.runtime.sendMessage({ type: "syncNow" }, () => {
    setTimeout(() => {
      syncBtn.textContent = T.syncNow;
      syncBtn.disabled = false;
    }, 1500);
  });
});
