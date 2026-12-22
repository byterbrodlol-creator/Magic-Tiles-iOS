#!/usr/bin/env bash
# Exact code used by the device observer; no Android runtime or fake application underneath.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
base=$(cd "$(dirname "$0")" && pwd)
cat > "$tmp/ObserverProof.java" <<'JAVA'
package dev.magictiles.android.game;
import java.util.List;

public final class ObserverProof {
    static final String APP="dev.magictiles.android";
    static RouteBoardObserver.Node node(String pkg, boolean visible, String text, String description, boolean enabled, int right) {
        return RouteBoardObserver.node(APP,pkg,visible,text,description,enabled,false,false,10,20,right,100);
    }
    static void confirm(boolean ok, String caseName) {
        if(!ok) throw new AssertionError(caseName);
    }
    public static void main(String[] args) {
        final var ready=node(APP,true,"НАЧАТЬ","Start",true,70);
        final var title=node(APP,true,"Synthetic track, Exact artist","",true,70);
        final var unready=node(APP,true,"НАЧАТЬ","Start",false,70);
        final var modalExit=node(APP,true,"Exit","",true,70);
        final var boardExit=node(APP,true,"","Exit",true,70);
        confirm(RouteBoardObserver.target(List.of(title),"Synthetic track",false,true,true)==title,"known merged song row");
        confirm(RouteBoardObserver.target(List.of(title),"Synthetic",false,true,true)==null,"no partial song title");
        confirm(RouteBoardObserver.target(List.of(ready),"Start",true,false,true)==ready,"unique genuine Ready");
        confirm(ready.x==40f && ready.y==60f,"exact measured center, no fixed tap coords");
        confirm(RouteBoardObserver.target(List.of(unready),"Start",true,false,true)==null,"reject disabled Ready action");
        confirm(RouteBoardObserver.target(List.of(ready, ready),"Start",true,false,true)==null,"reject ambiguous Ready");
        confirm(RouteBoardObserver.target(List.of(ready),"Play",true,false,true)==null,"no action substitution");
        confirm(node("other.test.app",true,"","Start",true,70)==null,"reject other foreground package");
        confirm(node(APP,false,"","Start",true,70)==null,"reject offscreen node");
        confirm(node(APP,true,"","Start",true,10)==null,"reject zero-width hit target");
        confirm(RouteBoardObserver.target(List.of(boardExit, modalExit),"Exit",false,false,true)==modalExit,"finish uses score-overlay action only");
        confirm(RouteBoardObserver.target(List.of(boardExit, modalExit),"Exit",true,false,true)==boardExit,"exit Ready uses board action only");
        confirm(RouteBoardObserver.target(List.of(modalExit),"MISS",false,false,false)==null,"do not infer MISS from exit");
        final var checkedChip=RouteBoardObserver.node(APP,APP,true,"Hard","",true,false,true,10,20,60,90);
        final var selectedTab=RouteBoardObserver.node(APP,APP,true,"Play","",true,true,false,10,20,60,90);
        confirm(checkedChip.activeChoice(),"Compose checked FilterChip is an actual selected choice");
        confirm(selectedTab.activeChoice(),"native selected tab remains an actual selected choice");
        confirm(!ready.activeChoice(),"an enabled action is not automatically selected");
        System.out.println("VION board observer: 16 expected real-label, stage-separation and negative-control cases passed.");
    }
}
JAVA
compiler=(javac --release 17)
if ! command -v javac >/dev/null; then
  compiler=(java --module jdk.compiler/com.sun.tools.javac.Main -source 17 -target 17 -Xlint:-options)
fi
"${compiler[@]}" -d "$tmp" "$base/../app/src/androidTest/java/dev/magictiles/android/game/RouteBoardObserver.java" "$tmp/ObserverProof.java"
java -classpath "$tmp" dev.magictiles.android.game.ObserverProof
