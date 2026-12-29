# 🛡️ Jidar

> **An app which stores all important, necessary information in one place — no need to beat around the bush.**

Jidar is a premium, cross-platform, offline-first **personal security vault**. It keeps your most sensitive files, documents, passwords, secrets, notes, and saved links locked behind strong, modern cryptography — inside a real native app on every device you use.

---

## ✨ What is Jidar?

Jidar (from *jidār*, the Arabic word for "wall") is a **native personal safe** for everything you would rather not hand to a cloud drive or a sticky note. Built as real desktop and mobile applications — not a website — it gives you one calm, private place to keep:

- 📁 **Encrypted files** — contracts, IDs, scans, photos, and anything else you need to protect.
- 📄 **Documents** — the important paperwork of your life, stored safely and findable.
- 🔑 **Passwords & secrets** — logins, API keys, recovery codes, and private credentials.
- 📝 **Secure notes** — sensitive records and thoughts you want kept strictly to yourself.
- 🔗 **Saved links** — YouTube videos, playlists, channels, and web pages worth keeping.

Everything is encrypted on your device, with your key, before it ever touches a disk.

---

## 🎯 The Problem

Your digital life is scattered across cloud drives, browser bookmarks, notes apps, and password managers — each one a different company's servers holding pieces of the most private things you own.

- 🕵️ **Cloud storage is someone else's computer.** Convenient, yes — but your private documents are sitting on servers you do not control.
- 🗃️ **Sensitive files end up in the wrong place.** Downloads folders, email attachments, and chat histories were never built to hold your identity documents.
- 🧩 **Bookmarks and "watch later" lists leak metadata.** What you save and when you save it tells a story, even when the content is public.
- 📴 **Online-first tools stop working offline.** The moment you lose connectivity, your own data becomes unreachable.
- 🗂️ **One pile for everything.** Work, money, learning, and personal life all mixed together — hard to organize, harder to lock down separately.

**Jidar is the answer:** a single, beautiful safe that is yours to hold.

---

## 🔐 Security

Jidar is built security-first, because a vault is only as good as the cryptography underneath it.

- 🔑 **Argon2id** — your master passphrase is stretched into a strong key with a memory-hard, GPU-resistant KDF.
- 🛡️ **XChaCha20-Poly1305** — modern authenticated encryption for every stored secret and file chunk. Tampering is detected, not tolerated.
- 🗄️ **SQLCipher encrypted database** — vault metadata, notes, entries, and indexes live in a fully encrypted SQLite database.
- 🧱 **Chunked file encryption** — large files are encrypted in chunks, so they stream safely, stay authenticated end to end, and never need to be decrypted in full to be accessed.
- 🗝️ **Master key wrapping** — a random data-encryption key protects your vault; that key is itself wrapped by the key derived from your passphrase, so changing your passphrase never requires re-encrypting the whole vault.
- 📜 **24-word recovery phrase** — a human-friendly recovery phrase can restore access to your vault if you lose your passphrase. It is shown once, and it is yours to guard carefully.
- 👤 **Biometrics unlock key material** — on devices that support it, Face ID, Touch ID, or fingerprint unlock releases the protected key material from secure OS storage. Your raw key never leaves the device.

### Hardening and honest limits

