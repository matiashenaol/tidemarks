const HOST_NAME = "app.tidemarks.bridge";
const EXTENSION_VERSION = "1.1.1";

let port = null;
let connected = false;
let lastError = null;
let isApplyingRemoteOps = false;
let changeDebounceTimer = null;
let reconnectTimer = null;

function scheduleReconnect(delayMs = 3000) {
  if (reconnectTimer || port) return;
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    if (!port) connect();
  }, delayMs);
}

function profileLabelFor(browser) {
  const names = {
    chrome: "Chrome Profile",
    brave: "Brave Profile",
    edge: "Edge Profile",
    vivaldi: "Vivaldi Profile",
    arc: "Arc Profile",
    opera: "Opera Profile",
  };
  return names[browser] || "Active Profile";
}

async function detectBrowser() {
  try {
    if (navigator.brave && (await navigator.brave.isBrave())) {
      return "brave";
    }
  } catch (_) {}
  const ua = (navigator.userAgent || "").toLowerCase();
  if (ua.includes("edg/")) return "edge";
  if (ua.includes("vivaldi/")) return "vivaldi";
  if (ua.includes("arc/")) return "arc";
  if (ua.includes("opr/")) return "opera";
  return "chrome";
}

function connect() {
  if (port) return;
  try {
    port = chrome.runtime.connectNative(HOST_NAME);
  } catch (err) {
    lastError = String(err && err.message ? err.message : err);
    connected = false;
    port = null;
    return;
  }

  port.onMessage.addListener((msg) => {
    handleMessage(msg).catch((err) => {
      if (msg && msg.id && port) {
        port.postMessage({ id: msg.id, ok: false, error: String(err && err.message ? err.message : err) });
      }
    });
  });

  port.onDisconnect.addListener(() => {
    const err = chrome.runtime.lastError;
    lastError = err ? err.message : "Tidemarks app is not running";
    connected = false;
    port = null;
    scheduleReconnect(3000);
  });

  detectBrowser().then((browser) => {
    if (!port) return;
    port.postMessage({
      type: "hello",
      browser,
      profile: profileLabelFor(browser),
      extensionVersion: EXTENSION_VERSION,
    });
  });
}

function notifyLocalBookmarkChange() {
  if (isApplyingRemoteOps || !connected || !port) return;
  if (changeDebounceTimer) clearTimeout(changeDebounceTimer);
  changeDebounceTimer = setTimeout(() => {
    if (connected && port && !isApplyingRemoteOps) {
      try {
        port.postMessage({ type: "bookmarksChanged" });
      } catch (_) {}
    }
  }, 2000);
}

chrome.bookmarks.onCreated.addListener(notifyLocalBookmarkChange);
chrome.bookmarks.onChanged.addListener(notifyLocalBookmarkChange);
chrome.bookmarks.onMoved.addListener(notifyLocalBookmarkChange);
chrome.bookmarks.onRemoved.addListener(notifyLocalBookmarkChange);

function serializeNode(node) {
  const isFolder = !node.url;
  return {
    nativeID: String(node.id),
    kind: isFolder ? "folder" : "bookmark",
    title: node.title || "",
    url: isFolder ? null : node.url,
    children: isFolder ? (node.children || []).map(serializeNode) : [],
  };
}

async function getManagedTree() {
  const roots = await chrome.bookmarks.getTree();
  const rootChildren = (roots[0] && roots[0].children) || [];
  const toolbar = rootChildren.find((n) => n.id === "1") || rootChildren[0];
  const other = rootChildren.find((n) => n.id === "2") || rootChildren[1];
  if (!toolbar || !other) {
    throw new Error("Could not locate Bookmarks Bar and Other Bookmarks roots.");
  }
  return {
    toolbar: serializeNode(toolbar),
    other: serializeNode(other),
  };
}

function resolveRef(ref, createdMap) {
  if (!ref || typeof ref !== "object") throw new Error("Invalid node reference");
  if (ref.native) return String(ref.native);
  if (ref.created) {
    const id = createdMap[ref.created];
    if (!id) throw new Error(`Created node reference not found: ${ref.created}`);
    return id;
  }
  throw new Error("Empty node reference");
}

