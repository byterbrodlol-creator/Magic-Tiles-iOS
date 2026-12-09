import { DurableObject } from "cloudflare:workers";
import { version, avatarNames, initialStats, compare, accuracy, integer, number, str, record, terminal, songValid, statsValid } from "./protocol";
import type { Song, Stats } from "./protocol";
import { accountRoute, identity, sessionAlive, PasswordAuth, visibleNickname } from "./accounts";
import type { AccountProfile } from "./accounts";
import { xpActivity, xpDay } from "./xp";
import { blockedBetween, resolveInvitation, consumeInvitation } from "./social";
import { openRelay, acceptRelay, cancelRelay, maxRelayMessage, type RelayBudget } from "./relay";
export { PasswordAuth };

export interface Env { ROOM: DurableObjectNamespace<Room>; ENTRY_LIMIT: RateLimit; DB: D1Database;
    PASSWORD_AUTH: DurableObjectNamespace<PasswordAuth>; AUTH_LIMIT: RateLimit; TURN_KEY_ID?: string; TURN_API_TOKEN?: string; RELAY_ENABLED?:string }
type Member = { id: string; token: string; name: string; avatar: string; ready: boolean; loaded: boolean;
    download: number; ping: number; seq: number; last: number; stats: Stats; account?: boolean; maxChartFormat?:number; avatarJpeg?: string; maxCombo?:number; relayCapable?:boolean; relaySong?:string; relayBytes?:number };
type State = { code: string; instance?:string; host: string; members: Member[]; expires: number; song?: Song;
    round: number; start: number; end: number; matchId?: string; resultsPending?: boolean; closing?:boolean; phase: "lobby" | "match" | "results" };
type Attachment = { id: string; window: number; requests: number; stats: number; turn: number; accountSession?: string; checkedAt?: number; relay?:RelayBudget };

const lifetime = 20 * 60_000;
const grace = 45_000;
const json = (v: unknown, status = 200) => Response.json(v, { status, headers: { "Cache-Control":"no-store" } });
const uid = () => crypto.randomUUID();
async function hash(value: string) {
    return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))),
        byte => byte.toString(16).padStart(2, "0")).join("");
}
async function smallBody(request: Request) {
    const reader = request.body?.getReader();
    if (!reader) return null;
    const bytes = new Uint8Array(1024);
    let at = 0;
    for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        if (at + value.length > bytes.length) { await reader.cancel(); return null; }
        bytes.set(value, at);
        at += value.length;
    }
    try { return JSON.parse(new TextDecoder().decode(bytes.subarray(0, at))); }
    catch { return null; }
}
function roomCode() {
    const random = new Uint32Array(1);
    do { crypto.getRandomValues(random); } while (random[0] >= 4_294_000_000);
    return String(random[0] % 1_000_000).padStart(6, "0");
}

