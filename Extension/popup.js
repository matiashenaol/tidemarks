function render(res) {
  const dot = document.getElementById("dot");
  const status = document.getElementById("status");
  const detail = document.getElementById("detail");
  const extId = document.getElementById("extId");
  extId.textContent = (res && res.extensionId) || "";
  if (res && res.connected) {
    dot.className = "dot ok";
    status.textContent = "Connected to Tidemarks";
    detail.textContent = "Ready to sync bookmarks locally via the official bookmarks API.";
  } else {
    dot.className = "dot err";
    status.textContent = "Waiting for Tidemarks app";
    detail.textContent = (res && res.lastError) || "Open the Tidemarks macOS app to connect.";
  }
}

chrome.runtime.sendMessage({ type: "status" }, render);
document.getElementById("reconnect").addEventListener("click", () => {
  chrome.runtime.sendMessage({ type: "reconnect" }, render);
});
