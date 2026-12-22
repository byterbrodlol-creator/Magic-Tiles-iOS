#!/usr/bin/env bash
# Full APK package/merged manifests/targeted DEX only. This script never starts an Android process.
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd -P)
repo=$(git rev-parse --show-toplevel)
sink=${1:?new repository evidence directory}
: "${ANDROID_HOME:?}" "${GITHUB_SHA:?}" "${GITHUB_RUN_ID:?}"
tools="$ANDROID_HOME/build-tools/35.0.0"
out="$repo/android/app/build"
app="$out/outputs/apk/debug/app-debug.apk"
tester="$out/outputs/apk/androidTest/debug/app-debug-androidTest.apk"
jvm="$out/test-results/testDebugUnitTest/TEST-dev.magictiles.android.sources.TelegramBatchTest.xml"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[[ ! -e "$sink" ]]; mkdir -p "$sink" "$tmp/app" "$tmp/test"
export LC_ALL=C
"$tools/apksigner" verify --verbose --print-certs "$app" > "$tmp/app.cert.txt"
"$tools/apksigner" verify --verbose --print-certs "$tester" > "$tmp/test.cert.txt"
"$tools/aapt" dump xmltree "$app" AndroidManifest.xml > "$tmp/app.txt"
"$tools/aapt" dump xmltree "$tester" AndroidManifest.xml > "$tmp/test.txt"
"$tools/aapt" dump xmltree "$app" res/xml/weekly_posters.xml > "$tmp/file-provider-paths.txt"
(cd "$tmp/app"; unzip -oq "$app" 'classes*.dex')
(cd "$tmp/test"; unzip -oq "$tester" 'classes*.dex')
test -s "$tmp/app/classes.dex"
test -s "$tmp/test/classes.dex"
"$tools/dexdump" -d -n "$tmp"/app/*.dex | awk '
/Class descriptor  : / {
  keep=($0 ~ /\/sources\/CloudContentProvider;|\/sources\/online\/CatalogContentProvider;|\/sources\/Tg(State|Audio|Card);|\/sources\/TelegramSource[$]Companion;|\/core\/content\/FileProvider;|\/core\/app\/CoreComponentFactory;|\/emoji2\/text\/EmojiCompatInitializer;|\/lifecycle\/ProcessLifecycleInitializer;|\/profileinstaller\/ProfileInstallerInitializer;|\/startup\/InitializationProvider;|\/activity\/ComponentActivity;/)
}
keep {print}
' > "$tmp/app-dex.txt"
# dex annotations precede the matching class descriptor. Carry the block only when that class is selected.
"$tools/dexdump" -a -d -n "$tmp"/test/*.dex | awk '
/^Class #[0-9]+ annotations:/ { ann=1; buffer=$0 ORS; keep=0; next }
/^Class #[0-9]+[[:space:]]+-/ { previous=(ann ? buffer : ""); ann=0; keep=0; header=$0 ORS; next }
ann {buffer=buffer $0 ORS; next}
/^  Class descriptor  : / {
  keep=($0 ~ /junit4\/AndroidComposeTestRule_androidKt;|test\/ext\/junit\/rules\/ActivityScenarioRule;|sources\/TelegramAlbumVisualAcceptanceTest([$][^;]+)?;/)
  if(keep) printf "%s%s",previous,header
}
keep {print}
' > "$tmp/test-dex.txt"
python3 -B "$dir/verify_startup.py" "$tmp"
python3 - "$tmp" "$app" "$tester" "$jvm" "$sink/telegram-compile-only-static-proof.json" <<'PY'
import hashlib,json,os,re,sys,xml.etree.ElementTree as ET,zipfile
from pathlib import Path
root,ap,tp,jvm,out=map(Path,sys.argv[1:])
def sha(p):
    with p.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def zip_sha(p,member):
    with zipfile.ZipFile(p) as z, z.open(member) as f:
        assert z.namelist().count(member)==1
        return hashlib.file_digest(f,'sha256').hexdigest()
signers=[]
for mode in ('app','test'):
    line=(root/(mode+'.cert.txt')).read_text()
    assert "Verifies" in line and "Verified using v2 scheme (APK Signature Scheme v2): true" in line
    assert "Number of signers: 1" in line
    x=re.findall(r"^Signer #1 certificate SHA-256 digest: ([0-9a-f]{64})$",line,re.M)
    assert len(x)==1
    signers+=x
assert signers[0]==signers[1]
suite=ET.parse(jvm).getroot()
assert suite.tag=="testsuite"
counts={k:int(suite.get(k,'0')) for k in ('tests','failures','errors','skipped')}
assert counts=={'tests':7,'failures':0,'errors':0,'skipped':0},counts
names=sorted(e.get('name') for e in suite.findall('testcase'))
assert len(set(names))==len(names)==7
def dex(p):
    return [{"name":x.name,"sha256":sha(x),"bytes":x.stat().st_size} for x in sorted(p.glob('classes*.dex'))]
p={
    'schema':'telegram-new-signed-pair-static/v1',
    'runId':os.environ['GITHUB_RUN_ID'],'head':os.environ['GITHUB_SHA'],
    'correctPinnedBase':'9aefae6d3540f93ace0446d4217b4c858d12f73d',
    'acceptancePatchSha256':'09c7bd296f57d4cdfda226ec6b8d1ad81700de0ed5b8ebcab568e1b1d2d503d6',
    'stagedAppSourceTree':'3814c8f97a2e2087c5a1c67a2d633c237e428dfa',
    'app':{'packageName':'dev.magictiles.android','apkSha256':sha(ap),'apkBytes':ap.stat().st_size,
           'rawMergedManifestSha256':zip_sha(ap,'AndroidManifest.xml'),'manifestDumpSha256':sha(root/'app.txt'),'classDexes':dex(root/'app'),'scopedDisassemblySha256':sha(root/'app-dex.txt')},
    'tester':{'packageName':'dev.magictiles.android.test','apkSha256':sha(tp),'apkBytes':tp.stat().st_size,
           'rawMergedManifestSha256':zip_sha(tp,'AndroidManifest.xml'),'manifestDumpSha256':sha(root/'test.txt'),'classDexes':dex(root/'test'),'scopedDisassemblySha256':sha(root/'test-dex.txt'),
           'runner':'androidx.test.runner.AndroidJUnitRunner','targetPackage':'dev.magictiles.android','startsOnlyTestRuleActivity':'androidx.activity.ComponentActivity'},
    'publicDebugSignerSha256':signers[0],'bothVerifiedV2AndSameSigner':True,
    'rawLocalFileProviderPathsSha256':zip_sha(ap,'res/xml/weekly_posters.xml'),
    'sourceWorkerJVM':{**counts,'methodNames':names},
    'verifiedHarnessMethods':sorted((
      'scrolledLastRowHoldsGeometryAndPaintAcrossMissingSampleThenFinishes',
      'realCancelAndRetryControlsRetainNineCommitsAndExposeRealTransferFailure',
      'emptyAndServiceErrorUseTheActualNoticeWithoutTransportOrFakeBatchActions',
    )),
    'actualNewMergedStartupAndScopedDexPassed':True,
    'noDeviceNoARTNoProviderNoExecutableArtifact':True,
    'scope':'Compile + focused JVM + static startup only; raw manifests, DEX and binaries stay on the ephemeral runner. A future separately authorized APK pair must re-pass startup and positive offline gates.'
}
out.write_text(json.dumps(p,indent=2)+'\n')
print(f"Verified the exact new pair. Targeted worker JVM {counts['tests']}/7. Receipts only; no Android runtime or provider was invoked.")
PY
