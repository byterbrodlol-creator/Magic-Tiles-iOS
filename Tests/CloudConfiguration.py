"""Build-time tests. These are sample public IDs, never real provider logins."""
import plistlib
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import runpy
import unittest


configure = runpy.run_path("Scripts/configure-cloud-app.py")["configure"]


class CloudConfiguration(unittest.TestCase):
    def test_unregistered(self):
        existing = {"CFBundleTypeName": "Vion track"}
        data = configure({"CFBundleDocumentTypes": [existing]}, {})
        self.assertFalse(any(key.startswith("Cloud") for key in data))
        self.assertNotIn("CFBundleURLTypes", data)
        self.assertEqual(data["CFBundleDocumentTypes"][0], existing)
        document = data["CFBundleDocumentTypes"][1]
        declaration = data["UTExportedTypeDeclarations"][0]
        self.assertEqual(document["LSItemContentTypes"], [declaration["UTTypeIdentifier"]])
        self.assertEqual(declaration["UTTypeTagSpecification"]["public.filename-extension"], ["spectrum"])

    def test_registered(self):
        clients = {"Google": "test.apps.googleusercontent.com", "Microsoft": "ms-test",
                   "Yandex": "ya-test", "Dropbox": "db-test"}
        env = {f"MT_{k.upper()}_CLIENT_ID": v for k, v in clients.items()}
        env["MT_MEGA_APP_KEY"] = "test-app-key"
        env["MT_GOOGLE_CLIENT_SECRET"] = "must-stay-out"
        data = configure({}, env)
        for key, value in clients.items():
            self.assertEqual(data["Cloud" + key + "ClientID"], value)
        self.assertEqual(data["CloudMegaAppKey"], env["MT_MEGA_APP_KEY"])
        self.assertNotIn(b"must-stay-out", plistlib.dumps(data))
        schemes = {item["CFBundleURLSchemes"][0] for item in data["CFBundleURLTypes"]}
        self.assertEqual(schemes, {"com.googleusercontent.apps.test", "msauth.com.byterbrod.magictiles",
                                   "magictiles-yandex", "magictiles-dropbox"})

    def test_reject_invalid_clients(self):
        for service, value in [("GOOGLE", "other.domain"), ("GOOGLE", ".apps.googleusercontent.com"),
                               ("GOOGLE", "foo..apps.googleusercontent.com"), ("DROPBOX", "invalid://id")]:
            with self.assertRaises(ValueError):
                configure({}, {f"MT_{service}_CLIENT_ID": value})

    def test_google_required_for_ipa(self):
        for value in ("", " "):
            with self.assertRaisesRegex(ValueError, "MT_GOOGLE_CLIENT_ID"):
                configure({}, {"MT_GOOGLE_REQUIRE_BUNDLED": "1", "MT_GOOGLE_CLIENT_ID": value})

    def test_google_ipa_packager_entry_point(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "Info.plist"
            original = {"CFBundleIdentifier": "com.byterbrod.magictiles",
                        "CFBundleURLTypes": [{"CFBundleURLSchemes": ["existing"]}]}
            path.write_bytes(plistlib.dumps(original))
            env = {**os.environ, "MT_GOOGLE_REQUIRE_BUNDLED": "1", "MT_GOOGLE_CLIENT_ID": ""}
            cli = [sys.executable, "Scripts/configure-cloud-app.py", str(path)]
            absent = subprocess.run(cli, env=env, capture_output=True, text=True)
            self.assertNotEqual(absent.returncode, 0)
            self.assertIn("MT_GOOGLE_CLIENT_ID", absent.stderr)
            self.assertEqual(plistlib.loads(path.read_bytes()), original)

            env["MT_GOOGLE_CLIENT_ID"] = "1234-Example.apps.googleusercontent.com"
            configured = subprocess.run(cli, env=env, capture_output=True, text=True)
            self.assertEqual(configured.returncode, 0, configured.stderr)
            packaged = plistlib.loads(path.read_bytes())
            self.assertEqual(packaged["CloudGoogleClientID"], env["MT_GOOGLE_CLIENT_ID"])
            self.assertEqual([entry["CFBundleURLSchemes"] for entry in packaged["CFBundleURLTypes"]],
                             [["existing"], ["com.googleusercontent.apps.1234-Example"]])
            self.assertNotIn(env["MT_GOOGLE_CLIENT_ID"], configured.stdout + configured.stderr)

    def test_packed_sources(self):
        manifest = Path("Scripts/ios-swift-sources.txt").read_text(encoding="utf-8").splitlines()
        cloud = [line for line in manifest if line.startswith("Native/Cloud/")]
        self.assertEqual(sorted(cloud), sorted(p.as_posix() for p in Path("Native/Cloud").glob("*.swift")))
        self.assertFalse(any(line.startswith("Tests/") for line in manifest))


if __name__ == "__main__":
    unittest.main()
