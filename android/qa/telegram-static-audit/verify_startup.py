#!/usr/bin/env python3
"""Check binary-manifest receipts and selected actual APK startup disassembly offline."""
from pathlib import Path
import re
import sys
base=Path(sys.argv[1])
def read(n):
    # dexdump can emit raw modified UTF-8 encoded Kotlin annotation payloads.
    # The checked DEX descriptors and opcodes are strictly ASCII; retain raw SHA in receipt.
    return (base/n).read_text(encoding="utf-8",errors="replace" if n.endswith("-dex.txt") else "strict")
def manifest(name):
    stack=[]
    for s in read(name).splitlines():
        element=re.match(r"^( +)E: (\S+) \(line=",s)
        attribute=re.match(r"^( +)A: ([^=( ]+)(?:\(.*?\))?=(.+)$",s)
        if element:
            indent=len(element[1])
            node={"tag":element[2],"attrs":{},"children":[]}
            while stack and stack[-1][0]>=indent:stack.pop()
            if stack:stack[-1][1]["children"].append(node)
            else:root=node
            stack.append((indent,node))
        elif attribute and stack:
            value=attribute[3]
            m=re.match(r'"([^"]*)"',value)
            stack[-1][1]["attrs"][attribute[2]]=m[1] if m else value
    return root
def child(node,tag):
    seq=[x for x in node["children"] if x["tag"]==tag]
    assert len(seq)==1,(tag,seq)
    return seq[0]
def names(node,tag):
    return {x["attrs"]["android:name"] for x in node["children"] if x["tag"]==tag}
main=manifest("app.txt"); instr=manifest("test.txt")
assert main["attrs"]["package"]=="dev.magictiles.android"
assert instr["attrs"]["package"]=="dev.magictiles.android.test"
app=child(main,"application"); test=child(instr,"application")
assert all("android:name" not in x["attrs"] for x in (app,test))
assert app["attrs"].get("android:appComponentFactory")=="androidx.core.app.CoreComponentFactory"
assert "android:appComponentFactory" not in test["attrs"]
runner=child(instr,"instrumentation")["attrs"]
assert runner["android:name"]=="androidx.test.runner.AndroidJUnitRunner"
assert runner["android:targetPackage"]=="dev.magictiles.android" and "android:targetProcesses" not in runner
assert names(app,"activity")=={
 "dev.magictiles.android.MainActivity",
 "androidx.activity.ComponentActivity",
 "com.google.android.gms.auth.api.signin.internal.SignInHubActivity",
 "com.google.android.gms.common.api.GoogleApiActivity",
 "net.openid.appauth.AuthorizationManagementActivity",
 "net.openid.appauth.RedirectUriReceiverActivity",
}
for namespace in (app,test):
    assert "android:process" not in namespace["attrs"]
    for node in namespace["children"]:
        assert "android:process" not in node["attrs"]
assert all(not names(n,"activity-alias") for n in (app,test))
assert names(test,"activity")=={
 "androidx.test.core.app.InstrumentationActivityInvoker$BootstrapActivity",
 "androidx.test.core.app.InstrumentationActivityInvoker$EmptyActivity",
 "androidx.test.core.app.InstrumentationActivityInvoker$EmptyFloatingActivity",
}
assert all(not names(test,kind) for kind in ("provider","service","receiver","meta-data"))
provider_names={
 "dev.magictiles.android.sources.online.CatalogContentProvider",
 "dev.magictiles.android.sources.CloudContentProvider",
 "androidx.core.content.FileProvider",
 "androidx.startup.InitializationProvider",
}
assert names(app,"provider")==provider_names
assert names(app,"service")=={
 "dev.magictiles.android.player.PlaybackService",
 "com.google.android.gms.auth.api.signin.RevocationBoundService",
}
assert names(app,"receiver")=={
 "dev.magictiles.android.player.PlaybackButtonReceiver",
 "androidx.profileinstaller.ProfileInstallReceiver",
}
startup=next(x for x in app["children"] if x["attrs"].get("android:name")=="androidx.startup.InitializationProvider")
initializers={
 "androidx.emoji2.text.EmojiCompatInitializer":"Ljava/lang/Boolean;",
 "androidx.lifecycle.ProcessLifecycleInitializer":"Landroidx/lifecycle/LifecycleOwner;",
 "androidx.profileinstaller.ProfileInstallerInitializer":"Landroidx/profileinstaller/ProfileInstallerInitializer$Result;",
}
assert names(startup,"meta-data")==set(initializers)
def method(dump, signature):
    lines=dump.splitlines()
    num=[n for n,l in enumerate(lines) if re.search(r"\|\[[0-9a-f]+\] ",l) and l.endswith(signature)]
    assert len(num)==1,signature
    n=num[0]
    end=next((i for i in range(n+1,len(lines)) if "catches " in lines[i]),n+1)
    return "\n".join(lines[n+1:end])
def external_refs(block):
    return re.findall(r"L(?:dev/magictiles/android|org/drinkless/tdlib)/[^;\s]+;",block)
def class_block(dump, suffix):
    marker="Class descriptor  : 'L"+suffix+";'"
    return dump[dump.index(marker):].split("\n  Class descriptor  : ",1)[0]
ad=read("app-dex.txt"); td=read("test-dex.txt")
for owner in sorted(provider_names):
    if owner.startswith("dev."):
        body=method(ad,owner+".onCreate:()Z")
        opcodes=[line.split(":",2)[-1].lstrip() for line in body.splitlines() if re.search(r"\|[0-9a-f]+:",line)]
        assert len(opcodes)==2 and opcodes[0].startswith("const/4") and opcodes[1].startswith("return ")
