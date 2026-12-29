import Foundation
import TidemarksCore

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case es
    case en

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "Sistema / System"
        case .es: return "Español"
        case .en: return "English"
        }
    }

    var isSpanish: Bool {
        switch self {
        case .es: return true
        case .en: return false
        case .system:
            return Locale.preferredLanguages.first?.lowercased().hasPrefix("es") ?? false
        }
    }
}

struct L10n {
    let es: Bool

    init(_ language: AppLanguage) {
        self.es = language.isSpanish
    }

    private func s(_ en: String, _ spanish: String) -> String {
        es ? spanish : en
    }

    // MARK: - Navigation
    func tabTitle(_ tab: AppState.Tab) -> String {
        switch tab {
        case .overview: return s("Overview", "Resumen")
        case .tabs: return s("Tab Groups", "Pestañas")
        case .extensions: return s("Extensions", "Extensiones")
        case .duplicates: return s("Duplicates", "Duplicados")
        case .conflicts: return s("Conflicts", "Conflictos")
        case .backups: return s("Backups", "Respaldos")
        case .history: return s("History", "Historial")
        case .settings: return s("Settings", "Ajustes")
        }
    }

    var setupGuide: String { s("Setup Guide", "Guía de inicio") }

    // MARK: - Dashboard Header
    var subtitle: String {
        s("Local-first bookmark bridge for Safari, Chrome, and Brave",
          "Puente local de marcadores para Safari, Chrome y Brave")
    }
    var localBadge: String { s("100% Local · Private", "100 % Local · Privado") }
    var browsers: String { s("Browsers", "Navegadores") }
    var refresh: String { s("Refresh", "Actualizar") }

    // MARK: - Availability labels
    func availabilityLabel(_ avail: BrowserAvailability) -> String {
        switch avail {
        case .ready: return s("Ready", "Listo")
        case .notInstalled: return s("Not Detected", "No detectado")
        case .permissionRequired: return s("Permission Needed", "Permiso requerido")
        case .browserMustClose: return s("Close Browser", "Cerrar navegador")
        case .extensionNotConnected: return s("Extension Disconnected", "Extensión desconectada")
        case .error: return s("Error", "Error")
        }
    }

    func bookmarksCount(_ n: Int) -> String {
        s("\(n) bookmarks", "\(n) marcadores")
    }

