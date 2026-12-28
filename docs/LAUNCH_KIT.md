# Tidemarks Launch Kit & Firefox Add-ons (AMO) Guide

---

## 1. Paso a paso para publicar Tidemarks Bridge en Firefox Add-ons (AMO) — 100 % Gratis

1. **Crea tu cuenta de desarrollador en Mozilla (gratis):**
   - Entra a https://addons.mozilla.org/developers/ y haz clic en **Submit Your First Add-on** (o inicia sesión con tu cuenta de Mozilla).
   - Acepta el acuerdo de desarrollador de AMO.
2. **Sube el paquete `.zip`:**
   - Selecciona **"On this site"** (distribución pública en Firefox Add-ons).
   - Sube el archivo generado: `release/tidemarks-firefox-amo-1.1.0.zip`.
   - Marca **Firefox** (Desktop) como compatible.
   - Si pregunta *"Does your add-on require source code?"*: selecciona **No** (todo el JS en `ExtensionFirefox/` está sin minificar y es 100 % legible).
3. **Ficha de Firefox Add-ons (copia y pega):**
   - **Name:** `Tidemarks Bridge`
   - **Add-on URL (slug):** `tidemarks-bridge` *(así quedará en `https://addons.mozilla.org/firefox/addon/tidemarks-bridge/`, que ya está enlazado en la app y en la landing page!)*
   - **Summary (English):**
     > 100% local bridge to sync bookmarks and tab groups between Firefox, Safari (iCloud), and Chromium browsers with the Tidemarks macOS app.
   - **Summary (Spanish):**
     > Puente 100 % local para sincronizar marcadores y grupos de pestañas entre Firefox, Safari (iCloud) y navegadores Chromium con Tidemarks para macOS.
   - **Description (English):**
     > Tidemarks Bridge connects Firefox locally to the native Tidemarks macOS desktop app via Native Messaging.
     >
     > - Two-way incremental bookmark sync between Firefox, Safari (with iCloud sync to iPhone/iPad), and Chromium browsers using the official WebExtension bookmarks API.
     > - Tab Groups & cross-browser handoff: view open tabs, save sessions, and open them in another browser in one click.
     > - 100% private and local: zero accounts, zero external servers, zero telemetry.
     >
     > Requires the free Tidemarks macOS app: https://github.com/matiashenaol/tidemarks/releases
   - **Categories:** `Bookmarks`, `Tabs`
   - **License:** `MIT License`
   - **Privacy Policy:** `https://github.com/matiashenaol/tidemarks/blob/main/PRIVACY.md`
   - **Notes to Reviewer:**
     > Companion extension for the open-source macOS app Tidemarks (https://github.com/matiashenaol/tidemarks). Communicates exclusively with the local Native Messaging host `app.tidemarks.bridge` installed by the macOS app. Makes zero external network requests. Permissions: `bookmarks` (two-way bookmark sync), `nativeMessaging` (local Unix socket bridge), `tabs` (user-initiated Tab Groups handoff), `alarms` (keepalive).
4. **Aprobación:** Mozilla suele aprobar en **1 a 24 horas**.

---

## 2. Guión para grabar el clip/GIF de 15 segundos (oro puro para Reddit, HN y Product Hunt)

Usa **QuickTime Player → Nueva grabación de pantalla** (o `⌘⇧5`) a 1280×720 o 1440×900:
1. **(0–3 s):** Pantalla dividida: izquierda **Chrome**, derecha **Tidemarks** mostrando Safari + Chrome en verde.
2. **(3–6 s):** Crea 1 marcador nuevo en la barra de Chrome (`Tidemarks Demo`).
3. **(6–10 s):** En Tidemarks haz clic en **Sincronizar ahora** → muestra la vista previa (`+1 añadidos`) → **Respaldar y aplicar**.
4. **(10–15 s):** Abre Safari en Mac (o muestra el iPhone al lado con QuickTime Movie Recording) y se ve aparecer el marcador en la barra de Safari y en el iPhone.

Convierte el `.mov` a GIF/MP4 limpio para subirlo directo en el post de Reddit (`r/macapps` premia muchísimo los posts con video nativo de 15 s!).

---

## 3. Posts listos para copiar y publicar

### A) Reddit — `r/macapps` (el canal #1 para apps de macOS)
**Title:**
> I built Tidemarks — a free, open-source, 100% local macOS app that syncs bookmarks two-way between Safari (with iCloud to iPhone/iPad), Chrome, Brave, Firefox, Edge, Arc, Vivaldi, and Opera

**Body:**
> Hi r/macapps!
>
> I use Chrome/Brave on my Mac but Safari on my iPhone and iPad, and I got tired of either paying for cloud bookmark managers or manually exporting/importing HTML files.
>
> So I built **Tidemarks** — a native SwiftUI macOS app (free & MIT open-source) that syncs bookmarks **100% locally** with zero accounts and zero third-party servers:
>
> - **True 3-way incremental sync** between Safari, Chrome, Brave, Firefox, Edge, Vivaldi, Arc, and Opera.
> - **Safari iCloud push:** writes proper `Sync.Changes` deltas to Safari's plist and triggers macOS's native sync so bookmarks actually upload to your iPhone & iPad.
> - **Safety first:** timestamped local backups before every write, conflict resolution without overwriting, and a mass-deletion safety brake.
> - **Extras included:** Auto-Sync + Menu Bar mode, Global Quick Search (`⌘K`), Duplicate Scanner, Tab Groups handoff across browsers, and a Chromium Extension Comparator.
>
> **Links:**
> - Website & Download: <TU_URL_VERCEL>
> - GitHub (MIT): https://github.com/matiashenaol/tidemarks
> - Chrome Web Store: https://chromewebstore.google.com/detail/tidemarks-bridge/johhmhdmhmjoinhfenonfkmadnphefbb
> - Homebrew: `brew install --cask matiashenaol/tidemarks/tidemarks`
>
> *(Note: since it's free and signed ad-hoc without a $99 Apple Developer cert, Homebrew removes the quarantine attribute automatically, or if you download the DMG directly run `xattr -cr /Applications/Tidemarks.app` once.)*
>
> Happy to answer any questions or hear feature requests!

---

### B) Reddit — `r/privacy` & `r/firefox`
**Title:**
> Tidemarks: 100% local, open-source bookmark sync for macOS (Firefox, Safari, Brave, Chrome) — no cloud accounts, no telemetry

**Body:**
> If you switch between Firefox, Brave, and Safari on macOS and don't want to hand your entire bookmark library over to a third-party cloud service, I built **Tidemarks** (MIT open-source, native SwiftUI).
>
> Everything runs strictly on your Mac: the companion WebExtension talks to the macOS app over a `0600` local Unix socket via Native Messaging, and Safari is updated atomically with local backups before every write.
>
> - Website: <TU_URL_VERCEL>
> - Source code & releases: https://github.com/matiashenaol/tidemarks
> - Privacy policy: https://github.com/matiashenaol/tidemarks/blob/main/PRIVACY.md

---

### C) Hacker News — `Show HN`
**Title:**
> Show HN: Tidemarks – 100% local two-way bookmark sync for Safari (iCloud), Chromium, and Firefox on macOS

**URL:** `<TU_URL_VERCEL>` (o `https://github.com/matiashenaol/tidemarks`)

**First Comment:**
> Hi HN! I built Tidemarks in Swift/SwiftUI because I wanted reliable two-way bookmark sync between Chrome/Brave/Firefox on macOS and Safari on iOS/iPadOS without third-party cloud servers.
>
> Technical notes that might interest folks here:
> - Chromium & Firefox browsers are synced strictly through the official WebExtension `bookmarks` API over a `0600` Unix domain socket via Native Messaging (with an auto-reconnecting Swift bridge binary so restarting the desktop app reconnects browsers in ~1.5s).
> - Safari's `Bookmarks.plist` is edited atomically while Safari is closed, preserving all unknown keys/ServerIDs and writing the exact `Sync.Changes` delta entries expected by `SafariBookmarksSyncAgent`.
> - Since `SafariBookmarksSyncAgent` XPC is gated behind Apple's private entitlement `com.apple.private.safari.can-use-bookmarks-sync-agent`, Tidemarks uses AppKit's official `NSSharingService(named: .addToSafariReadingList)` hook (and auto-prunes its temporary ping entry on the next sync) so Safari itself triggers CloudKit upload to iPhone/iPad with zero Automation/TCC prompts.
> - Includes a 3-way merge engine, mass-deletion brake, backups, and 19 Swift Testing unit tests.
>
> Source is MIT licensed: https://github.com/matiashenaol/tidemarks

---

### D) Product Hunt
- **Tagline (max 60 chars):** `100% local bookmark sync for Safari, Chrome & Firefox on Mac`
- **Topics:** `Mac`, `Productivity`, `Privacy`, `Open Source`, `Developer Tools`

---

### E) AlternativeTo
- Registra en https://alternativeto.net/ como alternativa a: **BookMacster**, **Floccus**, **xBrowserSync**, **Raindrop.io**, **Eversync**.
- Etiquetas: `Free`, `Open Source`, `Mac`, `Offline`, `Privacy-focused`.
