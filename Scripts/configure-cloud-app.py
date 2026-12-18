"""Register public native clients. Private keys and OAuth client secrets never enter the bundle."""
import os
import plistlib
import re
import sys
from pathlib import Path


OAUTH_SERVICES = ("Google", "Microsoft", "Yandex", "Dropbox")


def enabled(env, name):
    return env.get(name, "").strip().lower() in {"1", "true"}


def configure(plist, env):
    variables = [f"MT_{service.upper()}_CLIENT_ID" for service in OAUTH_SERVICES]
    if enabled(env, "MT_CLOUD_OAUTH_REQUIRE_BUNDLED"):
        missing = [name for name in variables if not env.get(name, "").strip()]
        if missing:
            raise ValueError(f"Missing native cloud OAuth registration: {', '.join(missing)}")
    if enabled(env, "MT_GOOGLE_REQUIRE_BUNDLED") and not env.get("MT_GOOGLE_CLIENT_ID", "").strip():
        raise ValueError("Google Drive is required: configure MT_GOOGLE_CLIENT_ID with the iOS OAuth client ID for com.byterbrod.magictiles")
    name = "com.byterbrod.magictiles.spectrum"
    plist.setdefault("UTExportedTypeDeclarations", []).append({
        "UTTypeIdentifier": name,
        "UTTypeDescription": "Spectrum backup",
        "UTTypeConformsTo": ["public.data"],
        "UTTypeTagSpecification": {
            "public.filename-extension": ["spectrum"],
            "public.mime-type": ["application/vnd.magictiles.spectrum"],
        },
    })
    plist.setdefault("CFBundleDocumentTypes", []).append({
        "CFBundleTypeName": "Spectrum backup", "CFBundleTypeRole": "Viewer",
        "LSHandlerRank": "Owner", "LSItemContentTypes": [name],
    })
    plist["NSLocalNetworkUsageDescription"] = "Read music from your selected NAS or WebDAV server."
    for service in OAUTH_SERVICES:
        value = env.get(f"MT_{service.upper()}_CLIENT_ID", "").strip()
        if not value:
            continue
        if not re.fullmatch(r"[a-zA-Z0-9._-]{3,256}", value):
            raise ValueError(f"Invalid {service} native client ID")
        scheme = "magictiles-" + service.lower()
        if service == "Google":
            if not re.fullmatch(r"[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com", value):
                raise ValueError("Use the iOS client ID from Google Cloud")
            scheme = ".".join(reversed(value.split(".")))
        if service == "Microsoft":
            if not re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", value):
                raise ValueError("Use the Microsoft Entra Application (client) ID, a GUID")
            tenant = env.get("MT_MICROSOFT_TENANT", "").strip().lower() or "common"
            if tenant not in {"common", "organizations", "consumers"} and not re.fullmatch(
                r"[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}", tenant
            ):
                raise ValueError("MT_MICROSOFT_TENANT must be common, organizations, consumers, or a tenant GUID")
            plist["CloudMicrosoftTenant"] = tenant
            scheme = "msauth.com.byterbrod.magictiles"
        plist[f"Cloud{service}ClientID"] = value
        plist.setdefault("CFBundleURLTypes", []).append({
            "CFBundleURLName": "com.byterbrod.magictiles." + service.lower(),
            "CFBundleURLSchemes": [scheme],
        })
    key = env.get("MT_MEGA_APP_KEY", "").strip()
    if enabled(env, "MT_MEGA_REQUIRE_BUNDLED") and not key:
        raise ValueError("MEGA is required: configure MT_MEGA_APP_KEY with the registered application key")
    if key:
        plist["CloudMegaAppKey"] = key
    return plist


if __name__ == "__main__":
    path = Path(sys.argv[1])
    try:
        configured = configure(plistlib.loads(path.read_bytes()), os.environ)
        if "CloudMegaAppKey" in configured:
            bridge = path.parent / "Frameworks" / "CloudMega.framework" / "CloudMega"
            if not bridge.is_file() or bridge.stat().st_size == 0:
                raise ValueError("MT_MEGA_APP_KEY is set but CloudMega.framework was not packaged")
    except ValueError as exc:
        sys.exit(f"Cloud build configuration error: {exc}")
    path.write_bytes(plistlib.dumps(configured))
    for service in OAUTH_SERVICES:
        if f"Cloud{service}ClientID" not in configured:
            print(f"Warning: {service} sign-in is disabled in this build. Set MT_{service.upper()}_CLIENT_ID to enable it.",
                  file=sys.stderr)
    if "CloudMegaAppKey" not in configured:
        print("Warning: MEGA sign-in is disabled. This project requires MT_MEGA_APP_KEY and CloudMega.framework.",
              file=sys.stderr)
