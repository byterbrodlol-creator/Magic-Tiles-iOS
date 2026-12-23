#!/usr/bin/env python3
"""Four-scope capture review. Only synthetic install/settings and endpoint UI; no providers."""
import argparse, datetime as dt, hashlib, json, os, re, stat, struct, subprocess as sub, sys, time
from pathlib import Path
from zipfile import ZipFile
from xml.etree import ElementTree as ET

BASE = "28ac79d713e8c20e090009f76051cad5345a0e35"
IOS = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
BRANCH = "refs/heads/codex/parity-captures-28ac79d"
REPO = "byterbrodlol-creator/Magic-Tiles-iOS"
ANDROID_TREE = "a00fedd6e32744f2a6fc4b28a67452b1b353211f"
ZIP_DIGEST = "aab517b276239290ab71db45f8064d7ea0cad4498888f9e0fd0f8f66c2e911af"
NAME = "Magic-Tiles-Android-debug.apk"
PACKAGE = "dev.magictiles.android"
CASES = ("welcome", "appearance", "game-settings", "gameplay-settings", "guest", "weekly")
WF = ".github/workflows/paired-screen-parity-qa.yml"
SELF = "android/qa/pixel/paired_screen_capture.py"
HOST = "Tests/PairedScreenFixture.swift"
XCT = "Tests/ApplePlayerUI/PairedScreenReferenceMethods.swift"
FILES = {WF, SELF, HOST, XCT}

def need(flag, label):
    if not flag: raise ValueError(label)

def go(*args, timeout=90, **kwargs):
    try:
        return sub.check_output(args, timeout=timeout, stderr=sub.DEVNULL, **kwargs)
    except sub.SubprocessError as e:
        raise ValueError("tool failed: " + Path(args[0]).name) from e

def sha(b): return hashlib.sha256(b).hexdigest()
def file_sha(p):
    with p.open("rb") as f: return hashlib.file_digest(f,"sha256").hexdigest()
def load(p): return json.loads(p.read_bytes())
def save(p, v): p.write_text(json.dumps(v,ensure_ascii=False,indent=2,sort_keys=True)+"\n")
def monday():
    now=dt.datetime.now(dt.timezone.utc).date()
    return (now-dt.timedelta(days=now.weekday())).isoformat()

def scope(checkout):
    env=os.environ
    need(env.get("GITHUB_REF")==BRANCH and env.get("GITHUB_REPOSITORY")==REPO and env.get("GITHUB_EVENT_NAME")=="push" and env.get("GITHUB_RUN_ATTEMPT")=="1","event scope")
    event=load(Path(env["GITHUB_EVENT_PATH"]))
    git=lambda *a:go("git","-C",str(checkout),*a)
    head=git("rev-parse","HEAD").decode().strip()
    need(re.fullmatch(r"[a-f0-9]{40}",head) and head==env["GITHUB_SHA"]==event["after"],"wrong push head")
    need(event["ref"]==BRANCH and event["created"] is True and event["before"]=="0"*40 and not event["forced"] and not event["deleted"],"only one new branch push")
    need(git("cat-file","-p",head).split(b"\n\n",1)[0].split(b"\n")[1:2]==[b"parent "+BASE.encode()], "wrong direct parent")
    parents=[l for l in git("cat-file","-p",head).split(b"\n\n",1)[0].splitlines() if l.startswith(b"parent ")]
    need(parents==[b"parent "+BASE.encode()],"must have one public parent")
    changed=git("diff","--name-status","--no-renames","-z",BASE,head).rstrip(b"\0").decode().split("\0")
    need(len(changed)==8 and set(changed[1::2])==FILES and all(x=="A" for x in changed[::2]),"four add-only paths")
    need(git("rev-parse",BASE+"^{tree}").strip().decode()=="6ab72eaf982861408ad714bfc30ee661bf7a6789","wrong public base tree")
    need(git("rev-parse",BASE+":android").strip().decode()==ANDROID_TREE,"wrong android base")
    for p in FILES:
        need((checkout/p).is_file() and not (checkout/p).is_symlink(),"not a regular review file")
        need(git("ls-tree",head,"--",p).startswith(b"100644 blob "),"unexpected tree mode")
    print("checked: one new public-base commit, four add-only paths")

