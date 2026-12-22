# Privacy Policy — Tidemarks & Tidemarks Bridge

**Last updated:** 2026

## Summary

Tidemarks and the **Tidemarks Bridge** browser extension are **100% local-first**. We do not collect, transmit, store, sell, or share any personal data, browsing history, or bookmarks.

## What Data the Extension Accesses

The **Tidemarks Bridge** extension requests only the minimum permissions required to function:

- **`bookmarks`:** Reads and applies bookmark changes (create, update, move, remove) strictly when you initiate a synchronization in the local Tidemarks macOS app.
- **`nativeMessaging`:** Communicates exclusively with the local `tidemarks-bridge` companion process on your Mac via a user-only local Unix socket (`chmod 0600`).
- **`alarms`:** Periodically checks the local connection to the Tidemarks macOS app.

## No External Servers & No Tracking

- **Zero remote servers for bookmarks:** Your bookmarks never leave your computer.
- **Optional update check:** If enabled in Settings, the macOS app performs a read-only GET request to GitHub's public Releases API to check whether a newer version is available. No personal data or identifiers are sent.
- **Zero analytics or telemetry:** Neither the macOS app nor the browser extension uses analytics SDKs, crash reporters, cookies, or tracking pixels.
- **Local storage only:** Synchronization state and local backups are stored strictly inside `~/Library/Application Support/Tidemarks/` on your Mac.

## Contact

For privacy questions or support, please open an issue at https://github.com/matiashenaol/tidemarks/issues.
