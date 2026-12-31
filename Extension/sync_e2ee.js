/**
 * Tidemarks E2EE Cloud Sync Engine (v1.2.0)
 * - Zero external dependencies; uses native Web Crypto API (AES-256-GCM + PBKDF2-SHA256).
 * - Supports Google Drive (appDataFolder), Private GitHub Gist, and WebDAV (Nextcloud/NAS).
 * - 3-way incremental bookmark merge with first-sync safe union (never deletes on first sync).
 */
(function (root) {
  const GOOGLE_OAUTH_CLIENT_ID =
    "367222288842-g2leh3vde3gf2ree2j5de3r77p1ae3g4.apps.googleusercontent.com";
  const VAULT_FILENAME = "tidemarks-vault.enc.json";
  const PBKDF2_ITERATIONS = 210000;

  // MARK: - Base64 & Web Crypto (AES-256-GCM + PBKDF2-SHA256)

  function bytesToB64(bytes) {
    let bin = "";
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin);
  }

  function b64ToBytes(b64) {
    const bin = atob(b64);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  async function deriveKey(passphrase, saltBytes, iterations = PBKDF2_ITERATIONS) {
    const enc = new TextEncoder();
    const baseKey = await crypto.subtle.importKey(
      "raw",
      enc.encode(passphrase),
      "PBKDF2",
      false,
      ["deriveKey"]
    );
    return crypto.subtle.deriveKey(
      { name: "PBKDF2", salt: saltBytes, iterations, hash: "SHA-256" },
      baseKey,
      { name: "AES-GCM", length: 256 },
      false,
      ["encrypt", "decrypt"]
    );
  }

  async function encryptVault(payloadObj, passphrase) {
    if (!passphrase) {
      return {
        v: 1,
        app: "tidemarks",
        encrypted: false,
        updatedAt: new Date().toISOString(),
        payload: payloadObj,
      };
    }
    const salt = crypto.getRandomValues(new Uint8Array(16));
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const key = await deriveKey(passphrase, salt, PBKDF2_ITERATIONS);
    const plain = new TextEncoder().encode(JSON.stringify(payloadObj));
    const cipherBuf = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, plain);
    return {
      v: 1,
      app: "tidemarks",
      encrypted: true,
      alg: "AES-256-GCM",
      kdf: "PBKDF2-SHA256",
      iter: PBKDF2_ITERATIONS,
      salt: bytesToB64(salt),
      iv: bytesToB64(iv),
      ct: bytesToB64(new Uint8Array(cipherBuf)),
      updatedAt: new Date().toISOString(),
    };
  }

  async function decryptVault(envelope, passphrase) {
    if (!envelope) throw new Error("Invalid vault format.");
    if (envelope.encrypted === false && envelope.payload) {
      return envelope.payload;
    }
    if (!envelope.salt || !envelope.iv || !envelope.ct) {
      throw new Error("Invalid encrypted vault format.");
    }
    if (!passphrase) {
      throw new Error("WRONG_PASSPHRASE");
    }
    const salt = b64ToBytes(envelope.salt);
    const iv = b64ToBytes(envelope.iv);
    const ct = b64ToBytes(envelope.ct);
    const iter = Number(envelope.iter) || PBKDF2_ITERATIONS;
    const key = await deriveKey(passphrase, salt, iter);
    try {
      const plainBuf = await crypto.subtle.decrypt({ name: "AES-GCM", iv }, key, ct);
      return JSON.parse(new TextDecoder().decode(plainBuf));
    } catch (_) {
      throw new Error("WRONG_PASSPHRASE");
    }
  }

  // MARK: - Canonical Tree & 3-Way Merge

  function canonURL(raw) {
    if (!raw) return "";
    try {
      const u = new URL(raw.trim());
      u.protocol = u.protocol.toLowerCase();
      u.hostname = u.hostname.toLowerCase();
      let s = u.toString();
      if (s.endsWith("/") && u.pathname === "/") s = s.slice(0, -1);
      return s;
    } catch (_) {
      return raw.trim();
    }
  }

  function normTitle(t) {
    return (t || "").trim();
  }

  function itemKey(parentPath, node) {
    if (node.kind === "folder") {
      return `${parentPath}/F:${normTitle(node.title).toLowerCase()}`;
    }
    return `${parentPath}/B:${canonURL(node.url)}`;
  }

  /** Strips native browser IDs so trees are portable across Chrome/Firefox/Brave/Edge. */
  function toPortableNode(node) {
    const isFolder = node.kind === "folder";
    return {
      kind: isFolder ? "folder" : "bookmark",
      title: node.title || "",
      url: isFolder ? null : (node.url || ""),
      children: isFolder ? (node.children || []).map(toPortableNode) : [],
    };
  }

  function toPortableTree(tree) {
    return {
      toolbar: toPortableNode(tree.toolbar),
      other: toPortableNode(tree.other),
    };
  }

  function indexNodes(rootNode, rootName) {
    const map = new Map();
    function walk(node, path) {
      for (const child of node.children || []) {
        const key = itemKey(path, child);
        if (!map.has(key)) {
          map.set(key, {
            key,
            parentPath: path,
            kind: child.kind,
            title: child.title || "",
            url: child.url || null,
          });
        }
        if (child.kind === "folder") {
          walk(child, key);
        }
      }
    }
    walk(rootNode, rootName);
    return map;
  }

  function indexTree(tree) {
    const m = indexNodes(tree.toolbar, "toolbar");
    const m2 = indexNodes(tree.other, "other");
    for (const [k, v] of m2.entries()) m.set(k, v);
    return m;
  }

  /**
   * 3-way merge of portable trees `{ toolbar, other }`.
   * - If `baseTree` is null (first sync): safe union of local + remote (0 deletions).
   * - If `baseTree` exists: propagates additions, renames, and deletions from both sides.
   */
  function threeWayMergeTrees(baseTree, localTree, remoteTree) {
    const localIdx = indexTree(localTree);
    const remoteIdx = indexTree(remoteTree);
    const baseIdx = baseTree ? indexTree(baseTree) : null;

    const merged = new Map();
    const allKeys = new Set([...localIdx.keys(), ...remoteIdx.keys()]);
    if (baseIdx) {
      for (const k of baseIdx.keys()) allKeys.add(k);
    }

    for (const key of allKeys) {
      const inB = baseIdx ? baseIdx.get(key) : null;
      const inL = localIdx.get(key) || null;
      const inR = remoteIdx.get(key) || null;

      if (!baseIdx) {
        // First sync: safe union
        merged.set(key, inL || inR);
        continue;
      }

      if (inL && inR) {
        // Both have it; if one renamed title, take the changed title
        const lChanged = inB && normTitle(inL.title) !== normTitle(inB.title);
        const rChanged = inB && normTitle(inR.title) !== normTitle(inB.title);
        merged.set(key, rChanged && !lChanged ? inR : inL);
      } else if (inL && !inR) {
        // Present locally only: keep if newly added locally (not in base) OR modified locally
        if (!inB) {
          merged.set(key, inL);
        } else if (normTitle(inL.title) !== normTitle(inB.title)) {
          merged.set(key, inL); // delete vs modify -> keep modify safely
        }
        // else: deleted remotely -> omit
      } else if (!inL && inR) {
        // Present remotely only: keep if newly added remotely (not in base) OR modified remotely
        if (!inB) {
          merged.set(key, inR);
        } else if (normTitle(inR.title) !== normTitle(inB.title)) {
          merged.set(key, inR);
        }
        // else: deleted locally -> omit
      }
    }

    // Reconstruct deterministic hierarchy from merged keys
    function buildRoot(rootName) {
      const rootNode = { kind: "folder", title: rootName, url: null, children: [] };
      const folderByPath = new Map([[rootName, rootNode]]);

      // Ensure parent folders exist in topological (path length) order
      const folders = [...merged.values()]
        .filter((x) => x.kind === "folder" && x.key.startsWith(rootName + "/"))
        .sort((a, b) => a.key.split("/").length - b.key.split("/").length);

      for (const f of folders) {
        const parent = folderByPath.get(f.parentPath);
        if (!parent) continue;
        const node = { kind: "folder", title: f.title, url: null, children: [] };
        parent.children.push(node);
        folderByPath.set(f.key, node);
      }

      const bookmarks = [...merged.values()].filter(
        (x) => x.kind === "bookmark" && x.key.startsWith(rootName + "/")
      );
      for (const b of bookmarks) {
        const parent = folderByPath.get(b.parentPath);
        if (!parent) continue;
        parent.children.push({ kind: "bookmark", title: b.title, url: b.url, children: [] });
      }
      return rootNode;
    }

    return {
      toolbar: buildRoot("toolbar"),
      other: buildRoot("other"),
    };
  }

  /**
   * Applies only the minimal diff between `currentNativeTree` and `targetPortableTree`
   * using the official WebExtension `bookmarksApi`.
   */
  async function applyPortableTreeDiff(currentNativeTree, targetPortableTree, bookmarksApi) {
    let opsApplied = 0;

    async function syncFolder(nativeFolder, targetFolder, path) {
      const curChildren = nativeFolder.children || [];
      const curByKey = new Map();
      for (const c of curChildren) {
        const k = itemKey(path, c);
        if (!curByKey.has(k)) curByKey.set(k, c);
      }

      const targetByKey = new Map();
      for (const t of targetFolder.children || []) {
        const k = itemKey(path, t);
        if (!targetByKey.has(k)) targetByKey.set(k, t);
      }

      // 1. Remove items no longer in target
      for (const [k, cur] of curByKey.entries()) {
        if (!targetByKey.has(k)) {
          await bookmarksApi.removeTree(cur.nativeID);
          opsApplied++;
        }
      }

      // 2. Create or update items in target
      for (const [k, tgt] of targetByKey.entries()) {
        const existing = curByKey.get(k);
        if (!existing) {
          if (tgt.kind === "folder") {
            const created = await bookmarksApi.create({
              parentId: nativeFolder.nativeID,
              title: tgt.title || "",
            });
            opsApplied++;
            const newNative = { nativeID: String(created.id), kind: "folder", title: tgt.title, children: [] };
            await syncFolder(newNative, tgt, k);
          } else {
            await bookmarksApi.create({
              parentId: nativeFolder.nativeID,
              title: tgt.title || "",
              url: tgt.url || "",
            });
            opsApplied++;
          }
        } else {
          if (normTitle(existing.title) !== normTitle(tgt.title)) {
            await bookmarksApi.update(existing.nativeID, { title: tgt.title || "" });
            opsApplied++;
          }
          if (tgt.kind === "folder") {
            await syncFolder(existing, tgt, k);
          }
        }
      }
    }

    await syncFolder(currentNativeTree.toolbar, targetPortableTree.toolbar, "toolbar");
    await syncFolder(currentNativeTree.other, targetPortableTree.other, "other");
    return opsApplied;
  }

  // MARK: - Provider 1: Google Drive (appDataFolder via launchWebAuthFlow)

  async function signInGoogle(api, interactive = true, loginHint = "") {
    if (!api.identity || !api.identity.launchWebAuthFlow) {
      throw new Error("Browser identity API is not available.");
    }
    const redirectUri = api.identity.getRedirectURL();
    const scope = encodeURIComponent("https://www.googleapis.com/auth/drive.appdata");
    let authUrl =
      `https://accounts.google.com/o/oauth2/v2/auth` +
      `?client_id=${encodeURIComponent(GOOGLE_OAUTH_CLIENT_ID)}` +
      `&response_type=token` +
      `&redirect_uri=${encodeURIComponent(redirectUri)}` +
      `&scope=${scope}` +
      `&prompt=${interactive ? "select_account" : "none"}`;
    if (loginHint) {
      authUrl += `&login_hint=${encodeURIComponent(loginHint)}`;
    }

    const responseUrl = await new Promise((resolve, reject) => {
      const maybePromise = api.identity.launchWebAuthFlow(
        { url: authUrl, interactive },
        (resUrl) => {
          if (api.runtime.lastError) reject(new Error(api.runtime.lastError.message));
          else resolve(resUrl);
        }
      );
      if (maybePromise && typeof maybePromise.then === "function") {
        maybePromise.then(resolve, reject);
      }
    });

    if (!responseUrl) throw new Error("Google sign-in was cancelled.");
    const hash = new URL(responseUrl).hash.replace(/^#/, "");
    const params = new URLSearchParams(hash);
    const accessToken = params.get("access_token");
    const expiresIn = Number(params.get("expires_in") || "3500");
    if (!accessToken) throw new Error("Google did not return an access token.");
    return {
      accessToken,
      expiresAt: Date.now() + Math.max(60, expiresIn - 60) * 1000,
    };
  }

  async function gdriveGetUserEmail(accessToken) {
    try {
      const res = await fetch("https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)", {
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      if (!res.ok) return "";
      const data = await res.json();
      return (data && data.user && data.user.emailAddress) || "";
    } catch (_) {
      return "";
    }
  }

  async function gdriveFindFile(accessToken) {
    const q = encodeURIComponent(`name='${VAULT_FILENAME}' and trashed=false`);
    const url = `https://www.googleapis.com/drive/v3/files?spaces=appDataFolder&q=${q}&fields=files(id,modifiedTime)&pageSize=1`;
    const res = await fetch(url, { headers: { Authorization: `Bearer ${accessToken}` } });
    if (res.status === 401) throw new Error("TOKEN_EXPIRED");
    if (!res.ok) throw new Error(`Google Drive list failed (${res.status})`);
    const data = await res.json();
    return (data.files && data.files[0]) || null;
  }

  async function gdriveReadVault(accessToken) {
    const file = await gdriveFindFile(accessToken);
    if (!file) return { fileId: null, envelope: null };
    const res = await fetch(
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(file.id)}?alt=media`,
      { headers: { Authorization: `Bearer ${accessToken}` } }
    );
    if (res.status === 401) throw new Error("TOKEN_EXPIRED");
    if (!res.ok) throw new Error(`Google Drive download failed (${res.status})`);
    return { fileId: file.id, envelope: await res.json() };
  }

  async function gdriveWriteVault(accessToken, existingFileId, envelope) {
    const jsonBody = JSON.stringify(envelope);
    if (existingFileId) {
      const res = await fetch(
        `https://www.googleapis.com/upload/drive/v3/files/${encodeURIComponent(existingFileId)}?uploadType=media`,
        {
          method: "PATCH",
          headers: {
            Authorization: `Bearer ${accessToken}`,
            "Content-Type": "application/json",
          },
          body: jsonBody,
        }
      );
      if (res.status === 401) throw new Error("TOKEN_EXPIRED");
      if (!res.ok) throw new Error(`Google Drive update failed (${res.status})`);
      return existingFileId;
    }

    const boundary = "tidemarks_boundary_" + Date.now();
    const metadata = JSON.stringify({ name: VAULT_FILENAME, parents: ["appDataFolder"] });
    const multipart =
      `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${metadata}\r\n` +
      `--${boundary}\r\nContent-Type: application/json\r\n\r\n${jsonBody}\r\n` +
      `--${boundary}--`;
    const res = await fetch(
      `https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${accessToken}`,
          "Content-Type": `multipart/related; boundary=${boundary}`,
        },
        body: multipart,
      }
    );
    if (res.status === 401) throw new Error("TOKEN_EXPIRED");
    if (!res.ok) throw new Error(`Google Drive create failed (${res.status})`);
    const created = await res.json();
    return created.id;
  }

  // MARK: - Provider 2: Private GitHub Gist

  async function gistFindOrRead(token, gistId) {
    const headers = {
      Authorization: `token ${token}`,
      Accept: "application/vnd.github+json",
    };
    if (gistId) {
      const r = await fetch(`https://api.github.com/gists/${encodeURIComponent(gistId)}`, { headers });
      if (r.ok) {
        const g = await r.json();
        const file = g.files && g.files[VAULT_FILENAME];
        if (file && file.content) return { gistId: g.id, envelope: JSON.parse(file.content) };
        return { gistId: g.id, envelope: null };
      }
    }
    const listRes = await fetch("https://api.github.com/gists?per_page=30", { headers });
    if (!listRes.ok) throw new Error(`GitHub Gist auth failed (${listRes.status})`);
    const list = await listRes.json();
    const match = list.find((g) => g.files && g.files[VAULT_FILENAME]);
    if (!match) return { gistId: null, envelope: null };
    const full = await fetch(`https://api.github.com/gists/${encodeURIComponent(match.id)}`, { headers });
    if (!full.ok) throw new Error(`GitHub Gist read failed (${full.status})`);
    const g = await full.json();
    const content = g.files && g.files[VAULT_FILENAME] && g.files[VAULT_FILENAME].content;
    return { gistId: g.id, envelope: content ? JSON.parse(content) : null };
  }

  async function gistWriteVault(token, gistId, envelope) {
    const headers = {
      Authorization: `token ${token}`,
      Accept: "application/vnd.github+json",
      "Content-Type": "application/json",
    };
    const body = JSON.stringify({
      description: "Tidemarks E2EE Bookmark Vault (AES-256-GCM)",
      public: false,
      files: { [VAULT_FILENAME]: { content: JSON.stringify(envelope) } },
    });
    const url = gistId
      ? `https://api.github.com/gists/${encodeURIComponent(gistId)}`
      : "https://api.github.com/gists";
    const res = await fetch(url, { method: gistId ? "PATCH" : "POST", headers, body });
    if (!res.ok) throw new Error(`GitHub Gist write failed (${res.status})`);
    const data = await res.json();
    return data.id;
  }

  // MARK: - Provider 3: WebDAV (Nextcloud, Synology, UGREEN, Koofr)

  function webdavTargetUrl(baseUrl) {
    const clean = (baseUrl || "").trim().replace(/\/+$/, "");
    if (!clean) throw new Error("WebDAV URL is required.");
    return clean.endsWith(".json") ? clean : `${clean}/${VAULT_FILENAME}`;
  }

  function webdavHeaders(username, password) {
    const h = { "Content-Type": "application/json" };
    if (username || password) {
      h.Authorization = "Basic " + btoa(`${username || ""}:${password || ""}`);
    }
    return h;
  }

  async function webdavReadVault(baseUrl, username, password) {
    const url = webdavTargetUrl(baseUrl);
    const res = await fetch(url, { method: "GET", headers: webdavHeaders(username, password) });
    if (res.status === 404) return { envelope: null };
    if (!res.ok) throw new Error(`WebDAV read failed (${res.status})`);
    const text = await res.text();
    return { envelope: text.trim() ? JSON.parse(text) : null };
  }

  async function webdavWriteVault(baseUrl, username, password, envelope) {
    const url = webdavTargetUrl(baseUrl);
    const res = await fetch(url, {
      method: "PUT",
      headers: webdavHeaders(username, password),
      body: JSON.stringify(envelope),
    });
    if (!res.ok) throw new Error(`WebDAV write failed (${res.status})`);
  }

  const exported = {
    GOOGLE_OAUTH_CLIENT_ID,
    VAULT_FILENAME,
    encryptVault,
    decryptVault,
    canonURL,
    toPortableTree,
    threeWayMergeTrees,
    applyPortableTreeDiff,
    signInGoogle,
    gdriveGetUserEmail,
    gdriveReadVault,
    gdriveWriteVault,
    gistFindOrRead,
    gistWriteVault,
    webdavReadVault,
    webdavWriteVault,
  };

  if (typeof module !== "undefined" && module.exports) {
    module.exports = exported;
  } else {
    root.TidemarksE2EE = exported;
  }
})(typeof globalThis !== "undefined" ? globalThis : this);
