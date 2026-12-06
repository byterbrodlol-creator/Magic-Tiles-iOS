import { spawn } from "node:child_process";
import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import WebSocket from "ws";

test("four delayed clients share a verified manifest, reconnect, start together and rematch", {timeout:45_000}, async t => {
    const local="http://127.0.0.1:18765";
    const origin=process.env.MT_TEST_WORKER_URL ?? local;
    const worker=origin===local ? spawn(process.execPath,["node_modules/wrangler/bin/wrangler.js","dev","--ip","127.0.0.1",
        "--port","18765","--persist-to",await import("node:fs/promises").then(fs=>fs.mkdtemp("/tmp/magic-tiles-worker-"))],
        {env:{...process.env,WRANGLER_SEND_METRICS:"false"},stdio:["ignore","ignore","pipe"]}) : null;
    let logs="";
    worker?.stderr.on("data", chunk=>logs+=chunk.toString());
    const sockets: WebSocket[]=[];
    t.after(()=>{ for(const ws of sockets) ws.terminate(); worker?.kill(); });
    for(let n=0;;n++){
        if(await fetch(origin+"/health").then(r=>r.ok).catch(()=>false)) break;
        if(n===100 || (worker!=null && worker.exitCode!==null)) throw new Error(logs || "Worker did not start");
        await sleep(100);
    }
    const post=async(path:string,name:string)=>fetch(origin+path,{
        method:"POST",headers:{"Content-Type":"application/json"},
        body:JSON.stringify({v:1,name,avatar:"music.note"}),
    });
    const first=await (await post("/v1/rooms","Host")).json();
    assert.match(first.code,/^\d{6}$/);
    const route="/v1/rooms/"+first.code;
    const others=[];
    for(const name of ["A","B","C"]) others.push(await (await post(route+"/join",name)).json());
    assert.equal((await post(route+"/join","Full")).status,409);
    const client=async(session:any,lag:number,initialSeq=0)=>{
        const ws=new WebSocket(origin.replace("http","ws")+route+"/connect",{headers:{Authorization:"Bearer "+session.token}});
        sockets.push(ws);
        let seq=initialSeq;
        const inbox:any[]=[];
        ws.on("message",raw=>inbox.push(JSON.parse(raw.toString())));
        await new Promise<void>((resolve,reject)=>{ ws.once("open",resolve);ws.once("error",reject); });
        return {ws,send:async(type:string,fields={})=>{
            await sleep(lag);ws.send(JSON.stringify({v:1,type,seq:++seq,...fields}));
        },get:async(predicate:(x:any)=>boolean)=>{
            for(let n=0;n<150;n++){
                const index=inbox.findIndex(predicate);
                if(index>=0) return inbox.splice(index,1)[0];
                await sleep(40);
            }
            throw new Error("Missing message: "+predicate.toString());
        }};
    };
    const [host,a,b,c]=await Promise.all([client(first,25),...others.map((s,i)=>client(s,80+i*60))]);
    const audio={sha:"aa".repeat(32),size:5000},map={sha:"bb".repeat(32),size:1200},cover={sha:"cc".repeat(32),size:100};
    const song={id:crypto.randomUUID(),title:"Local tune",artist:"Fixture",ext:"wav",duration:1,count:5,format:1,
        difficulty:"Easy",engine:"Classic",mode:"Score Battle",audio,map,cover};
    await a.send("song",{song}); // unauthorized
    await host.send("song",{song});
    await a.get(x=>x.type==="room" && x.song?.id===song.id);
    await a.send("signal",{song:song.id,to:first.id,data:{kind:"offer",value:"test SDP"}});
    assert.equal((await host.get(x=>x.type==="signal")).from,others[0].id);
    await b.send("loaded",{song:song.id,audio:audio.sha,map:map.sha,cover:"bad"});
    await b.send("ready",{song:song.id,ready:true});
    await host.send("start");
    assert.equal((await host.get(x=>x.type==="error")).type,"error");
    c.ws.close();
    const resumed=await client(others[2],200,50);
    for(const player of [a,b,resumed]) await player.send("loaded",{song:song.id,audio:audio.sha,map:map.sha,cover:cover.sha});
    await Promise.all([host,a,b,resumed].map(p=>p.send("ready",{song:song.id,ready:true})));
    await host.get(x=>x.type==="room" && x.members.every((p:any)=>p.ready));
    await host.send("start");
    const started=await Promise.all([host,a,b,resumed].map(p=>p.get(x=>x.type==="room" && x.phase==="match")));
    assert.equal(new Set(started.map(x=>x.start)).size,1);
    assert.equal(new Set(started.map(x=>x.song.map.sha)).size,1);
    await sleep(Math.max(0,started[0].start-Date.now()+1100));
    const stats={score:20,combo:0,perfect:1,great:1,cool:0,miss:1,progress:1,continues:0,state:"finished"};
    await Promise.all([host,a,b,resumed].map(p=>p.send("stats",{round:1,stats})));
    assert.ok((await host.get(x=>x.type==="room" && x.phase==="results")).members.every((m:any)=>m.rank===1));
    await host.send("rematch");
    assert.equal((await a.get(x=>x.type==="room" && x.phase==="lobby" && x.round===1)).song.id,song.id);
    await host.send("leave");
    assert.equal((await a.get(x=>x.type==="closed")).message,"Host left the room");
});
