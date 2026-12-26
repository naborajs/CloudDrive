#!/usr/bin/env python3
"""
NS Cloud Drive - Companion API & Safe X25519 QR Pairing Server (v1).

Security properties:
- Off by default; explicit opt-in with user-allowlisted PC folders only.
- Zero raw tokens, cookies, passwords, or PINs ever placed in QR codes or logs.
- Short-lived X25519 pairing (2-minute TTL, single-use replay rejection, max 5 PIN retries).
- Low-order X25519 point rejection (all-zero shared secret guard) + AAD purpose separation.
- Explicit Desktop Allow / Deny confirmation before issuing any device token.
- Loopback admin endpoints protected by per-run CSPRNG X-NSCD-Admin-Token + Host/Origin checks.
- Stores ONLY SHA-256 hashes of device bearer tokens on disk (chmod 600).
- Instant revocation via DELETE /api/v1/devices/<deviceId> or live reload of paired-devices.json.
- Strict realpath + commonpath containment; hard-blocks OS system, .ssh, and credential dirs.
- Supports HTTP Range (206 Partial Content) downloads with nosniff and SHA-256 verified uploads.
"""

from __future__ import annotations

import base64
import datetime as dt
import errno
import hashlib
import hmac
import ipaddress
import json
import mimetypes
import os
import re
import secrets
import shutil
import socket
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable, Dict, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse, urlsplit

try:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF

    HAS_CRYPTOGRAPHY = True
except ImportError:
    HAS_CRYPTOGRAPHY = False


PAIRING_TTL_SECONDS = 120
PAIRING_CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ"  # Unambiguous 24-letter uppercase alphabet (8 chars = ~110B states)
SYNC_KEY_TTL_SECONDS = 300
DISCOVERY_PORT = 58409
DISCOVERY_MAGIC = b"NSCD_DISCOVER_V1"
MAX_PIN_ATTEMPTS = 5
MAX_CODE_ATTEMPTS = 5
MAX_JSON_BYTES = 1024 * 1024
MAX_CHUNK_BYTES = 16 * 1024 * 1024
MAX_ACTIVE_UPLOADS = 32
MAX_UPLOAD_BYTES = 250 * 1024 * 1024 * 1024  # 250 GiB
UPLOAD_TTL_SECONDS = 86400  # 24h (refreshed on every chunk write)
AUTH_RATE_WINDOW_SEC = 60.0
AUTH_RATE_MAX_FAILURES = 20
AUTH_LOCKOUT_SEC = 60.0
CANARY_LOCKOUT_SEC = 900.0  # 15 minutes
LAST_SEEN_SAVE_INTERVAL_SEC = 60.0

# Synthetic zero-privilege canary / honeypot tokens (NEVER issued to legitimate devices).
# Any request presenting one of these triggers a sanitized security alert and temporary IP lockout.
CANARY_TOKEN_HASHES = frozenset(
    hashlib.sha256(tok.encode("utf-8")).hexdigest().lower()
    for tok in (
        "nscd_canary_7f9a2c1e8b4d0f3a6c5e9b2d1a8f4e7c",
        "nscd_dev_decoy_legacy_00000000000000000000",
        "NSCD_HONEY_API_9x4K7mQ2vL8pR5wZ",
    )
)
HONEYPOT_PATHS = frozenset(
    (
        "/api/v1/debug/keys",
        "/api/v1/admin/export-secrets",
        "/api/v1/keys/dump",
        "/api/v1/internal/tokens",
    )
)

BLOCKED_ROOT_PREFIXES_POSIX = ("/etc", "/proc", "/sys", "/dev", "/boot", "/root")


def _windows_blocked_prefixes() -> Tuple[str, ...]:
    candidates = [
        r"c:\windows",
        r"c:\program files",
        r"c:\program files (x86)",
        r"c:\programdata",
    ]
    for env_key in ("SystemRoot", "WINDIR", "ProgramFiles", "ProgramFiles(x86)", "ProgramData"):
        val = os.environ.get(env_key, "").strip()
        if val:
            candidates.append(val.lower().rstrip("\\"))
    return tuple(dict.fromkeys(candidates))


def _b64u_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _b64u_decode(text: str) -> bytes:
    pad = "=" * ((4 - len(text) % 4) % 4)
    return base64.urlsafe_b64decode((text + pad).encode("ascii"))


def _now_iso() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat().replace("+00:00", "Z")


def _sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest().lower()


def _chmod_private(path: str, mode: int) -> None:
    try:
        os.chmod(path, mode)
    except OSError:
        pass


def _check_single_forbidden_path(raw_path: str) -> bool:
    norm_posix = raw_path.replace("\\", "/").lower().rstrip("/")
    norm_win = raw_path.replace("/", "\\").lower().rstrip("\\")

    if norm_posix in ("", "/"):
        return True
    if re.match(r"^[a-z]:$", norm_win):
        return True

    for pfx in BLOCKED_ROOT_PREFIXES_POSIX:
        if norm_posix == pfx or norm_posix.startswith(pfx + "/"):
            return True
    for pfx in _windows_blocked_prefixes():
        if norm_win == pfx or norm_win.startswith(pfx + "\\"):
            return True
    if re.match(r"^[a-z]:\\(windows|program files|program files \(x86\)|programdata)(\\|$)", norm_win):
        return True

    parts = [p for p in norm_posix.split("/") if p]
    if ".ssh" in parts:
        return True
    has_app = ("nsclouddrive" in parts) or ("ns-clouddrive" in parts)
    if has_app and any(seg in parts for seg in ("credentials", "config", "state")):
        return True
    return False


def is_forbidden_folder(folder_path: str) -> bool:
    """Return True if folder_path (raw or resolved realpath) points at an OS, .ssh, or NSCD private dir."""
    if not folder_path or not isinstance(folder_path, str):
        return True
    if _check_single_forbidden_path(folder_path):
        return True
    try:
        real = os.path.realpath(folder_path)
    except (OSError, ValueError):
        return True
    return _check_single_forbidden_path(real)


def is_safe_relative_path(rel: str, allow_empty: bool = True) -> bool:
    if not isinstance(rel, str) or len(rel) > 4096:
        return False
    if rel == "":
        return allow_empty
    if rel.startswith(("/", "\\")) or "\x00" in rel:
        return False
    if re.match(r"^[A-Za-z]:", rel):
        return False
    if any(ord(ch) < 32 or ord(ch) == 127 for ch in rel):
        return False
    parts = rel.replace("\\", "/").split("/")
    for p in parts:
        if p in (".", ".."):
            return False
    return True


def resolve_contained_path(base_root: str, rel_path: str, full_access: bool = False) -> Optional[str]:
    """Safely resolve rel_path inside base_root, blocking traversal, symlink escapes, and sensitive credential paths."""
    if not is_safe_relative_path(rel_path, allow_empty=True):
        return None
    if not full_access and is_forbidden_folder(base_root):
        return None
    try:
        real_base = os.path.realpath(base_root)
        target = os.path.join(real_base, rel_path.replace("/", os.sep)) if rel_path else real_base
        real_target = os.path.realpath(target)
        if os.path.commonpath([real_base, real_target]) != real_base:
            return None
        if _is_sensitive_subpath(target) or _is_sensitive_subpath(real_target):
            return None
        if not full_access and is_forbidden_folder(real_target):
            return None
        return real_target
    except (OSError, ValueError):
        return None


def derive_session_key(server_priv: "X25519PrivateKey", client_pub_b64u: str, pairing_id: str) -> bytes:
    client_raw = _b64u_decode(client_pub_b64u)
    if len(client_raw) != 32:
        raise ValueError("Invalid X25519 public key length")
    peer_pub = X25519PublicKey.from_public_bytes(client_raw)
    shared_secret = server_priv.exchange(peer_pub)
    # Reject low-order points (RFC 7748 all-zero check).
    if shared_secret == b"\x00" * 32:
        raise ValueError("Invalid X25519 shared secret")
    hkdf = HKDF(
        algorithm=hashes.SHA256(),
        length=32,
        salt=pairing_id.encode("utf-8"),
        info=b"nsclouddrive-companion-v1",
    )
    return hkdf.derive(shared_secret)


def _envelope_aad(purpose: str) -> bytes:
    return f"nsclouddrive-v1:{purpose}".encode("ascii")


def encrypt_envelope(session_key: bytes, plaintext_obj: Dict[str, Any], purpose: str = "grant") -> Dict[str, str]:
    nonce = os.urandom(12)
    aes = AESGCM(session_key)
    raw = json.dumps(plaintext_obj, separators=(",", ":")).encode("utf-8")
    ct = aes.encrypt(nonce, raw, _envelope_aad(purpose))
    return {"nonce": _b64u_encode(nonce), "ciphertext": _b64u_encode(ct), "purpose": purpose}


def decrypt_envelope(session_key: bytes, envelope: Dict[str, str], expected_purpose: str = "grant") -> Dict[str, Any]:
    if envelope.get("purpose", expected_purpose) != expected_purpose:
        raise ValueError("Envelope purpose mismatch")
    nonce = _b64u_decode(envelope["nonce"])
    ct = _b64u_decode(envelope["ciphertext"])
    aes = AESGCM(session_key)
    raw = aes.decrypt(nonce, ct, _envelope_aad(expected_purpose))
    return json.loads(raw.decode("utf-8"))


def _is_sensitive_subpath(raw_path: str) -> bool:
    norm_posix = raw_path.replace("\\", "/").lower()
    parts = [p for p in norm_posix.split("/") if p]
    if ".ssh" in parts:
        return True
    has_app = ("nsclouddrive" in parts) or ("ns-clouddrive" in parts)
    if has_app and (("credentials" in parts) or ("config" in parts) or ("state" in parts)):
        return True
    return False


def _detect_local_drives() -> List[Tuple[str, str]]:
    out: List[Tuple[str, str]] = []
    if os.name == "nt":
        for ch in "ABCDEFGHIJKLMNOPQRSTUVWXYZ":
            root = f"{ch}:\\"
            if os.path.isdir(root):
                out.append((f"disk_{ch.lower()}", root))
    else:
        out.append(("disk_root", "/"))
    return out


def _register_code_relay_async(pairing_code_norm: str, pairing_id: str, server_pub_b64u: str, endpoints: List[str], pc_name: str, ttl_seconds: int) -> None:
    relay_url = os.environ.get("NSCD_PAIR_RELAY_URL", "https://api.naborajs.me/functions/v1/clouddrive-pair").strip()
    if not relay_url.startswith("https://"):
        return

    def _worker() -> None:
        try:
            import urllib.request

            code_hash = _sha256_hex(f"nscd-pair-code:{pairing_code_norm}".encode("utf-8"))
            payload = json.dumps({
                "action": "register",
                "codeHash": code_hash,
                "pairingId": pairing_id,
                "serverPubKey": server_pub_b64u,
                "endpoints": endpoints,
                "pcName": pc_name,
                "ttlSeconds": ttl_seconds,
            }).encode("utf-8")
            req = urllib.request.Request(
                relay_url,
                data=payload,
                method="POST",
                headers={"Content-Type": "application/json", "User-Agent": "NSCloudDrive-Companion/2.2.3"},
            )
            with urllib.request.urlopen(req, timeout=6):
                pass
        except Exception:
            pass

    threading.Thread(target=_worker, daemon=True).start()


