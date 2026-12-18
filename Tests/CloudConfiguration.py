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
        clients = {"Google": "test.apps.googleusercontent.com",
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
        self.assertEqual(schemes, {"com.googleusercontent.apps.test",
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
            env = {**os.environ, "MT_GOOGLE_REQUIRE_BUNDLED": "1", "MT_GOOGLE_CLIENT_ID": "",
                   "MT_CLOUD_OAUTH_REQUIRE_BUNDLED": "0", "MT_MEGA_REQUIRE_BUNDLED": "0", "MT_MEGA_APP_KEY": ""}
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

    def test_all_oauth_providers_required_reports_missing(self):
        env = {"MT_CLOUD_OAUTH_REQUIRE_BUNDLED": "true",
               "MT_GOOGLE_CLIENT_ID": "test.apps.googleusercontent.com"}
        with self.assertRaisesRegex(ValueError, "MT_YANDEX_CLIENT_ID, MT_DROPBOX_CLIENT_ID"):
            configure({}, env)

        env.update(MT_YANDEX_CLIENT_ID="example-yandex", MT_DROPBOX_CLIENT_ID="example-dropbox")
        self.assertEqual(len(configure({}, env)["CFBundleURLTypes"]), 3)

    def test_mega_ipa_requires_bridge_not_a_key(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "Info.plist"
            original = plistlib.dumps({"CFBundleIdentifier": "com.byterbrod.magictiles"})
            cli = [sys.executable, "Scripts/configure-cloud-app.py", str(path)]
            for required in ("0", "true"):
                with self.subTest(required=required):
                    path.write_bytes(original)
                    env = {"MT_MEGA_REQUIRE_BUNDLED": required, "MT_MEGA_APP_KEY": " "}
                    result = subprocess.run(cli, env=env, capture_output=True, text=True)
                    if required == "0":
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertNotIn("CloudMegaAppKey", plistlib.loads(path.read_bytes()))
                    else:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn("CloudMega.framework was not packaged", result.stderr)
                        self.assertEqual(path.read_bytes(), original)
            bridge = path.parent / "Frameworks" / "CloudMega.framework" / "CloudMega"
            bridge.parent.mkdir(parents=True)
            bridge.write_bytes(b"fixture, not an actual framework")
            env = {"MT_MEGA_REQUIRE_BUNDLED": "1"}
            packaged = subprocess.run(cli, env=env, capture_output=True, text=True)
            self.assertEqual(packaged.returncode, 0, packaged.stderr)
            self.assertNotIn("MEGA sign-in is disabled", packaged.stderr)
            self.assertNotIn("CloudMegaAppKey", plistlib.loads(path.read_bytes()))

    def test_mega_ipa_requires_bridge_if_key_set(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory)
            plist = app / "Info.plist"
            plist.write_bytes(plistlib.dumps({}))
            cli = [sys.executable, "Scripts/configure-cloud-app.py", str(plist)]
            env = {"MT_MEGA_APP_KEY": "example-app-key"}
            missing = subprocess.run(cli, env=env, capture_output=True, text=True)
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("CloudMega.framework was not packaged", missing.stderr)
            self.assertNotIn(env["MT_MEGA_APP_KEY"], missing.stderr)
            self.assertNotIn("CloudMegaAppKey", plistlib.loads(plist.read_bytes()))

            bridge = app / "Frameworks" / "CloudMega.framework" / "CloudMega"
            bridge.parent.mkdir(parents=True)
            bridge.write_bytes(b"fixture, not an actual framework")
            packaged = subprocess.run(cli, env=env, capture_output=True, text=True)
            self.assertEqual(packaged.returncode, 0, packaged.stderr)
            self.assertEqual(plistlib.loads(plist.read_bytes())["CloudMegaAppKey"], env["MT_MEGA_APP_KEY"])

    def test_explicit_mega_opt_out_ignores_unused_key(self):
        env = {"MT_MEGA_ENABLED": "0", "MT_MEGA_APP_KEY": "example-app-key"}
        self.assertNotIn("CloudMegaAppKey", configure({}, env))
        result = subprocess.run(
            ["bash", "-eu", "-c", 'source Scripts/mega-build-flags.sh; printf "%s\\n" "${mega_swift_flags[@]}"'],
            env={**os.environ, **env}, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ["-D", "CLOUD_MUSIC"])

    def test_removed_onedrive_is_not_packaged(self):
        env = {"MT_MICROSOFT_CLIENT_ID": "obsolete", "MT_MICROSOFT_TENANT": "obsolete"}
        data = configure({}, env)
        self.assertNotIn("CloudMicrosoftClientID", data)
        self.assertNotIn("CloudMicrosoftTenant", data)
        self.assertNotIn("CFBundleURLTypes", data)

    def test_packed_sources(self):
        manifest = Path("Scripts/ios-swift-sources.txt").read_text(encoding="utf-8").splitlines()
        cloud = [line for line in manifest if line.startswith("Native/Cloud/")]
        self.assertEqual(sorted(cloud), sorted(p.as_posix() for p in Path("Native/Cloud").glob("*.swift")))
        self.assertFalse(any(line.startswith("Tests/") for line in manifest))


if __name__ == "__main__":
    unittest.main()