    var notDetectedDetail: String { s("Not detected on this Mac.", "No detectado en este Mac.") }
    var safariReadyDetail: String { s("iCloud Ready · Safari closed", "Listo para iCloud · Safari cerrado") }
    var activeProfileDetail: String { s("Active Profile", "Perfil activo") }
    var permissionRequiredDetail: String {
        s("Grant Full Disk Access to Tidemarks in System Settings → Privacy & Security → Full Disk Access.",
          "Otorga Acceso total al disco a Tidemarks en Ajustes del Sistema → Privacidad y seguridad.")
    }
    var browserMustCloseDetail: String {
        s("Quit Safari before syncing so iCloud and Safari do not overwrite changes.",
          "Cierra Safari antes de sincronizar para que iCloud no sobrescriba los cambios.")
    }
    func extensionNotConnectedDetail(_ browser: String) -> String {
        s("Open \(browser) with the Tidemarks Bridge extension installed.",
          "Abre \(browser) con la extensión Tidemarks Bridge instalada.")
    }
    var browserClosedStatus: String { s("Browser closed", "Navegador cerrado") }
    func browserClosedDetail(_ browser: String) -> String {
        s("\(browser) is closed. Open it to sync via the official bookmarks API.",
          "\(browser) está cerrado. Ábrelo para sincronizar de forma segura.")
    }
    func openBrowserBtn(_ browser: String) -> String {
        s("Open \(browser)", "Abrir \(browser)")
    }
    func outdatedExtensionNotice(_ browsers: String) -> String {
        s("Update the Tidemarks Bridge extension in \(browsers) to use Tabs and Extensions.",
          "Actualiza la extensión Tidemarks Bridge en \(browsers) para usar Pestañas y Extensiones.")
    }
    var lowPowerModeICloudWarning: String {
        s("Low Power Mode is enabled on this Mac: macOS may delay Safari iCloud bookmark sync to your iPhone/iPad.",
          "El modo de bajo consumo está activo en tu Mac: macOS puede retrasar la subida de marcadores de Safari a iCloud en tu iPhone/iPad.")
    }
    func strategyExplanation(_ strategy: FirstSyncStrategy) -> String {
        switch strategy {
        case .safeUnion:
            return s("Combines bookmarks from all browsers without deleting anything. After the first sync, all browsers stay synced two-way.",
                     "Combina los marcadores de todos tus navegadores sin borrar nada. Después de la primera sincronización, todos se sincronizan de igual a igual.")
        case let .master(src):
            return s("Makes all other browsers match \(src.displayName) on the first sync (with automatic local backups first). Afterwards, sync is two-way.",
                     "Hace que los demás navegadores copien exactamente a \(src.displayName) en la primera sincronización (creando respaldos locales antes). Luego sigue siendo bidireccional.")
        }
    }
    var tipResetSyncState: String {
        s("Tidemarks keeps a local reference snapshot to detect additions and deletions. Resetting it does NOT delete your bookmarks or backups — it simply makes the next sync run like a fresh first sync.",
          "Tidemarks guarda una foto de referencia local para saber qué agregaste o borraste. Restablecerlo NO borra tus marcadores ni tus respaldos; solo hace que la próxima sincronización empiece desde cero.")
    }
    var tipMirrorMaster: String {
        s("Normal sync is two-way (equal to equal). Use this one-time action if you want all other browsers to copy one chosen browser exactly (local backups are created first).",
          "La sincronización normal es bidireccional (de igual a igual). Usa este botón puntual si quieres que los demás navegadores copien exactamente a uno elegido (crea respaldos antes).")
    }
    var tipSafariICloud: String {
        s("Wakes up Safari briefly and sends a native macOS Reading List trigger so Apple's iCloud pushes your changes to iPhone and iPad automatically.",
          "Despierta brevemente a Safari y usa un aviso nativo en Lista de lectura para que iCloud suba tus cambios al iPhone y iPad automáticamente.")
    }
    var openSystemSettings: String { s("Open System Settings", "Abrir Ajustes del Sistema") }
    var installFromFirefoxAddonsBtn: String { s("Install from Firefox Add-ons", "Instalar desde Firefox Add-ons") }
    var setupExtension: String { s("Setup Extension", "Configurar extensión") }

    // MARK: - Sync Action & Preview
    var manualSyncTitle: String { s("Manual Synchronization", "Sincronización manual") }
    var manualSyncDesc: String {
        s("Tidemarks analyzes your browsers first, creates local backups before writing, and never overwrites ambiguous conflicts.",
          "Tidemarks analiza primero tus navegadores, crea respaldos locales antes de escribir y nunca sobrescribe conflictos ambiguos.")
    }
    var syncNow: String { s("Sync Now", "Sincronizar ahora") }
    var analyzing: String { s("Analyzing...", "Analizando...") }
    var firstSyncPreview: String {
        s("First Sync Preview (Safe Union — No Deletions)",
          "Vista previa de primera sincronización (Unión segura — sin borrados)")
    }
    var syncPreview: String { s("Sync Preview", "Vista previa de sincronización") }
    func totalOps(_ n: Int) -> String { s("\(n) total operation(s)", "\(n) operación(es) en total") }
    var noChanges: String { s("No changes", "Sin cambios") }
    func added(_ n: Int) -> String { s("+\(n) added", "+\(n) añadidos") }
    func updated(_ n: Int) -> String { s("~\(n) updated", "~\(n) actualizados") }
    func moved(_ n: Int) -> String { s("↔\(n) moved", "↔\(n) movidos") }
    func removed(_ n: Int) -> String { s("−\(n) removed", "−\(n) eliminados") }
    func conflictsDetected(total: Int, unresolved: Int) -> String {
        s("\(total) conflict(s) detected (\(unresolved) unresolved). Ambiguous items will keep their previous value and be saved in Conflicts.",
          "\(total) conflicto(s) detectado(s) (\(unresolved) sin resolver). Los elementos ambiguos mantendrán su valor anterior y se guardarán en Conflictos.")
    }
    func massDeleteWarning(_ summary: String) -> String {
        s("Mass-deletion safety brake triggered (\(summary)). Confirm only if you intentionally deleted these bookmarks.",
          "Freno anti-borrado masivo activado (\(summary)). Confirma solo si borraste estos marcadores intencionalmente.")
    }
    var cancel: String { s("Cancel", "Cancelar") }
    var confirmDeletionsApply: String { s("Confirm Deletions & Apply", "Confirmar borrados y aplicar") }
    var backUpAndApply: String { s("Back Up & Apply", "Respaldar y aplicar") }
    func lastSync(_ dateStr: String) -> String { s("Last Sync · \(dateStr)", "Última sincronización · \(dateStr)") }
    func changesCount(_ n: Int) -> String { s("\(n) change(s)", "\(n) cambio(s)") }
    var viewHistory: String { s("View History", "Ver historial") }