def detect_lan_endpoints(port: int, tunnel_url: str = "") -> List[str]:
    endpoints: List[str] = []
    seen = set()

    def _add(url: str) -> None:
        clean = url.rstrip("/")
        if clean and clean not in seen:
            seen.add(clean)
            endpoints.append(clean)

    # 1. Prefer the real outbound Wi-Fi / Ethernet IP first (zero-packet UDP connect trick).
    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            sock.connect(("8.8.8.8", 80))
            primary_ip = sock.getsockname()[0]
            addr = ipaddress.ip_address(primary_ip)
            if not addr.is_loopback and not addr.is_unspecified and not addr.is_link_local:
                _add(f"http://{primary_ip}:{port}")
        finally:
            sock.close()
    except OSError:
        pass

    # 2. Add any remaining non-loopback, non-APIPA IPv4 interfaces (e.g., Tailscale 100.x.x.x).
    try:
        hostname = socket.gethostname()
        for info in socket.getaddrinfo(hostname, None, socket.AF_INET):
            ip = info[4][0]
            addr = ipaddress.ip_address(ip)
            if addr.is_loopback or addr.is_unspecified or addr.is_link_local:
                continue
            _add(f"http://{ip}:{port}")
    except OSError:
        pass

    if tunnel_url and tunnel_url.strip().startswith(("https://", "http://")):
        _add(tunnel_url.strip())
    if not endpoints:
        _add(f"http://127.0.0.1:{port}")
    return endpoints


def _is_loopback_ip(client_ip: str) -> bool:
    try:
        addr = ipaddress.ip_address(client_ip)
        if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
            addr = addr.ipv4_mapped
        return addr.is_loopback
    except ValueError:
        return False


def _is_loopback_host_header(host_header: str) -> bool:
    if not host_header:
        return False
    try:
        hostname = urlsplit("//" + host_header).hostname
        if not hostname:
            return False
        if hostname.lower() == "localhost":
            return True
        return _is_loopback_ip(hostname)
    except (ValueError, TypeError):
        return False


def _safe_replace_file(src_path: str, dest_path: str) -> None:
    """Atomic replace with cross-device EXDEV fallback (copy + fsync + os.replace)."""
    dest_dir = os.path.dirname(dest_path)
    os.makedirs(dest_dir, exist_ok=True)
    try:
        os.replace(src_path, dest_path)
    except OSError as exc:
        if exc.errno != errno.EXDEV:
            raise
        staged = os.path.join(dest_dir, f".nscd-{uuid.uuid4().hex}.tmp")
        fd = os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        try:
            with os.fdopen(fd, "wb") as dst, open(src_path, "rb") as src:
                shutil.copyfileobj(src, dst, length=1024 * 1024)
                dst.flush()
                os.fsync(dst.fileno())
            os.replace(staged, dest_path)
        except Exception:
            try:
                os.unlink(staged)
            except OSError:
                pass
            raise
        finally:
            try:
                os.unlink(src_path)
            except OSError:
                pass


def _generate_pairing_code() -> str:
    raw = "".join(secrets.choice(PAIRING_CODE_ALPHABET) for _ in range(8))
    return f"{raw[:4]}-{raw[4:]}"


def _normalize_pairing_code(code: str) -> str:
    return re.sub(r"[^A-Za-z]", "", str(code or "")).upper()


class PairingSession:
    def __init__(self, pairing_id: str, pin: str, endpoints: List[str], ttl_sec: float = PAIRING_TTL_SECONDS, pairing_code: str = "", pc_name: str = "Desktop PC"):
        if not HAS_CRYPTOGRAPHY:
            raise RuntimeError("Python 'cryptography' package is required for X25519 QR pairing")
        self.pairing_id = pairing_id
        self.pin = pin
        self.qr_challenge = _b64u_encode(os.urandom(16))
        self.pairing_code = pairing_code or _generate_pairing_code()
        self.pairing_code_norm = _normalize_pairing_code(self.pairing_code)
        self.endpoints = endpoints
        self.pc_name = re.sub(r"[\x00-\x1f\x7f]", "", str(pc_name or "Desktop PC")).strip()[:48] or "Desktop PC"
        self.created_at = time.monotonic()
        self.expires_at = self.created_at + ttl_sec
        self.expires_at_iso = (
            dt.datetime.now(dt.timezone.utc) + dt.timedelta(seconds=ttl_sec)
        ).isoformat().replace("+00:00", "Z")
        self._priv: Optional[X25519PrivateKey] = X25519PrivateKey.generate()
        self.server_pub_b64u = _b64u_encode(
            self._priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
        )
        self.client_pub_b64u: Optional[str] = None
        self.device_name: str = ""
        self.mode: str = "pc-bridge"
        self.state: str = "waiting"  # waiting | pending_approval | approved | denied | consumed | expired
        self.attempts: int = 0
        self.session_key: Optional[bytes] = None
        self.encrypted_grant: Optional[Dict[str, str]] = None
        self.device_id: Optional[str] = None

    def is_expired(self) -> bool:
        return time.monotonic() > self.expires_at

    def wipe_secrets(self) -> None:
        self._priv = None
        self.session_key = None
        self.encrypted_grant = None
        self.qr_challenge = ""

    def qr_payload(self) -> Dict[str, Any]:
        # Strictly zero tokens, cookies, passwords, PIN, or 8-letter code inside QR payload.
        # qrChallenge is a short-lived single-use 128-bit nonce so scanning pairs directly without manual PIN typing,
        # while explicit Desktop Allow / Deny approval is still strictly required before issuing any token.
        return {
            "v": 1,
            "pairingId": self.pairing_id,
            "serverPubKey": self.server_pub_b64u,
            "endpoints": self.endpoints,
            "pcName": self.pc_name,
            "expiresAt": self.expires_at_iso,
            "qrChallenge": self.qr_challenge,
        }


