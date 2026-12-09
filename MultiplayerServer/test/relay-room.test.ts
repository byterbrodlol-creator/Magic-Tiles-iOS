import { spawn } from 'node:child_process';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as sleep } from 'node:timers/promises';
import { mkdtemp } from 'node:fs/promises';
import { createHash, randomBytes } from 'node:crypto';
import WebSocket from 'ws';
import { chunkSize } from '../src/relay.ts';

test('room relay authenticates sender, resumes offsets, requires loaded host and guests, rematches and closes', {timeout:60_000}, async t=>{
    const origin='http://127.0.0.1:18769';
    const worker=spawn(process.execPath,['node_modules/wrangler/bin/wrangler.js','dev','--ip','127.0.0.1','--port','18769','--persist-to',await mkdtemp('/tmp/mt-relay-')],{env:{...process.env,WRANGLER_SEND_METRICS:'false'},stdio:['ignore','ignore','pipe']});
    const sockets:WebSocket[]=[];let logs='';worker.stderr.on('data',x=>logs+=x.toString());
    t.after(()=>{for(const ws of sockets)ws.terminate();worker.kill()});
    for(let i=0;;i++){if(await fetch(origin+'/health').then(x=>x.ok).catch(()=>false))break;if(i>=150||worker.exitCode!==null)throw new Error(logs||'Worker unavailable');await sleep(100)}
    const post=async(path:string,name:string)=>(await fetch(origin+path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({v:1,name,avatar:'music.note',relay:1})})).json();
    const h=await post('/v1/rooms','Host');const path='/v1/rooms/'+h.code;
    const sessions=await Promise.all(['A','B','C'].map(n=>post(path+'/join',n)));
    async function connect(session:any,lag:number,seq=0){
        const ws=new WebSocket(origin.replace('http','ws')+path+'/connect',{headers:{Authorization:'Bearer '+session.token}});sockets.push(ws);
        const inbox:any[]=[];ws.on('message',x=>inbox.push(JSON.parse(x.toString())));
        await new Promise<void>((res,rej)=>{ws.once('open',res);ws.once('error',rej)});
        return {ws,inbox,send:async(type:string,fields={})=>{await sleep(lag);ws.send(JSON.stringify({v:1,type,seq:++seq,...fields}))},get:async(pred:(x:any)=>boolean)=>{for(let i=0;i<200;i++){const j=inbox.findIndex(pred);if(j>=0)return inbox.splice(j,1)[0];await sleep(30)}throw new Error('Missing event '+pred.toString())}};
    }
    const host=await connect(h,20);let [a,b,c]=await Promise.all(sessions.map((s,i)=>connect(s,40+70*i)));
    const sha=(x:Buffer)=>createHash('sha256').update(x).digest('hex');
    const audio=randomBytes(chunkSize*2+5),map=randomBytes(80);const parts=[map,Buffer.alloc(0),audio];
    const song={id:crypto.randomUUID(),title:'Fixture',artist:'',ext:'wav',duration:1,count:3,format:1,difficulty:'Easy',engine:'Adaptive',mode:'Score Battle',audio:{sha:sha(audio),size:audio.length},map:{sha:sha(map),size:map.length}};
    await host.send('song',{song});const published=await a.get(x=>x.type==='room'&&x.song?.id===song.id);assert.equal(published.relayAvailable,true);assert.ok(published.members.every((p:any)=>!p.loaded));
    const req=(kind:number,first:number,count:number)=>({song:song.id,request:crypto.randomUUID(),kind,first,count});
    const packet=(r:ReturnType<typeof req>,index:number)=>{const bytes=parts[r.kind].subarray(index*chunkSize,(index+1)*chunkSize);const head=Buffer.alloc(8);head[0]=r.kind;head.writeUInt32BE(index,4);return {song:song.id,request:r.request,packet:Buffer.concat([head,Buffer.from(sha(bytes),'hex'),bytes]).toString('base64')};};
    let r=req(2,0,3);await a.send('relayRequest',r);assert.equal((await host.get(x=>x.type==='relayRequest'&&x.request===r.request)).from,sessions[0].id);
    await b.send('relayChunk',{to:sessions[0].id,...packet(r,0)}); // not host
    await host.send('relayChunk',{to:sessions[1].id,...packet(r,0)}); // no matching window
    await sleep(250);assert.ok(!a.inbox.some(x=>x.type==='relayChunk'));assert.ok(!b.inbox.some(x=>x.type==='relayChunk'));
    await host.send('relayChunk',{to:sessions[0].id,...packet(r,0)});const first=Buffer.from((await a.get(x=>x.type==='relayChunk')).packet,'base64').subarray(40);
    const closed=new Promise<void>(res=>a.ws.once('close',()=>res()));a.ws.close();await closed;
    a=await connect(sessions[0],250,100);r=req(2,1,2);await a.send('relayRequest',r);await host.get(x=>x.type==='relayRequest'&&x.request===r.request);
    const restored=[first];for(let i=1;i<3;i++){await host.send('relayChunk',{to:sessions[0].id,...packet(r,i)});const x=await a.get(x=>x.type==='relayChunk'&&x.request===r.request);const raw=Buffer.from(x.packet,'base64');assert.equal(sha(raw.subarray(40)),raw.subarray(8,40).toString('hex'));restored.push(raw.subarray(40))};assert.equal(sha(Buffer.concat(restored)),song.audio.sha);
    for(const p of [a,b,c]){await p.send('loaded',{song:song.id,audio:song.audio.sha,map:song.map.sha});await p.send('ready',{song:song.id,ready:true})}
    await host.send('ready',{song:song.id,ready:true});await host.send('start');await host.get(x=>x.type==='error');
    await host.send('loaded',{song:song.id,audio:song.audio.sha,map:song.map.sha});await host.send('ready',{song:song.id,ready:true});await host.get(x=>x.type==='room'&&x.members.every((p:any)=>p.ready&&p.loaded));
    await host.send('start');const started=await Promise.all([host,a,b,c].map(p=>p.get(x=>x.type==='room'&&x.phase==='match')));assert.equal(new Set(started.map(x=>x.start)).size,1);
    await sleep(Math.max(0,started[0].start-Date.now()+1100));const stats={score:5,combo:0,perfect:1,great:1,cool:0,miss:1,progress:1,continues:0,state:'finished'};
    await Promise.all([host,a,b,c].map(p=>p.send('stats',{round:started[0].round,stats})));
    const result=await host.get(x=>x.type==='room'&&x.phase==='results');assert.ok(result.members.every((p:any)=>p.rank===1));
    await host.send('rematch');assert.equal((await a.get(x=>x.type==='room'&&x.phase==='lobby'&&x.round===started[0].round)).song.id,song.id);
    await host.send('leave');assert.equal((await a.get(x=>x.type==='closed')).message,'Host left the room');
});