    // MARK: - Status Banners
    var needTwoBrowsers: String {
        s("At least two browsers must be Ready before syncing. Check the cards above for what's needed.",
          "Se necesitan al menos dos navegadores en estado Listo para sincronizar. Revisa las tarjetas de arriba.")
    }
    var alreadyInSync: String {
        s("All ready browsers are already in sync. Zero changes needed.",
          "Todos los navegadores listos ya están sincronizados. Cero cambios necesarios.")
    }
    var bridgeRegistered: String {
        s("Local Native Messaging bridge registered for Chrome and Brave.",
          "Puente local de Native Messaging registrado para Chrome y Brave.")
    }
    var extensionFolderNotFound: String {
        s("Extension folder not found in app bundle.",
          "No se encontró la carpeta Extension dentro de la app.")
    }
    var resetDone: String {
        s("Sync state reset. Your backups were kept. The next sync will run as a safe first-sync union.",
          "Estado de sincronización reiniciado. Tus respaldos se conservaron. La próxima sincronización hará una unión segura.")
    }

    // MARK: - Onboarding
    var back: String { s("Back", "Atrás") }
    var continueBtn: String { s("Continue", "Continuar") }
    var getStarted: String { s("Get Started", "Empezar") }
    var welcomeTitle: String { s("Welcome to Tidemarks", "Bienvenido a Tidemarks") }
    var welcomeSubtitle: String {
        s("Keep your native bookmarks in sync across Safari, Chrome, and Brave — entirely on your Mac.",
          "Mantén tus marcadores nativos sincronizados entre Safari, Chrome y Brave, completamente en tu Mac.")
    }
    var welcomePoint1: String {
        s("Local-first & private: zero cloud accounts, zero telemetry.",
          "Local y privado: sin cuentas en la nube ni telemetría.")
    }
    var welcomePoint2: String {
        s("Safe first sync: merges libraries without deleting anything.",
          "Primera sincronización segura: une bibliotecas sin borrar nada.")
    }
    var welcomePoint3: String {
        s("Automatic backups before every write and deterministic conflict handling.",
          "Respaldos automáticos antes de escribir y manejo determinista de conflictos.")
    }
    var safariStepTitle: String { s("Step 1 · Allow Safari Bookmarks", "Paso 1 · Conectar Safari") }
    var safariStepDesc: String {
        s("Click the button below to open macOS Settings and turn on Tidemarks. As soon as you enable it, this screen detects it automatically.",
          "Pulsa el botón de abajo para abrir Ajustes de macOS y activar el interruptor de Tidemarks. Apenas lo actives, esta pantalla lo detecta sola.")
    }
    var safariStepNote: String {
        s("Tidemarks automatically backs up your bookmarks and syncs changes straight to iCloud for your iPhone and iPad.",
          "Tidemarks crea respaldos automáticos y envía tus marcadores directo a iCloud para que aparezcan en tu iPhone y iPad.")
    }
    var openFDA: String { s("Open macOS Settings", "Abrir Ajustes de macOS") }
    var recheck: String { s("Re-check", "Comprobar") }
    func safariStatus(_ label: String) -> String { s("Safari: \(label)", "Safari: \(label)") }