export default {
    async fetch(request: Request, env: Env) {
        const path = new URL(request.url).pathname;
        if (path === "/health" && request.method === "GET") return json({ v: version, ok: true });
        if (path.startsWith("/v1/accounts/")) {
            try { return await accountRoute(request,env,path); }
            catch { return json({error:"Account service is temporarily unavailable."},503); }
        }
        const route = /^\/v[12]\/rooms\/(\d{6})\/(join|connect)$/.exec(path);
        const create = /^\/v[12]\/rooms$/.test(path) && request.method === "POST";
        const accountRoom = path.startsWith("/v2/");
        const roomKey=(code:string)=>accountRoom ? "account:"+code : code;
        if (!create && (!route || (route[2] === "join" ? request.method !== "POST" : request.method !== "GET"))) {
            return json({ error: "Unknown endpoint" }, 404);
        }
        const { success } = await env.ENTRY_LIMIT.limit({ key: request.headers.get("CF-Connecting-IP") ?? "local" });
        if (!success) return json({ error: "Too many requests. Try again in a minute." }, 429);
        const user=accountRoom ? await identity(env.DB,request.headers.get(
            route?.[2]==="connect" ? "X-Account-Authorization":"Authorization")) : null;
        if(accountRoom&&!user) return json({error:"Sign in to enter this room."},401);
        if (route?.[2] === "connect") {
            if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") return json({ error: "WebSocket required" }, 426);
            const headers=new Headers(request.headers);
            headers.delete("X-Verified-Account");
            headers.delete("X-Verified-Session");
            headers.delete("X-Account-Authorization");
            if(user){
                headers.set("X-Verified-Account",user.profile.id);
                headers.set("X-Verified-Session",user.sessionId);
            }
            return env.ROOM.getByName(roomKey(route[1])).fetch(new Request(request,{headers}));
        }
        const input = await smallBody(request);
        if (!record(input) || input.v !== version || (!user && (!str(input.name,24) || !input.name.trim() ||
            /[\u0000-\u001f\u007f]/.test(input.name) || !avatarNames.includes(String(input.avatar))))) {
            return json({ error: "Invalid profile or protocol version" }, 400);
        }
        const name=user ? visibleNickname(user.profile) : String(input.name).trim(), avatar=user?.profile.avatar ?? String(input.avatar);
        let invitation:{id:string;actor:string;instance:string}|null=null;
        if(input.invitation!==undefined){
            if(!user||create||!route)return json({error:"Invalid invitation."},400);
            invitation=await resolveInvitation(env.DB,user.profile.id,input.invitation,route[1]);
            if(!invitation)return json({error:"Invitation expired or unavailable."},409);
        }
        for (let attempt = 0; attempt < (create ? 8 : 1); attempt++) {
            const code = route?.[1] ?? roomCode();
            const result = await env.ROOM.getByName(roomKey(code)).enter(code, name, avatar, create,user?.profile, user && input.chartFormat===4 ? 4:user && input.chartFormat===3 ? 3:user && input.chartFormat===2 ? 2:1,invitation ? {instance:invitation.instance,host:invitation.actor}:undefined,input.relay===1);
            if(result.status===200 && invitation && user)await consumeInvitation(env.DB,invitation.id,user.profile.id).catch(()=>{});
            if (!create || result.status !== 409) return json(result.value, result.status);
        }
        return json({ error: "Room allocation failed. Try again." }, 503);
    },
} satisfies ExportedHandler<Env>;

export class Room extends DurableObject<Env> {
    private room?: State;
    private sql: SqlStorage;
    private alarmAt = 0;
    private lastStatsSave=0;
    private messageTails=new Map<WebSocket,{tail:Promise<void>;pending:number}>();

    constructor(ctx: DurableObjectState, env: Env) {
        super(ctx, env);
        this.sql = ctx.storage.sql;
        this.sql.exec("CREATE TABLE IF NOT EXISTS room (id INTEGER PRIMARY KEY, payload TEXT NOT NULL)");
        const saved = this.sql.exec<{ payload: string }>("SELECT payload FROM room WHERE id=1").toArray()[0];
        if (saved) this.room = JSON.parse(saved.payload);
    }
    private save() {
        this.sql.exec("INSERT OR REPLACE INTO room VALUES (1, ?)", JSON.stringify(this.room));
    }
    private connected(id: string) { return this.ctx.getWebSockets(id).some(s => s.readyState === WebSocket.OPEN); }
    private send(ws: WebSocket, type: string, fields = {}) {
        if (ws.readyState === WebSocket.OPEN) {
            try { ws.send(JSON.stringify({ v: version, type, ...fields })); }
            catch { ws.close(1011, "Connection interrupted"); }
        }
    }
    private broadcast(type: string, fields = {}) {
        for (const ws of this.ctx.getWebSockets()) this.send(ws, type, fields);
    }
    private snapshot(ws?: WebSocket) {
        const room = this.room!;
        const sorted = room.phase === "results" && room.song
            ? [...room.members].sort((a,b) => compare(a.stats,b.stats,room.song!)) : room.members;
        let rank = 1;
        const members = sorted.map(({ token, seq, last, relaySong, relayBytes, ...m }, i) => {
            if (i && room.song && compare(sorted[i-1].stats, m.stats, room.song) !== 0) rank = i + 1;
            return { ...m, online: this.connected(m.id), rank: room.phase === "results" ? rank : 0 };
        });
        const fields = { code:room.code, host:room.host, song:room.song, round:room.round,
            phase:room.phase, start:room.start, members, relayAvailable:this.env.RELAY_ENABLED!=="0" && room.members.find(m=>m.id===room.host)?.relayCapable===true };
        if (ws) this.send(ws,"room",fields);
        else this.broadcast("room",fields);
    }
    private async schedule() {
        const r = this.room;
        if (!r) return;
        const deadlines = [r.expires, ...(r.resultsPending ? [Date.now()+10_000] : []), ...(r.phase === "match" ? [r.end] : []),
            ...r.members.filter(m => !r.closing && !this.connected(m.id) && (r.phase !== "match" || !terminal(m.stats)))
                .map(m => m.last + grace)];
        const next = Math.max(Date.now() + 10, Math.min(...deadlines));
        if (next !== this.alarmAt) {
            this.alarmAt = next;
            await this.ctx.storage.setAlarm(next);
        }
    }

