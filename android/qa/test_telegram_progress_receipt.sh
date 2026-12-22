#!/usr/bin/env bash
# Hermetic JVM proof for the production reducer. No Android device or provider required.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
cat > "$out/Proof.java" <<'JAVA'
package dev.magictiles.android.sources;

public final class Proof {
    static void same(float expected, float actual) {
        if (Float.compare(expected, actual) != 0) {
            throw new AssertionError("Expected " + expected + ", got " + actual);
        }
    }
    static void check(boolean value, String explanation) {
        if (!value) throw new AssertionError(explanation);
    }
    public static void main(String[] args) {
        TelegramFileProgress receipt = null;
        float last = .9f;
        for (int step = 1; step <= 7; step++) {
            receipt = TelegramFileProgress.receive(receipt, 1, 10, 50, step / 8f);
            float progress = TelegramFileProgress.albumFraction(9, 10, receipt.value);
            check(progress >= last, "last-file trace must be monotonic");
            last = progress;
        }
        same(.9875f, last);
        for (Float event : new Float[]{null, Float.NaN, Float.POSITIVE_INFINITY, .06f, null}) {
            receipt = TelegramFileProgress.receive(receipt, 1, 10, 50, event);
            same(.875f, receipt.value);
            same(.9875f, TelegramFileProgress.albumFraction(9, 10, receipt.value));
        }
        receipt = TelegramFileProgress.receive(receipt, 1, 10, 50, 1f);
        check(TelegramFileProgress.albumFraction(9, 10, receipt.value) < 1f,
                "received is not saved");
        same(1f, TelegramFileProgress.albumFraction(10, 10, null));
        check(TelegramFileProgress.receive(receipt, 2, 10, 50, null).value == null,
                "retry clears the same file's prior progress");
        check(TelegramFileProgress.receive(receipt, 1, 11, 51, null).value == null,
                "the next recording cannot inherit old progress");
        check(TelegramFileProgress.receive(receipt, 1, 10, 51, null).value == null,
                "changed file in the same message cannot inherit old progress");
        check(TelegramFileProgress.receive(null, 1, 10, 50, null).value == null,
                "a fresh owner starts without progress");
        same(.9f, TelegramFileProgress.albumFraction(9, 10, null)); // cancellation/error: only saved rows remain
        same(0f, TelegramFileProgress.albumFraction(0, 0, null));
        System.out.println("PASS: seven-step synthetic finish, delayed commit, cancellation/error, retry, file/owner reset and empty state.");
    }
}
JAVA
if command -v javac >/dev/null; then
    compiler=(javac)
else
    compiler=(java -m jdk.compiler/com.sun.tools.javac.Main)
fi
"${compiler[@]}" -source 8 -target 8 -Xlint:-options -d "$out" "$here/../app/src/main/java/dev/magictiles/android/sources/TelegramFileProgress.java" "$out/Proof.java"
java -cp "$out" dev.magictiles.android.sources.Proof
