const api = typeof browser !== "undefined" ? browser : chrome;
const HOST_NAME = "app.tidemarks.bridge";
const EXTENSION_VERSION = "1.2.3";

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
  if (isApplyingRemoteOps) return;
  if (changeDebounceTimer) clearTimeout(changeDebounceTimer);
  changeDebounceTimer = setTimeout(() => {
    if (isApplyingRemoteOps) return;
    if (connected && port) {
      try {
        port.postMessage({ type: "bookmarksChanged" });
      } catch (_) {}
    }
    getCloudConfig().then((cfg) => {
      if (cfg.enabled && !isCloudSyncing) {
        runCloudE2EESync(false).catch(() => {});
      }
    }).catch(() => {});
  }, 3000);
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
  if (req && req.type === "cloudGetConfig") {
    return getCloudConfig().then((cfg) => ({ ok: true, config: cfg }));
  }
  if (req && req.type === "cloudSaveConfig") {
    return saveCloudConfig(req.config || {})
      .then((cfg) => ({ ok: true, config: cfg }))
      .catch((err) => ({ ok: false, error: String(err.message || err) }));
  }
  if (req && req.type === "cloudGoogleSignIn") {
    return googleSignInAndStore()
      .then((cfg) => ({ ok: true, config: cfg }))
      .catch((err) => ({ ok: false, error: String(err.message || err) }));
  }
  if (req && req.type === "cloudGoogleSignOut") {
    return saveCloudConfig({ gdriveToken: "", gdriveExpiresAt: 0, gdriveEmail: "", enabled: false })
      .then((cfg) => ({ ok: true, config: cfg }))
      .catch((err) => ({ ok: false, error: String(err.message || err) }));
  }
  if (req && req.type === "cloudSyncNow") {
    return runCloudE2EESync(!!req.interactive, req.mode || "merge")
      .then((res) => ({ ok: true, ...res }))
      .catch((err) => ({ ok: false, error: String(err.message || err) }));
  }
});

// MARK: - E2EE Cloud Sync (Windows / Linux / Android / Multi-PC)

const CLOUD_CONFIG_KEY = "tidemarks_cloud_config";
const CLOUD_BASE_KEY = "tidemarks_cloud_base_tree";
let isCloudSyncing = false;

async function getCloudConfig() {
  const res = await api.storage.local.get(CLOUD_CONFIG_KEY);
  return Object.assign(
    {
      enabled: false,
      provider: "gdrive",
      passphrase: "",
      autoSyncMinutes: 5,
      gdriveToken: "",
      gdriveExpiresAt: 0,
      gdriveEmail: "",
      gdriveFileId: "",
      gistToken: "",
      gistId: "",
      webdavUrl: "",
      webdavUser: "",
      webdavPass: "",
      lastSyncAt: "",
      lastSyncSummary: "",
      lastError: "",
    },
    res[CLOUD_CONFIG_KEY] || {}
  );
}

async function saveCloudConfig(patch) {
  const cur = await getCloudConfig();
  const next = Object.assign({}, cur, patch);
  await api.storage.local.set({ [CLOUD_CONFIG_KEY]: next });
  await updateCloudAutoSyncAlarm(next);
  return next;
}

async function updateCloudAutoSyncAlarm(cfg) {
  await api.alarms.clear("tidemarks-cloud-autosync");
  const hasCreds =
    (cfg.provider === "gdrive" && !!cfg.gdriveToken) ||
    (cfg.provider === "gist" && !!cfg.gistToken) ||
    (cfg.provider === "webdav" && !!cfg.webdavUrl);
  if (cfg.enabled && hasCreds && Number(cfg.autoSyncMinutes) >= 1) {
    api.alarms.create("tidemarks-cloud-autosync", {
      periodInMinutes: Math.max(2, Number(cfg.autoSyncMinutes)),
    });
  }
}

async function googleSignInAndStore() {
  const tok = await TidemarksE2EE.signInGoogle(api, true);
  const email = await TidemarksE2EE.gdriveGetUserEmail(tok.accessToken);
  await saveCloudConfig({
    enabled: true,
    provider: "gdrive",
    gdriveToken: tok.accessToken,
    gdriveExpiresAt: tok.expiresAt,
    gdriveEmail: email || "",
    lastError: "",
  });
  await runCloudE2EESync(false);
  return getCloudConfig();
}

