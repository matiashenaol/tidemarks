import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const e2ee = require("../Extension/sync_e2ee.js");

async function run() {
  // 1. AES-256-GCM encrypt / decrypt round-trip
  const sample = { v: 1, tree: { toolbar: { kind: "folder", title: "toolbar", children: [] }, other: { kind: "folder", title: "other", children: [] } } };
  const env = await e2ee.encryptVault(sample, "super-secret-pass");
  assert.equal(env.alg, "AES-256-GCM");
  assert.equal(env.kdf, "PBKDF2-SHA256");
  const dec = await e2ee.decryptVault(env, "super-secret-pass");
  assert.deepEqual(dec, sample);

  // 2. Wrong passphrase must reject cleanly with WRONG_PASSPHRASE
  await assert.rejects(() => e2ee.decryptVault(env, "wrong-pass"), /WRONG_PASSPHRASE/);

  // 3. First-sync safe union (no deletions)
  const local1 = {
    toolbar: { kind: "folder", title: "toolbar", url: null, children: [
      { kind: "bookmark", title: "Docs", url: "https://docs.example.test/", children: [] },
      { kind: "bookmark", title: "Local Only", url: "https://local.example.test", children: [] },
    ] },
    other: { kind: "folder", title: "other", url: null, children: [] },
  };
  const remote1 = {
    toolbar: { kind: "folder", title: "toolbar", url: null, children: [
      { kind: "bookmark", title: "Docs", url: "https://DOCS.example.test", children: [] },
      { kind: "bookmark", title: "Remote Only", url: "https://remote.example.test", children: [] },
    ] },
    other: { kind: "folder", title: "other", url: null, children: [
      { kind: "folder", title: "Work", url: null, children: [
        { kind: "bookmark", title: "Portal", url: "https://portal.example.test", children: [] },
      ] },
    ] },
  };
  const union = e2ee.threeWayMergeTrees(null, local1, remote1);
  assert.equal(union.toolbar.children.length, 3, "First sync union must deduplicate canonical URL and keep both unique bookmarks");
  assert.equal(union.other.children.length, 1);
  assert.equal(union.other.children[0].children.length, 1);

  // 4. Incremental 3-way merge: local deletes "Remote Only", remote renames "Docs" -> "API Docs" and adds "New"
  const local2 = structuredClone(union);
  local2.toolbar.children = local2.toolbar.children.filter((c) => c.title !== "Remote Only");
  const remote2 = structuredClone(union);
  remote2.toolbar.children.find((c) => c.url.toLowerCase().includes("docs.example.test")).title = "API Docs";
  remote2.toolbar.children.push({ kind: "bookmark", title: "New", url: "https://new.example.test", children: [] });

  const merged2 = e2ee.threeWayMergeTrees(union, local2, remote2);
  const titles2 = merged2.toolbar.children.map((c) => c.title);
  assert.ok(!titles2.includes("Remote Only"), "Local deletion must propagate");
  assert.ok(titles2.includes("API Docs"), "Remote rename must propagate");
  assert.ok(titles2.includes("New"), "Remote addition must propagate");
  assert.ok(titles2.includes("Local Only"), "Unchanged bookmark must stay");

  // 5. applyPortableTreeDiff against mock bookmarksApi
  let nextId = 100;
  const created = [];
  const updated = [];
  const removed = [];
  const mockApi = {
    async create(obj) { const id = String(nextId++); created.push({ id, ...obj }); return { id }; },
    async update(id, obj) { updated.push({ id, ...obj }); },
    async removeTree(id) { removed.push(id); },
  };
  const nativeCur = {
    toolbar: { nativeID: "1", kind: "folder", title: "Bookmarks Bar", children: [
      { nativeID: "10", kind: "bookmark", title: "Docs", url: "https://docs.example.test/", children: [] },
      { nativeID: "11", kind: "bookmark", title: "Remote Only", url: "https://remote.example.test", children: [] },
      { nativeID: "12", kind: "bookmark", title: "Local Only", url: "https://local.example.test", children: [] },
    ] },
    other: { nativeID: "2", kind: "folder", title: "Other Bookmarks", children: [] },
  };
  const ops = await e2ee.applyPortableTreeDiff(nativeCur, merged2, mockApi);
  assert.ok(ops >= 4, "Should apply remove, update, create bookmark, and create folder+child");
  assert.deepEqual(removed, ["11"]);
  assert.equal(updated.length, 1);
  assert.equal(updated[0].title, "API Docs");
  assert.ok(created.some((c) => c.title === "New"));
  assert.ok(created.some((c) => c.title === "Work"));

  console.log("ALL 5 E2EE EXTENSION TESTS PASSED!");
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
