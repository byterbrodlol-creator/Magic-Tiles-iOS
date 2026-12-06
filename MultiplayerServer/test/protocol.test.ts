import { test } from "node:test";
import assert from "node:assert/strict";
import { initialStats, accuracy, compare, songValid, statsValid } from "../src/protocol.ts";
import type { Song } from "../src/protocol.ts";

const part = { sha: "ab".repeat(32), size: 1024 };
const song: Song = { id: crypto.randomUUID(), title:"Fixture", artist:"Test", ext:"wav", duration:30, count:100,
    difficulty:"Hard", engine:"Adaptive", mode:"Score Battle", format:1, audio:part, map:part };

test("validates file sizes, types, checksum syntax, and map version", () => {
    assert.equal(songValid(song),true);
    for (const bad of [{ext:"../wav"},{format:2},{audio:{...part,size:100_000_000}},{map:{...part,sha:"x"}}]) {
        assert.equal(songValid({...song,...bad}),false);
    }
});
test("continue charges exactly 50 once and never drops below zero", () => {
    for (const score of [20,75]) {
        const failed = {...initialStats(),state:"continue" as const,score,miss:5};
        const continued = {...failed,state:"playing" as const,score:Math.max(0,score-50),continues:1};
        assert.equal(statsValid(continued,failed,song,5),true);
        assert.equal(statsValid({...continued,continues:2},continued,song,5),false);
        assert.equal(statsValid({...continued,score:score+3},failed,song,5),false);
        assert.equal(statsValid({...continued,miss:0},failed,song,5),false);
    }
});
test("fixed chart denominator penalizes skipping and extra misses", () => {
    const full = {...initialStats(),perfect:80,great:20};
    const skipped = {...initialStats(),perfect:50};
    assert.ok(accuracy(full,100)>accuracy(skipped,100));
    assert.equal(accuracy(skipped,100),0.5);
    assert.ok(accuracy({...full,miss:5},100)<accuracy(full,100));
});
test("all modes and shared places", () => {
    const a = {...initialStats(),score:90,perfect:50,progress:0.6,state:"eliminated" as const};
    const b = {...a,score:80,perfect:65};
    assert.ok(compare(a,b,song)<0);
    assert.ok(compare(a,b,{...song,mode:"Accuracy Battle"})>0);
    assert.ok(compare(a,{...b,state:"finished",progress:0.61},{...song,mode:"Survival"})>0);
    assert.equal(compare(a,a,song),0);
    assert.equal(statsValid({...initialStats(),state:"finished"},initialStats(),song,5),false);
});
