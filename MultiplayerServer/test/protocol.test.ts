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
        const failed = {...initialStats(),state:"continue" as const,score,perfect:Math.floor(score/3),great:score%3===2?1:0,cool:score%3===1?1:0,miss:5};
        const continued = {...failed,state:"playing" as const,score:Math.max(0,score-50),continues:1};
        assert.equal(statsValid(continued,failed,song,15),true);
        assert.equal(statsValid({...continued,continues:2},continued,song,15),false);
        assert.equal(statsValid({...continued,score:score+3},failed,song,15),false);
        assert.equal(statsValid({...continued,miss:0},failed,song,15),false);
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
    assert.equal(statsValid({...initialStats(),state:"finished",score:60,perfect:20,combo:20,progress:1},initialStats(),ensemble,30,ids[0]),true);
    assert.equal(statsValid({...initialStats(),state:"finished",score:57,perfect:19,combo:19,progress:1},initialStats(),ensemble,30,ids[0]),false);
    assert.equal(statsValid(initialStats(),initialStats(),ensemble,5,"unknown"),false);
});


test("rejects scores without any judgement and score-only increments", () => {
    const zero=initialStats();
    assert.equal(statsValid({...zero,score:1},zero,song,5),false);
    assert.equal(statsValid({...zero,score:50_000},zero,song,0),false);
    const hit={...zero,score:3,perfect:1,combo:1};
    assert.equal(statsValid(hit,zero,song,1),true);
    assert.equal(statsValid({...hit,score:4},hit,song,10),false);
    assert.equal(statsValid({...hit,score:500},zero,song,1),false);
});
test("rejects impossible early hits and invalid elapsed time", () => {
    const zero=initialStats();
    for (const difficulty of ["Easy","Normal","Hard","Expert"]) {
        assert.equal(statsValid({...zero,perfect:100,combo:100,score:300},zero,{...song,difficulty},0),false);
        assert.equal(statsValid({...zero,perfect:2,combo:2,score:6},zero,{...song,difficulty},0),true);
    }
    assert.equal(statsValid(zero,zero,song,NaN),false);
});
test("allows taps, chords, holds, partial failed holds and batched updates", () => {
    const zero=initialStats();
    const taps={...zero,perfect:1,great:1,cool:1,score:6,combo:3,progress:0.1};
    assert.equal(statsValid(taps,zero,song,3),true);
    const hold={...taps,perfect:2,score:17,combo:4,progress:0.2};
    assert.equal(statsValid(hold,taps,song,6),true);
    const partial={...zero,miss:1,score:2};
    assert.equal(statsValid(partial,zero,song,2),true);
    assert.equal(statsValid({...partial,score:480},zero,song,2),false);
    const batch={...hold,perfect:8,score:35,combo:10,progress:0.5};
    assert.equal(statsValid(batch,hold,song,15),true);
    assert.equal(statsValid({...batch,combo:11},hold,song,15),false);
    assert.equal(statsValid({...batch,score:18},hold,song,15),false);
});
test("finished results need credible time, progress and resolved notes", () => {
    const zero=initialStats();
    const full={...zero,perfect:80,great:20,score:280,combo:100,progress:1,state:"finished" as const};
    for (const mode of ["Score Battle","Accuracy Battle","Survival"] as const) {
        const match={...song,mode};
        assert.equal(statsValid({...zero,state:"finished"},zero,match,30),false);
        assert.equal(statsValid({...full,progress:0},zero,match,30),false);
        assert.equal(statsValid({...full,perfect:50,combo:70,score:190},zero,match,30),false);
        assert.equal(statsValid(full,zero,match,20),false);
        assert.equal(statsValid(full,zero,match,30),true);
    }
});
test("continue cannot mint points or hits while waiting", () => {
    const failed={...initialStats(),perfect:10,score:30,miss:1,state:"continue" as const};
    assert.equal(statsValid({...failed,perfect:11,score:33},failed,song,12),false);
    assert.equal(statsValid({...failed,score:31},failed,song,12),false);
    assert.equal(statsValid({...failed,state:"playing",continues:1,perfect:11,score:0},failed,song,12),false);
    assert.equal(statsValid({...failed,state:"playing",continues:1,score:0},failed,song,12),true);
});