- 🔒 **Rollback-resistant credentials** — the vault header (passphrase, recovery and biometric wraps) carries an epoch and keyed digest anchored inside the encrypted database, so restoring an old copy of the header file does not re-enable an old passphrase, an old recovery phrase or a disabled biometric key. Recovery phrases can be replaced from Settings, which invalidates the previous one at once.
- 🧾 **Missing or mismatched database fails closed** — deleting `vault.db` or swapping it for another vault's database surfaces an integrity error instead of opening an empty vault.
- 🚦 **Unlock throttling** — repeated wrong passphrases are slowed down per vault (5 free attempts, then 5/10/20/30 second cool-downs) on top of Argon2id. Argon2id parameters are calibrated to about 0.75 s on each device and clamped to at least 19 MiB / 2 iterations.
- 🌐 **Link metadata fetching is public-internet only** — only http(s) URLs that resolve to public addresses are fetched; loopback, LAN, link-local, multicast and unspecified targets (and private or local hostnames) are refused at save time and after every redirect, with a 20 s wall-clock budget. Links are saved and kept fully offline when fetching is off.
- 💾 **Atomic writes** — header, chunk, export, backup and restore writes are staged and renamed into place, so an interrupted operation never truncates existing vault data. Backups use a streamed format (v2) that does not multiply memory use; backups written by pre-release 0.0 builds (format 1) are not read and should be re-created.
- 🖥️ **Windows Hello is a user-presence gate** — the unlock secret is stored per vault in a DPAPI-protected file for the current Windows user, a per-vault Hello credential signs a fresh CSPRNG challenge before the file is opened, and the prompt happens before the DPAPI unprotect. It is not TPM-bound and the Hello signature is not checked against a stored public key (the WinRT `KeyCredential` API does not expose one): code running as the same Windows user can read the DPAPI file without a Hello prompt. Android uses a hardware-backed Keystore key (StrongBox where available) that requires biometric authentication for every use.
- 🔑 **Platform unlock secrets cross the app bridge as bytes** — the 32-byte secret returned by the Rust core to the platform bridge travels as zeroizable byte buffers rather than immutable strings, and both sides zeroize their copies. It is still present in app memory while enrolling or unlocking; the passphrase and recovery phrase always remain valid.
- 🚫 **Not a defence against a compromised OS** — malware already running as you while the vault is unlocked can read what the app can. Jidar protects data at rest, on disk and in backups.
- ♻️ **Whole-snapshot rollback is not detectable locally** — restoring *both* the header and `vault.db` from an older copy of the same vault is the old vault state: without external state (sync or a trusted counter) nothing on the device can tell it is older. Single-file rollbacks (an old header over a newer database, or an old database under a newer header) are detected and fail closed. Detecting whole-snapshot rollback is work for the sync phase.

> **Honest note:** Jidar's cryptographic design will be **independently reviewed before any "audited" claim is made**. Until then, we say what we do — not more.

---

## 📴 Offline-first

Jidar works **completely offline**. Your vault, your files, your passwords, your notes, and your saved links are all available with **no internet connection at all** — on a plane, in a basement, or in a place that was never online to begin with.

- 📦 All core features are local-first by design.
- ☁️ **Optional** sync, when you choose to enable it, is **end-to-end encrypted** — the sync server only ever sees ciphertext.
- 🔌 No account is required to use Jidar.

---

## 🗂️ Vault Collections

Organize your life into **collections** — separate vaults, each with its own identity:

- 🏷️ Custom **name**, **icon**, and **colour** for every collection.
- 🗂️ Create as many as you need — for example:
  - 🎓 **Learning**
  - 💼 **Work**
  - 🏠 **Personal**
  - 💻 **Development**
  - 💰 **Finance**
- 🔒 Each collection keeps its own contents cleanly separated, so work stays work and everything else stays private.

---

## 🔗 Link Vault

A dedicated place for the links you want to keep:

- 🎬 Save **YouTube videos**, **playlists**, and **channels**.
- 🌐 Save **web links** of any kind.
- 📝 Attach **metadata**, personal **notes**, and **tags**.
- 📴 Works **offline** — metadata is fetched while online, and your library stays usable with no connection at all.

---

## 🖥️ Platforms

Jidar is designed as native applications across desktop and mobile:

| Platform | Status |
| --- | --- |
| 🪟 **Windows 10 / 11** | 📋 Planned |
| 🍎 **macOS** | 📋 Planned |
| 🤖 **Android** | 📋 Planned |
| 📱 **iOS** | 📋 Planned |

---

## 🧱 Technology Stack

- 🎨 **Flutter** — a polished, native-feeling UI across desktop and mobile.
- 🦀 **Rust core** — one shared, memory-safe engine for cryptography, vault storage, and file encryption, used by every platform.

The result: a consistent, trustworthy core with a beautiful interface on top.

---

## 🚧 Project Status

Jidar is in active development.

- ✅ **Phases 1–4:** architecture, encrypted Rust core, Flutter shell and desktop/mobile wiring.
- ✅ **Phase 5 hardening:** all MOED-7 security findings fixed.
- 📦 **0.1.2 release:** Windows installer (`Jidar-Setup-0.1.2.exe`) and signed Android builds
  (`Jidar-0.1.2-release.apk`, `Jidar-0.1.2-release.aab`). macOS and iOS are on hold.

Build steps and toolchain: [docs/BUILD.md](docs/BUILD.md) · what the automated suites cover vs. what
still needs a manual pass: [docs/qa.md](docs/qa.md) · changes: [CHANGELOG.md](CHANGELOG.md).

---

## 👤 Author

**Made by Abdullah Ejaz**