    async invitationInfo(host:string,target:string):Promise<{instance:string}|null>{
        await this.expire();
        const r=this.room;
        if(!r||r.host!==host||r.phase!=="lobby"||r.members.length>=4||!this.connected(host)||r.members.some(m=>m.id===target))return null;
        if(!r.instance){r.instance=uid();this.save();}
        return {instance:r.instance};
    }

    async enter(code: string, name: string, avatar: string, create: boolean, user?:AccountProfile, maxChartFormat=1, expected?:{instance:string;host:string}, relayCapable=false) {
        const token = uid() + uid();
        const digest = await hash(token);
        await this.expire();
        if (create && this.room) return { status: 409, value: { error: "Room exists" } };
        if (!create && !this.room) return { status: 404, value: { error: "Room not found" } };
        if(expected && (!this.room || this.room.instance!==expected.instance || this.room.host!==expected.host || this.room.phase!=="lobby"))return {status:409,value:{error:"Invitation expired or unavailable."}};
        if(this.room?.closing)return {status:409,value:{error:"Room is closed."}};
        const checkedRoom=this.room;
        if(user && checkedRoom){
            const blocked=await Promise.all(checkedRoom.members.filter(m=>m.account && m.id!==user.id).map(m=>blockedBetween(this.env.DB,user.id,m.id)));
            if(blocked.some(Boolean)||this.room!==checkedRoom)return {status:409,value:{error:"Room unavailable."}};
            if(expected && (checkedRoom.instance!==expected.instance || checkedRoom.host!==expected.host || checkedRoom.phase!=="lobby"))return {status:409,value:{error:"Invitation expired or unavailable."}};
        }
        const id = user?.id ?? uid();
        const now = Date.now();
        this.room ??= { code, instance:uid(), host:id, members:[], expires:now+lifetime, round:0, start:0, end:0, phase:"lobby" };
        const r = this.room;
        if((r.song?.format ?? 1)>maxChartFormat)
            return {status:409,value:{error:"Update Magic Tiles to join this Phonon room."}};
        const existing=user ? r.members.find(m=>m.id===id) : undefined;
        if(existing && existing.stats.state!=="left" && existing.token){
            // A new HTTP entry replaces the device/session, unlike socket resume.
            // A restarted app has no reliable local mid-match judgment history.
            if(r.phase==="match")return {status:409,value:{error:"Match in progress. Reconnect from the original session."}};
            if(r.phase==="lobby"){
                existing.loaded=false;existing.ready=false;existing.download=0;
                if(r.host===id){r.song=undefined;for(const p of r.members){p.loaded=false;p.ready=false;p.download=0;}}
            }
            for(const ws of this.ctx.getWebSockets(id)) ws.close(4003,"Room opened on another device");
            Object.assign(existing,{token:digest,last:now,seq:0,name,avatar,maxChartFormat,relayCapable,avatarJpeg:user?.avatarJpeg ?? undefined});
            this.save();
            await this.schedule();
            return { status:200,value:{code,id,token,v:version} };
        }
        if(r.song?.mode==="Ensemble")return {status:409,value:{error:"Host must choose a new song before additional players join."}};
        if (r.phase !== "lobby" || r.members.length >= 4) return { status: 409, value: { error: "Room full or match in progress" } };
        r.members.push({ id, token:digest, name, avatar, ready:false, loaded:false, download:0,
            ping:0, seq:0, last:now, stats:initialStats(),account:!!user,maxChartFormat,relayCapable,avatarJpeg:user?.avatarJpeg ?? undefined });
        r.expires = now+lifetime;
        this.save();
        this.snapshot();
        await this.schedule();
        return { status: 200, value: { code, id, token, v:version } };
    }

