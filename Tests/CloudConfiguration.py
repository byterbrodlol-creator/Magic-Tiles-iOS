"""Build-time tests. These are sample public IDs, never real provider logins."""
import plistlib
from pathlib import Path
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
        for service, value in [("GOOGLE", "other.domain"), ("DROPBOX", "invalid://id")]:
            with self.assertRaises(ValueError):
                configure({}, {f"MT_{service}_CLIENT_ID": value})

    def test_packed_sources(self):
        manifest = Path("Scripts/ios-swift-sources.txt").read_text(encoding="utf-8").splitlines()
        cloud = [line for line in manifest if line.startswith("Native/Cloud/")]
        self.assertEqual(sorted(cloud), sorted(p.as_posix() for p in Path("Native/Cloud").glob("*.swift")))
        self.assertFalse(any(line.startswith("Tests/") for line in manifest))


if __name__ == "__main__":
    unittest.main()
