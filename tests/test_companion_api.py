import hashlib
import http.client
import json
import os
import pathlib
import sys
import tempfile
import threading
import time
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]
COMP_DIR = REPO_ROOT / "src" / "companion"
if str(COMP_DIR) not in sys.path:
    sys.path.insert(0, str(COMP_DIR))

import companion_server as cs

if cs.HAS_CRYPTOGRAPHY:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey


class CompanionApiTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.data_dir = os.path.join(self.tmp.name, "data")
        self.shared_dir = os.path.join(self.tmp.name, "shared_pc")
        self.secret_dir = os.path.join(self.tmp.name, "NSCloudDrive", "credentials")
        os.makedirs(self.shared_dir, exist_ok=True)
        os.makedirs(self.secret_dir, exist_ok=True)
        with open(os.path.join(self.shared_dir, "hello.txt"), "wb") as f:
            f.write(b"0123456789ABCDEF")
        with open(os.path.join(self.secret_dir, "token.xml"), "wb") as f:
            f.write(b"TOP_SECRET")

        self.state = cs.CompanionState(
            data_dir=self.data_dir,
            allowed_folders=[self.shared_dir, self.secret_dir],
            sync_bundle_provider=lambda: {"accounts": [{"id": "gd1", "provider": "gdrive"}]},
        )
        self.server = cs.create_companion_server(self.state, "127.0.0.1", 0)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)
        self.tmp.cleanup()

    def admin_headers(self, extra=None):
        hdrs = {
            "X-NSCD-Admin-Token": self.state.admin_token,
            "Content-Type": "application/json",
        }
        if extra:
            hdrs.update(extra)
        return hdrs

    def req(self, method, path, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request(method, path, body=body, headers=headers or {})
        resp = conn.getresponse()
        data = resp.read()
        hdrs = {k.lower(): v for k, v in resp.getheaders()}
        conn.close()
        return resp.status, hdrs, data

    def _pair_device(self, mode="pc-bridge", name="Pixel 9"):
        code, _, raw = self.req("POST", "/api/v1/pair/start", b"{}", self.admin_headers())
        self.assertEqual(code, 200)
        start = json.loads(raw)
        qr = start["qrPayload"]
        # Ensure zero secrets or PIN in QR payload
        self.assertNotIn("token", qr)
        self.assertNotIn("cookie", qr)
        self.assertNotIn("pin", qr)

        client_priv = X25519PrivateKey.generate()
        client_pub_b64 = cs._b64u_encode(
            client_priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
        )
        hs_body = json.dumps({
            "pairingId": start["pairingId"],
            "clientPubKey": client_pub_b64,
            "pin": start["pin"],
            "deviceName": name,
            "mode": mode,
        }).encode("utf-8")
        code, _, _ = self.req("POST", "/api/v1/pair/handshake", hs_body, {"Content-Type": "application/json"})
        self.assertEqual(code, 200)

        code, _, _ = self.req(
            "POST",
            "/api/v1/pair/approve",
            json.dumps({"pairingId": start["pairingId"]}).encode("utf-8"),
            self.admin_headers(),
        )
        self.assertEqual(code, 200)

        code, _, status_raw = self.req("GET", f"/api/v1/pair/status/{start['pairingId']}")
        self.assertEqual(code, 200)
        st_data = json.loads(status_raw)
        self.assertEqual(st_data["status"], "approved")

        shared_key = cs.derive_session_key(client_priv, qr["serverPubKey"], start["pairingId"])
        grant = cs.decrypt_envelope(shared_key, st_data["envelope"], expected_purpose="grant")

        # Verify AAD purpose separation: grant envelope must fail when opened as sync
        with self.assertRaises(Exception):
            cs.decrypt_envelope(shared_key, st_data["envelope"], expected_purpose="sync")

        # Replay check: second status read must NOT return envelope again
        code2, _, status_raw2 = self.req("GET", f"/api/v1/pair/status/{start['pairingId']}")
        self.assertEqual(code2, 200)
        self.assertNotIn("envelope", json.loads(status_raw2))

        return grant["deviceId"], grant["token"], shared_key

    def test_health_and_forbidden_folders(self):
        code, _, raw = self.req("GET", "/api/v1/health")
        self.assertEqual(code, 200)
        self.assertTrue(json.loads(raw)["ok"])
        roots = list(self.state.allowed_folders.values())
        self.assertEqual(len(roots), 1)
        self.assertTrue(cs.is_forbidden_folder(self.secret_dir))
        self.assertTrue(cs.is_forbidden_folder("/etc"))
        self.assertTrue(cs.is_forbidden_folder("/root/.ssh"))
        self.assertTrue(cs.is_forbidden_folder("C:\\Windows\\System32"))
        self.assertTrue(cs.is_forbidden_folder("D:\\Windows\\System32"))
        self.assertTrue(cs.is_forbidden_folder("/home/user/.config/ns-clouddrive/config"))
        self.assertTrue(cs.is_forbidden_folder("/home/user/.local/share/ns-clouddrive/state"))
        self.assertFalse(cs.is_safe_relative_path("../secret.txt"))
        self.assertFalse(cs.is_safe_relative_path("/etc/passwd"))

    def test_admin_auth_and_csrf_guards(self):
        # Missing admin token must be rejected
        code, _, _ = self.req("POST", "/api/v1/pair/start", b"{}", {"Content-Type": "application/json"})
        self.assertEqual(code, 403)
        code, _, _ = self.req("GET", "/api/v1/devices")
        self.assertEqual(code, 403)
        # Cross-origin admin request must be rejected even with token
        code, _, _ = self.req(
            "POST",
            "/api/v1/pair/start",
            b"{}",
            self.admin_headers({"Origin": "http://evil.invalid"}),
        )
        self.assertEqual(code, 403)
        # Cross-site Sec-Fetch-Site must be rejected even with token
        code, _, _ = self.req(
            "POST",
            "/api/v1/pair/start",
            b"{}",
            self.admin_headers({"Sec-Fetch-Site": "cross-site"}),
        )
        self.assertEqual(code, 403)

    def test_unauthenticated_drives_rejected(self):
        code, _, _ = self.req("GET", "/api/v1/drives")
        self.assertEqual(code, 401)

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_x25519_pairing_pin_lockout_and_revocation(self):
        # Low-order X25519 public key (all-zeros) must be rejected
        server_priv = X25519PrivateKey.generate()
        zero_pub = cs._b64u_encode(b"\x00" * 32)
        with self.assertRaises(ValueError):
            cs.derive_session_key(server_priv, zero_pub, "pair-zero")

        # Wrong PIN lockout test
        _, _, raw = self.req("POST", "/api/v1/pair/start", b"{}", self.admin_headers())
        st = json.loads(raw)
        cpriv = X25519PrivateKey.generate()
        cpub = cs._b64u_encode(cpriv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw))
        bad_pin = "000000" if st["pin"] != "000000" else "999999"
        for i in range(5):
            code, _, _ = self.req(
                "POST",
                "/api/v1/pair/handshake",
                json.dumps({"pairingId": st["pairingId"], "clientPubKey": cpub, "pin": bad_pin, "deviceName": "Bad"}).encode("utf-8"),
                {"Content-Type": "application/json"},
            )
            self.assertEqual(code, 403 if i < 4 else 429)

        # Valid pairing + instant HTTP revocation
        device_id, token, _ = self._pair_device(mode="pc-bridge", name="Test Phone")
        auth = {"Authorization": f"Bearer {token}"}
        disk_text = pathlib.Path(self.state.devices_file).read_text(encoding="utf-8")
        self.assertNotIn(token, disk_text)

        code, _, drives_raw = self.req("GET", "/api/v1/drives", headers=auth)
        self.assertEqual(code, 200)
        self.assertEqual(len(json.loads(drives_raw)["drives"]), 1)

        code, _, _ = self.req("DELETE", f"/api/v1/devices/{device_id}", headers=self.admin_headers())
        self.assertEqual(code, 200)
        code, _, _ = self.req("GET", "/api/v1/drives", headers=auth)
        self.assertEqual(code, 401)

        # External disk revocation (simulating Desktop Remove-CompanionPairedDevice) must live-reload immediately
        device_id2, token2, _ = self._pair_device(mode="pc-bridge", name="Second Phone")
        auth2 = {"Authorization": f"Bearer {token2}"}
        code, _, _ = self.req("GET", "/api/v1/drives", headers=auth2)
        self.assertEqual(code, 200)
        time.sleep(0.02)
        data = json.loads(pathlib.Path(self.state.devices_file).read_text(encoding="utf-8"))
        data.pop(device_id2, None)
        pathlib.Path(self.state.devices_file).write_text(json.dumps(data), encoding="utf-8")
        code, _, _ = self.req("GET", "/api/v1/drives", headers=auth2)
        self.assertEqual(code, 401)

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_files_traversal_range_download_and_chunked_upload(self):
        _, token, _ = self._pair_device(mode="pc-bridge", name="Uploader")
        _, other_token, _ = self._pair_device(mode="pc-bridge", name="Other")
        auth = {"Authorization": f"Bearer {token}"}
        other_auth = {"Authorization": f"Bearer {other_token}"}

        code, _, raw = self.req("GET", "/api/v1/files?drive=pc_1&path=", headers=auth)
        self.assertEqual(code, 200)
        names = [e["name"] for e in json.loads(raw)["entries"]]
        self.assertIn("hello.txt", names)

        # Traversal rejected
        code, _, _ = self.req("GET", "/api/v1/files?drive=pc_1&path=../NSCloudDrive", headers=auth)
        self.assertEqual(code, 400)

        # Range download (206 Partial Content + nosniff)
        code, hdrs, body = self.req("GET", "/api/v1/download?drive=pc_1&path=hello.txt", headers={**auth, "Range": "bytes=2-5"})
        self.assertEqual(code, 206)
        self.assertEqual(body, b"2345")
        self.assertEqual(hdrs["content-range"], "bytes 2-5/16")
        self.assertEqual(hdrs["x-content-type-options"], "nosniff")

        # Empty range bytes=- rejected with 416
        code, _, _ = self.req("GET", "/api/v1/download?drive=pc_1&path=hello.txt", headers={**auth, "Range": "bytes=-"})
        self.assertEqual(code, 416)

        # Bool size rejected at upload/init
        code, _, _ = self.req(
            "POST",
            "/api/v1/upload/init",
            json.dumps({"drive": "pc_1", "path": "bad.bin", "size": True, "sha256": "a" * 64}).encode("utf-8"),
            {**auth, "Content-Type": "application/json"},
        )
        self.assertEqual(code, 400)

        # Chunked upload with SHA-256 verification & ownership enforcement
        payload = b"NSCloudDrive-Mobile-Chunked-Upload-Test-Payload!"
        sha = hashlib.sha256(payload).hexdigest()
        code, _, init_raw = self.req(
            "POST",
            "/api/v1/upload/init",
            json.dumps({"drive": "pc_1", "path": "nested/uploaded.bin", "size": len(payload), "sha256": sha}).encode("utf-8"),
            {**auth, "Content-Type": "application/json"},
        )
        self.assertEqual(code, 200)
        uid = json.loads(init_raw)["uploadId"]
        mid = len(payload) // 2

        # Another paired device must NOT be able to write chunks or finalize this upload
        c_bad, _, _ = self.req("PUT", f"/api/v1/upload/chunk?uploadId={uid}&offset=0", payload[:mid], other_auth)
        self.assertEqual(c_bad, 403)
        comp_bad, _, _ = self.req("POST", "/api/v1/upload/complete", json.dumps({"uploadId": uid}).encode("utf-8"), {**other_auth, "Content-Type": "application/json"})
        self.assertEqual(comp_bad, 403)

        c1, _, _ = self.req("PUT", f"/api/v1/upload/chunk?uploadId={uid}&offset=0", payload[:mid], auth)
        c2, _, _ = self.req("PUT", f"/api/v1/upload/chunk?uploadId={uid}&offset={mid}", payload[mid:], auth)
        self.assertEqual((c1, c2), (200, 200))
        code, _, comp_raw = self.req("POST", "/api/v1/upload/complete", json.dumps({"uploadId": uid}).encode("utf-8"), {**auth, "Content-Type": "application/json"})
        self.assertEqual(code, 200)
        self.assertEqual(json.loads(comp_raw)["sha256"], sha)
        self.assertEqual(pathlib.Path(self.shared_dir, "nested", "uploaded.bin").read_bytes(), payload)

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_e2ee_sync_bundle_one_time_delivery(self):
        _, token, shared_key = self._pair_device(mode="e2ee-sync", name="My Android")
        auth = {"Authorization": f"Bearer {token}"}
        code, _, raw = self.req("POST", "/api/v1/sync/accounts", b"{}", auth)
        self.assertEqual(code, 200)
        bundle = cs.decrypt_envelope(shared_key, json.loads(raw)["envelope"], expected_purpose="sync")
        self.assertEqual(bundle["accounts"][0]["id"], "gd1")
        # Second call must be rejected (one-time delivery)
        code2, _, _ = self.req("POST", "/api/v1/sync/accounts", b"{}", auth)
        self.assertEqual(code2, 410)

    def test_pairing_ttl_expiry(self):
        if not cs.HAS_CRYPTOGRAPHY:
            self.skipTest("cryptography package not installed")
        self.state.pairing_ttl_sec = 0.01
        st = self.state.start_pairing()
        time.sleep(0.05)
        code, _, _ = self.req("GET", f"/api/v1/pair/status/{st['pairingId']}")
        self.assertEqual(code, 410)

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_eight_letter_code_pairing_self_revoke_cache_stats_and_shares(self):
        cpriv = X25519PrivateKey.generate()
        cpub = cs._b64u_encode(cpriv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw))

        # No active pairing session open -> random 8-letter code MUST fail closed (404)
        code, _, _ = self.req(
            "POST", "/api/v1/pair/code",
            json.dumps({"pairingCode": "ABCD-EFGH", "clientPubKey": cpub, "deviceName": "Rogue"}).encode("utf-8"),
            {"Content-Type": "application/json"},
        )
        self.assertEqual(code, 404)

        # Open pairing session on Desktop -> valid 8-letter code succeeds (pending_approval)
        _, _, raw = self.req("POST", "/api/v1/pair/start", b"{}", self.admin_headers())
        start = json.loads(raw)
        self.assertRegex(start["pairingCode"], r"^[A-Z]{4}-[A-Z]{4}$")
        self.assertNotIn("pairingCode", start["qrPayload"])

        code, _, hs_raw = self.req(
            "POST", "/api/v1/pair/code",
            json.dumps({"pairingCode": start["pairingCode"].lower(), "clientPubKey": cpub, "deviceName": "My Phone", "mode": "pc-bridge"}).encode("utf-8"),
            {"Content-Type": "application/json"},
        )
        self.assertEqual(code, 200)
        hs = json.loads(hs_raw)
        self.assertEqual(hs["status"], "pending_approval")
        self.assertEqual(hs["serverPubKey"], start["qrPayload"]["serverPubKey"])
        self.assertEqual(hs["endpoints"], start["qrPayload"]["endpoints"])

        # Approve on Desktop and retrieve grant
        code, _, _ = self.req("POST", "/api/v1/pair/approve", json.dumps({"pairingId": start["pairingId"]}).encode("utf-8"), self.admin_headers())
        self.assertEqual(code, 200)
        _, _, st_raw = self.req("GET", f"/api/v1/pair/status/{start['pairingId']}")
        shared_key = cs.derive_session_key(cpriv, hs["serverPubKey"], start["pairingId"])
        grant = cs.decrypt_envelope(shared_key, json.loads(st_raw)["envelope"], expected_purpose="grant")
        auth = {"Authorization": f"Bearer {grant['token']}"}

        # Stats, cache clear, and monitored revocable share links
        code, _, stats_raw = self.req("GET", "/api/v1/stats", headers=auth)
        self.assertEqual(code, 200)
        self.assertIn("bytesSent", json.loads(stats_raw))

        code, _, clr_raw = self.req("POST", "/api/v1/cache/clear", json.dumps({"scope": "pc"}).encode("utf-8"), {**auth, "Content-Type": "application/json"})
        self.assertEqual(code, 200)
        self.assertTrue(json.loads(clr_raw)["ok"])

        code, _, srv_raw = self.req("POST", "/api/v1/cache/clear", json.dumps({"scope": "server"}).encode("utf-8"), {**auth, "Content-Type": "application/json"})
        self.assertEqual(code, 501)
        self.assertFalse(json.loads(srv_raw)["ok"])

        code, _, _ = self.req("POST", "/api/v1/shares", json.dumps({"drive": "evil_drive", "path": "hello.txt", "provider": "companion"}).encode("utf-8"), {**auth, "Content-Type": "application/json"})
        self.assertEqual(code, 400)
        code, _, _ = self.req("POST", "/api/v1/shares", json.dumps({"drive": "pc_1", "path": "hello.txt", "provider": "unknown_cloud"}).encode("utf-8"), {**auth, "Content-Type": "application/json"})
        self.assertEqual(code, 400)

        code, _, sh_raw = self.req("POST", "/api/v1/shares", json.dumps({"drive": "pc_1", "path": "hello.txt", "provider": "companion", "ttlHours": 12}).encode("utf-8"), {**auth, "Content-Type": "application/json"})
        self.assertEqual(code, 200)
        share_obj = json.loads(sh_raw)["share"]
        self.assertIn("#k=", share_obj["previewUrl"])
        self.assertNotIn("?k=", share_obj["previewUrl"])
        self.assertTrue(share_obj["previewOnly"])
        share_id = share_obj["id"]
        code, _, del_raw = self.req("DELETE", f"/api/v1/shares/{share_id}", headers=auth)
        self.assertEqual(code, 200)
        self.assertTrue(json.loads(del_raw)["ok"])

        # Mobile self-revocation must invalidate token immediately
        code, _, _ = self.req("POST", "/api/v1/devices/self/revoke", b"{}", auth)
        self.assertEqual(code, 200)
        code, _, _ = self.req("GET", "/api/v1/stats", headers=auth)
        self.assertEqual(code, 401)

    def test_qr_encoder_pending_list_and_sensitive_subpath_guard(self):
        from src.companion import qr_encoder

        payload = '{"v":1,"pairingId":"abc","serverPubKey":"' + "A" * 43 + '","endpoints":["http://192.168.1.5:54321"],"pcName":"My PC"}'
        mat = qr_encoder.encode_qr_matrix(payload)
        size = len(mat)
        self.assertGreaterEqual(size, 45)  # Version >= 7 for typical pairing payload
        self.assertEqual(size, len(mat[0]))
        # Timing pattern at (8, 6) must NOT be overwritten by format bit 8; (8, 7) holds format bit 8!
        self.assertTrue(mat[8][6])
        # Copy 1 & Copy 2 format bits 0..14 must be consistent (bit 8 is at (8,7) and (size-7,8))
        self.assertEqual(mat[8][7], mat[size - 7][8])
        # Verify alignment pattern center at (6, mid) is drawn (dark 1x1 center surrounded by light 3x3 ring)
        ver = (size - 17) // 4
        align = qr_encoder._VERSION_SPECS_M[ver][6]
        self.assertGreaterEqual(len(align), 3)
        mid = align[1]
        self.assertTrue(mat[6][mid])
        self.assertFalse(mat[6][mid - 1])
        self.assertFalse(mat[6][mid + 1])

        # Full-access sensitive subpath guard must always block credentials & .ssh
        self.assertTrue(cs._is_sensitive_subpath(r"C:\Users\alice\.ssh\id_rsa"))
        self.assertTrue(cs._is_sensitive_subpath(r"C:\Users\alice\AppData\Local\NSCloudDrive\credentials\google.xml"))
        self.assertFalse(cs._is_sensitive_subpath(r"C:\Users\alice\Pictures\photo.jpg"))

        # Pending pairing endpoint requires admin token
        code, _, _ = self.req("GET", "/api/v1/pair/pending")
        self.assertEqual(code, 403)
        code, _, raw = self.req("GET", "/api/v1/pair/pending", headers=self.admin_headers())
        self.assertEqual(code, 200)
        self.assertIn("pending", json.loads(raw))

        # Verify resolve_contained_path with full_access=True blocks .ssh & credentials on writes/reads
        import shutil
        fake_root = tempfile.mkdtemp(prefix="nscd_fa_")
        try:
            self.assertIsNotNone(cs.resolve_contained_path(fake_root, "normal/file.txt", full_access=True))
            self.assertIsNone(cs.resolve_contained_path(fake_root, ".ssh/authorized_keys", full_access=True))
            self.assertIsNone(cs.resolve_contained_path(fake_root, "NSCloudDrive/credentials/google.xml", full_access=True))
        finally:
            shutil.rmtree(fake_root, ignore_errors=True)

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_qr_challenge_direct_handshake_without_pin(self):
        code, _, raw = self.req("POST", "/api/v1/pair/start", b"{}", self.admin_headers())
        self.assertEqual(code, 200)
        start = json.loads(raw)
        qr = start["qrPayload"]
        self.assertIn("qrChallenge", qr)
        self.assertNotIn("pin", qr)
        self.assertNotIn("pairingCode", qr)
        self.assertNotIn("token", qr)

        cpriv = X25519PrivateKey.generate()
        cpub = cs._b64u_encode(cpriv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw))

        # Wrong qrChallenge must be rejected with 403
        code_bad, _, _ = self.req(
            "POST",
            "/api/v1/pair/handshake",
            json.dumps({
                "pairingId": start["pairingId"],
                "clientPubKey": cpub,
                "qrChallenge": "INVALID_CHALLENGE_1234",
                "deviceName": "Spy",
                "mode": "pc-bridge",
            }).encode("utf-8"),
            {"Content-Type": "application/json"},
        )
        self.assertEqual(code_bad, 403)

        # Valid qrChallenge pairs directly WITHOUT pin, still awaiting Desktop Allow!
        code_ok, _, hs_raw = self.req(
            "POST",
            "/api/v1/pair/handshake",
            json.dumps({
                "pairingId": start["pairingId"],
                "clientPubKey": cpub,
                "qrChallenge": qr["qrChallenge"],
                "deviceName": "My Phone",
                "mode": "pc-bridge",
            }).encode("utf-8"),
            {"Content-Type": "application/json"},
        )
        self.assertEqual(code_ok, 200)
        self.assertEqual(json.loads(hs_raw)["status"], "pending_approval")

        # Must appear in /api/v1/pair/pending
        code_p, _, p_raw = self.req("GET", "/api/v1/pair/pending", headers=self.admin_headers())
        self.assertEqual(code_p, 200)
        pend_list = json.loads(p_raw)["pending"]
        self.assertEqual(len(pend_list), 1)
        self.assertEqual(pend_list[0]["pairingId"], start["pairingId"])

        # Token must NOT be issued before Desktop Approve
        code_s, _, s_raw = self.req("GET", f"/api/v1/pair/status/{start['pairingId']}")
        self.assertEqual(code_s, 200)
        self.assertEqual(json.loads(s_raw)["status"], "pending_approval")
        self.assertNotIn("envelope", json.loads(s_raw))

        # Approve and decrypt grant
        code_a, _, _ = self.req(
            "POST",
            "/api/v1/pair/approve",
            json.dumps({"pairingId": start["pairingId"]}).encode("utf-8"),
            self.admin_headers(),
        )
        self.assertEqual(code_a, 200)
        code_s2, _, s2_raw = self.req("GET", f"/api/v1/pair/status/{start['pairingId']}")
        self.assertEqual(code_s2, 200)
        shared_key = cs.derive_session_key(cpriv, qr["serverPubKey"], start["pairingId"])
        grant = cs.decrypt_envelope(shared_key, json.loads(s2_raw)["envelope"], expected_purpose="grant")
        self.assertTrue(grant["token"].startswith("nscd_dev_"))

    def test_streaming_upload_status_cancel_and_health_endpoints(self):
        _, token, _ = self._pair_device(mode="pc-bridge", name="Stream Phone")
        auth = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}

        # Health includes endpoints list
        code, _, h_raw = self.req("GET", "/api/v1/health")
        self.assertEqual(code, 200)
        h = json.loads(h_raw)
        self.assertIsInstance(h.get("endpoints"), list)

        # Streaming upload without pre-hashed sha256 (for 100 GB+ files)
        payload = b"hello streaming 100gb-ready world!"
        code, _, init_raw = self.req(
            "POST",
            "/api/v1/upload/init",
            json.dumps({"drive": "pc_1", "path": "streamed.txt", "size": len(payload), "sha256": "", "streaming": True}).encode("utf-8"),
            auth,
        )
        self.assertEqual(code, 200)
        uid = json.loads(init_raw)["uploadId"]

        code, _, _ = self.req("PUT", f"/api/v1/upload/chunk?uploadId={uid}&offset=0", payload[:10], {"Authorization": f"Bearer {token}"})
        self.assertEqual(code, 200)

        code, _, st_raw = self.req("GET", f"/api/v1/upload/status/{uid}", headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(code, 200)
        self.assertEqual(json.loads(st_raw)["bytesWritten"], 10)

        code, _, _ = self.req("PUT", f"/api/v1/upload/chunk?uploadId={uid}&offset=10", payload[10:], {"Authorization": f"Bearer {token}"})
        self.assertEqual(code, 200)

        code, _, done_raw = self.req("POST", "/api/v1/upload/complete", json.dumps({"uploadId": uid}).encode("utf-8"), auth)
        self.assertEqual(code, 200)
        done = json.loads(done_raw)
        self.assertEqual(done["sha256"], hashlib.sha256(payload).hexdigest())

        # Cancel cleans up partial session immediately
        code, _, init2 = self.req(
            "POST",
            "/api/v1/upload/init",
            json.dumps({"drive": "pc_1", "path": "abort.bin", "size": 100, "sha256": "", "streaming": True}).encode("utf-8"),
            auth,
        )
        uid2 = json.loads(init2)["uploadId"]
        code, _, c_raw = self.req("POST", "/api/v1/upload/cancel", json.dumps({"uploadId": uid2}).encode("utf-8"), auth)
        self.assertEqual(code, 200)
        self.assertTrue(json.loads(c_raw)["cancelled"])
        code, _, _ = self.req("GET", f"/api/v1/upload/status/{uid2}", headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(code, 404)

    def test_drive_control_queue_permission_guard(self):
        _, token, _ = self._pair_device(mode="pc-bridge", name="Control Phone")
        auth = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}

        # Disabled by default -> 403
        code, _, _ = self.req("POST", "/api/v1/drives/gdrive_1/control", json.dumps({"action": "pause"}).encode("utf-8"), auth)
        self.assertEqual(code, 403)

        # Enabled -> accepts valid actions, rejects invalid, drains on loopback admin
        self.state.allow_drive_control = True
        code, _, _ = self.req("POST", "/api/v1/drives/gdrive_1/control", json.dumps({"action": "nuke"}).encode("utf-8"), auth)
        self.assertEqual(code, 400)

        code, _, res_raw = self.req("POST", "/api/v1/drives/gdrive_1/control", json.dumps({"action": "pause"}).encode("utf-8"), auth)
        self.assertEqual(code, 200)
        self.assertEqual(json.loads(res_raw)["status"], "queued")

        # Non-admin device cannot drain control queue
        code, _, _ = self.req("GET", "/api/v1/admin/control-queue", headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(code, 403)

        code, _, q_raw = self.req("GET", "/api/v1/admin/control-queue", headers=self.admin_headers())
        self.assertEqual(code, 200)
        cmds = json.loads(q_raw)["commands"]
        self.assertEqual(len(cmds), 1)
        self.assertEqual(cmds[0]["action"], "pause")
        self.assertEqual(cmds[0]["driveId"], "gdrive_1")

        # Second drain is empty
        _, _, q2_raw = self.req("GET", "/api/v1/admin/control-queue", headers=self.admin_headers())
        self.assertEqual(json.loads(q2_raw)["commands"], [])

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_in_memory_e2ee_sync_bundle_wiped_after_delivery(self):
        # Non-admin rejected
        code, _, _ = self.req("POST", "/api/v1/admin/sync-bundle", json.dumps({"accounts": []}).encode("utf-8"), {"Content-Type": "application/json"})
        self.assertEqual(code, 403)

        # Stage real in-memory credential bundle via loopback admin
        bundle_payload = {
            "accounts": [
                {
                    "Id": "terabox_test",
                    "ProviderId": "terabox",
                    "DisplayName": "Test TeraBox",
                    "credential": {"kind": "terabox", "cookie": "ndus=UNITTEST_DUMMY", "baseUrl": "https://www.terabox.com"},
                }
            ],
            "ttlSeconds": 120,
        }
        code, _, _ = self.req("POST", "/api/v1/admin/sync-bundle", json.dumps(bundle_payload).encode("utf-8"), self.admin_headers())
        self.assertEqual(code, 200)

        _, token, shared_key = self._pair_device(mode="e2ee-sync", name="Offline Cloud Phone")
        code, _, raw = self.req("POST", "/api/v1/sync/accounts", b"{}", {"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
        self.assertEqual(code, 200)
        dec = cs.decrypt_envelope(shared_key, json.loads(raw)["envelope"], expected_purpose="sync")
        self.assertEqual(dec["accounts"][0]["Id"], "terabox_test")
        self.assertEqual(dec["accounts"][0]["credential"]["kind"], "terabox")
        # Immediately wiped from RAM after one-time fetch!
        self.assertIsNone(self.state._e2ee_sync_bundle)

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_backups_list_move_and_delete(self):
        # Add a second allowlisted folder so we can test cross-drive move!
        second_dir = os.path.join(self.tmp.name, "second_drive")
        os.makedirs(second_dir, exist_ok=True)
        self.state.allowed_folders["pc_2"] = os.path.realpath(second_dir)

        backup_dir = os.path.join(self.shared_dir, "MobileBackups")
        os.makedirs(backup_dir, exist_ok=True)
        src_file = os.path.join(backup_dir, "photo.jpg")
        with open(src_file, "wb") as f:
            f.write(b"fake-jpeg-bytes-123456")

        _, token, _ = self._pair_device(name="Backup Phone")
        auth = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}

        # List backups
        code, hdrs, raw = self.req("GET", "/api/v1/backups?folder=MobileBackups", headers=auth)
        self.assertEqual(code, 200)
        self.assertEqual(hdrs.get("x-frame-options") or hdrs.get("X-Frame-Options"), "DENY")
        data = json.loads(raw)
        self.assertEqual(data["totalCount"], 1)
        self.assertEqual(data["items"][0]["name"], "photo.jpg")

        # Overwrite guard: moving over an existing file MUST return 409 Conflict unless overwrite=True
        collision_file = os.path.join(second_dir, "MobileBackups", "photo.jpg")
        os.makedirs(os.path.dirname(collision_file), exist_ok=True)
        with open(collision_file, "wb") as f:
            f.write(b"existing-different-file")
        code_409, _, _ = self.req(
            "POST",
            "/api/v1/files/move",
            json.dumps({
                "srcDrive": "pc_1",
                "srcPath": "MobileBackups/photo.jpg",
                "dstDrive": "pc_2",
                "dstPath": "MobileBackups/photo.jpg",
            }).encode("utf-8"),
            headers=auth,
        )
        self.assertEqual(code_409, 409)
        os.unlink(collision_file)

        # Move backup from pc_1 -> pc_2
        code, _, mraw = self.req(
            "POST",
            "/api/v1/files/move",
            json.dumps({
                "srcDrive": "pc_1",
                "srcPath": "MobileBackups/photo.jpg",
                "dstDrive": "pc_2",
                "dstPath": "MobileBackups/photo.jpg",
            }).encode("utf-8"),
            headers=auth,
        )
        self.assertEqual(code, 200)
        self.assertTrue(json.loads(mraw)["moved"])
        self.assertFalse(os.path.exists(src_file))
        dst_file = os.path.join(second_dir, "MobileBackups", "photo.jpg")
        self.assertTrue(os.path.isfile(dst_file))

        # Refuse deleting drive root or path traversal
        code_bad, _, _ = self.req("POST", "/api/v1/files/delete", json.dumps({"drive": "pc_2", "path": "../evil"}).encode("utf-8"), headers=auth)
        self.assertEqual(code_bad, 400)

        # Delete moved backup cleanly
        code, _, draw = self.req(
            "POST",
            "/api/v1/files/delete",
            json.dumps({"drive": "pc_2", "path": "MobileBackups/photo.jpg"}).encode("utf-8"),
            headers=auth,
        )
        self.assertEqual(code, 200)
        self.assertTrue(json.loads(draw)["ok"])
        self.assertFalse(os.path.exists(dst_file))

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_canary_token_and_honeypot_tripwire_alerts(self):
        # Trap endpoint logs honeypot_endpoint and returns generic 404
        code, _, _ = self.req("GET", "/api/v1/debug/keys")
        self.assertEqual(code, 404)

        # Decoy canary token triggers canary_token alert and returns generic 401
        code2, _, _ = self.req(
            "GET",
            "/api/v1/drives",
            headers={"Authorization": "Bearer nscd_canary_7f9a2c1e8b4d0f3a6c5e9b2d1a8f4e7c"},
        )
        self.assertEqual(code2, 401)

        # Loopback admin sees sanitized security alerts (never echoing raw tokens)
        code3, _, raw = self.req("GET", "/api/v1/admin/security-events", headers=self.admin_headers())
        self.assertEqual(code3, 200)
        sec = json.loads(raw)
        self.assertTrue(sec["canaryTripwireActive"])
        self.assertGreaterEqual(sec["canaryHits"], 2)
        self.assertNotIn("nscd_canary_7f9a2c1e8b4d0f3a6c5e9b2d1a8f4e7c", raw.decode("utf-8"))

        # Paired device can view aggregate security status (without raw event logs)
        _, token, _ = self._pair_device(name="Sec Phone")
        code4, _, sraw = self.req("GET", "/api/v1/security/status", headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(code4, 200)
        pub = json.loads(sraw)
        self.assertTrue(pub["zeroEmbeddedSecrets"])
        self.assertNotIn("events", pub)

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_lan_discovery_beacon_responds_to_magic_only_and_prove_endpoint(self):
        import socket as _sock
        import hashlib as _hl
        import hmac as _hm

        # Pick an ephemeral UDP port for a real loopback UDP exchange test
        probe_bind = _sock.socket(_sock.AF_INET, _sock.SOCK_DGRAM)
        probe_bind.bind(("127.0.0.1", 0))
        udp_port = probe_bind.getsockname()[1]
        probe_bind.close()

        stop = cs.start_lan_discovery_beacon(self.state, discovery_port=udp_port)
        self.assertIsNotNone(stop)
        cli = _sock.socket(_sock.AF_INET, _sock.SOCK_DGRAM)
        cli.settimeout(0.4)
        try:
            # Bogus payload must receive NO reply
            cli.sendto(b"NOT_NSCD", ("127.0.0.1", udp_port))
            with self.assertRaises(_sock.timeout):
                cli.recvfrom(1024)

            # Exact magic receives non-secret JSON without tunnelUrl
            cli.sendto(cs.DISCOVERY_MAGIC, ("127.0.0.1", udp_port))
            data, _ = cli.recvfrom(2048)
            obj = json.loads(data.decode("utf-8"))
            self.assertEqual(obj["service"], "nscd-companion")
            self.assertEqual(obj["port"], self.state.bound_port)
            self.assertNotIn("tunnelUrl", obj)
            self.assertNotIn("token", data.decode("utf-8").lower())

            # Rate limit: after 5 replies inside 10s, the 6th probe is dropped
            for _ in range(4):
                cli.sendto(cs.DISCOVERY_MAGIC, ("127.0.0.1", udp_port))
                cli.recvfrom(2048)
            cli.sendto(cs.DISCOVERY_MAGIC, ("127.0.0.1", udp_port))
            with self.assertRaises(_sock.timeout):
                cli.recvfrom(1024)
        finally:
            cli.close()
            if stop is not None:
                stop.set()

        # Verify zero-exposure identity proof endpoint (/api/v1/health/prove)
        dev_id, token, _ = self._pair_device(name="Proof Phone")
        nonce = "0123456789abcdef0123456789abcdef"
        code, _, raw = self.req(
            "POST",
            "/api/v1/health/prove",
            json.dumps({"deviceId": dev_id, "nonce": nonce}).encode("utf-8"),
            {"Content-Type": "application/json"},
        )
        self.assertEqual(code, 200)
        token_hash = _hl.sha256(token.encode("utf-8")).hexdigest().lower()
        expected = _hm.new(token_hash.encode("utf-8"), f"nscd-prove-v1:{dev_id}:{nonce}".encode("utf-8"), _hl.sha256).hexdigest().lower()
        self.assertEqual(json.loads(raw)["proof"], expected)

        # Unknown device rejected
        code_bad, _, _ = self.req(
            "POST",
            "/api/v1/health/prove",
            json.dumps({"deviceId": "unknown-id", "nonce": nonce}).encode("utf-8"),
            {"Content-Type": "application/json"},
        )
        self.assertEqual(code_bad, 404)

        code, _, raw = self.req("GET", "/api/v1/health")
        self.assertEqual(code, 200)
        health = json.loads(raw)
        self.assertEqual(health["discoveryPort"], cs.DISCOVERY_PORT)
        self.assertIn("lan-discovery", health["capabilities"])
        self.assertIn("canary-tripwire", health["capabilities"])

    @unittest.skipUnless(cs.HAS_CRYPTOGRAPHY, "cryptography package not installed")
    def test_delete_symlink_removes_link_not_target(self):
        real_file = os.path.join(self.shared_dir, "keep.txt")
        link_file = os.path.join(self.shared_dir, "alias.txt")
        with open(real_file, "wb") as f:
            f.write(b"important-data")
        try:
            os.symlink(real_file, link_file)
        except OSError:
            self.skipTest("Symlink creation requires privilege on this host")
        _, token, _ = self._pair_device(name="Symlink Phone")
        auth = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
        code, _, raw = self.req("POST", "/api/v1/files/delete", json.dumps({"drive": "pc_1", "path": "alias.txt"}).encode("utf-8"), headers=auth)
        self.assertEqual(code, 200)
        self.assertEqual(json.loads(raw)["kind"], "symlink")
        self.assertFalse(os.path.lexists(link_file))
        self.assertTrue(os.path.isfile(real_file))


if __name__ == "__main__":
    unittest.main()