    async fetch(req: Request) {
        const secret = req.headers.get("Authorization")?.match(/^Bearer ([a-f0-9-]{72})$/i)?.[1];
        if (!secret) return json({ error: "Invalid session" }, 401);
        const digest = await hash(secret);
        await this.expire();
        const member = this.room?.members.find(m => m.token === digest);
        const verified=req.headers.get("X-Verified-Account"), accountSession=req.headers.get("X-Verified-Session");
        if (!member || member.stats.state === "left" || (member.account && (verified!==member.id || !accountSession))) return json({ error: "Session expired" }, 401);
        for (const old of this.ctx.getWebSockets(member.id)) old.close(4001, "Reconnected");
        const pair = new WebSocketPair();
        this.ctx.acceptWebSocket(pair[1], [member.id]);
        pair[1].serializeAttachment({ id:member.id, window:0, requests:0, stats:0, turn:0, accountSession:accountSession ?? undefined, checkedAt:Date.now() } satisfies Attachment);
        member.last = Date.now();
        this.save();
        this.snapshot();
        await this.schedule();
        return new Response(null, { status:101, webSocket:pair[0] });
    }

    async webSocketMessage(ws: WebSocket,payload:string|ArrayBuffer){
        // Preserve WebSocket ordering even when an authorization lookup awaits D1.
        if(typeof payload!=="string"||payload.length>maxRelayMessage){ws.close(1009,"Invalid message size");return;}
        let queue=this.messageTails.get(ws);
        if(!queue){queue={tail:Promise.resolve(),pending:0};this.messageTails.set(ws,queue);}
        if(queue.pending>=64){ws.close(1008,"Too many pending messages");return;}
        queue.pending++;
        const job=queue.tail.then(()=>this.handleMessage(ws,payload));
        queue.tail=job.catch(()=>{if(ws.readyState===WebSocket.OPEN)ws.close(1011,"Room request failed");});
        try{await queue.tail;}finally{queue.pending--;if(!queue.pending&&this.messageTails.get(ws)===queue)this.messageTails.delete(ws);}
    }
    private async handleMessage(ws: WebSocket, payload: string | ArrayBuffer) {
        if (typeof payload !== "string" || payload.length > maxRelayMessage) { ws.close(1009, "Invalid message size"); return; }
        let meta = ws.deserializeAttachment() as Attachment;
        const r = this.room;
        const m = r?.members.find(p => p.id === meta.id);
        if (!r || !m || m.stats.state === "left" || ws.readyState !== WebSocket.OPEN) return;
        const now = Date.now();
        if (m.account && now-(meta.checkedAt ?? 0)>=20_000) {
            if (!meta.accountSession || !await sessionAlive(this.env.DB,meta.accountSession,m.id)) {
                ws.close(4002,"Account authorization expired"); return;
            }
            if (this.room!==r || !r.members.includes(m) || ws.readyState!==WebSocket.OPEN) return;
            meta=ws.deserializeAttachment() as Attachment;meta.checkedAt=now;
        }
        if (meta.window + 1000 <= now) Object.assign(meta,{window:now,requests:0});
        meta.requests++;
        ws.serializeAttachment(meta);
        if (meta.requests > 35) { ws.close(1008, "Message rate exceeded"); return; }
        let x: unknown;
        try { x = JSON.parse(payload); } catch { return; }
        if (!record(x) || x.v !== version || !integer(x.seq, m.seq+1, Number.MAX_SAFE_INTEGER)) return;
        if(payload.length>20_000 && x.type!=="relayChunk"){ws.close(1009,"Invalid message size");return;}
        m.seq = x.seq;
        if (now + lifetime - r.expires >= 60_000) { r.expires=now+lifetime; this.save(); void this.schedule(); }
        const host = r.host === m.id;
        switch (x.type) {
        case "ping":
            if (!number(x.sent,0,1e15)) return;
            if (integer(x.rtt,0,60_000)) m.ping=x.rtt;
            this.send(ws,"pong",{sent:x.sent,server:Date.now()});
            if (r.phase !== "match") {
                if(m.account) this.broadcast("pingState",{id:m.id,ping:m.ping});
                else this.snapshot();
            }
            return;
        case "turn":
            if (meta.turn+30_000 > now) return;
            meta.turn=now; ws.serializeAttachment(meta);
            await this.turn(ws);
            return;
        case "signal": {
            if (r.phase !== "lobby" || !r.song || x.song !== r.song.id || !str(x.to,36) ||
                !(host || x.to === r.host) || x.to === m.id || !r.members.some(p => p.id === x.to) ||
                !record(x.data) || !["offer","answer","ice"].includes(String(x.data.kind)) || !str(x.data.value,16_000)) return;
            for (const target of this.ctx.getWebSockets(x.to)) this.send(target,"signal",{from:m.id,song:x.song,data:x.data});
            return;
        }
        case "sync": this.snapshot(ws);return;
        case "relayRequest": {
            if(this.env.RELAY_ENABLED==="0"||host||r.phase!=="lobby"||!r.song||m.loaded||!m.relayCapable||!r.members.find(p=>p.id===r.host)?.relayCapable)return;
            const stored=m.relaySong===r.song.id?{song:r.song.id,bytes:m.relayBytes??0}:undefined;
            const previous=meta.relay?.song===r.song.id?meta.relay:stored;
            const budget=openRelay(r.song,x,previous,now);
            if(!budget)return;
            meta.relay=budget;ws.serializeAttachment(meta);
            for(const target of this.ctx.getWebSockets(r.host))this.send(target,"relayRequest",{from:m.id,song:r.song.id,request:x.request,kind:x.kind,first:x.first,count:x.count});
            return;
        }
        case "relayCancel":
            if(!host&&r.phase==="lobby"&&x.song===r.song?.id){meta.relay=cancelRelay(meta.relay);ws.serializeAttachment(meta);}return;
        case "relayChunk": {
            if(this.env.RELAY_ENABLED==="0"||!host||r.phase!=="lobby"||!r.song||!m.relayCapable||!str(x.to,36)||x.to===m.id)return;
            const guest=r.members.find(p=>p.id===x.to&&p.relayCapable&&!p.loaded);if(!guest)return;
            for(const target of this.ctx.getWebSockets(x.to)){
                if(target.readyState!==WebSocket.OPEN)continue;
                const receiver=target.deserializeAttachment() as Attachment;
                const budget=acceptRelay(r.song,x,receiver.relay);
                if(!budget)continue;
                receiver.relay=budget;target.serializeAttachment(receiver);
                const prior=guest.relaySong===r.song.id?guest.relayBytes??0:0;
                guest.relaySong=r.song.id;guest.relayBytes=Math.max(prior,budget.bytes);
                // Persist a coarse quota checkpoint, not one SQLite write per block.
                if(Math.floor(prior/1048576)!==Math.floor(guest.relayBytes/1048576))this.save();
                this.send(target,"relayChunk",{song:r.song.id,request:x.request,packet:x.packet});
            }
            return;
        }
        case "song":
            if (!host || r.phase !== "lobby" || !songValid(x.song)) {this.send(ws,"error",{message:"Invalid shared song or room state."});return;}
            const offered=x.song;
            const format=offered.format;
            if(offered.mode==="Ensemble" && (offered.roles?.length!==r.members.length || !r.members.every(p=>offered.roles?.some(role=>role.player===p.id)))){
                this.send(ws,"error",{message:"Ensemble players changed. Prepare the song again."});return;
            }
            if (r.members.some(p=>(p.maxChartFormat ?? 1)<format)) {
                this.send(ws,"error",{message:"Every player needs a Phonon-compatible build."});
                return;
            }
            if(r.song?.id===offered.id){this.snapshot(ws);return;}
            r.song = offered;
            for (const p of r.members) { p.loaded=p.id===m.id && !m.relayCapable; p.download=0; p.ready=false;p.relaySong=undefined;p.relayBytes=0; }
            break;
        case "loaded":
        case "download":
        case "ready":
            if (r.phase !== "lobby" || !r.song || x.song !== r.song.id) return;
            if (x.type === "loaded" && x.audio === r.song.audio.sha && x.map === r.song.map.sha && x.cover === r.song.cover?.sha) {
                m.loaded=true; m.download=0;meta.relay=cancelRelay(meta.relay);ws.serializeAttachment(meta);
            } else if (x.type === "download" && number(x.progress,0,1)) {
                const changed=m.loaded||m.ready;
                m.download=x.progress;m.ready=false;m.loaded=false;
                if(changed)this.save();
                // Progress is ephemeral; do not write SQLite for every block.
                this.snapshot();return;
            }
            else if (x.type === "ready" && m.loaded && typeof x.ready === "boolean") m.ready=x.ready;
            else return;
            break;
        case "start":
            if (!host || !r.song || r.phase !== "lobby" || r.members.length < 2 ||
                !r.members.every(p => p.loaded && p.ready && this.connected(p.id)) || (r.song.mode==="Ensemble" && (r.song.roles?.length!==r.members.length || !r.members.every(p=>r.song?.roles?.some(role=>role.player===p.id))))) {
                this.send(ws,"error",{message:"All players must be connected, verified and ready."}); return;
            }
            r.round++; r.matchId=uid(); r.resultsPending=false; r.start=now+5000; r.end=r.start+Math.ceil(r.song.duration*1000)+15_000; r.phase="match";
            for (const p of r.members) {p.stats=initialStats();p.maxCombo=0;}
            break;
        case "stats":
            if (r.phase !== "match" || !r.song || x.round !== r.round || now < r.start-1000 ||
                !statsValid(x.stats,m.stats,r.song,(now-r.start)/1000,m.id) || x.stats.state==="left") return;
            if (x.stats.state === m.stats.state && x.stats.continues === m.stats.continues && now-meta.stats<180) return;
            meta.stats=now; ws.serializeAttachment(meta);
            m.stats=x.stats;
            m.maxCombo=Math.max(m.maxCombo ?? 0,x.stats.combo);
            if (!this.finishIfNeeded(now)) {
                if (terminal(m.stats) || m.stats.state !== "playing" || m.stats.continues > 0 && m.stats.combo === 0 || now-this.lastStatsSave>=3000){this.lastStatsSave=now;this.save();}
                this.broadcast("stats",{id:m.id,stats:m.stats,round:r.round});
                return;
            }
            break;
        case "rematch":
            if (!host || r.phase !== "results") return;
            const finishedMatch=r.matchId;
            await this.persistResults();
            if(this.room!==r||r.phase!=="results"||r.matchId!==finishedMatch||r.host!==m.id||!r.members.includes(m)||ws.readyState!==WebSocket.OPEN)return;
            if(r.resultsPending){this.send(ws,"error",{message:"Saving match results. Try again shortly."});return;}
            r.phase="lobby"; r.start=0;
            r.members=r.members.filter(p => p.stats.state!=="left" && this.connected(p.id));
            if(r.song?.mode==="Ensemble" && r.song.roles?.length!==r.members.length){r.song=undefined;for(const p of r.members)p.loaded=false;}
            for (const p of r.members) { p.ready=false; p.stats=initialStats(); }
            break;
        case "kick":
            if (!host || r.phase !== "lobby" || !str(x.id,36) || x.id===m.id) return;
            this.remove(x.id,"Removed by host");
            break;
        case "leave":
            if(host&&r.phase==="results"&&r.resultsPending){await this.persistResults();if(this.room!==r||!r.members.includes(m))return;}
            this.remove(m.id,"Left room");
            break;
        default: return;
        }
        if (this.room) { this.save(); this.snapshot(); await this.persistResults(); await this.schedule(); }
    }