class CompanionState:
    def __init__(
        self,
        data_dir: str,
        allowed_folders: Optional[List[str]] = None,
        accounts_provider: Optional[Callable[[], List[Dict[str, Any]]]] = None,
        transfers_provider: Optional[Callable[[], List[Dict[str, Any]]]] = None,
        sync_bundle_provider: Optional[Callable[[], Dict[str, Any]]] = None,
        tunnel_url: str = "",
        pairing_ttl_sec: float = PAIRING_TTL_SECONDS,
        admin_token: Optional[str] = None,
        pc_name: str = "",
        full_access: bool = False,
        register_relay: bool = False,
        allow_drive_control: bool = False,
    ):
        self.lock = threading.Lock()
        self.data_dir = data_dir
        self.state_dir = os.path.join(data_dir, "state")
        self.upload_dir = os.path.join(self.state_dir, "companion-uploads")
        self.devices_file = os.path.join(self.state_dir, "paired-devices.json")
        self.admin_token_file = os.path.join(self.state_dir, "companion-admin.token")
        os.makedirs(self.state_dir, mode=0o700, exist_ok=True)
        os.makedirs(self.upload_dir, mode=0o700, exist_ok=True)
        _chmod_private(self.state_dir, 0o700)
        _chmod_private(self.upload_dir, 0o700)

        self.admin_token: str = admin_token or _b64u_encode(os.urandom(32))
        self._write_admin_token()

        raw_pc_name = pc_name or socket.gethostname() or "Desktop PC"
        self.pc_name: str = re.sub(r"[\x00-\x1f\x7f]", "", str(raw_pc_name)).strip()[:48] or "Desktop PC"
        self.full_access: bool = bool(full_access)
        self.register_relay: bool = bool(register_relay)
        self.allow_drive_control: bool = bool(allow_drive_control)
        self.control_queue: List[Dict[str, Any]] = []
        self._e2ee_sync_bundle: Optional[Dict[str, Any]] = None
        self._e2ee_sync_expires_at: float = 0.0

        self.allowed_folders: Dict[str, str] = {}
        self._full_access_drives: Dict[str, str] = {}
        for idx, folder in enumerate(allowed_folders or []):
            if folder and os.path.isdir(folder) and not is_forbidden_folder(folder):
                drive_id = f"pc_{idx + 1}"
                self.allowed_folders[drive_id] = os.path.realpath(folder)
        if self.full_access:
            for d_id, d_path in _detect_local_drives():
                self._full_access_drives[d_id] = d_path

        self.accounts_provider = accounts_provider or (lambda: [])
        self.transfers_provider = transfers_provider or (lambda: [])
        self.sync_bundle_provider = sync_bundle_provider or (lambda: {"accounts": []})
        self.tunnel_url = tunnel_url
        self.pairing_ttl_sec = pairing_ttl_sec
        self.bound_port: int = 0

        self.pairings: Dict[str, PairingSession] = {}
        self.uploads: Dict[str, Dict[str, Any]] = {}
        self.shares: Dict[str, Dict[str, Any]] = {}
        self.bytes_sent: int = 0
        self.bytes_received: int = 0
        self._devices_sig: Tuple[int, int] = (-1, -1)
        self._last_seen_persist_at: float = 0.0
        self.devices: Dict[str, Dict[str, Any]] = self._load_devices_locked()
        # Ephemeral session keys for approved e2ee-sync devices: device_id -> (key, expires_at_mono)
        self._sync_keys: Dict[str, Tuple[bytes, float]] = {}
        # Security telemetry, brute-force limiter & canary honeypot tripwire (in-memory, sanitized)
        self._auth_failures: Dict[str, List[float]] = {}
        self._blocked_ips: Dict[str, float] = {}
        self._security_events: List[Dict[str, Any]] = []
        self._canary_hits: int = 0

    def _write_admin_token(self) -> None:
        tmp = f"{self.admin_token_file}.{uuid.uuid4().hex}.tmp"
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(self.admin_token)
                f.flush()
                os.fsync(f.fileno())
            os.replace(tmp, self.admin_token_file)
            _chmod_private(self.admin_token_file, 0o600)
        except Exception:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise

    def _devices_file_sig(self) -> Tuple[int, int]:
        try:
            st = os.stat(self.devices_file)
            return (st.st_mtime_ns, st.st_size)
        except OSError:
            return (-1, -1)

    def _load_devices_locked(self) -> Dict[str, Dict[str, Any]]:
        self._devices_sig = self._devices_file_sig()
        if not os.path.isfile(self.devices_file):
            return {}
        try:
            with open(self.devices_file, "r", encoding="utf-8") as f:
                data = json.load(f)
            return data if isinstance(data, dict) else {}
        except (OSError, ValueError):
            return {}

    def _reload_devices_if_changed_locked(self) -> None:
        sig = self._devices_file_sig()
        if sig != self._devices_sig:
            self.devices = self._load_devices_locked()
            # Drop any sync keys for devices removed externally on disk.
            for did in list(self._sync_keys.keys()):
                if did not in self.devices:
                    self._sync_keys.pop(did, None)

    def _save_devices_locked(self) -> None:
        tmp = f"{self.devices_file}.{uuid.uuid4().hex}.tmp"
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(self.devices, f, indent=2)
                f.flush()
                os.fsync(f.fileno())
            os.replace(tmp, self.devices_file)
            _chmod_private(self.devices_file, 0o600)
            self._devices_sig = self._devices_file_sig()
        except Exception:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise

    def start_pairing(self) -> Dict[str, Any]:
        with self.lock:
            self._prune_expired_locked()
            pairing_id = str(uuid.uuid4())
            pin = f"{secrets.randbelow(1000000):06d}"
            pairing_code = _generate_pairing_code()
            endpoints = detect_lan_endpoints(self.bound_port, self.tunnel_url)
            session = PairingSession(
                pairing_id,
                pin,
                endpoints,
                ttl_sec=self.pairing_ttl_sec,
                pairing_code=pairing_code,
                pc_name=self.pc_name,
            )
            self.pairings[pairing_id] = session
            qr_obj = session.qr_payload()
            if self.register_relay:
                _register_code_relay_async(
                    session.pairing_code_norm,
                    pairing_id,
                    session.server_pub_b64u,
                    endpoints,
                    self.pc_name,
                    int(self.pairing_ttl_sec),
                )
            return {
                "pairingId": pairing_id,
                "pin": pin,
                "pairingCode": pairing_code,
                "pcName": self.pc_name,
                "qrPayload": qr_obj,
                "expiresAt": session.expires_at_iso,
            }

    def list_pending_pairings(self) -> List[Dict[str, Any]]:
        with self.lock:
            self._prune_expired_locked()
            out: List[Dict[str, Any]] = []
            for sess in self.pairings.values():
                if sess.state == "pending_approval" and not sess.is_expired():
                    out.append({
                        "pairingId": sess.pairing_id,
                        "deviceName": sess.device_name,
                        "mode": sess.mode,
                        "expiresAt": sess.expires_at_iso,
                    })
            return out

    def handshake_by_code(self, pairing_code: str, client_pub_b64u: str, device_name: str, mode: str) -> Tuple[int, Dict[str, Any]]:
        norm = _normalize_pairing_code(pairing_code)
        if len(norm) != 8:
            return 400, {"error": "Pairing code must be 8 letters"}
        with self.lock:
            self._prune_expired_locked()
            matched: Optional[PairingSession] = None
            active_waiting = 0
            for sess in self.pairings.values():
                if sess.state == "waiting" and not sess.is_expired():
                    active_waiting += 1
                    if hmac.compare_digest(norm, sess.pairing_code_norm):
                        matched = sess
            if active_waiting == 0:
                return 404, {"error": "No active pairing window is open on Desktop"}
            if matched is None:
                # Penalize active waiting sessions to block random 8-letter code guessing.
                for sess in self.pairings.values():
                    if sess.state == "waiting" and not sess.is_expired():
                        sess.attempts += 1
                        if sess.attempts >= MAX_CODE_ATTEMPTS:
                            sess.state = "denied"
                            sess.wipe_secrets()
                return 403, {"error": "Invalid or expired 8-letter pairing code"}
            if matched._priv is None:
                return 409, {"error": "Pairing session already used"}
            if mode not in ("pc-bridge", "e2ee-sync"):
                return 400, {"error": "Invalid pairing mode"}
            try:
                shared_key = derive_session_key(matched._priv, client_pub_b64u, matched.pairing_id)
            except Exception:
                return 400, {"error": "Invalid X25519 client public key"}
            clean_name = re.sub(r"[\x00-\x1f\x7f]", "", str(device_name or "Mobile Device")).strip()[:64]
            matched.client_pub_b64u = client_pub_b64u
            matched.device_name = clean_name or "Mobile Device"
            matched.mode = mode
            matched.session_key = shared_key
            matched.state = "pending_approval"
            qr_info = matched.qr_payload()
            return 200, {
                "status": "pending_approval",
                "pairingId": matched.pairing_id,
                "mode": mode,
                "serverPubKey": qr_info["serverPubKey"],
                "endpoints": qr_info["endpoints"],
            }

    def clear_cache(self, scope: str = "pc") -> Tuple[int, Dict[str, Any]]:
        if scope not in ("pc", "server"):
            raise ValueError("Invalid cache scope")
        if scope == "server":
            return 501, {
                "ok": False,
                "scope": scope,
                "clearedBytes": 0,
                "error": "Remote server cache clearing is not configured on this companion node.",
            }
        cleared = 0
        skipped_active = 0
        with self.lock:
            active_paths = set()
            for up in self.uploads.values():
                if isinstance(up, dict):
                    tmp_p = up.get("tempPath")
                    if tmp_p:
                        active_paths.add(os.path.realpath(str(tmp_p)))
            for entry in os.scandir(self.upload_dir):
                if entry.is_file(follow_symlinks=False):
                    try:
                        if os.path.realpath(entry.path) in active_paths:
                            skipped_active += 1
                            continue
                        cleared += entry.stat(follow_symlinks=False).st_size
                        os.unlink(entry.path)
                    except OSError:
                        pass
        return 200, {"ok": True, "scope": scope, "clearedBytes": cleared, "skippedActive": skipped_active}

    def create_share_link(self, drive_id: str, rel_path: str, provider: str = "companion", ttl_hours: int = 24) -> Dict[str, Any]:
        allowed_providers = {"companion", "google", "terabox", "vps", "proton", "mega", "s3"}
        clean_provider = str(provider or "companion").strip().lower()
        if clean_provider not in allowed_providers:
            raise ValueError("Unsupported share provider")
        clean_drive = str(drive_id or "").strip()
        if clean_drive:
            with self.lock:
                valid_drives = set(self.allowed_folders.keys())
            if clean_drive not in valid_drives:
                raise ValueError("Unknown or disallowed driveId")
        share_id = str(uuid.uuid4())
        token = _b64u_encode(os.urandom(18))
        expires_at = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=max(1, min(720, int(ttl_hours))))).isoformat().replace("+00:00", "Z")
        rec = {
            "id": share_id,
            "driveId": clean_drive,
            "path": rel_path,
            "provider": clean_provider,
            "shareTokenHash": _sha256_hex(token.encode("utf-8")),
            "previewUrl": f"/share/{share_id}#k={token}",
            "previewOnly": True,
            "createdAt": _now_iso(),
            "expiresAt": expires_at,
            "views": 0,
            "downloads": 0,
            "revoked": False,
        }
        with self.lock:
            self.shares[share_id] = rec
        return {k: v for k, v in rec.items() if k != "shareTokenHash"}

    def list_shares_public(self) -> List[Dict[str, Any]]:
        with self.lock:
            return [{k: v for k, v in s.items() if k != "shareTokenHash"} for s in self.shares.values()]

    def revoke_share(self, share_id: str) -> bool:
        with self.lock:
            s = self.shares.get(share_id)
            if not s:
                return False
            s["revoked"] = True
            return True

    def get_stats(self) -> Dict[str, Any]:
        cache_bytes = 0
        try:
            for entry in os.scandir(self.upload_dir):
                if entry.is_file(follow_symlinks=False):
                    cache_bytes += entry.stat(follow_symlinks=False).st_size
        except OSError:
            pass
        drives = self.get_drives()
        total_bytes = sum(int(d.get("totalBytes") or 0) for d in drives)
        free_bytes = sum(int(d.get("freeBytes") or 0) for d in drives)
        with self.lock:
            return {
                "bytesSent": self.bytes_sent,
                "bytesReceived": self.bytes_received,
                "cacheBytes": cache_bytes,
                "totalStorageBytes": total_bytes,
                "freeStorageBytes": free_bytes,
                "pairedDeviceCount": len(self.devices),
                "activeShareCount": sum(1 for s in self.shares.values() if not s.get("revoked")),
            }

    def handshake(self, pairing_id: str, client_pub_b64u: str, pin: str, device_name: str, mode: str, qr_challenge: str = "") -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            self._prune_expired_locked()
            session = self.pairings.get(pairing_id)
            if not session:
                return 404, {"error": "Pairing session not found"}
            if session.is_expired():
                session.state = "expired"
                session.wipe_secrets()
                return 410, {"error": "Pairing session expired"}
            if session.state != "waiting" or session._priv is None:
                return 409, {"error": "Pairing session already used"}

            if isinstance(qr_challenge, str) and qr_challenge.strip():
                if not session.qr_challenge or not hmac.compare_digest(qr_challenge.strip(), session.qr_challenge):
                    session.attempts += 1
                    if session.attempts >= MAX_PIN_ATTEMPTS:
                        session.state = "denied"
                        session.wipe_secrets()
                        return 429, {"error": "Too many invalid pairing attempts; session cancelled"}
                    return 403, {"error": "Invalid QR challenge", "attemptsLeft": MAX_PIN_ATTEMPTS - session.attempts}
                # Single-use: clear QR challenge immediately after verification.
                session.qr_challenge = ""
            elif not isinstance(pin, str) or not hmac.compare_digest(pin.strip(), session.pin):
                session.attempts += 1
                if session.attempts >= MAX_PIN_ATTEMPTS:
                    session.state = "denied"
                    session.wipe_secrets()
                    return 429, {"error": "Too many invalid PIN attempts; pairing cancelled"}
                return 403, {"error": "Invalid confirmation PIN", "attemptsLeft": MAX_PIN_ATTEMPTS - session.attempts}

            if mode not in ("pc-bridge", "e2ee-sync"):
                return 400, {"error": "Invalid pairing mode"}
            try:
                shared_key = derive_session_key(session._priv, client_pub_b64u, pairing_id)
            except Exception:
                return 400, {"error": "Invalid X25519 client public key"}

            clean_name = re.sub(r"[\x00-\x1f\x7f]", "", str(device_name or "Mobile Device")).strip()[:64]
            session.client_pub_b64u = client_pub_b64u
            session.device_name = clean_name or "Mobile Device"
            session.mode = mode
            session.session_key = shared_key
            session.state = "pending_approval"
            return 200, {"status": "pending_approval", "pairingId": pairing_id, "mode": mode}

    def approve_pairing(self, pairing_id: str) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            self._prune_expired_locked()
            session = self.pairings.get(pairing_id)
            if not session:
                return 404, {"error": "Pairing session not found"}
            if session.is_expired():
                session.state = "expired"
                session.wipe_secrets()
                return 410, {"error": "Pairing session expired"}
            if session.state != "pending_approval" or not session.session_key:
                return 409, {"error": "Pairing session is not awaiting approval"}

            device_id = str(uuid.uuid4())
            raw_token = "nscd_dev_" + _b64u_encode(os.urandom(32))
            token_hash = _sha256_hex(raw_token.encode("utf-8"))

            self._reload_devices_if_changed_locked()
            self.devices[device_id] = {
                "id": device_id,
                "name": session.device_name,
                "mode": session.mode,
                "tokenHash": token_hash,
                "pairedAt": _now_iso(),
                "lastSeenAt": _now_iso(),
            }
            self._save_devices_locked()

            if session.mode == "e2ee-sync":
                self._sync_keys[device_id] = (session.session_key, time.monotonic() + SYNC_KEY_TTL_SECONDS)

            grant_payload = {
                "deviceId": device_id,
                "token": raw_token,
                "mode": session.mode,
                "pairedAt": self.devices[device_id]["pairedAt"],
            }
            session.encrypted_grant = encrypt_envelope(session.session_key, grant_payload, purpose="grant")
            session._priv = None
            session.session_key = None
            session.device_id = device_id
            session.state = "approved"
            return 200, {"status": "approved", "deviceId": device_id, "deviceName": session.device_name, "mode": session.mode}

    def deny_pairing(self, pairing_id: str) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            session = self.pairings.get(pairing_id)
            if not session:
                return 404, {"error": "Pairing session not found"}
            session.state = "denied"
            session.wipe_secrets()
            return 200, {"status": "denied"}

    def get_pairing_status(self, pairing_id: str) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            self._prune_expired_locked()
            session = self.pairings.get(pairing_id)
            if not session:
                return 404, {"error": "Pairing session not found"}
            if session.is_expired():
                session.state = "expired"
                session.wipe_secrets()
                return 410, {"status": "expired"}
            if session.state == "approved" and session.encrypted_grant:
                env = session.encrypted_grant
                # Single-use delivery: clear grant immediately so replays cannot re-read token.
                session.wipe_secrets()
                session.state = "consumed"
                return 200, {"status": "approved", "envelope": env}
            return 200, {"status": session.state}

    def _prune_security_dicts_locked(self) -> None:
        now = time.monotonic()
        if len(self._blocked_ips) > 128:
            for ip, exp in list(self._blocked_ips.items()):
                if now >= exp:
                    self._blocked_ips.pop(ip, None)
        if len(self._auth_failures) > 128:
            for ip, hist in list(self._auth_failures.items()):
                kept = [t for t in hist if now - t <= AUTH_RATE_WINDOW_SEC]
                if kept:
                    self._auth_failures[ip] = kept
                else:
                    self._auth_failures.pop(ip, None)

    def record_security_event(self, kind: str, client_ip: str, path: str, user_agent: str = "", block_sec: float = 0.0) -> None:
        clean_ip = re.sub(r"[^0-9a-fA-F:.]", "", str(client_ip or ""))[:64] or "unknown"
        clean_path = re.sub(r"[\x00-\x1f\x7f]", "", str(path or ""))[:128]
        clean_ua = re.sub(r"[\x00-\x1f\x7f]", "", str(user_agent or ""))[:96]
        with self.lock:
            self._prune_security_dicts_locked()
            if kind in ("canary_token", "honeypot_endpoint"):
                self._canary_hits += 1
            if block_sec > 0 and not _is_loopback_ip(clean_ip):
                self._blocked_ips[clean_ip] = max(self._blocked_ips.get(clean_ip, 0.0), time.monotonic() + block_sec)
            if len(self._security_events) >= 100:
                self._security_events.pop(0)
            self._security_events.append({
                "at": _now_iso(),
                "kind": kind,
                "ip": clean_ip,
                "path": clean_path,
                "userAgent": clean_ua,
                "blockedSeconds": int(block_sec) if block_sec > 0 and not _is_loopback_ip(clean_ip) else 0,
            })

    def is_ip_blocked(self, client_ip: str) -> bool:
        if _is_loopback_ip(client_ip):
            return False
        now = time.monotonic()
        with self.lock:
            self._prune_security_dicts_locked()
            exp = self._blocked_ips.get(client_ip, 0.0)
            if exp <= 0:
                return False
            if now >= exp:
                self._blocked_ips.pop(client_ip, None)
                return False
            return True

    def record_auth_failure(self, client_ip: str, path: str, user_agent: str = "") -> bool:
        if _is_loopback_ip(client_ip):
            return False
        now = time.monotonic()
        locked = False
        with self.lock:
            self._prune_security_dicts_locked()
            hist = [t for t in self._auth_failures.get(client_ip, []) if now - t <= AUTH_RATE_WINDOW_SEC]
            hist.append(now)
            self._auth_failures[client_ip] = hist
            if len(hist) >= AUTH_RATE_MAX_FAILURES:
                self._blocked_ips[client_ip] = now + AUTH_LOCKOUT_SEC
                self._auth_failures.pop(client_ip, None)
                locked = True
        if locked:
            self.record_security_event("auth_rate_lockout", client_ip, path, user_agent, block_sec=AUTH_LOCKOUT_SEC)
        return locked

    def prove_device_identity(self, device_id: str, nonce: str) -> Optional[str]:
        """Prove this server owns the stored tokenHash for device_id WITHOUT exposing tokenHash or requiring the bearer token."""
        if not device_id or not nonce or len(nonce) < 16 or len(nonce) > 128:
            return None
        with self.lock:
            self._reload_devices_if_changed_locked()
            dev = self.devices.get(device_id)
            if not dev:
                return None
            token_hash = str(dev.get("tokenHash", "")).strip().lower()
        if not re.match(r"^[0-9a-f]{64}$", token_hash):
            return None
        msg = f"nscd-prove-v1:{device_id}:{nonce}".encode("utf-8")
        return hmac.new(token_hash.encode("utf-8"), msg, hashlib.sha256).hexdigest().lower()

    def is_canary_token(self, auth_header: str) -> bool:
        if not auth_header:
            return False
        raw = auth_header[len("Bearer "):].strip() if auth_header.startswith("Bearer ") else auth_header.strip()
        if not raw:
            return False
        cand_hash = _sha256_hex(raw.encode("utf-8"))
        return any(hmac.compare_digest(cand_hash, ch) for ch in CANARY_TOKEN_HASHES)

    def get_security_summary(self, include_events: bool = False) -> Dict[str, Any]:
        now = time.monotonic()
        with self.lock:
            active_blocks = sum(1 for exp in self._blocked_ips.values() if exp > now)
            out: Dict[str, Any] = {
                "canaryTripwireActive": True,
                "rateLimitingActive": True,
                "canaryHits": self._canary_hits,
                "activeBlockedIps": active_blocks,
                "recentEventCount": len(self._security_events),
                "zeroEmbeddedSecrets": True,
            }
            if include_events:
                out["events"] = list(reversed(self._security_events[-25:]))
            return out

    def authenticate_device(self, auth_header: str) -> Optional[Dict[str, Any]]:
        if not auth_header or not auth_header.startswith("Bearer "):
            return None
        token = auth_header[len("Bearer "):].strip()
        if not token.startswith("nscd_dev_"):
            return None
        if self.is_canary_token(auth_header):
            return None
        cand_hash = _sha256_hex(token.encode("utf-8"))
        with self.lock:
            self._reload_devices_if_changed_locked()
            for dev in self.devices.values():
                if hmac.compare_digest(str(dev.get("tokenHash", "")), cand_hash):
                    dev["lastSeenAt"] = _now_iso()
                    now_m = time.monotonic()
                    if now_m - self._last_seen_persist_at >= LAST_SEEN_SAVE_INTERVAL_SEC:
                        self._last_seen_persist_at = now_m
                        try:
                            self._save_devices_locked()
                        except OSError:
                            pass
                    return dict(dev)
        return None

    def list_devices_public(self) -> List[Dict[str, Any]]:
        with self.lock:
            self._reload_devices_if_changed_locked()
            return [
                {
                    "id": d["id"],
                    "name": d["name"],
                    "mode": d["mode"],
                    "pairedAt": d["pairedAt"],
                    "lastSeenAt": d.get("lastSeenAt", d["pairedAt"]),
                }
                for d in self.devices.values()
            ]

    def revoke_device(self, device_id: str) -> bool:
        with self.lock:
            self._reload_devices_if_changed_locked()
            existed = device_id in self.devices
            if existed:
                del self.devices[device_id]
                self._sync_keys.pop(device_id, None)
                self._save_devices_locked()
            return existed

    def list_backups(self, subdir: str = "MobileBackups", max_items: int = 200, max_per_drive: int = 200) -> Dict[str, Any]:
        clean_sub = str(subdir or "MobileBackups").strip().replace("\\", "/").strip("/")
        if not is_safe_relative_path(clean_sub, allow_empty=False):
            raise ValueError("Invalid backup folder path")
        drives = self.get_drives()
        items: List[Dict[str, Any]] = []
        total_bytes = 0
        online_targets = 0
        truncated = False
        for d in drives:
            if not d.get("online"):
                continue
            online_targets += 1
            drive_id = str(d.get("id") or "")
            root = self.resolve_drive_root(drive_id)
            if not root:
                continue
            backup_root = resolve_contained_path(root, clean_sub, full_access=self.is_full_access_drive(drive_id))
            if not backup_root or not os.path.isdir(backup_root):
                continue
            drive_count = 0
            visited_dirs = set()
            try:
                stack = [(backup_root, clean_sub)]
                while stack:
                    cur_abs, cur_rel = stack.pop()
                    real_cur = os.path.realpath(cur_abs)
                    if real_cur in visited_dirs:
                        continue
                    visited_dirs.add(real_cur)
                    with os.scandir(cur_abs) as it:
                        for entry in it:
                            if _is_sensitive_subpath(entry.path):
                                continue
                            if not self.full_access and is_forbidden_folder(entry.path):
                                continue
                            rel_item = f"{cur_rel}/{entry.name}"
                            try:
                                if entry.is_dir(follow_symlinks=False):
                                    stack.append((entry.path, rel_item))
                                    continue
                                if not entry.is_file(follow_symlinks=False):
                                    continue
                                st = entry.stat(follow_symlinks=False)
                            except OSError:
                                continue
                            if drive_count >= max_per_drive:
                                truncated = True
                                continue
                            drive_count += 1
                            sz = int(st.st_size)
                            total_bytes += sz
                            items.append({
                                "driveId": drive_id,
                                "driveName": str(d.get("name") or drive_id),
                                "provider": str(d.get("provider") or "cloud"),
                                "name": entry.name,
                                "path": rel_item,
                                "sizeBytes": sz,
                                "modifiedUtc": dt.datetime.fromtimestamp(st.st_mtime, dt.timezone.utc).isoformat().replace("+00:00", "Z"),
                                "online": True,
                            })
            except OSError:
                continue
        items.sort(key=lambda x: str(x.get("modifiedUtc") or ""), reverse=True)
        if len(items) > max_items:
            truncated = True
            items = items[:max_items]
        return {
            "folder": clean_sub,
            "totalCount": len(items),
            "totalBytes": total_bytes,
            "onlineTargets": online_targets,
            "truncated": truncated,
            "items": items,
        }

    def _resolve_raw_contained_entry(self, root: str, rel_path: str, full_access: bool) -> Optional[str]:
        """Resolve rel_path keeping a final symlink intact (prevents deleting/moving the symlink target)."""
        if not rel_path or not is_safe_relative_path(rel_path, allow_empty=False):
            return None
        if not full_access and is_forbidden_folder(root):
            return None
        try:
            real_base = os.path.realpath(root)
            rel_norm = rel_path.replace("\\", "/")
            parent_rel, _, leaf = rel_norm.rpartition("/")
            if leaf in ("", ".", ".."):
                return None
            parent_abs = resolve_contained_path(real_base, parent_rel, full_access=full_access) if parent_rel else real_base
            if not parent_abs:
                return None
            raw_target = os.path.join(parent_abs, leaf)
            if os.path.commonpath([real_base, os.path.abspath(raw_target)]) != real_base:
                return None
            if _is_sensitive_subpath(raw_target):
                return None
            return raw_target
        except (OSError, ValueError):
            return None

    def delete_path(self, drive_id: str, rel_path: str) -> Tuple[int, Dict[str, Any]]:
        if not rel_path or not is_safe_relative_path(rel_path, allow_empty=False):
            return 400, {"error": "Invalid relative path"}
        root = self.resolve_drive_root(drive_id)
        if not root:
            return 404, {"error": "Drive not found or not allowlisted"}
        full = self.is_full_access_drive(drive_id)
        raw_target = self._resolve_raw_contained_entry(root, rel_path, full_access=full)
        if not raw_target:
            return 400, {"error": "Path not allowed"}
        if os.path.abspath(raw_target) == os.path.realpath(root):
            return 403, {"error": "Refusing to delete drive root"}
        # Inspect unresolved path first so deleting a symlink unlinks the symlink, never its target.
        if os.path.islink(raw_target):
            try:
                os.unlink(raw_target)
                return 200, {"ok": True, "deleted": rel_path, "kind": "symlink"}
            except OSError as exc:
                return 500, {"error": f"Could not delete symlink: {exc.strerror or 'error'}"}
        target = resolve_contained_path(root, rel_path, full_access=full)
        if not target or _is_sensitive_subpath(target):
            return 400, {"error": "Path not allowed"}
        if os.path.realpath(target) == os.path.realpath(root):
            return 403, {"error": "Refusing to delete drive root"}
        if not os.path.exists(target):
            return 404, {"error": "File or folder not found"}
        try:
            if os.path.isfile(target):
                os.unlink(target)
                return 200, {"ok": True, "deleted": rel_path, "kind": "file"}
            if os.path.isdir(target):
                os.rmdir(target)
                return 200, {"ok": True, "deleted": rel_path, "kind": "dir"}
        except OSError as exc:
            return 409 if exc.errno == errno.ENOTEMPTY else 500, {"error": f"Could not delete path: {exc.strerror or 'error'}"}
        return 400, {"error": "Unsupported path type"}

    def move_or_copy_path(
        self,
        src_drive: str,
        src_rel: str,
        dst_drive: str,
        dst_rel: str,
        copy_only: bool = False,
        overwrite: bool = False,
    ) -> Tuple[int, Dict[str, Any]]:
        if not src_rel or not is_safe_relative_path(src_rel, allow_empty=False):
            return 400, {"error": "Invalid source path"}
        if not dst_rel or not is_safe_relative_path(dst_rel, allow_empty=False) or dst_rel.endswith(("/", "\\")):
            return 400, {"error": "Invalid destination path"}
        s_root = self.resolve_drive_root(src_drive)
        d_root = self.resolve_drive_root(dst_drive)
        if not s_root:
            return 404, {"error": "Source drive not found or not allowlisted"}
        if not d_root:
            return 404, {"error": "Destination drive not found or not allowlisted"}
        s_raw = self._resolve_raw_contained_entry(s_root, src_rel, full_access=self.is_full_access_drive(src_drive))
        if s_raw and os.path.islink(s_raw):
            return 400, {"error": "Refusing to move symlink source"}
        s_target = resolve_contained_path(s_root, src_rel, full_access=self.is_full_access_drive(src_drive))
        d_target = resolve_contained_path(d_root, dst_rel, full_access=self.is_full_access_drive(dst_drive))
        if not s_target or not os.path.isfile(s_target) or _is_sensitive_subpath(s_target):
            return 404, {"error": "Source file not found"}
        if not d_target or os.path.isdir(d_target) or _is_sensitive_subpath(d_target):
            return 400, {"error": "Destination path not allowed"}
        if os.path.realpath(s_target) == os.path.realpath(d_target):
            return 200, {"ok": True, "moved": False, "copied": False, "sizeBytes": os.path.getsize(s_target), "path": dst_rel}
        if not overwrite and os.path.exists(d_target):
            return 409, {"error": "A file already exists at the destination"}
        try:
            dst_dir = os.path.dirname(d_target)
            os.makedirs(dst_dir, exist_ok=True)
            staged = os.path.join(dst_dir, f".nscd-mv-{uuid.uuid4().hex}.tmp")
            src_hash = hashlib.sha256()
            dst_hash = hashlib.sha256()
            total = 0
            fd = os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            try:
                dst_f = os.fdopen(fd, "wb")
            except Exception:
                try:
                    os.close(fd)
                except OSError:
                    pass
                try:
                    os.unlink(staged)
                except OSError:
                    pass
                raise
            try:
                with dst_f, open(s_target, "rb") as src_f:
                    while True:
                        chunk = src_f.read(1024 * 1024)
                        if not chunk:
                            break
                        src_hash.update(chunk)
                        dst_f.write(chunk)
                        total += len(chunk)
                    dst_f.flush()
                    os.fsync(dst_f.fileno())
                with open(staged, "rb") as chk_f:
                    for blk in iter(lambda: chk_f.read(1024 * 1024), b""):
                        dst_hash.update(blk)
                if not hmac.compare_digest(src_hash.hexdigest(), dst_hash.hexdigest()):
                    raise OSError("SHA-256 verification failed during transfer")
                os.replace(staged, d_target)
            except Exception:
                try:
                    if os.path.isfile(staged):
                        os.unlink(staged)
                except OSError:
                    pass
                raise
            source_removed = False
            warning = None
            if not copy_only:
                try:
                    os.unlink(s_target)
                    source_removed = True
                except OSError as exc:
                    warning = f"Copied to destination, but source could not be removed ({exc.strerror or 'busy'})"
            res_body: Dict[str, Any] = {
                "ok": True,
                "moved": (not copy_only) and source_removed,
                "copied": copy_only or (not source_removed),
                "sourceRemoved": source_removed,
                "sizeBytes": total,
                "sha256": dst_hash.hexdigest().lower(),
                "srcDrive": src_drive,
                "srcPath": src_rel,
                "dstDrive": dst_drive,
                "dstPath": dst_rel,
            }
            if warning:
                res_body["warning"] = warning
            return 200, res_body
        except OSError as exc:
            return 500, {"error": f"Transfer failed: {exc.strerror or 'I/O error'}"}

    def get_drives(self) -> List[Dict[str, Any]]:
        drives: List[Dict[str, Any]] = []
        for drive_id, path in self.allowed_folders.items():
            try:
                usage = shutil.disk_usage(path)
                total, used, free = usage.total, usage.used, usage.free
            except OSError:
                total = used = free = 0
            drives.append({
                "id": drive_id,
                "provider": "local-pc",
                "name": os.path.basename(path) or path,
                "totalBytes": total,
                "usedBytes": used,
                "freeBytes": free,
                "online": os.path.isdir(path),
            })
        if self.full_access:
            for drive_id, path in self._full_access_drives.items():
                try:
                    usage = shutil.disk_usage(path)
                    total, used, free = usage.total, usage.used, usage.free
                except OSError:
                    total = used = free = 0
                label = f"Local Disk ({path.rstrip(os.sep)})" if os.name == "nt" else "System Root (/)"
                drives.append({
                    "id": drive_id,
                    "provider": "local-pc",
                    "name": label,
                    "totalBytes": total,
                    "usedBytes": used,
                    "freeBytes": free,
                    "online": os.path.isdir(path),
                })
        for acc in self.accounts_provider():
            if isinstance(acc, dict) and acc.get("Id"):
                mp = str(acc.get("MountPoint") or "")
                total = int(acc.get("TotalBytes") or 0)
                used = int(acc.get("UsedBytes") or 0)
                free = int(acc.get("FreeBytes") or 0)
                online = bool(mp and os.path.isdir(mp))
                if online and total <= 0:
                    try:
                        usage = shutil.disk_usage(mp)
                        total, used, free = usage.total, usage.used, usage.free
                    except OSError:
                        pass
                drives.append({
                    "id": str(acc["Id"]),
                    "provider": str(acc.get("ProviderId") or "cloud"),
                    "name": str(acc.get("DisplayName") or acc["Id"]),
                    "totalBytes": total,
                    "usedBytes": used,
                    "freeBytes": free,
                    "online": online,
                })
        return drives

    def resolve_drive_root(self, drive_id: str) -> Optional[str]:
        if drive_id in self.allowed_folders:
            return self.allowed_folders[drive_id]
        if self.full_access and drive_id in self._full_access_drives:
            return self._full_access_drives[drive_id]
        for acc in self.accounts_provider():
            if isinstance(acc, dict) and str(acc.get("Id")) == drive_id:
                mp = str(acc.get("MountPoint") or "")
                if mp and os.path.isdir(mp) and not _is_sensitive_subpath(mp):
                    return os.path.realpath(mp)
        return None

    def is_full_access_drive(self, drive_id: str) -> bool:
        if self.full_access and drive_id in self._full_access_drives:
            return True
        for acc in self.accounts_provider():
            if isinstance(acc, dict) and str(acc.get("Id")) == drive_id:
                return True
        return False

    def _prune_expired_locked(self) -> None:
        now = time.monotonic()
        stale_p = [pid for pid, s in self.pairings.items() if now > s.expires_at + 300]
        for pid in stale_p:
            sess = self.pairings.pop(pid, None)
            if sess:
                sess.wipe_secrets()
        stale_s = [did for did, (_, exp) in self._sync_keys.items() if now > exp]
        for did in stale_s:
            self._sync_keys.pop(did, None)
        stale_u = [uid for uid, u in self.uploads.items() if now > u.get("expiresAt", 0)]
        for uid in stale_u:
            info = self.uploads.pop(uid, None)
            if info and os.path.isfile(info["tempPath"]):
                try:
                    os.unlink(info["tempPath"])
                except OSError:
                    pass


