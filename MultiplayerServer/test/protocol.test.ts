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


test("Ensemble supports 2–4 players, split stems and individual chart counts",()=>{
    const ids=Array.from({length:4},()=>crypto.randomUUID());
    const ensemble:Song={...song,engine:"Phonon",format:4,mode:"Ensemble",count:50,roles:[
        {player:ids[0],stems:["vocals","other"],count:20},{player:ids[1],stems:["drums","bass"],count:50}]};
    assert.equal(songValid(ensemble),true);
    const three:Song={...ensemble,roles:[
        {player:ids[0],stems:["vocals","bass"],count:20},
        {player:ids[1],stems:["drums"],count:30},
        {player:ids[2],stems:["other"],count:50}]};
    assert.equal(songValid(three),true);
    const fourSplit:Song={...ensemble,roles:[
        {player:ids[0],stems:["vocals"],part:"1/2",count:20},
        {player:ids[1],stems:["vocals"],part:"2/2",count:18},
        {player:ids[2],stems:["drums"],count:30},
        {player:ids[3],stems:["bass"],count:50}]};
    assert.equal(songValid(fourSplit),true);
    assert.equal(songValid({...fourSplit,format:3}),false);
    const fourFromOneStem:Song={...ensemble,count:23,roles:ids.map((player,index)=>({
        player,stems:["vocals"],part:`${index+1}/4`,count:20+index
    }))};
    assert.equal(songValid(fourFromOneStem),true);
    assert.equal(songValid({...ensemble,format:2}),false);
    assert.equal(songValid({...ensemble,format:3}),true);
    assert.equal(songValid({...fourSplit,roles:fourSplit.roles?.map((role,index)=>index===1?{...role,part:"1/2"}:role)}),false);
    assert.equal(songValid({...ensemble,roles:[
        {player:ids[0],stems:["drums"],count:20},{player:ids[1],stems:["drums"],count:50}]}),false);
    assert.equal(statsValid({...initialStats(),perfect:21},initialStats(),ensemble,5,ids[0]),false);
    assert.equal(statsValid({...initialStats(),state:"continue",miss:1},initialStats(),ensemble,5,ids[0]),false);
    assert.equal(statsValid({...initialStats(),state:"eliminated",miss:1},initialStats(),ensemble,5,ids[0]),true);
    assert.equal(statsValid({...initialStats(),state:"finished",perfect:20,combo:20,progress:1},initialStats(),ensemble,30,ids[0]),true);
    assert.equal(statsValid({...initialStats(),state:"finished",perfect:19,combo:19,progress:1},initialStats(),ensemble,30,ids[0]),false);
    assert.equal(statsValid(initialStats(),initialStats(),ensemble,5,"unknown"),false);
});
