# Jidar — Architecture

Status: **Approved (Phase 1)** · Applies to Phase 2 (MVP-A) and later phases.

Jidar is a premium, offline-first personal security vault for desktop and mobile. This document is the project's architectural reference: the vault format, key hierarchy, cryptography, data model, and module boundaries that every Phase 2+ change must follow.

---

## 1. Product & principles

- **Offline-first.** Every core feature works with no network connection. Phase 2 ships **no networking at all**: no sync, no telemetry, no analytics, no update checks.
- **Nothing plaintext on disk.** Collection names, item titles, notes, tags, file names, and secret values are never written in the clear. File names on disk are random identifiers.
- **No hand-rolled cryptography.** Only audited RustCrypto-family crates and the OS RNG are used for primitives; Jidar composes them.
- **Secrets never leak.** Keys live only in Rust memory (in `zeroize`-managed buffers), never cross into Dart, are never logged, and are wiped on lock.
- **One core, many shells.** A single Rust core owns crypto, storage, and file encryption. Flutter is a thin, premium UI over it.

Targets: **Windows 10/11 first, then Android**; macOS and iOS are designed for from day one and enabled later.

---

## 2. System shape

| Layer | Technology | Responsibility |
| --- | --- | --- |
| UI | Flutter (Windows desktop, Android) | Layout, navigation, previews, theming (light/dark) |
| Bridge | `flutter_rust_bridge` v2 | Typed FFI calls; Dart holds an opaque session handle, never key material |
| Core | Rust crate `jidar_core` | Key derivation, wrapping, AEAD, chunked file encryption, vault storage, search, backup |
| Index | SQLCipher via `rusqlite` (`bundled-sqlcipher`) | Encrypted SQLite database (`vault.db`) with FTS5 search |
| Blobs | Filesystem (`blobs/`) | Encrypted 1 MiB chunks and encrypted thumbnails under random ids |

Dart receives plaintext **only for display** (e.g. a decrypted note body or a rendered preview buffer). It never derives, holds, or returns keys. Locking destroys the Rust-side keys and invalidates the session handle.

---

## 3. Cryptographic design

### 3.1 Primitives

| Purpose | Primitive | Crate |
| --- | --- | --- |
| Passphrase KDF | Argon2id | `argon2` |
| Authenticated encryption | XChaCha20-Poly1305 (192-bit nonce) | `chacha20poly1305` |
| Subkey derivation | HKDF-SHA256 | `hkdf` |
| Integrity / verification hash | Keyed BLAKE3 | `blake3` |
| Recovery phrase | BIP39, 24 words (256-bit entropy) | `bip39` |
| Randomness | OS CSPRNG only | `rand` (OsRng) |
| Secret hygiene | Zeroize on drop, secret wrappers | `zeroize`, `secrecy` |

No custom ciphers, no custom KDFs, no nonce reuse: every AEAD encryption uses a fresh random 192-bit nonce.

### 3.2 Key hierarchy

```
                 passphrase ──► Argon2id(header params, salt) ──► KEK ─┐
                                                                       ├─► XChaCha20-Poly1305 wrap ─► wrapped_master_key
   recovery phrase (24 BIP39 words) ──► Argon2id(own salt) ──► KEK_r ──┘
                                                                       
   Master Key (random 256-bit, generated once, never derived) 
        │
        ├─ HKDF-SHA256("jidar/db-key/v1") ──► SQLCipher database key
        ├─ HKDF-SHA256("jidar/wrap-key/v1") ──► wraps collection keys
        └─ HKDF-SHA256("jidar/meta-key/v1") ──► AEAD-encrypts metadata columns (names, titles, notes, tags)
```

- The **Master Key** is random 256-bit, generated on vault creation, and **never derived from the passphrase**. Changing the passphrase re-wraps the Master Key only; no data is re-encrypted.
- **Passphrase → KEK.** Argon2id parameters (memory, iterations, parallelism, version, salt) are stored in the vault header and are versioned. On vault creation the parameters are **auto-calibrated** to take roughly **0.5–1 s** on the device, then persisted in the header.
- **Wrap.** `wrapped_master_key = XChaCha20-Poly1305(KEK, nonce, master_key)` with AAD binding the vault id and wrapper version.
- **Recovery.** 24-word BIP39 phrase (256-bit entropy) is shown once at onboarding and verified by re-entry. The recovery path has its own Argon2id salt and wraps the Master Key separately, so a forgotten passphrase can be replaced without touching data.
- **Lock.** Dropping the session zeroizes the Master Key, derived subkeys, and any in-memory plaintext buffers.

### 3.3 Collections and item keys

- One physical vault holds **many collections** (Vault Collections: e.g. Learning, Work, Personal, Development, Finance). Each has a display **name**, **icon**, **colour**, and **sort order** — stored as AEAD blobs in the DB so collection names are not readable.
- Each collection has a random **256-bit collection key**, wrapped by the Master Key.
- **Files** each get a random 256-bit file key, wrapped by the **collection key**.
- Every item — file, note, document, secret, link — belongs to **exactly one collection**. Folders, tags, favourites, smart folders, and activity are collection-scoped.