for owner,ret in initializers.items():
    dep=method(ad,owner+".dependencies:()Ljava/util/List;")
    assert not external_refs(dep)
    classes=set(re.findall(r"const-class [^,]+, (L[^;]+;)",dep))
    assert classes <= {"Landroidx/lifecycle/ProcessLifecycleInitializer;"}
    assert not external_refs(method(ad,owner+".create:(Landroid/content/Context;)"+ret))
rule="androidx.compose.ui.test.junit4.AndroidComposeTestRule_androidKt."
body=method(td,rule+"createComposeRule:()Landroidx/compose/ui/test/junit4/ComposeContentTestRule;")
assert "const-class" in body and "Landroidx/activity/ComponentActivity;" in body
assert ".createAndroidComposeRule:(Ljava/lang/Class;)" in body
assert not external_refs(body)
scenario=method(td,rule+"createAndroidComposeRule:(Ljava/lang/Class;)Landroidx/compose/ui/test/junit4/AndroidComposeTestRule;")
assert "Landroidx/test/ext/junit/rules/ActivityScenarioRule;.<init>:(Ljava/lang/Class;)V" in scenario
assert not external_refs(scenario)
assert not external_refs(method(ad,"androidx.activity.ComponentActivity.onCreate:(Landroid/os/Bundle;)V"))
for dto in ("TgState","TgAudio","TgCard"):
    block=class_block(ad,"dev/magictiles/android/sources/"+dto)
    forbidden=re.search(r"Ldev/magictiles/android/sources/TelegramSource(?:\$[^;]+)?;|Lorg/drinkless/tdlib/",block)
    assert forbidden is None,(dto,forbidden.group(0) if forbidden else None)
    if re.search(r"name\s+: '<clinit>'",block):
        stem="dev.magictiles.android.sources."+dto
        body=method(block,stem+".<clinit>:()V")
        opcodes=[line.split(":",2)[-1].lstrip() for line in body.splitlines() if re.search(r"\|[0-9a-f]+:",line)]
        assert opcodes and all(
            re.match(r"^(const[/ -]|return-void)",op) or
            (op.startswith("sput ") and "Ldev/magictiles/android/sources/"+dto+";." in op)
            for op in opcodes
        ),(dto,opcodes)
        print(dto,"static initializer:",*[op.split()[0] for op in opcodes])
assert "new-instance" in method(ad,"dev.magictiles.android.sources.TelegramSource$Companion.get:(Landroid/content/Context;)Ldev/magictiles/android/sources/TelegramSource;")

hub="dev/magictiles/android/sources/TelegramAlbumVisualAcceptanceTest"
descriptor="L"+hub+";"
assert td.count("Class descriptor  : '"+descriptor+"'")==1
parent=re.search(
    r"(?m)^Class #(\d+) annotations:\n((?:(?!^Class #)[\s\S])*?)\n?^Class #\1[ \t]+-\n[ \t]*Class descriptor  : '"+re.escape(descriptor)+r"'\s*$",
    td,
)
assert parent is not None, "No actual harness annotations in the newly built tester"
ann=parent[2]
annotated={}
for block in re.split(r"(?m)(?=^Annotations on method #)",ann):
    m=re.match(r"Annotations on method #\d+ '([^']+)'",block)
    if m: annotated[m[1]]=block
want={
    "scrolledLastRowHoldsGeometryAndPaintAcrossMissingSampleThenFinishes",
    "realCancelAndRetryControlsRetainNineCommitsAndExposeRealTransferFailure",
    "emptyAndServiceErrorUseTheActualNoticeWithoutTransportOrFakeBatchActions",
}
assert {k for k,v in annotated.items() if "VISIBILITY_RUNTIME Lorg/junit/Test;" in v}==want
assert "VISIBILITY_RUNTIME Lorg/junit/Rule;" in annotated.get("getRule","")
pattern=r"Class descriptor  : '(L"+re.escape(hub)+r"(?:\$[^;]+)?;)'"
descs=re.findall(pattern,td)
assert len(descs)>=4 and len(set(descs))==len(descs)
fixture="\n".join(class_block(td,d[1:-1]) for d in descs)
assert ".createComposeRule:()Landroidx/compose/ui/test/junit4/ComposeContentTestRule;" in fixture
for component in ("TelegramBatch","TelegramCollectionHeader","telegramCatalogNotice","telegramFileProgress","telegramTransferRows"):
    assert component in fixture,component
for forbidden in (
    r"Ldev/magictiles/android/sources/(?:TelegramSource(?:\$[^;]+)?|SourcesScreenKt);",
    r"Ldev/magictiles/android/(?:MainActivity|settings/AccountClient|library/LibraryStore|player/PlaybackService)[^;]*;",
    r"Lorg/drinkless/tdlib/|Lokhttp3/|Ljava/net/|Landroid/webkit/|Ljava/io/(?:File|FileInputStream|FileOutputStream);",
):
    assert re.search(forbidden,fixture) is None,"Unexpected live app/provider/file reference in the actual harness slice"

# Fail closed on any newly eager type; INTERNET is deliberately still declared.
assert "android.permission.INTERNET" in names(main,"uses-permission")
file_paths=manifest("file-provider-paths.txt")
assert file_paths["tag"]=="paths"
assert file_paths["children"]==[{"tag":"cache-path","attrs":{"name":"weekly-posters","path":"weekly-posters/"},"children":[]}]
print("PASS: new exact app/test merged manifests, prior startup envelope, ComponentActivity rule/default runner and three exact harness tests")
print("STATIC ONLY: the actual APK DEX boundaries were inspected before any device; the app retains Android INTERNET permission")