    var chromiumStepTitle: String { s("Step 2 · Connect Chrome, Brave, or Edge", "Paso 2 · Conectar Chrome, Brave o Edge") }
    var chromiumStepDesc: String {
        s("Install the official Tidemarks Bridge extension in one click. Everything else is already configured automatically on your Mac.",
          "Instala la extensión oficial Tidemarks Bridge en un solo clic. Todo lo demás ya quedó configurado automáticamente en tu Mac.")
    }
    var installFromChromeStoreBtn: String {
        s("Install from Chrome Web Store", "Instalar desde Chrome Web Store")
    }
    var stepRegisterBridge: String { s("1. Register the local Native Messaging bridge:", "1. Registra el puente local de Native Messaging:") }
    var registeredCheck: String { s("Registered ✓", "Registrado ✓") }
    var registerBridge: String { s("Register Bridge", "Registrar puente") }
    var stepRevealExt: String { s("2. Reveal the Extension folder:", "2. Muestra la carpeta de la extensión:") }
    var revealExtFolder: String { s("Reveal Extension Folder", "Mostrar carpeta Extension") }
    var stepLoadUnpacked: String {
        s("3. Open chrome://extensions (or brave://extensions), enable Developer mode, click \"Load unpacked\", and select the Extension folder.",
          "3. Abre chrome://extensions (o brave://extensions), activa el Modo de desarrollador, pulsa \"Cargar extensión sin empaquetar\" y selecciona la carpeta Extension.")
    }

    // MARK: - Secondary Views
    var syncHistory: String { s("Sync History", "Historial de sincronización") }
    var noSyncsYet: String { s("No Syncs Yet", "Aún no hay sincronizaciones") }
    var noSyncsDesc: String {
        s("Run your first sync from Overview to see history here.",
          "Ejecuta tu primera sincronización desde Resumen para ver el historial aquí.")
    }
    func conflictsBadge(_ n: Int) -> String { s("\(n) conflict(s)", "\(n) conflicto(s)") }

    var localBackups: String { s("Local Backups", "Respaldos locales") }
    var revealBackupFolder: String { s("Reveal Backup Folder", "Abrir carpeta de respaldos") }
    var noBackupsYet: String { s("No Backups Yet", "Aún no hay respaldos") }
    var noBackupsDesc: String {
        s("Tidemarks automatically backs up each browser before writing changes.",
          "Tidemarks respalda automáticamente cada navegador antes de aplicar cambios.")
    }
    var restore: String { s("Restore", "Restaurar") }
    func restoreTitle(_ browser: String) -> String {
        s("Restore \(browser) Backup?", "¿Restaurar respaldo de \(browser)?")
    }
    func restoreMessage(_ browser: String, _ dateStr: String) -> String {
        s("This will restore \(browser) bookmarks to the state saved on \(dateStr).",
          "Esto restaurará los marcadores de \(browser) al estado guardado el \(dateStr).")
    }

    var conflictsTitle: String { s("Conflicts", "Conflictos") }
    var noConflicts: String { s("No Conflicts", "Sin conflictos") }
    var noConflictsDesc: String {
        s("When two browsers edit the same bookmark differently, Tidemarks preserves the previous version and records it here.",
          "Cuando dos navegadores editan distinto el mismo marcador, Tidemarks conserva la versión anterior y lo registra aquí.")
    }
    var unresolved: String { s("Unresolved", "Sin resolver") }
    var resolved: String { s("Resolved", "Resuelto") }
    func resolutionText(_ res: String) -> String { s("Resolution: \(res)", "Resolución: \(res)") }
    var markReviewed: String { s("Mark Reviewed (Keep Preserved Version)", "Marcar revisado (mantener versión anterior)") }

