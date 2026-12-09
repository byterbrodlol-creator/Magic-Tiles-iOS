import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createHash, randomBytes } from 'node:crypto';
import { openRelay,acceptRelay,cancelRelay,chunkSize,maxRelayMessage } from '../src/relay.ts';
import { songValid, type Song } from '../src/protocol.ts';
const hash=(x:Buffer)=>createHash('sha256').update(x).digest('hex');
const audio=randomBytes(chunkSize*12+215), map=randomBytes(93), cover=randomBytes(19);
const song:Song={id:crypto.randomUUID(),title:'Fixture',artist:'',ext:'wav',duration:30,count:12,difficulty:'Normal',engine:'Adaptive',mode:'Score Battle',format:1,audio:{size:audio.length,sha:hash(audio)},map:{size:map.length,sha:hash(map)},cover:{size:cover.length,sha:hash(cover)}};
const files=[map,cover,audio];
const request=(kind:number,first:number,count:number)=>({song:song.id,request:crypto.randomUUID(),kind,first,count});
function packet(r:ReturnType<typeof request>,index:number){const block=files[r.kind].subarray(index*chunkSize,(index+1)*chunkSize);const h=Buffer.alloc(8);h[0]=r.kind;h.writeUInt32BE(index,4);return {song:song.id,request:r.request,packet:Buffer.concat([h,Buffer.from(hash(block),'hex'),block]).toString('base64')};}
test('new guest receives map, cover and original audio, resumes interrupted window, verifies all hashes',()=>{
    assert.ok(songValid(song));let budget:ReturnType<typeof openRelay>|undefined;const restored:Buffer[][]=[[],[],[]];let now=0;
    for(const kind of [0,1,2]){let first=0;const count=Math.ceil(files[kind].length/chunkSize);while(first<count){const r=request(kind,first,Math.min(8,count-first));budget=openRelay(song,r,budget??undefined,now);assert.ok(budget);for(let n=0;n<r.count;n++){const msg=packet(r,first);assert.ok(JSON.stringify({v:1,type:'relayChunk',seq:100,to:crypto.randomUUID(),...msg}).length<maxRelayMessage);budget=acceptRelay(song,msg,budget!);assert.ok(budget);const raw=Buffer.from(msg.packet,'base64');assert.equal(hash(raw.subarray(40)),raw.subarray(8,40).toString('hex'));restored[kind].push(raw.subarray(40));first++;if(kind===2&&first===5){budget=cancelRelay(budget!)!;break;}}now+=1500;}assert.equal(hash(Buffer.concat(restored[kind])),hash(files[kind]));}
    assert.equal(budget?.bytes,audio.length+map.length+cover.length);
});
test('invalid, unsolicited, duplicate, stale and oversize packets rejected',()=>{
    const r=request(2,0,8);const b=openRelay(song,r,undefined,0)!;assert.ok(b);
    assert.equal(acceptRelay(song,packet(r,1),b),null);assert.equal(acceptRelay(song,packet(r,0),undefined),null);
    assert.equal(acceptRelay(song,{...packet(r,0),request:crypto.randomUUID()},b),null);
    assert.equal(acceptRelay(song,{...packet(r,0),song:crypto.randomUUID()},b),null);
    assert.equal(acceptRelay(song,{...packet(r,0),packet:'A'.repeat(25000)},b),null);
    const next=acceptRelay(song,packet(r,0),b)!;assert.ok(next);assert.equal(acceptRelay(song,packet(r,0),next),null);
    for(const bad of [{...r,first:-1},{...r,count:9},{...r,first:12,count:2},{...r,kind:7},{...r,request:'x'}])assert.equal(openRelay(song,bad,undefined,0),null);
    assert.equal(openRelay(song,request(0,0,1),next,100),null);
    assert.ok(openRelay(song,request(2,1,8),next,1200));
});
test('one guest cannot reuse another window, cancellation and three-transfer byte budget',()=>{
    const a=request(0,0,1), b=request(0,0,1);const x=openRelay(song,a,undefined,0)!,y=openRelay(song,b,undefined,0)!;
    assert.equal(acceptRelay(song,packet(a,0),y),null);assert.equal(acceptRelay(song,packet(b,0),cancelRelay(y)),null);
    assert.ok(acceptRelay(song,packet(a,0),x));const cap=3*(audio.length+map.length+cover.length);
    assert.equal(openRelay(song,a,{song:song.id,bytes:cap},0),null);
    const nearly=openRelay(song,a,{song:song.id,bytes:cap-1},0)!;assert.equal(acceptRelay(song,packet(a,0),nearly),null);
});
test('two, three and four guests have independent verified windows',()=>{
    for(const players of [2,3,4]){const r=Array.from({length:players-1},()=>request(2,0,8));let budgets=r.map(x=>openRelay(song,x,undefined,0)!);for(let i=0;i<8;i++){budgets=budgets.map((b,j)=>{assert.equal(b.window?.next,i);const n=acceptRelay(song,packet(r[j],i),b)!;assert.ok(n);return n;});}assert.ok(budgets.every(b=>b.window===undefined&&b.bytes===8*chunkSize));}
});