    private finishIfNeeded(now: number) {
        const r = this.room!;
        if (r.phase !== "match") return false;
        if(r.song?.mode==="Ensemble" && r.members.some(p=>p.stats.miss>0 || p.stats.state==="eliminated" || p.stats.state==="left")){
            for(const p of r.members)if(p.stats.state!=="left")p.stats.state="eliminated";
            r.phase="results";r.resultsPending=r.members.some(m=>m.account)&&!!r.matchId;
            return true;
        }
        if (r.song?.mode === "Survival" && r.members.length > 1 &&
            r.members.filter(p => !terminal(p.stats)).length <= 1 &&
            r.members.some(p => p.stats.state === "eliminated" || p.stats.state === "left")) {
            r.end=Math.min(r.end,now+900);
            if (r.members.some(p => !terminal(p.stats))) void this.schedule();
        }
        if (now >= r.end || r.members.every(p => terminal(p.stats))) {
            for (const p of r.members) if (!terminal(p.stats)) {
                p.stats.state = r.song?.mode === "Survival" && this.connected(p.id) ? "finished" : "left";
            }
            if(r.song?.mode==="Ensemble" && !r.members.every(p=>p.stats.state==="finished" && p.stats.miss===0)){
                for(const p of r.members)if(p.stats.state!=="left")p.stats.state="eliminated";
            }
            r.phase="results"; r.resultsPending=r.members.some(m=>m.account) && !!r.matchId; return true;
        }
        return false;
    }
    private async persistResults(){
        const r=this.room, song=r?.song;
        if(!r?.resultsPending || !song || !r.matchId || r.phase!=="results")return;
        const matchId=r.matchId;
        const sorted=[...r.members].sort((a,b)=>compare(a.stats,b.stats,song));
        let rank=1;
        const entries=sorted.flatMap((m,i)=>{
            if(i && compare(sorted[i-1].stats,m.stats,song)!==0)rank=i+1;
            if(!m.account)return [];
            const records=[this.env.DB.prepare(`INSERT OR IGNORE INTO account_match_results
                SELECT id,?,?,?,?,?,?,?,?,?,?,?,? FROM accounts WHERE id=?`).bind(r.matchId!,r.start,song.mode,
                song.difficulty,m.stats.score,accuracy(m.stats,song.roles?.find(role=>role.player===m.id)?.count ?? song.count),rank,sorted.length,
                +(song.mode==="Ensemble" ? sorted.every(v=>v.stats.state==="finished" && v.stats.miss===0) : rank===1 && m.stats.state!=="left" && sorted.some(v=>v.id!==m.id && v.stats.state!=="left")),
                +(m.stats.state==="finished" && m.stats.progress>=0.99),m.maxCombo ?? 0,
                Math.round(m.stats.progress*song.duration),m.id)];
            if((m.stats.xpSeconds ?? 0)>0 && m.stats.perfect+m.stats.great+m.stats.cool>0 && m.stats.state!=="left"){
                records.push(xpActivity(this.env.DB,m.id,"match",r.matchId!,
                    Math.min(m.stats.xpSeconds!,Math.floor(song.duration)),xpDay(r.start)));
            }
            return records;
        });
        try {
            if(entries.length) await this.env.DB.batch(entries);
            if(this.room===r && r.phase==="results" && r.matchId===matchId){r.resultsPending=false;this.save();}
        } catch { /* The room alarm retries this idempotent batch. */ }
    }
    private remove(id: string, reason: string) {
        const r = this.room!;
        const member = r.members.find(p => p.id===id);
        if (!member) return;
        for (const ws of this.ctx.getWebSockets(id)) { this.send(ws,"closed",{message:reason}); ws.close(4003,reason); }
        if (r.host === id) {
            for (const ws of this.ctx.getWebSockets()) {
                this.send(ws,"closed",{message:"Host left the room"}); ws.close(4003,"Host left");
            }
            if(r.phase==="results"&&r.resultsPending){
                r.closing=true;r.expires=Date.now()+lifetime;
                for(const p of r.members)p.token="";
                this.save();void this.schedule();
            }else this.clear();
        } else if (r.phase === "match") {
            if (!terminal(member.stats)) member.stats.state="left";
            member.token="";
            this.finishIfNeeded(Date.now());
        } else {
            r.members=r.members.filter(p => p.id!==id);
            if(r.phase==="lobby" && r.song?.mode==="Ensemble"){
                r.song=undefined;for(const p of r.members){p.ready=false;p.loaded=false;p.download=0;}
            }
        }
    }
    private clear() { this.room=undefined; this.sql.exec("DELETE FROM room"); }
    private async expire() {
        const r=this.room;
        if (!r) return;
        const now=Date.now();
        if(r.closing){
            await this.persistResults();
            if(this.room===r&&(!r.resultsPending||now>=r.expires))this.clear();
            return;
        }
        if (now>=r.expires) {
            for (const ws of this.ctx.getWebSockets()) ws.close(4003,"Room expired");
            this.clear(); return;
        }
        let changed=false;
        for (const p of [...r.members]) {
            if (p.stats.state === "left" || !this.connected(p.id) && p.last+grace<=now) {
                if (p.stats.state === "left" && r.phase === "match") continue;
                this.remove(p.id,"Reconnect window expired"); changed=true;
                if (!this.room || this.room.closing) return;
            }
        }
        if (this.finishIfNeeded(now) || changed) { this.save(); this.snapshot(); }
        await this.persistResults();
    }
    async alarm() { this.alarmAt=0; await this.expire(); await this.schedule(); }
    async webSocketClose(ws: WebSocket) {
        const id = (ws.deserializeAttachment() as Attachment).id;
        const m = this.room?.members.find(p => p.id===id);
        if (!m || this.connected(id)) return;
        m.last=Date.now(); this.save(); this.snapshot(); await this.schedule();
    }
    async webSocketError(ws: WebSocket) { ws.close(1011,"Socket error"); await this.webSocketClose(ws); }

    private async turn(ws: WebSocket) {
        const { TURN_KEY_ID, TURN_API_TOKEN } = this.env;
        const fallback = [{ urls:["stun:stun.cloudflare.com:3478"] }];
        let ice: unknown = fallback;
        if (TURN_KEY_ID && TURN_API_TOKEN) {
            try {
                const response = await fetch("https://rtc.live.cloudflare.com/v1/turn/keys/"+encodeURIComponent(TURN_KEY_ID)+"/credentials/generate-ice-servers", {
                    method:"POST", headers:{ Authorization:"Bearer "+TURN_API_TOKEN,"Content-Type":"application/json" },
                    body:JSON.stringify({ttl:600}), signal:AbortSignal.timeout(5000),
                });
                if (response.ok) ice = (await response.json<{ iceServers: unknown }>()).iceServers ?? fallback;
            } catch { /* STUN remains available. */ }
        }
        this.send(ws,"turn",{ice});
    }
}