    // MARK: - Settings
    var generalSection: String { s("General", "General") }
    var languageLabel: String { s("Language", "Idioma") }
    var bridgeSection: String { s("Browser Extension Bridge", "Puente de extensión del navegador") }
    var nativeHostLabel: String { s("Native Messaging Host", "Host de Native Messaging") }
    var installed: String { s("Installed", "Instalado") }
    var notInstalled: String { s("Not Installed", "No instalado") }
    var registerRepair: String { s("Register / Repair", "Registrar / Reparar") }
    var extensionFolderLabel: String { s("Extension Folder", "Carpeta de extensión") }
    var revealInFinder: String { s("Reveal in Finder", "Mostrar en Finder") }
    var extensionIDLabel: String { s("Extension ID", "ID de extensión") }
    var safariPermsSection: String { s("Safari Permissions", "Permisos de Safari") }
    var fullDiskAccess: String { s("Full Disk Access", "Acceso total al disco") }
    var storageSection: String { s("Storage & Maintenance", "Almacenamiento y mantenimiento") }
    var localStateLabel: String { s("Local State", "Estado local") }
    var localStatePath: String {
        s("Stored locally in Application Support/Tidemarks",
          "Guardado localmente en Application Support/Tidemarks")
    }
    var openBackupsFolder: String { s("Open Backups Folder", "Abrir carpeta de respaldos") }
    var onboardingLabel: String { s("Onboarding", "Guía inicial") }
    var openSetupGuide: String { s("Open Setup Guide", "Abrir guía de inicio") }
    var syncStateLabel: String { s("Sync State", "Estado de sincronización") }
    var resetSyncState: String { s("Reset Sync State", "Reiniciar estado de sincronización") }
    var resetAlertTitle: String { s("Reset Sync State?", "¿Reiniciar estado de sincronización?") }
    var resetBtn: String { s("Reset", "Reiniciar") }
    var resetAlertMsg: String {
        s("This clears Tidemarks' internal ID map and snapshot so the next sync runs as a safe first-sync union. Your bookmarks and backups are not touched.",
          "Esto limpia el mapa interno de IDs y el snapshot para que la próxima sincronización haga una unión segura. Tus marcadores y respaldos no se tocan.")
    }

    // MARK: - Support
    var supportSection: String { s("Support Development", "Apoyar el proyecto") }
    var supportTitle: String { s("Support Tidemarks", "Apoyar Tidemarks") }
    var supportDesc: String {
        s("Tidemarks is free and 100% local. If it saves you time, you can support its development.",
          "Tidemarks es gratis y 100 % local. Si te ahorra tiempo, puedes apoyar su desarrollo.")
    }
    var supportButton: String { s("Buy a Coffee / Donate", "Apoyar en Polar") }

    // MARK: - Auto-Sync
    var autoSyncSection: String { s("Automatic Sync", "Sincronización automática") }
    var autoSyncToggle: String { s("Enable Auto-Sync", "Activar sincronización automática") }
    var autoSyncIntervalLabel: String { s("Check Every", "Comprobar cada") }
    func autoSyncMinutes(_ m: Int) -> String { s("\(m) min", "\(m) min") }
    func autoSyncActiveBadge(_ m: Int) -> String {
        s("Auto-sync ON · every \(m) min", "Auto-sync activo · cada \(m) min")
    }
    var autoSyncOffBadge: String { s("Auto-sync OFF", "Auto-sync desactivado") }
    var autoSyncSafetyNote: String {
        s("Runs automatically only after your first manual sync and pauses if the mass-deletion safety brake triggers.",
          "Solo corre automáticamente tras tu primera sincronización manual y se pausa si se activa el freno anti-borrado masivo.")
    }
    var autoSyncMassDeletePaused: String {
        s("Auto-sync paused: mass-deletion safety brake triggered. Review and confirm below.",
          "Auto-sync pausado: se activó el freno anti-borrado masivo. Revisa y confirma abajo.")
    }

    // MARK: - Updates
    var updatesSection: String { s("Updates", "Actualizaciones") }
    var autoCheckUpdates: String { s("Check for updates automatically", "Buscar actualizaciones automáticamente") }
    var checkForUpdatesBtn: String { s("Check Now", "Buscar ahora") }
    var checkingUpdates: String { s("Checking...", "Buscando...") }
    func currentVersionLabel(_ v: String) -> String { s("Version \(v)", "Versión \(v)") }
    func upToDateMsg(_ v: String) -> String { s("You're up to date (v\(v)).", "Estás en la última versión (v\(v)).") }
    func updateAvailableBanner(_ v: String) -> String {
        s("Tidemarks v\(v) is available.", "Nueva versión Tidemarks v\(v) disponible.")
    }
    var downloadUpdate: String { s("Download Update", "Descargar actualización") }