### 3.4 File encryption

- Content is encrypted in **1 MiB chunks** with XChaCha20-Poly1305 under the file key, in the vault's `blobs/` directory under random ids.
- Each chunk uses a fresh random nonce and **AAD binding: file id, chunk index, chunk count, format version, and a final-chunk flag**. Truncation, reordering, duplication, or cross-file splicing therefore fails closed.
- The **chunk index** enables random access and streaming: a preview can decrypt one chunk without reading the entire file.
- **Keyed BLAKE3** covers integrity verification of decrypted content.
- **Thumbnails** are encrypted and stored in the blob store, never as plain images.

---

## 4. Vault on disk

```
<vault dir>/
  header          # versioned JSON/CBOR: vault id, KDF params, salts, wrapped master key, recovery wrapper, KDF version
  vault.db        # SQLCipher database, key derived from Master Key (HKDF)
  blobs/          # encrypted 1 MiB chunks + encrypted thumbnails, random file names
  backups/        # optional encrypted backups produced by the user
```

Rules: every non-key column that carries user meaning is stored as an AEAD blob; file names on disk are random ids; plaintext temporary files are never written; exported files are the only plaintext output and only on explicit user action.

---

## 5. Data model

Schema from day one (all tables carry `collection_id` where they hold user items or organisation):

| Table | Purpose |
| --- | --- |
| `collections` | Vault collections: encrypted name, icon, colour, sort order, wrapped collection key |
| `folders` | Collection-scoped folder tree |
| `files` | Encrypted file metadata: size, chunk count, MIME, thumbnail ref, folder, created/updated |
| `file_keys` | Wrapped per-file keys |
| `notes` | Encrypted rich/plain notes |
| `documents` | Structured documents (e.g. identity, medical, financial records) |
| `secrets` | Passwords and secret entries (title, username, password, URL, TOTP seed as AEAD blobs) |
| `links` | Saved web links and YouTube videos, playlists, channels with metadata, notes, tags |
| `tags`, `item_tags` | Collection-scoped tagging across item types |
| `favourites` | Favourited items |
| `smart_folders` | Saved queries/filters |
| `activity` | Collection-scoped audit trail of local actions |
| `sync_outbox` | Reserved change log for the future end-to-end encrypted sync phase (unused in Phase 2) |

Plus **FTS5** virtual tables (inside SQLCipher) over searchable decrypted-at-index-time metadata so search stays wholly inside the encrypted database.

---

## 6. Phase 2 scope (MVP-A) — Windows first, then Android

1. Onboarding: create vault, set passphrase, show and verify the 24-word recovery phrase.
2. Unlock / lock, and auto-lock after configurable idle time.
3. Vault switcher sidebar: collections with create / rename / icon / colour.
4. Files: folders, import / export, drag-and-drop, chunked encryption, thumbnails.
5. Previews for images, PDF, and text.
6. Encrypted notes.
7. Recently deleted (soft delete + restore + purge).
8. Local encrypted backup, restore, and verify.
9. Basic search across the collection.
10. Settings, light/dark themes.

Out of Phase 2: sync, network, telemetry. Biometrics, clipboard protection, and OS integrations are Phase 4; Link Vault is Phase 3.

---

## 7. Repository layout

```
specs/              Architectural reference (this document)
core/               Rust workspace; crate jidar_core
  crates/jidar_core
app/                Flutter app (Windows desktop + Android)
.github/workflows   CI (cargo test on windows-latest)
```

---

## 8. Flutter shell (Phase 2)

- **Bridge:** `core/crates/jidar_core/src/api.rs` is the flutter_rust_bridge v2 input module (`flutter_rust_bridge.yaml` → `app/lib/src/rust/`). It exposes DTOs (`BridgeCollection`, `BridgeFile`, `BridgeNote`, `BridgeFolder`, `BridgeSearchHit`, `BridgeStorageUsage`, `BridgeFavourite`) and an opaque integer session handle. Keys never cross the bridge; plaintext crosses only for display.
- **Dart layers:** `app/lib/backend.dart` defines the `VaultBackend` interface; `rust_backend.dart` implements it over the generated bindings; `fake_backend.dart` is an in-memory implementation used by widget tests; `state/vault_controller.dart` holds UI state, the auto-lock timer, appearance and section/view-mode selection.
- **Screens:** onboarding (passphrase → 24-word phrase → word verification), unlock (passphrase or recovery phrase), vault shell (sidebar collection switcher, Files / Notes / Favourites / Recently deleted / Search / Settings), file import (picker + drag-and-drop), preview through the decrypting reader, notes editor with debounced autosave, settings (lock, change passphrase, appearance, auto-lock).
- **No network:** Phase 2 has no Link Vault and no sync; nothing in the shell opens a socket.

## 9. Security posture

Jidar's cryptography will be independently reviewed before any "audited" claim is made. Until then, documentation states what the implementation does, not more. Threats explicitly in scope: offline disk theft, lost device without credentials, backup compromise, and credential stuffing against a stolen vault. Out of scope for Phase 2: a compromised OS with an active attacker at unlock time, and sync server compromise (no sync exists yet).