def make_companion_handler(state: CompanionState):
    class CompanionHandler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:
            # Never log headers, URLs containing pairing IDs, or tokens.
            return

        def _send_json(self, payload: Any, status: int = 200) -> None:
            raw = json.dumps(payload).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("X-Frame-Options", "DENY")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(raw)

        def _read_json(self) -> Optional[Dict[str, Any]]:
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self._send_json({"error": "Invalid Content-Length"}, 400)
                return None
            if length < 0 or length > MAX_JSON_BYTES:
                self._send_json({"error": "Request body too large"}, 413)
                return None
            raw = self.rfile.read(length) if length > 0 else b"{}"
            if len(raw) != length:
                self._send_json({"error": "Incomplete request body"}, 400)
                return None
            try:
                parsed = json.loads(raw.decode("utf-8"))
            except Exception:
                self._send_json({"error": "Invalid JSON body"}, 400)
                return None
            if not isinstance(parsed, dict):
                self._send_json({"error": "JSON body must be an object"}, 400)
                return None
            return parsed

        def _check_honeypot(self, path: str) -> bool:
            client_ip = self.client_address[0]
            ua = self.headers.get("User-Agent", "")
            if state.is_ip_blocked(client_ip):
                self._send_json({"error": "Too many failed security checks; try again later"}, 429)
                return True
            if path in HONEYPOT_PATHS:
                state.record_security_event("honeypot_endpoint", client_ip, path, ua, block_sec=CANARY_LOCKOUT_SEC)
                self._send_json({"error": "Not found"}, 404)
                return True
            auth_hdr = self.headers.get("Authorization", "")
            if auth_hdr and state.is_canary_token(auth_hdr):
                state.record_security_event("canary_token", client_ip, path, ua, block_sec=CANARY_LOCKOUT_SEC)
                self._send_json({"error": "Unauthorized or revoked device"}, 401)
                return True
            return False

        def _require_device(self) -> Optional[Dict[str, Any]]:
            client_ip = self.client_address[0]
            ua = self.headers.get("User-Agent", "")
            if state.is_ip_blocked(client_ip):
                self._send_json({"error": "Too many failed security checks; try again later"}, 429)
                return None
            auth_hdr = self.headers.get("Authorization", "")
            if auth_hdr and state.is_canary_token(auth_hdr):
                state.record_security_event("canary_token", client_ip, urlparse(self.path).path, ua, block_sec=CANARY_LOCKOUT_SEC)
                self._send_json({"error": "Unauthorized or revoked device"}, 401)
                return None
            dev = state.authenticate_device(auth_hdr)
            if not dev:
                locked = state.record_auth_failure(client_ip, urlparse(self.path).path, ua)
                if locked:
                    self._send_json({"error": "Too many unauthorized attempts; temporarily blocked"}, 429)
                else:
                    self._send_json({"error": "Unauthorized or revoked device"}, 401)
                return None
            return dev

        def _require_loopback_admin(self) -> bool:
            if not _is_loopback_ip(self.client_address[0]):
                self._send_json({"error": "Desktop loopback access required"}, 403)
                return False
            if not _is_loopback_host_header(self.headers.get("Host", "")):
                self._send_json({"error": "Invalid loopback Host header"}, 403)
                return False
            fetch_site = self.headers.get("Sec-Fetch-Site", "")
            if fetch_site not in ("", "same-origin", "none"):
                self._send_json({"error": "Cross-site admin request rejected"}, 403)
                return False
            origin = self.headers.get("Origin", "")
            if origin:
                parsed_origin = urlsplit(origin)
                if parsed_origin.scheme != "http" or parsed_origin.netloc.lower() != self.headers.get("Host", "").lower():
                    self._send_json({"error": "Cross-origin admin request rejected"}, 403)
                    return False
            supplied = self.headers.get("X-NSCD-Admin-Token", "").strip()
            if not supplied or not hmac.compare_digest(supplied, state.admin_token):
                self._send_json({"error": "Valid X-NSCD-Admin-Token required"}, 403)
                return False
            return True

        def do_GET(self) -> None:
            parsed = urlparse(self.path)
            path = parsed.path
            qs = parse_qs(parsed.query)

            if self._check_honeypot(path):
                return

            if path == "/api/v1/health":
                eps = detect_lan_endpoints(state.bound_port, state.tunnel_url) if state.bound_port > 0 else []
                self._send_json({
                    "ok": True,
                    "protocol": "v1",
                    "service": "NSCloudDrive Companion API",
                    "pcName": state.pc_name,
                    "fullAccess": state.full_access,
                    "cryptoAvailable": HAS_CRYPTOGRAPHY,
                    "endpoints": eps,
                    "tunnelUrl": state.tunnel_url,
                    "canControlDrives": state.allow_drive_control,
                    "discoveryPort": DISCOVERY_PORT,
                    "capabilities": ["files", "delete", "move", "backups", "control", "lan-discovery", "canary-tripwire"],
                })
                return

            if path == "/api/v1/admin/security-events":
                if not self._require_loopback_admin():
                    return
                self._send_json(state.get_security_summary(include_events=True))
                return

            if path == "/api/v1/security/status":
                if not self._require_device():
                    return
                self._send_json(state.get_security_summary(include_events=False))
                return

            if path == "/api/v1/backups":
                if not self._require_device():
                    return
                folder = (qs.get("folder") or ["MobileBackups"])[0]
                try:
                    self._send_json(state.list_backups(subdir=folder))
                except ValueError as exc:
                    self._send_json({"error": str(exc)}, 400)
                return

            if path == "/api/v1/admin/control-queue":
                if not self._require_loopback_admin():
                    return
                with state.lock:
                    items = list(state.control_queue)
                    state.control_queue.clear()
                self._send_json({"commands": items})
                return

            if path.startswith("/api/v1/upload/status/"):
                dev = self._require_device()
                if not dev:
                    return
                uid = path[len("/api/v1/upload/status/"):].strip()
                with state.lock:
                    info = state.uploads.get(uid)
                    if not info:
                        self._send_json({"error": "Upload session not found"}, 404)
                        return
                    if info["deviceId"] != dev["id"]:
                        self._send_json({"error": "Upload belongs to another device"}, 403)
                        return
                    bw = int(info.get("bytesWritten", 0))
                    exp_sz = int(info.get("expectedSize", 0))
                self._send_json({"uploadId": uid, "bytesWritten": bw, "expectedSize": exp_sz})
                return

            if path == "/api/v1/pair/pending":
                if not self._require_loopback_admin():
                    return
                self._send_json({"pending": state.list_pending_pairings()})
                return

            if path.startswith("/api/v1/pair/status/"):
                pid = path[len("/api/v1/pair/status/"):].strip()
                code, body = state.get_pairing_status(pid)
                self._send_json(body, code)
                return

            if path == "/api/v1/devices":
                if not self._require_loopback_admin():
                    return
                self._send_json({"devices": state.list_devices_public()})
                return

            if path == "/api/v1/drives":
                if not self._require_device():
                    return
                self._send_json({"drives": state.get_drives()})
                return

            if path == "/api/v1/transfers":
                if not self._require_device():
                    return
                self._send_json({"transfers": state.transfers_provider()})
                return

            if path == "/api/v1/stats":
                if not self._require_device():
                    return
                self._send_json(state.get_stats())
                return

            if path == "/api/v1/shares":
                if not self._require_device():
                    return
                self._send_json({"shares": state.list_shares_public()})
                return

            if path == "/api/v1/files":
                if not self._require_device():
                    return
                drive_id = (qs.get("drive") or [""])[0]
                rel = (qs.get("path") or [""])[0]
                root = state.resolve_drive_root(drive_id)
                if not root:
                    self._send_json({"error": "Drive not found or not allowlisted"}, 404)
                    return
                target = resolve_contained_path(root, rel, full_access=state.is_full_access_drive(drive_id))
                if not target or not os.path.isdir(target) or _is_sensitive_subpath(target):
                    self._send_json({"error": "Directory not accessible"}, 400)
                    return
                entries = []
                try:
                    with os.scandir(target) as it:
                        for entry in it:
                            if _is_sensitive_subpath(entry.path):
                                continue
                            if not state.full_access and is_forbidden_folder(entry.path):
                                continue
                            try:
                                st = entry.stat(follow_symlinks=False)
                            except OSError:
                                continue
                            entries.append({
                                "name": entry.name,
                                "isDir": entry.is_dir(follow_symlinks=False),
                                "sizeBytes": 0 if entry.is_dir(follow_symlinks=False) else st.st_size,
                                "modifiedUtc": dt.datetime.fromtimestamp(st.st_mtime, dt.timezone.utc).isoformat().replace("+00:00", "Z"),
                            })
                except OSError:
                    self._send_json({"error": "Unable to read directory"}, 500)
                    return
                entries.sort(key=lambda e: (not e["isDir"], e["name"].lower()))
                self._send_json({"drive": drive_id, "path": rel, "entries": entries})
                return

            if path == "/api/v1/download":
                if not self._require_device():
                    return
                drive_id = (qs.get("drive") or [""])[0]
                rel = (qs.get("path") or [""])[0]
                root = state.resolve_drive_root(drive_id)
                if not root:
                    self._send_json({"error": "Drive not found or not allowlisted"}, 404)
                    return
                target = resolve_contained_path(root, rel, full_access=state.is_full_access_drive(drive_id))
                if not target or not os.path.isfile(target) or _is_sensitive_subpath(target):
                    self._send_json({"error": "File not found"}, 404)
                    return
                file_size = os.path.getsize(target)
                mime = mimetypes.guess_type(target)[0] or "application/octet-stream"
                range_hdr = self.headers.get("Range")
                start, end = 0, max(0, file_size - 1)
                status = 200
                if range_hdr and range_hdr.startswith("bytes=") and file_size > 0:
                    spec = range_hdr[6:].split(",")[0].strip()
                    m = re.match(r"^(\d*)-(\d*)$", spec)
                    if m:
                        s_txt, e_txt = m.group(1), m.group(2)
                        if not s_txt and not e_txt:
                            self.send_response(416)
                            self.send_header("Content-Range", f"bytes */{file_size}")
                            self.send_header("X-Content-Type-Options", "nosniff")
                            self.end_headers()
                            return
                        if s_txt:
                            start = int(s_txt)
                        if e_txt:
                            end = int(e_txt)
                        if not s_txt and e_txt:
                            suffix = int(e_txt)
                            if suffix == 0:
                                self.send_response(416)
                                self.send_header("Content-Range", f"bytes */{file_size}")
                                self.send_header("X-Content-Type-Options", "nosniff")
                                self.end_headers()
                                return
                            start = max(0, file_size - suffix)
                            end = file_size - 1
                        if start >= file_size or end < start:
                            self.send_response(416)
                            self.send_header("Content-Range", f"bytes */{file_size}")
                            self.send_header("X-Content-Type-Options", "nosniff")
                            self.end_headers()
                            return
                        end = min(end, file_size - 1)
                        status = 206

                to_send = 0 if file_size == 0 else (end - start + 1)
                self.send_response(status)
                self.send_header("Content-Type", mime)
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("Content-Length", str(to_send))
                self.send_header("Cache-Control", "no-store")
                self.send_header("X-Content-Type-Options", "nosniff")
                if status == 206:
                    self.send_header("Content-Range", f"bytes {start}-{end}/{file_size}")
                self.end_headers()
                if to_send > 0:
                    with open(target, "rb") as f:
                        f.seek(start)
                        remaining = to_send
                        while remaining > 0:
                            chunk = f.read(min(65536, remaining))
                            if not chunk:
                                break
                            self.wfile.write(chunk)
                            remaining -= len(chunk)
                            with state.lock:
                                state.bytes_sent += len(chunk)
                return

            self._send_json({"error": "Not found"}, 404)

        def do_POST(self) -> None:
            parsed = urlparse(self.path)
            path = parsed.path

            if self._check_honeypot(path):
                return

            if path == "/api/v1/health/prove":
                body = self._read_json()
                if body is None:
                    return
                device_id = str(body.get("deviceId", "")).strip()
                nonce = str(body.get("nonce", "")).strip()
                proof = state.prove_device_identity(device_id, nonce)
                if not proof:
                    state.record_auth_failure(self.client_address[0], path, self.headers.get("User-Agent", ""))
                    self._send_json({"error": "Unknown device or invalid nonce"}, 404)
                    return
                self._send_json({"ok": True, "proof": proof})
                return

            if path == "/api/v1/files/delete":
                if not self._require_device():
                    return
                body = self._read_json()
                if body is None:
                    return
                code, res = state.delete_path(str(body.get("drive", "")), str(body.get("path", "")))
                self._send_json(res, code)
                return

            if path == "/api/v1/files/move":
                if not self._require_device():
                    return
                body = self._read_json()
                if body is None:
                    return
                code, res = state.move_or_copy_path(
                    str(body.get("srcDrive", "")),
                    str(body.get("srcPath", "")),
                    str(body.get("dstDrive", "")),
                    str(body.get("dstPath", "")),
                    copy_only=bool(body.get("copyOnly", False)),
                    overwrite=bool(body.get("overwrite", False)),
                )
                self._send_json(res, code)
                return

            if path == "/api/v1/pair/start":
                if not self._require_loopback_admin():
                    return
                if not HAS_CRYPTOGRAPHY:
                    self._send_json({"error": "cryptography package required for X25519 pairing"}, 501)
                    return
                self._send_json(state.start_pairing())
                return

            if path == "/api/v1/pair/handshake":
                body = self._read_json()
                if body is None:
                    return
                raw_chal = body.get("qrChallenge")
                code, res = state.handshake(
                    str(body.get("pairingId", "")),
                    str(body.get("clientPubKey", "")),
                    str(body.get("pin", "")),
                    str(body.get("deviceName", "Mobile Device")),
                    str(body.get("mode", "pc-bridge")),
                    qr_challenge="" if raw_chal is None else str(raw_chal),
                )
                self._send_json(res, code)
                return

            if path == "/api/v1/pair/code":
                body = self._read_json()
                if body is None:
                    return
                code, res = state.handshake_by_code(
                    str(body.get("pairingCode", "")),
                    str(body.get("clientPubKey", "")),
                    str(body.get("deviceName", "Mobile Device")),
                    str(body.get("mode", "pc-bridge")),
                )
                self._send_json(res, code)
                return

            if path == "/api/v1/devices/self/revoke":
                dev = self._require_device()
                if not dev:
                    return
                state.revoke_device(dev["id"])
                self._send_json({"ok": True, "revoked": dev["id"]})
                return

            if path == "/api/v1/cache/clear":
                if not self._require_device():
                    return
                body = self._read_json()
                if body is None:
                    return
                scope = str(body.get("scope", "pc")).lower()
                try:
                    code, res = state.clear_cache(scope)
                except ValueError:
                    self._send_json({"error": "Invalid cache scope"}, 400)
                    return
                self._send_json(res, code)
                return

            if path == "/api/v1/shares":
                if not self._require_device():
                    return
                body = self._read_json()
                if body is None:
                    return
                drive_id = str(body.get("drive", ""))
                rel = str(body.get("path", ""))
                provider = str(body.get("provider", "companion"))
                ttl_hours = body.get("ttlHours", 24)
                if not isinstance(ttl_hours, int) or isinstance(ttl_hours, bool):
                    ttl_hours = 24
                if not rel or not is_safe_relative_path(rel, allow_empty=False):
                    self._send_json({"error": "Invalid share path"}, 400)
                    return
                if _is_sensitive_subpath(rel):
                    self._send_json({"error": "Invalid share path"}, 400)
                    return
                try:
                    created = state.create_share_link(drive_id, rel, provider=provider, ttl_hours=ttl_hours)
                except ValueError as exc:
                    self._send_json({"error": str(exc)}, 400)
                    return
                self._send_json({"share": created})
                return

            if path == "/api/v1/pair/approve":
                if not self._require_loopback_admin():
                    return
                body = self._read_json()
                if body is None:
                    return
                code, res = state.approve_pairing(str(body.get("pairingId", "")))
                self._send_json(res, code)
                return

            if path == "/api/v1/pair/deny":
                if not self._require_loopback_admin():
                    return
                body = self._read_json()
                if body is None:
                    return
                code, res = state.deny_pairing(str(body.get("pairingId", "")))
                self._send_json(res, code)
                return

            if path == "/api/v1/upload/init":
                dev = self._require_device()
                if not dev:
                    return
                body = self._read_json()
                if body is None:
                    return
                drive_id = str(body.get("drive", ""))
                rel = str(body.get("path", ""))
                expected_size = body.get("size")
                streaming_mode = bool(body.get("streaming", False))
                expected_sha = str(body.get("sha256", "")).strip().lower()
                if isinstance(expected_size, bool) or not isinstance(expected_size, int) or expected_size < 0 or expected_size > MAX_UPLOAD_BYTES:
                    self._send_json({"error": "Invalid size"}, 400)
                    return
                if not streaming_mode and not re.match(r"^[0-9a-f]{64}$", expected_sha):
                    self._send_json({"error": "Valid 64-char sha256 required"}, 400)
                    return
                if streaming_mode and expected_sha and not re.match(r"^[0-9a-f]{64}$", expected_sha):
                    self._send_json({"error": "Invalid optional sha256"}, 400)
                    return
                if not rel or rel.endswith(("/", "\\")):
                    self._send_json({"error": "Invalid destination path"}, 400)
                    return
                root = state.resolve_drive_root(drive_id)
                if not root:
                    self._send_json({"error": "Drive not found or not allowlisted"}, 404)
                    return
                dest = resolve_contained_path(root, rel, full_access=state.is_full_access_drive(drive_id))
                if not dest or os.path.isdir(dest) or _is_sensitive_subpath(dest):
                    self._send_json({"error": "Invalid destination path"}, 400)
                    return
                with state.lock:
                    state._prune_expired_locked()
                    if len(state.uploads) >= MAX_ACTIVE_UPLOADS:
                        self._send_json({"error": "Too many active uploads"}, 429)
                        return
                upload_id = str(uuid.uuid4())
                temp_path = os.path.join(state.upload_dir, f"{upload_id}.part")
                fd = os.open(temp_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
                os.close(fd)
                _chmod_private(temp_path, 0o600)
                with state.lock:
                    state.uploads[upload_id] = {
                        "deviceId": dev["id"],
                        "driveId": drive_id,
                        "rel": rel,
                        "tempPath": temp_path,
                        "expectedSize": expected_size,
                        "expectedSha256": expected_sha,
                        "streaming": streaming_mode,
                        "bytesWritten": 0,
                        "expiresAt": time.monotonic() + UPLOAD_TTL_SECONDS,
                        "lock": threading.Lock(),
                    }
                self._send_json({"uploadId": upload_id})
                return

            if path == "/api/v1/upload/cancel":
                dev = self._require_device()
                if not dev:
                    return
                body = self._read_json()
                if body is None:
                    return
                upload_id = str(body.get("uploadId", ""))
                with state.lock:
                    info = state.uploads.get(upload_id)
                    if not info:
                        self._send_json({"ok": True, "cancelled": False})
                        return
                    if info["deviceId"] != dev["id"]:
                        self._send_json({"error": "Upload belongs to another device"}, 403)
                        return
                with info["lock"]:
                    with state.lock:
                        popped = state.uploads.pop(upload_id, None)
                    if popped and os.path.isfile(popped["tempPath"]):
                        try:
                            os.unlink(popped["tempPath"])
                        except OSError:
                            pass
                self._send_json({"ok": True, "cancelled": bool(popped)})
                return

            if path == "/api/v1/upload/complete":
                dev = self._require_device()
                if not dev:
                    return
                body = self._read_json()
                if body is None:
                    return
                upload_id = str(body.get("uploadId", ""))
                with state.lock:
                    info = state.uploads.get(upload_id)
                    if not info:
                        self._send_json({"error": "Upload session not found"}, 404)
                        return
                    if info["deviceId"] != dev["id"]:
                        self._send_json({"error": "Upload belongs to another device"}, 403)
                        return
                with info["lock"]:
                    with state.lock:
                        popped = state.uploads.pop(upload_id, None)
                    if not popped or not os.path.isfile(popped["tempPath"]):
                        self._send_json({"error": "Upload session not found"}, 404)
                        return
                    temp_path = popped["tempPath"]
                    try:
                        actual_size = os.path.getsize(temp_path)
                        if actual_size != popped["expectedSize"]:
                            os.unlink(temp_path)
                            self._send_json({"error": "Size mismatch", "expected": popped["expectedSize"], "actual": actual_size}, 400)
                            return
                        h = hashlib.sha256()
                        with open(temp_path, "rb") as f:
                            for block in iter(lambda: f.read(65536), b""):
                                h.update(block)
                        actual_sha = h.hexdigest().lower()
                        if popped["expectedSha256"] and not hmac.compare_digest(actual_sha, popped["expectedSha256"]):
                            os.unlink(temp_path)
                            self._send_json({"error": "SHA-256 verification failed"}, 400)
                            return
                        # Re-validate containment immediately prior to move to defeat TOCTOU symlink swaps.
                        root = state.resolve_drive_root(popped["driveId"])
                        dest = resolve_contained_path(root, popped["rel"], full_access=state.is_full_access_drive(popped["driveId"])) if root else None
                        if not dest or os.path.isdir(dest) or _is_sensitive_subpath(dest):
                            os.unlink(temp_path)
                            self._send_json({"error": "Destination path is no longer allowed"}, 400)
                            return
                        _safe_replace_file(temp_path, dest)
                    except OSError:
                        if os.path.isfile(temp_path):
                            try:
                                os.unlink(temp_path)
                            except OSError:
                                pass
                        self._send_json({"error": "Failed to finalize uploaded file"}, 500)
                        return
                self._send_json({"ok": True, "sizeBytes": actual_size, "sha256": actual_sha})
                return

            if path.startswith("/api/v1/drives/") and path.endswith("/control"):
                dev = self._require_device()
                if not dev:
                    return
                if not state.allow_drive_control:
                    self._send_json({"error": "Remote drive control is disabled on host PC/Linux"}, 403)
                    return
                drive_id = path[len("/api/v1/drives/"):-len("/control")].strip("/")
                body = self._read_json()
                if body is None:
                    return
                action = str(body.get("action", "")).strip().lower()
                if action not in ("connect", "disconnect", "pause", "resume"):
                    self._send_json({"error": "Invalid action (expected connect|disconnect|pause|resume)"}, 400)
                    return
                if not drive_id or len(drive_id) > 128:
                    self._send_json({"error": "Invalid drive id"}, 400)
                    return
                cmd_id = str(uuid.uuid4())
                with state.lock:
                    if len(state.control_queue) >= 64:
                        state.control_queue.pop(0)
                    state.control_queue.append({
                        "id": cmd_id,
                        "driveId": drive_id,
                        "action": action,
                        "deviceId": dev["id"],
                        "deviceName": dev.get("name", "Mobile Device"),
                        "requestedAt": _now_iso(),
                    })
                self._send_json({"ok": True, "commandId": cmd_id, "driveId": drive_id, "action": action, "status": "queued"})
                return

            if path == "/api/v1/admin/sync-bundle":
                if not self._require_loopback_admin():
                    return
                body = self._read_json()
                if body is None:
                    return
                accounts = body.get("accounts")
                if not isinstance(accounts, list):
                    self._send_json({"error": "accounts list required"}, 400)
                    return
                try:
                    ttl = max(30, min(900, int(body.get("ttlSeconds", SYNC_KEY_TTL_SECONDS))))
                except (ValueError, TypeError):
                    ttl = SYNC_KEY_TTL_SECONDS
                with state.lock:
                    # Strictly in-memory only; wiped immediately after one-time E2EE fetch or TTL expiry.
                    state._e2ee_sync_bundle = {"accounts": accounts}
                    state._e2ee_sync_expires_at = time.monotonic() + ttl
                self._send_json({"ok": True, "count": len(accounts), "ttlSeconds": ttl})
                return

            if path == "/api/v1/sync/accounts":
                dev = self._require_device()
                if not dev:
                    return
                if dev.get("mode") != "e2ee-sync":
                    self._send_json({"error": "Device not approved for e2ee-sync mode"}, 403)
                    return
                with state.lock:
                    state._prune_expired_locked()
                    entry = state._sync_keys.pop(dev["id"], None)
                    mem_bundle = None
                    if state._e2ee_sync_bundle is not None and time.monotonic() <= state._e2ee_sync_expires_at:
                        mem_bundle = state._e2ee_sync_bundle
                    state._e2ee_sync_bundle = None
                    state._e2ee_sync_expires_at = 0.0
                if not entry:
                    self._send_json({"error": "One-time sync bundle already consumed or unavailable"}, 410)
                    return
                key, _exp = entry
                bundle = mem_bundle if mem_bundle is not None else state.sync_bundle_provider()
                self._send_json({"envelope": encrypt_envelope(key, bundle, purpose="sync")})
                return

            self._send_json({"error": "Not found"}, 404)

        def do_PUT(self) -> None:
            parsed = urlparse(self.path)
            if parsed.path != "/api/v1/upload/chunk":
                self._send_json({"error": "Not found"}, 404)
                return
            dev = self._require_device()
            if not dev:
                return
            qs = parse_qs(parsed.query)
            upload_id = (qs.get("uploadId") or [""])[0]
            try:
                offset = int((qs.get("offset") or ["0"])[0])
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self._send_json({"error": "Invalid offset or Content-Length"}, 400)
                return
            if offset < 0 or length < 0 or length > MAX_CHUNK_BYTES:
                self._send_json({"error": "Invalid chunk bounds"}, 400)
                return
            with state.lock:
                info = state.uploads.get(upload_id)
            if not info:
                self._send_json({"error": "Upload session not found"}, 404)
                return
            if info["deviceId"] != dev["id"]:
                self._send_json({"error": "Upload belongs to another device"}, 403)
                return
            with info["lock"]:
                if not os.path.isfile(info["tempPath"]):
                    self._send_json({"error": "Upload session not found"}, 404)
                    return
                if offset + length > info["expectedSize"]:
                    self._send_json({"error": "Chunk exceeds declared file size"}, 400)
                    return
                chunk = self.rfile.read(length)
                if len(chunk) != length:
                    self._send_json({"error": "Truncated upload chunk"}, 400)
                    return
                with open(info["tempPath"], "r+b") as f:
                    f.seek(offset)
                    f.write(chunk)
                with state.lock:
                    info["bytesWritten"] = max(info["bytesWritten"], offset + len(chunk))
                    info["expiresAt"] = time.monotonic() + UPLOAD_TTL_SECONDS
                    state.bytes_received += len(chunk)
                bw = info["bytesWritten"]
            self._send_json({"ok": True, "bytesWritten": bw})

        def do_DELETE(self) -> None:
            parsed = urlparse(self.path)
            if parsed.path.startswith("/api/v1/shares/"):
                if not self._require_device():
                    return
                share_id = parsed.path[len("/api/v1/shares/"):].strip()
                if state.revoke_share(share_id):
                    self._send_json({"ok": True, "revoked": share_id})
                else:
                    self._send_json({"error": "Share link not found"}, 404)
                return
            if parsed.path.startswith("/api/v1/devices/"):
                if not self._require_loopback_admin():
                    return
                device_id = parsed.path[len("/api/v1/devices/"):].strip()
                if state.revoke_device(device_id):
                    self._send_json({"ok": True, "revoked": device_id})
                else:
                    self._send_json({"error": "Device not found"}, 404)
                return
            self._send_json({"error": "Not found"}, 404)

    return CompanionHandler


def start_lan_discovery_beacon(state: CompanionState, discovery_port: int = DISCOVERY_PORT) -> Optional[threading.Event]:
    """Read-only, rate-limited LAN UDP discovery responder (zero tokens, secrets, or tunnel URLs)."""
    stop_event = threading.Event()
    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(("0.0.0.0", discovery_port))
        sock.settimeout(0.5)
    except OSError:
        return None

    rate_buckets: Dict[str, List[float]] = {}

    def _serve() -> None:
        try:
            while not stop_event.is_set():
                try:
                    data, addr = sock.recvfrom(256)
                except socket.timeout:
                    continue
                except OSError:
                    break
                if data.strip() != DISCOVERY_MAGIC:
                    continue
                src_ip = addr[0]
                now_m = time.monotonic()
                if len(rate_buckets) > 128:
                    for ip_k in list(rate_buckets.keys()):
                        kept = [t for t in rate_buckets[ip_k] if now_m - t <= 10.0]
                        if kept:
                            rate_buckets[ip_k] = kept
                        else:
                            rate_buckets.pop(ip_k, None)
                hist = [t for t in rate_buckets.get(src_ip, []) if now_m - t <= 10.0]
                if len(hist) >= 5:
                    continue
                hist.append(now_m)
                rate_buckets[src_ip] = hist
                if state.bound_port <= 0:
                    continue
                eps = detect_lan_endpoints(state.bound_port, "")
                payload = json.dumps({
                    "service": "nscd-companion",
                    "v": 1,
                    "pcName": state.pc_name,
                    "port": state.bound_port,
                    "endpoints": eps,
                }, separators=(",", ":")).encode("utf-8")
                try:
                    sock.sendto(payload, addr)
                except OSError:
                    pass
        finally:
            try:
                sock.close()
            except OSError:
                pass

    t = threading.Thread(target=_serve, daemon=True, name="nscd-lan-discovery")
    t.start()
    return stop_event


def create_companion_server(state: CompanionState, host: str = "127.0.0.1", port: int = 0) -> ThreadingHTTPServer:
    handler_cls = make_companion_handler(state)
    server = ThreadingHTTPServer((host, port), handler_cls)
    server.daemon_threads = True
    state.bound_port = server.server_address[1]
    return server


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser(description="NS Cloud Drive Companion API Server")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--data-dir", required=True)
    parser.add_argument("--allow", action="append", default=[])
    parser.add_argument("--tunnel-url", default="")
    parser.add_argument("--pc-name", default="")
    parser.add_argument("--full-access", action="store_true")
    parser.add_argument("--relay", action="store_true")
    parser.add_argument("--allow-drive-control", action="store_true")
    parser.add_argument("--accounts-json", default="")
    args = parser.parse_args()

    def _load_accounts() -> List[Dict[str, Any]]:
        if not args.accounts_json or not os.path.isfile(args.accounts_json):
            return []
        try:
            with open(args.accounts_json, "r", encoding="utf-8-sig") as f:
                data = json.load(f)
            return data if isinstance(data, list) else []
        except (OSError, ValueError):
            return []

    st = CompanionState(
        args.data_dir,
        allowed_folders=args.allow,
        accounts_provider=_load_accounts,
        sync_bundle_provider=lambda: {"accounts": _load_accounts()},
        tunnel_url=args.tunnel_url,
        pc_name=args.pc_name,
        full_access=args.full_access,
        register_relay=args.relay,
        allow_drive_control=args.allow_drive_control,
    )
    srv = create_companion_server(st, args.host, args.port)
    beacon_stop = None
    if args.host not in ("127.0.0.1", "localhost", "::1"):
        beacon_stop = start_lan_discovery_beacon(st, DISCOVERY_PORT)
    print(f"COMPANION_LISTENING http://{args.host}:{st.bound_port}", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        if beacon_stop is not None:
            beacon_stop.set()
        srv.server_close()