    // MARK: - Menu Bar & Login Item
    var launchAtLogin: String { s("Launch Tidemarks at login", "Abrir Tidemarks al iniciar el Mac") }
    var keepInMenuBar: String { s("Keep running in background when closed", "Seguir en segundo plano al cerrar la ventana") }
    var showMenuBarIcon: String { s("Show icon in Menu Bar", "Mostrar icono en la barra de menús") }
    var quitSafariAndSync: String { s("Quit Safari & Sync", "Cerrar Safari y sincronizar") }
    var openWindow: String { s("Open Tidemarks", "Abrir Tidemarks") }
    var quitApp: String { s("Quit Tidemarks", "Salir de Tidemarks") }
    var onboardingAutoEnableTitle: String {
        s("Full Experience (recommended — enabled on finish):",
          "Experiencia completa (recomendado — se activa al empezar):")
    }
    var onboardingOptAutoSync: String {
        s("Automatic sync (every 5 min & on bookmark changes)",
          "Sincronización automática (cada 5 min y al cambiar marcadores)")
    }
    var onboardingOptMenuBar: String {
        s("Keep running quietly in the Menu Bar",
          "Seguir activo en segundo plano en la barra de menús")
    }
    var onboardingOptLogin: String {
        s("Start automatically when Mac turns on",
          "Iniciar automáticamente al encender el Mac")
    }

    // MARK: - v1.3: Duplicates, HTML Export, Conflict Resolution, First-Sync Strategy
    var duplicatesTitle: String { s("Duplicate Finder", "Limpiador de duplicados") }
    var scanDuplicatesBtn: String { s("Scan Now", "Buscar duplicados") }
    var noDuplicatesTitle: String { s("No Duplicates Found", "Sin duplicados") }
    var noDuplicatesDesc: String {
        s("Run a sync first, then scan to find bookmarks sharing the same URL across your folders.",
          "Ejecuta una sincronización primero y luego escanea para encontrar marcadores con la misma URL.")
    }
    var removeDuplicateBtn: String { s("Remove Copy", "Eliminar copia") }
    func duplicateRemovedMsg(_ title: String) -> String {
        s("Removed duplicate \"\(title)\" across synced browsers (backup saved).",
          "Se eliminó el duplicado \"\(title)\" en los navegadores sincronizados (respaldo guardado).")
    }

    var exportHTMLBtn: String { s("Export HTML", "Exportar HTML") }
    var exportHTMLSuccess: String {
        s("Bookmarks exported to standard HTML file.",
          "Marcadores exportados en formato HTML estándar.")
    }

    func keepBrowserVersion(_ browser: String) -> String {
        s("Use \(browser)", "Usar versión de \(browser)")
    }
    var keepBaseVersion: String { s("Keep Previous", "Conservar anterior") }

    var firstSyncStrategyLabel: String { s("First sync mode:", "Modo primera sincronización:") }
    var strategySafeUnion: String { s("Safe Union (merge all)", "Unión segura (mezclar todo)") }
    func strategyMaster(_ browser: String) -> String {
        s("Mirror \(browser) to others", "Usar \(browser) como maestro")
    }
    var mirrorNowLabel: String { s("Mirror from Master Browser", "Copiar desde navegador maestro") }
    var mirrorNowButton: String { s("Preview Mirror", "Previsualizar espejo") }

    // MARK: - v2.0: Quick Search, Tab Groups, Chromium Extensions, Selective Sync, Safari iCloud
    var quickSearchBtn: String { s("Quick Search (⌘K)", "Buscador rápido (⌘K)") }
    var quickSearchPlaceholder: String { s("Search bookmarks by title, URL, or folder...", "Buscar marcadores por título, URL o carpeta...") }
    var noSearchResults: String { s("No Matching Bookmarks", "Sin resultados") }
    var quickSearchEmptyDesc: String { s("Type to search across your synchronized bookmarks.", "Escribe para buscar en todos tus marcadores sincronizados.") }
    var closeBtn: String { s("Close", "Cerrar") }
    func openInBrowser(_ b: String) -> String { s("Open in \(b)", "Abrir en \(b)") }