def package(archive, dest, tools, metadata):
    obj=load(metadata)
    need(obj["id"]==17577543688 and obj["workflow_run"]["id"]==51130286750
        and obj["workflow_run"]["head_sha"]==BASE and obj["expired"] is False
        and obj["digest"]=="sha256:"+ZIP_DIGEST and obj["name"]=="Magic-Tiles-Android-debug-rhythm-settings","wrong artifact receipt")
    need(archive.stat().st_size==194972082 and file_sha(archive)==ZIP_DIGEST,"archive digest")
    dest.mkdir(mode=0o700)
    files={NAME,"SHA256SUMS","PUBLIC-SIGNING.txt","BUILD-BADGE.txt"}
    with ZipFile(archive) as z:
        need(len(z.infolist())==4 and set(z.namelist())==files,"archive shape")
        for i in z.infolist():
            need(not stat.S_ISLNK(i.external_attr>>16) and 0<i.file_size<=(240*2**20 if i.filename==NAME else 4096),"archive item")
        import shutil
        with z.open(NAME) as raw,(dest/NAME).open("wb") as w:shutil.copyfileobj(raw,w,1<<20)
        wanted=re.fullmatch(r"([0-9a-f]{64})  "+NAME.replace(".","[.]")+r"\n",z.read("SHA256SUMS").decode("ascii"))
        need(wanted and file_sha(dest/NAME)==wanted[1],"product digest")
        badge=dict(line.split("=",1) for line in z.read("BUILD-BADGE.txt").decode("ascii").splitlines())
        need(badge.get("commit")==BASE and badge.get("android_tree")==ANDROID_TREE and badge.get("target_sdk")=="35"
             and badge.get("package")==PACKAGE and badge.get("build")=="debug" and badge.get("android_device_tests")=="not_run"
             and {"x86_64","arm64-v8a"}.issubset(set(badge.get("abis","").split(","))),"receipt expected build")
        signing=dict(line.split("=",1) for line in z.read("PUBLIC-SIGNING.txt").decode("ascii").splitlines())
    verify=go(str(tools/"apksigner"),"verify","--verbose","--print-certs",str(dest/NAME)).decode()
    sign=re.findall(r"^Signer #[0-9]+ certificate SHA-256 digest: ([0-9a-f]{64})$",verify,re.M)
    need("Verified using v2 scheme (APK Signature Scheme v2): true" in verify and signing.get("signature_scheme")=="v2"
         and sign==[signing.get("certificate_sha256")],"artifact signature")
    badge_out=go(str(tools/"aapt"),"dump","badging",str(dest/NAME)).decode()
    need(re.search(r"^package: name='dev[.]magictiles[.]android' versionCode='1' versionName='0[.]45[.]12-android[.]1'",badge_out,re.M)
         and "application-debuggable" in badge_out and "targetSdkVersion:'35'" in badge_out,"manifest")
    save(dest/"verified.json",{"source":BASE,"artifact":17577543688,"run":51130286750,"zipSha256":ZIP_DIGEST,
         "apkSha256":wanted[1],"signerSha256":sign[0]})

