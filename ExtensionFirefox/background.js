const api = typeof browser !== "undefined" ? browser : chrome;
const HOST_NAME = "app.tidemarks.bridge";
const EXTENSION_VERSION = "1.1.0";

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

function connect() {
  if (port) return;
  try {
    port = api.runtime.connectNative(HOST_NAME);
  } catch (err) {
    lastError = String(err && err.message ? err.message : err);
    connected = false;
    port = null;
    scheduleReconnect(3000);
    return;
  }

  port.onMessage.addListener((msg) => {
    handleMessage(msg).catch((err) => {
      if (msg && msg.id && port) {
        port.postMessage({ id: msg.id, ok: false, error: String(err && err.message ? err.message : err) });
      }
    });
  });

  port.onDisconnect.addListener((p) => {
    const err = (p && p.error) || api.runtime.lastError;
    lastError = err ? err.message : "Tidemarks app is not running";
    connected = false;
    port = null;
    scheduleReconnect(3000);
  });

  port.postMessage({
    type: "hello",
    browser: "firefox",
    profile: "Firefox Profile",
    extensionVersion: EXTENSION_VERSION,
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

api.bookmarks.onCreated.addListener(notifyLocalBookmarkChange);
api.bookmarks.onChanged.addListener(notifyLocalBookmarkChange);
api.bookmarks.onMoved.addListener(notifyLocalBookmarkChange);
api.bookmarks.onRemoved.addListener(notifyLocalBookmarkChange);

function serializeNode(node) {
  const isFolder = node.type === "folder" || !node.url;
  const children = isFolder
    ? (node.children || [])
        .filter((c) => c.type !== "separator")
        .map(serializeNode)
    : [];
  return {
    nativeID: String(node.id),
    kind: isFolder ? "folder" : "bookmark",
    title: node.title || "",
    url: isFolder ? null : node.url,
    children,
  };
}

async function getManagedTree() {
  const roots = await api.bookmarks.getTree();
  const rootChildren = (roots[0] && roots[0].children) || [];
  const toolbar = rootChildren.find((n) => n.id === "toolbar_____") || rootChildren[0];
  const other =
    rootChildren.find((n) => n.id === "unfiled_____") ||
    rootChildren.find((n) => n.id === "menu________") ||
    rootChildren[1];
  if (!toolbar || !other) {
    throw new Error("Could not locate Firefox Bookmarks Toolbar and Other Bookmarks roots.");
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
        const created = await api.bookmarks.create(payload);
        createdMap[op.ref] = String(created.id);
      } else if (op.op === "update") {
        const targetId = resolveRef(op.target, createdMap);
        const changes = {};
        if (typeof op.title === "string") changes.title = op.title;
        if (typeof op.url === "string") changes.url = op.url;
        await api.bookmarks.update(targetId, changes);
      } else if (op.op === "move") {
        const targetId = resolveRef(op.target, createdMap);
        const parentId = resolveRef(op.parent, createdMap);
        await api.bookmarks.move(targetId, {
          parentId,
          index: typeof op.index === "number" ? op.index : undefined,
        });
      } else if (op.op === "remove") {
        const targetId = resolveRef(op.target, createdMap);
        await api.bookmarks.removeTree(targetId);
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
    const allTabs = await api.tabs.query({});
    const tabs = allTabs
      .filter((t) => t.url && (t.url.startsWith("http://") || t.url.startsWith("https://")))
      .map((t) => ({ title: t.title || t.url, url: t.url }));
    if (port) port.postMessage({ id: msg.id, ok: true, tabs });
  } else if (msg.type === "openTabs") {
    const urls = Array.isArray(msg.urls) ? msg.urls : [];
    for (const url of urls) {
      if (typeof url === "string" && (url.startsWith("http://") || url.startsWith("https://"))) {
        await api.tabs.create({ url, active: false });
      }
    }
    if (port) port.postMessage({ id: msg.id, ok: true });
  } else if (msg.type === "getExtensions") {
    if (port) port.postMessage({ id: msg.id, ok: true, extensions: [] });
  }
}

api.runtime.onMessage.addListener((req) => {
  if (req && req.type === "status") {
    if (!port) connect();
    return Promise.resolve({ connected, lastError, extensionId: api.runtime.id });
  }
  if (req && req.type === "reconnect") {
    if (port) {
      try { port.disconnect(); } catch (_) {}
      port = null;
    }
    connect();
    return new Promise((resolve) => {
      setTimeout(() => resolve({ connected, lastError, extensionId: api.runtime.id }), 300);
    });
  }
  if (req && req.type === "syncNow") {
    if (connected && port) {
      try {
        port.postMessage({ type: "requestSync" });
        return Promise.resolve({ ok: true });
      } catch (err) {
        return Promise.resolve({ ok: false, error: String(err) });
      }
    }
    return Promise.resolve({ ok: false, error: "Not connected" });
  }
});

api.runtime.onStartup.addListener(connect);
api.runtime.onInstalled.addListener(() => {
  api.alarms.create("tidemarks-keepalive", { periodInMinutes: 1 });
  connect();
});
api.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === "tidemarks-keepalive") {
    if (!port) {
      connect();
    } else {
      try { port.postMessage({ type: "ping" }); } catch (_) {}
    }
  }
});

if (api.windows && api.windows.onFocusChanged) {
  api.windows.onFocusChanged.addListener(() => {
    if (!port) connect();
  });
}

api.alarms.create("tidemarks-keepalive", { periodInMinutes: 1 });
connect();