async function runCloudE2EESync(interactive = false, mode = "merge") {
  if (isCloudSyncing) throw new Error("Cloud sync already in progress.");
  const cfg = await getCloudConfig();

  isCloudSyncing = true;
  isApplyingRemoteOps = true;
  try {
    const localNative = await getManagedTree();
    const localPortable = TidemarksE2EE.toPortableTree(localNative);
    const baseStore = await api.storage.local.get(CLOUD_BASE_KEY);
    const baseTree = baseStore[CLOUD_BASE_KEY] || null;

    let remoteEnvelope = null;
    let gdriveFileId = cfg.gdriveFileId || null;
    let gdriveToken = cfg.gdriveToken || "";
    let gdriveExpiresAt = cfg.gdriveExpiresAt || 0;
    let gistId = cfg.gistId || null;

    if (cfg.provider === "gdrive") {
      if (!gdriveToken || Date.now() >= gdriveExpiresAt) {
        try {
          const tok = await TidemarksE2EE.signInGoogle(api, false, cfg.gdriveEmail || "");
          gdriveToken = tok.accessToken;
          gdriveExpiresAt = tok.expiresAt;
          await saveCloudConfig({ gdriveToken, gdriveExpiresAt, lastError: "" });
        } catch (_) {
          if (interactive) {
            const tok = await TidemarksE2EE.signInGoogle(api, true, cfg.gdriveEmail || "");
            const email = (await TidemarksE2EE.gdriveGetUserEmail(tok.accessToken)) || cfg.gdriveEmail || "";
            gdriveToken = tok.accessToken;
            gdriveExpiresAt = tok.expiresAt;
            await saveCloudConfig({ gdriveToken, gdriveExpiresAt, gdriveEmail: email, lastError: "" });
          } else {
            throw new Error("GOOGLE_SESSION_EXPIRED");
          }
        }
      }
      try {
        const r = await TidemarksE2EE.gdriveReadVault(gdriveToken);
        gdriveFileId = r.fileId;
        remoteEnvelope = r.envelope;
      } catch (err) {
        if (String(err.message) === "TOKEN_EXPIRED") {
          try {
            const tok = await TidemarksE2EE.signInGoogle(api, false, cfg.gdriveEmail || "");
            gdriveToken = tok.accessToken;
            gdriveExpiresAt = tok.expiresAt;
            await saveCloudConfig({ gdriveToken, gdriveExpiresAt, lastError: "" });
            const r = await TidemarksE2EE.gdriveReadVault(gdriveToken);
            gdriveFileId = r.fileId;
            remoteEnvelope = r.envelope;
          } catch (_) {
            if (interactive) {
              const tok = await TidemarksE2EE.signInGoogle(api, true, cfg.gdriveEmail || "");
              gdriveToken = tok.accessToken;
              gdriveExpiresAt = tok.expiresAt;
              await saveCloudConfig({ gdriveToken, gdriveExpiresAt, lastError: "" });
              const r = await TidemarksE2EE.gdriveReadVault(gdriveToken);
              gdriveFileId = r.fileId;
              remoteEnvelope = r.envelope;
            } else {
              throw new Error("GOOGLE_SESSION_EXPIRED");
            }
          }
        } else {
          throw err;
        }
      }
    } else if (cfg.provider === "gist") {
      if (!cfg.gistToken) throw new Error("GitHub Personal Access Token (gist scope) is required.");
      const r = await TidemarksE2EE.gistFindOrRead(cfg.gistToken, gistId);
      gistId = r.gistId;
      remoteEnvelope = r.envelope;
    } else if (cfg.provider === "webdav") {
      const r = await TidemarksE2EE.webdavReadVault(cfg.webdavUrl, cfg.webdavUser, cfg.webdavPass);
      remoteEnvelope = r.envelope;
    } else {
      throw new Error("Unsupported cloud provider.");
    }

    let remotePortable = null;
    if (remoteEnvelope) {
      const decrypted = await TidemarksE2EE.decryptVault(remoteEnvelope, cfg.passphrase);
      if (decrypted && decrypted.tree && decrypted.tree.toolbar && decrypted.tree.other) {
        remotePortable = decrypted.tree;
      }
    }

    let mergedPortable;
    if (mode === "pushMaster") {
      mergedPortable = localPortable;
    } else if (mode === "pullMaster" && remotePortable) {
      mergedPortable = remotePortable;
    } else {
      mergedPortable = remotePortable
        ? TidemarksE2EE.threeWayMergeTrees(baseTree, localPortable, remotePortable)
        : localPortable;
    }

    const localOps = await TidemarksE2EE.applyPortableTreeDiff(
      localNative,
      mergedPortable,
      api.bookmarks
    );

    const newEnvelope = await TidemarksE2EE.encryptVault(
      { v: 1, updatedAt: new Date().toISOString(), tree: mergedPortable },
      cfg.passphrase
    );

    if (cfg.provider === "gdrive") {
      gdriveFileId = await TidemarksE2EE.gdriveWriteVault(gdriveToken, gdriveFileId, newEnvelope);
    } else if (cfg.provider === "gist") {
      gistId = await TidemarksE2EE.gistWriteVault(cfg.gistToken, gistId, newEnvelope);
    } else if (cfg.provider === "webdav") {
      await TidemarksE2EE.webdavWriteVault(cfg.webdavUrl, cfg.webdavUser, cfg.webdavPass, newEnvelope);
    }

    await api.storage.local.set({ [CLOUD_BASE_KEY]: mergedPortable });
    const nowIso = new Date().toISOString();
    const summary = `Synced (${localOps} local change${localOps === 1 ? "" : "s"})`;
    await saveCloudConfig({
      gdriveFileId: gdriveFileId || "",
      gistId: gistId || "",
      lastSyncAt: nowIso,
      lastSyncSummary: summary,
      lastError: "",
    });
    return { localOps, lastSyncAt: nowIso, summary };
  } catch (err) {
    await saveCloudConfig({ lastError: String(err.message || err) });
    throw err;
  } finally {
    isCloudSyncing = false;
    setTimeout(() => { isApplyingRemoteOps = false; }, 500);
  }
}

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
  } else if (alarm.name === "tidemarks-cloud-autosync") {
    runCloudE2EESync(false).catch(() => {});
  }
});

if (api.windows && api.windows.onFocusChanged) {
  api.windows.onFocusChanged.addListener(() => {
    if (!port) connect();
  });
}

api.alarms.create("tidemarks-keepalive", { periodInMinutes: 1 });
getCloudConfig().then(updateCloudAutoSyncAlarm).catch(() => {});
connect();
