const { createRequire } = require("node:module");
const { RTCPeerConnection } = createRequire(new URL("../../MultiplayerServer/package.json", "file:"+__filename))("@roamhq/wrtc");
const { readFileSync }=require("node:fs");
const vm=require("node:vm");
const { test }=require("node:test");
const assert = require("node:assert/strict");
const { randomBytes, createHash } = require("node:crypto");
test("mixed iOS and Android bundled bridges transfer binary blocks and resumes after renegotiation", { timeout: 20_000 }, async () => {
    const received = [], control = [], opens = new Set(), signals = [];
    const peers = [];
    for (let index=0;index<2;index++) {
        const path=index===0 ? "../../Native/MultiplayerRTC.html" : "../../android/app/src/main/assets/match-rtc.html";
        const html=readFileSync(new URL(path,"file:"+__filename),"utf8");
        const code=html.split("<script>")[1].split("</script>")[0];
        const postMessage = x => {
            if (["offer","answer","ice"].includes(x.kind)) signals.push([1-index,x]);
            else if (x.kind==="open") opens.add(index);
            else if (x.kind==="binary") received.push(Buffer.from(x.value,"base64"));
            else if (x.kind==="control") control.push(JSON.parse(x.value));
        };
        const c = vm.createContext({RTCPeerConnection, ArrayBuffer, Uint8Array, setTimeout, atob,btoa,
            webkit:{messageHandlers:{multiplayer:{postMessage}}}, MagicRtc:{emit:(peer,kind,value)=>postMessage({peer,kind,value})}});
        vm.runInContext(code,c);peers.push(c.rtc);
    }
    const rtc=(index,kind,value="")=>peers[index]("other",kind,value,[]);
    try {
        async function connect() {
            opens.clear();
            await rtc(0,"dial");
            for(let i=0;!((opens.size===2) && !signals.length) && i<1200;i++){
                for(const [to,signal] of signals.splice(0)) await rtc(to,signal.kind,signal.value);
                await new Promise(resolve=>setTimeout(resolve,10));
            }
            assert.equal(opens.size,2);
        }
        const data = randomBytes(16384*12+215);
        const sha = bytes=>createHash("sha256").update(bytes).digest();
        const batch = async (first,count) => {
            await rtc(1,"control",JSON.stringify({kind:2,first,count}));
            for (let at=first;at<first+count;at++) {
                const bytes=data.subarray(at*16384, (at+1)*16384);
                const head=Buffer.alloc(8);head[0]=2;head.writeUInt32BE(at,4);
                assert.equal(await rtc(0,"binary",Buffer.concat([head,sha(bytes),bytes]).toString("base64")),true);
            }
            for(let n=0;received.length<first+count && n<300;n++) await new Promise(resolve=>setTimeout(resolve,10));
            assert.equal(received.length,first+count);
        };
        await connect();
        await batch(0,8);
        await rtc(0,"reset");await rtc(1,"reset");
        await connect();
        await batch(8,5);
        assert.equal(control[1].first,8);
        const restored=received.map((packet,i)=>{
            assert.equal(packet.readUInt32BE(4),i);
            assert.deepEqual(packet.subarray(8,40),sha(packet.subarray(40)));
            return packet.subarray(40);
        });
        assert.deepEqual(sha(Buffer.concat(restored)),sha(data));
        console.log("Mixed Android/iOS bridge on a local native WebRTC runtime: negotiated Data Channel, transferred 13 blocks, reconnected at block 8 and verified SHA-256");
    } finally { await rtc(0,"reset"); await rtc(1,"reset"); }
});