    var tabsTitle: String { s("Tab Groups & Handoff", "Grupos de pestañas") }
    var openInLabel: String { s("Target", "Destino") }
    var noTabsTitle: String { s("No Open Tabs Detected", "Sin pestañas detectadas") }
    var noTabsDesc: String { s("Open tabs in Safari or a connected Chromium browser, then click Refresh. Update the Tidemarks Bridge extension if your browser does not appear.", "Abre pestañas en Safari o un navegador Chromium conectado y pulsa Actualizar. Si no aparecen, actualiza la extensión Tidemarks Bridge.") }
    var openTabsSection: String { s("Currently Open Tabs", "Pestañas abiertas ahora") }
    var savedTabGroupsSection: String { s("Saved Tab Groups", "Grupos de pestañas guardados") }
    var tabGroupNamePlaceholder: String { s("Group name (e.g. Research)", "Nombre del grupo (ej. Trabajo)") }
    var saveTabGroupBtn: String { s("Save Group", "Guardar grupo") }
    func sendAllTabsTo(_ b: String) -> String { s("Send All to \(b)", "Abrir todas en \(b)") }
    var deleteBtn: String { s("Delete", "Eliminar") }

    var extensionsTitle: String { s("Chromium Extensions", "Extensiones Chromium") }
    var extensionsSubtitle: String { s("Compare extensions across Chrome, Brave, Edge, Vivaldi, Arc, and Opera and install missing ones in 1 click.", "Compara tus extensiones entre navegadores Chromium e instala las que falten en 1 clic.") }
    var noExtensionsTitle: String { s("No Extensions Loaded", "Sin extensiones cargadas") }
    var noExtensionsDesc: String { s("Connect at least one Chromium browser with the updated Tidemarks Bridge extension and click Refresh.", "Conecta al menos un navegador Chromium con la extensión Tidemarks Bridge actualizada y pulsa Actualizar.") }
    var installedInLabel: String { s("Installed in", "Instalada en") }
    var syncedLabel: String { s("Synced", "Sincronizada") }
    func installInBrowser(_ b: String) -> String { s("Install in \(b)", "Instalar en \(b)") }

    var selectiveSyncSection: String { s("Selective Sync", "Sincronización selectiva") }
    var syncToolbarToggle: String { s("Sync Bookmarks Bar", "Sincronizar Barra de favoritos") }
    var syncOtherToggle: String { s("Sync Other Bookmarks / Menu", "Sincronizar Otros marcadores / Menú") }
    var excludedFoldersLabel: String { s("Excluded folder names (comma-separated)", "Carpetas excluidas (separadas por coma)") }
    var safariICloudKickToggle: String { s("Notify Safari iCloud sync agent after writes", "Notificar al agente de iCloud tras escribir en Safari") }
    var wakeClosedBrowsersToggle: String { s("Wake closed browsers when syncing", "Despertar navegadores cerrados al sincronizar") }
    var tipWakeClosedBrowsers: String {
        s("Off by default. When enabled, manual sync briefly opens previously synced closed browsers (Chrome, Brave, Firefox, etc.) hidden in the background, syncs them, and closes them again.",
          "Apagado por defecto. Al activarlo, la sincronización manual abre brevemente en segundo plano los navegadores cerrados que ya usas con Tidemarks, los sincroniza y los vuelve a cerrar.")
    }
    var modulesSection: String { s("Optional Features", "Funciones opcionales") }
    var enableQuickSearchToggle: String { s("Enable Global Quick Search (⌘K)", "Activar Buscador rápido global (⌘K)") }
    var enableTabsToggle: String { s("Enable Tab Groups & Handoff", "Activar Grupos de pestañas") }
    var enableExtensionsToggle: String { s("Enable Chromium Extensions Sync", "Activar Comparador de extensiones Chromium") }
}