async function applyOps(ops) {
  isApplyingRemoteOps = true;
  const createdMap = {};
  try {
    for (const op of ops) {
      if (op.op === "create") {
        const parentId = resolveRef(op.parent, createdMap);
        const payload = {
          parentId,
          index: typeof op.index === "number" ? op.index : undefined,
          title: op.title || "",
        };
        if (op.kind === "bookmark") {
          payload.url = op.url || "";
        }
        const created = await chrome.bookmarks.create(payload);
        createdMap[op.ref] = String(created.id);
      } else if (op.op === "update") {
        const targetId = resolveRef(op.target, createdMap);
        const changes = {};
        if (typeof op.title === "string") changes.title = op.title;
        if (typeof op.url === "string") changes.url = op.url;
        await chrome.bookmarks.update(targetId, changes);
      } else if (op.op === "move") {
        const targetId = resolveRef(op.target, createdMap);
        const parentId = resolveRef(op.parent, createdMap);
        await chrome.bookmarks.move(targetId, {
          parentId,
          index: typeof op.index === "number" ? op.index : undefined,
        });
      } else if (op.op === "remove") {
        const targetId = resolveRef(op.target, createdMap);
        await chrome.bookmarks.removeTree(targetId);
      }
    }
    return createdMap;
  } finally {
    setTimeout(() => { isApplyingRemoteOps = false; }, 500);
  }
}

async function handleMessage(msg) {
  if (!msg || typeof msg !== "object") return;
  if (msg.type === "helloAck") {
    connected = true;
    lastError = null;
    return;
  }
  if (msg.type === "pong") return;

  if (msg.type === "getTree") {
    const tree = await getManagedTree();
    if (port) port.postMessage({ id: msg.id, ok: true, tree });
  } else if (msg.type === "applyOps") {
    const created = await applyOps(msg.ops || []);
    if (port) port.postMessage({ id: msg.id, ok: true, created });
  } else if (msg.type === "getTabs") {
    const allTabs = await chrome.tabs.query({});
    const tabs = allTabs
      .filter((t) => t.url && (t.url.startsWith("http://") || t.url.startsWith("https://")))
      .map((t) => ({ title: t.title || t.url, url: t.url }));
    if (port) port.postMessage({ id: msg.id, ok: true, tabs });
  } else if (msg.type === "openTabs") {
    const urls = Array.isArray(msg.urls) ? msg.urls : [];
    for (const url of urls) {
      if (typeof url === "string" && (url.startsWith("http://") || url.startsWith("https://"))) {
        await chrome.tabs.create({ url, active: false });
      }
    }
    if (port) port.postMessage({ id: msg.id, ok: true });
  } else if (msg.type === "getExtensions") {
    const list = await chrome.management.getAll();
    const extensions = list
      .filter((e) => e.type === "extension" && e.id !== chrome.runtime.id)
      .map((e) => ({
        id: e.id,
        name: e.name,
        version: e.version || "",
        enabled: !!e.enabled,
        installType: e.installType || "normal",
      }));
    if (port) port.postMessage({ id: msg.id, ok: true, extensions });
  }
}

chrome.runtime.onMessage.addListener((req, _sender, sendResponse) => {
  if (req && req.type === "status") {
    if (!port) connect();
    sendResponse({ connected, lastError, extensionId: chrome.runtime.id });
    return true;
  }
  if (req && req.type === "reconnect") {
    if (port) {
      try { port.disconnect(); } catch (_) {}
      port = null;
    }
    connect();
    setTimeout(() => sendResponse({ connected, lastError, extensionId: chrome.runtime.id }), 300);
    return true;
  }
  if (req && req.type === "syncNow") {
    if (connected && port) {
      try {
        port.postMessage({ type: "requestSync" });
        sendResponse({ ok: true });
      } catch (err) {
        sendResponse({ ok: false, error: String(err) });
      }
    } else {
      sendResponse({ ok: false, error: "Not connected" });
    }
    return true;
  }
});

chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(() => {
  chrome.alarms.create("tidemarks-keepalive", { periodInMinutes: 0.5 });
  connect();
});
chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === "tidemarks-keepalive") {
    if (!port) {
      connect();
    } else {
      try { port.postMessage({ type: "ping" }); } catch (_) {}
    }
  }
});

if (chrome.windows && chrome.windows.onFocusChanged) {
  chrome.windows.onFocusChanged.addListener(() => {
    if (!port) connect();
  });
}

chrome.alarms.create("tidemarks-keepalive", { periodInMinutes: 0.5 });
connect();