def png(buf):
    need(len(buf)>1000 and buf[:16]==b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR","not raw screenshot PNG")
    need(struct.unpack(">II",buf[16:24])==(1206,2622),"unexpected viewport")

class Android:
    def __init__(self, prep, output):
        self.prep,self.output=prep,output
        self.a=os.environ["PARITY_ADB"]
        self.id="emulator-5554"
        self.last=b""
        self.rows=[]
    def adb(self,*a,**k): return go(self.a,"-s",self.id,*a,**k)
    def sh(self,*a): return self.adb("shell",*a).decode("utf-8","replace").strip()
    def xml(self):
        self.sh("uiautomator","dump","/data/local/tmp/parity-window.xml")
        return ET.fromstring(self.adb("exec-out","cat","/data/local/tmp/parity-window.xml"))
    def node(self, patterns, clicking=False, selected=None, enabled=None, date_range=None):
        def clean(t):return " ".join((t or "").casefold().split())
        alt=[clean(t) for t in patterns]
        deadline=time.monotonic()+22
        while time.monotonic()<deadline:
            parent={}
            root=self.xml()
            for node in root.iter():
                for child in node: parent[child]=node
            hits=[]
            for n in root.iter("node"):
                if n.get("package")!=PACKAGE:continue
                attrs=[clean(n.get(x)) for x in ("text","content-desc")]
                if date_range:
                    words=[a for a in attrs if re.findall(r"\d+",a)==[str(t) for t in date_range] and ("–" in a or "-" in a) and re.search("[а-я]",a)]
                    if not words:continue
                    self.week_label=words[0]
                elif not any((t[1:] in a if t.startswith("~") else t==a) for t in alt for a in attrs):continue
                cur=n
                if clicking:
                    while cur is not None and cur.get("package")==PACKAGE and cur.get("clickable")!="true":cur=parent.get(cur)
                if cur is None or cur.get("package")!=PACKAGE or (clicking and cur.get("enabled")!="true"):continue
                if selected is not None and (cur.get("selected")=="true")!=selected:continue
                if enabled is not None:
                    check=cur
                    active=True
                    while check is not None and check.get("package")==PACKAGE:
                        active=active and check.get("enabled")=="true";check=parent.get(check)
                    if active!=enabled:continue
                bounds=[int(v) for v in re.findall(r"\d+",cur.get("bounds",""))]
                if len(bounds)!=4 or bounds[2]-bounds[0]<10 or bounds[3]-bounds[1]<10:continue
                if bounds not in hits:hits.append(bounds)
            if len(hits)==1:return hits[0]
            time.sleep(.4)
        raise ValueError("Android evidence unavailable for: "+patterns[0])
    def tap(self,*patterns,hold=False):
        b=self.node(patterns,clicking=True)
        a=[str((b[0]+b[2])//2),str((b[1]+b[3])//2)]
        if hold:self.sh("input","swipe",*a,*a,"750")
        else:self.sh("input","tap",*a)
        time.sleep(.55 if not hold else .85)
    def shot(self,key,*anchors):
        time.sleep(.75)
        pts={patterns[0]:self.node(patterns) for patterns in anchors}
        need(re.search(r"mCurrentFocus=Window\{[^\n]* "+re.escape(PACKAGE)+r"/",self.sh("dumpsys","window","displays")),"not foreground app")
        b=self.adb("exec-out","screencap","-p")
        png(b);(self.output/(key+".png")).write_bytes(b)
        self.rows.append({"case":key,"sha256":sha(b),"nodes":pts})
    def start(self):
        need(re.fullmatch(r"emulator-5554",self.id),"disposable emulator only")
        need(self.sh("getprop","ro.kernel.qemu")=="1" and self.sh("getprop","ro.build.version.sdk")=="35","Android API 35 emulator required")
        self.sh("wm","size","1206x2622");self.sh("wm","density","480")
        self.sh("settings","put","system","font_scale","1.0")
        for key in ["window_animation_scale","transition_animation_scale","animator_duration_scale"]:
            self.sh("settings","put","global",key,"1")
        self.sh("settings","put","system","accelerometer_rotation","0")
        self.sh("settings","put","system","user_rotation","0")
        self.sh("svc","wifi","disable");self.sh("svc","data","disable")
        # A fresh stock emulator uses UTC. Fail instead of changing its clock or app's database.
        need(self.sh("date","+%z")=="+0000","Android emulator is not UTC")
        need(("package:"+PACKAGE) not in self.sh("cmd","package","list","packages","--user","0").splitlines(),"simulator is not clean")
        self.adb("install",str(self.prep/NAME),timeout=120)
        actual=self.sh("pm","path",PACKAGE).removeprefix("package:")
        need(actual.endswith("/base.apk") and "\n" not in actual,"unexpected installed split")
        installed=self.output.parent/"installed-check.apk";self.adb("pull",actual,str(installed),timeout=120)
        need(file_sha(installed)==load(self.prep/"verified.json")["apkSha256"],"installed binary mismatch")
        installed.unlink()
        self.sh("input","keyevent","KEYCODE_WAKEUP");self.sh("wm","dismiss-keyguard")
        self.sh("am","start","-W","-n",PACKAGE+"/.MainActivity")
    def insets(self):
        dump=self.sh("dumpsys","window","displays")
        seen={}
        for kind in ["statusBars","navigationBars"]:
            raw=re.findall(r"type="+kind+r"\s+frame=\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]\s+visible=true",dump)
            vals={tuple(map(int,v)) for v in raw}
            vals={v for v in vals if v[0]==0 and v[2]==1206 and (v[1]==0 if kind=="statusBars" else v[3]==2622)}
            need(len(vals)==1,"could not verify "+kind+" actual screen insets")
            seen[kind]=list(vals.pop())
        return seen
    def capture(self):
        self.output.mkdir(mode=0o700);self.start()
        self.tap("Русский","~русский")
        self.node(("ВЫБЕРИ СВОЙ ЯЗЫК",))
        self.tap("Продолжить")
        self.shot("welcome",("ТВОЯ МУЗЫКА. ТВОЙ МИР.",),("Твой аккаунт",),("Продолжить",))
        for expected in ["ТВОЙ АККАУНТ","ТВОЙ ПРОФИЛЬ","ВЫБЕРИ ДВИЖОК","ТВОЙ СПЕКТР"]:
            self.tap("Продолжить");self.node((expected,))
        self.tap("Классика");self.tap("Минимализм")
        self.node(("Минимализм",),clicking=True,selected=True)
        self.shot("appearance",("ТВОЙ СПЕКТР",),("Spectrum",),("Минимализм",))
        self.tap("Пропустить настройку")
        self.tap("Open game settings")
        self.shot("game-settings",("НАСТРОЙКИ",),("Оформление",),("Игра",))
        self.tap("Игра")
        self.shot("gameplay-settings",("ДВИЖОК КАРТ",),("Adaptive",),("Phonon",))
        self.sh("input","keyevent","KEYCODE_BACK")
        self.tap("Open play",hold=True)
        self.tap("Open settings")
        self.tap("Мой профиль","~Мой профиль")
        self.node(("Войти",),enabled=False)
        self.shot("guest",("АККАУНТ",),("Имя пользователя",),("Пароль",),("Музыкальная статистика",))
        self.tap("Open recap")
        self.node(("История",),enabled=False)
        self.node(("Предыдущая неделя",),enabled=False);self.node(("Следующая неделя",),enabled=False)
        self.tap("График");self.tap("Круговая диаграмма");self.node(("Круговая диаграмма",),clicking=True,selected=True)
        start=dt.date.fromisoformat(monday())
        self.node(("visible Russian date range",),date_range=(start.day,(start+dt.timedelta(days=6)).day))
        self.shot("weekly",("Выбрать неделю",),("Круговая диаграмма",),("История",))
        self.tap("Close recap handle","Закрыть")
        self.node(("АККАУНТ",))
        badge=load(self.prep/"verified.json")
        save(self.output/"receipt.json",{"platform":"android","build":badge,"lang":"ru","ui":"Spectrum","welcomePalette":"Classic",
            "appearancePalette":"Minimal","identity":"fresh-empty-guest","utcMonday":monday(),"observedWeekLabel":self.week_label,"insetsPx":self.insets(),
            "widthPx":1206,"heightPx":2622,"densityDpi":480,"api":35,"abi":self.sh("getprop","ro.product.cpu.abi"),
            "systemBuild":self.sh("getprop","ro.build.fingerprint"),"clock":"normal-endpoints","cases":self.rows})

def ios_export(attachment_dir, docs, summary, host_binary, output):
    report=load(summary)
    need(all(report.get(k)==v for k,v in {"totalTestCount":1,"passedTests":1,"failedTests":0,"skippedTests":0}.items()),"XCUITest not successful")
    meta=load(attachment_dir/"manifest.json")
    def get(name, ext):
        out=[]
        for group in meta:
            if not re.search(r"ApplePlayerUITests[/\.]testPairedScreenEndpoints(?:\(\))?$",group["testIdentifier"]):continue
            for a in group["attachments"]:
                tit=a["suggestedHumanReadableName"];fn=a["exportedFileName"]
                if re.fullmatch(re.escape(name)+r"(?:$|[_. -].*)",tit) and fn.endswith(ext):
                    p=attachment_dir/fn
                    need(p.parent==attachment_dir and p.is_file() and not p.is_symlink(),"wrong attachment path")
                    out.append(p)
        need(len(out)==1,"missing/duplicate XCTest attachment")
        return out[0].read_bytes()
    receipt=json.loads(get("paired-receipt",".json"))
    rows=receipt["cases"]; nonce=receipt["nonce"]
    need(re.fullmatch(r"[A-Fa-f0-9-]{36}",nonce) and [r["case"] for r in rows]==list(CASES),"wrong XCTest state order")
    windows={}
    for lane in ["intro","portal"]:
        w=load(docs/f"parity-{nonce}-{lane}.json")
        need(w["nonce"]==nonce and w["lane"]==lane and w["lang"]=="ru" and w["top"]==62 and w["bottom"]==34 and w["left"]==w["right"]==0 and
             w["width"]==402 and w["height"]==874 and w["scale"]==3 and w["utcOffset"]==0 and not w["reduced"] and w["dark"] and not w["bold"] and not w["voiceOver"] and w["contentSize"]=="UICTContentSizeCategoryL" and
             w["appearance"]=="Spectrum" and w["gameStyle"]=="Spectrum" and w["noEarliestWeek"] and w["minutes"]==w["trackCount"]==w["plays"]==0,"iOS window/store evidence")
        windows[lane]=w
    need(windows["intro"]["utcMonday"]==windows["portal"]["utcMonday"]==monday(),"calendar crossed during capture")
    output.mkdir(mode=0o700)
    hashes=set()
    for r in rows:
        buf=get("paired-"+r["case"],".png");png(buf); digest=sha(buf)
        need(digest==r["sha256"] and digest not in hashes,"XCTest screenshot digest")
        hashes.add(digest);(output/(r["case"]+".png")).write_bytes(buf)
    save(output/"receipt.json",{"platform":"ios","build":{"source":IOS,"executableSha256":file_sha(host_binary)},
         "lang":"ru","ui":"Spectrum","welcomePalette":"Classic","appearancePalette":"Minimal","identity":"fresh-empty-guest",
         "utcMonday":monday(),"clock":"normal-endpoints","widthPx":1206,"heightPx":2622,"windows":windows,"cases":rows})

def joint(and_dir, ios_dir, out):
    a=load(and_dir/"receipt.json");b=load(ios_dir/"receipt.json")
    for key in ["lang","ui","welcomePalette","appearancePalette","identity","utcMonday","clock","widthPx","heightPx"]:
        need(a[key]==b[key],"cases not matched: "+key)
    need(a["build"]["source"]==BASE and b["build"]["source"]==IOS,"paired revision")
    digits=lambda x:re.findall(r"\d+",x)
    start=dt.date.fromisoformat(a["utcMonday"])
    keys=[str(start.day),str((start+dt.timedelta(days=6)).day)]
    ios_week=next((n["label"] for n in b["cases"][-1]["nodes"] if n["name"]=="date"),"")
    need(digits(a["observedWeekLabel"])==digits(ios_week)==keys,"dates not observed/matched")
    d=[]
    for p,data in [(and_dir,a),(ios_dir,b)]:
        need(sorted(x.name for x in p.iterdir())==sorted(["receipt.json"]+[c+".png" for c in CASES]),"unexpected published evidence")
        need(tuple(r["case"] for r in data["cases"])==CASES,"case set")
        for r in data["cases"]:
            buf=(p/(r["case"]+".png")).read_bytes();png(buf);need(sha(buf)==r["sha256"],"paired evidence checksum")
    for x,y in zip(a["cases"],b["cases"]):d.append({"case":x["case"],"androidSha256":x["sha256"],"iosSha256":y["sha256"]})
    out.mkdir(mode=0o700);save(out/"paired-cases.json",{"android":a["build"],"ios":b["build"],"utcMonday":a["utcMonday"],
          "cases":d,"visualEqualityAsserted":False,"motionCompared":False,"performanceMeasured":False})

def main():
    mode, vals=sys.argv[1],list(map(Path,sys.argv[2:]))
    if mode=="scope": scope(*vals)
    elif mode=="apk": package(*vals)
    elif mode=="android": Android(*vals).capture()
    elif mode=="ios": ios_export(*vals)
    elif mode=="join": joint(*vals)
    else: raise ValueError("unknown mode")
if __name__=="__main__":
    try: main()
    except Exception as e:
        print("parity capture refused: "+(str(e) if isinstance(e,ValueError) else type(e).__name__),file=sys.stderr)
        raise SystemExit(1)
