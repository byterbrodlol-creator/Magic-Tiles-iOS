"""Register public native clients. Private keys and OAuth client secrets never enter the bundle."""
import os
import plistlib
import re
import sys
from pathlib import Path


def configure(plist, env):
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
    for service in ("Google", "Microsoft", "Yandex", "Dropbox"):
        value = env.get(f"MT_{service.upper()}_CLIENT_ID", "").strip()
        if not value:
            continue
        if not re.fullmatch(r"[a-zA-Z0-9._-]{3,256}", value):
            raise ValueError(f"Invalid {service} native client ID")
        scheme = "magictiles-" + service.lower()
        if service == "Google":
            if not value.endswith(".apps.googleusercontent.com"):
                raise ValueError("Use the iOS client ID from Google Cloud")
            scheme = ".".join(reversed(value.split(".")))
        if service == "Microsoft":
            scheme = "msauth.com.byterbrod.magictiles"
        plist[f"Cloud{service}ClientID"] = value
        plist.setdefault("CFBundleURLTypes", []).append({
            "CFBundleURLName": "com.byterbrod.magictiles." + service.lower(),
            "CFBundleURLSchemes": [scheme],
        })
    key = env.get("MT_MEGA_APP_KEY", "").strip()
    if key:
        plist["CloudMegaAppKey"] = key
    return plist


if __name__ == "__main__":
    path = Path(sys.argv[1])
    path.write_bytes(plistlib.dumps(configure(plistlib.loads(path.read_bytes()), os.environ)))
