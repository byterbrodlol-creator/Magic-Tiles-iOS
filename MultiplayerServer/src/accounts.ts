import { DurableObject } from "cloudflare:workers";
import { pbkdf2 } from "@noble/hashes/pbkdf2.js";
import { sha256 } from "@noble/hashes/sha2.js";
import { avatarNames, integer, number, record } from "./protocol";
import type { Env } from "./index";
import { xpActivity, xpDay, xpTotals } from "./xp";
import { socialRoute, blockedBetween } from "./social";
import { displayNameRestricted, moderationVersion, restrictedName, usernameRestricted } from "./moderation";

const accessTTL=15*60_000, refreshTTL=30*24*60*60_000;
const encoder=new TextEncoder();
const passwordIterations=600_000;
const usernamePattern=/^[a-z0-9_]{3,24}$/;
const uuidPattern=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const hexPattern=/^[0-9a-f]{64}$/;
export const response=(value:unknown,status=200)=>Response.json(value,{status,headers:{
    "Cache-Control":"no-store", "X-Content-Type-Options":"nosniff",
}});
const fail=(error:string,status=400)=>response({ error },status);
const restricted=(field:"username"|"nickname")=>response({
    error:field==="username"?usernameRestricted:displayNameRestricted,
    code:field==="username"?"username_restricted":"display_name_restricted",
},422);
const blockedInput=(value:unknown)=>typeof value==="string" && value.trim().length<=96 && restrictedName(value.trim());
const hex=(bytes:Uint8Array)=>Array.from(bytes,b=>b.toString(16).padStart(2,"0")).join("");
const unhex=(value:string)=>Uint8Array.from(value.match(/../g) ?? [],x=>parseInt(x,16));
const random=(size:number)=>hex(crypto.getRandomValues(new Uint8Array(size)));
const digest=(value:string)=>hex(sha256(encoder.encode(value)));
const usernameOf=(x:unknown)=>typeof x==="string" ? x.toLowerCase().trim() : "";
const passwordOK=(x:unknown):x is string=>typeof x==="string" && x.length>=12 &&
    x.length<=128 && encoder.encode(x).length<=256;
const nicknameOK=(x:unknown):x is string=>typeof x==="string" && x.trim().length>0 &&
    x.trim().length<=24 && !/[\p{Cc}\p{Cf}]/u.test(x);

export type AccountProfile={id:string; username:string; nickname:string; avatar:string;
    avatarJpeg:string|null; createdMs:number; revision:number; appearance?:string|null;
    usernameRenameRequired?:boolean; displayNameRenameRequired?:boolean};
type UserRow={id:string;username:string;nickname:string;avatar:string;avatar_jpeg:string|null;
    created_ms:number;profile_revision:number;appearance_json?:string|null;username_rename_required?:number;nickname_rename_required?:number;
    password_hash:string;password_salt:string;password_version:number};
const profile=(u:UserRow):AccountProfile=>({id:u.id,username:u.username,nickname:u.nickname,avatar:u.avatar,
    avatarJpeg:u.avatar_jpeg,createdMs:u.created_ms,revision:u.profile_revision,appearance:u.appearance_json ?? null,
    usernameRenameRequired:!!u.username_rename_required,displayNameRenameRequired:!!u.nickname_rename_required});
export const visibleNickname=(p:AccountProfile)=>p.displayNameRenameRequired ? "Player" : p.nickname;
function publicProfile(u:UserRow):AccountProfile {
    const p=profile(u);
    const {usernameRenameRequired,displayNameRenameRequired,...visible}=p;
    return {...visible,username:usernameRenameRequired ? `player_${p.id.slice(0,8)}` : p.username,
        nickname:visibleNickname(p)};
}
export type Identity={sessionId:string; profile:AccountProfile};
export async function identity(db:D1Database,authorization:string|null):Promise<Identity|null> {
    const token=authorization?.match(/^Bearer ([0-9a-f]{64})$/)?.[1];
    if(!token) return null;
    const user=await db.prepare(`SELECT a.id,a.username,a.nickname,a.avatar,a.avatar_jpeg,a.created_ms,
        a.profile_revision,a.appearance_json,a.username_rename_required,a.nickname_rename_required,s.id AS session_id FROM account_sessions s JOIN accounts a ON a.id=s.account_id
        WHERE s.access_hash=? AND s.access_expires_ms>?`).bind(digest(token),Date.now())
        .first<UserRow & {session_id:string}>();
    return user ? {sessionId:user.session_id,profile:profile(user)}:null;
}
export async function sessionAlive(db:D1Database,id:string,account:string) {
    return !!await db.prepare("SELECT 1 FROM account_sessions WHERE id=? AND account_id=? AND access_expires_ms>?")
        .bind(id,account,Date.now()).first();
}

async function body(req:Request,max:number):Promise<Record<string,unknown>|null> {
    if(!req.headers.get("content-type")?.startsWith("application/json") || !req.body) return null;
    const reader=req.body.getReader(), chunks=[];
    let size=0;
    for(;;){
        const {done,value}=await reader.read();
        if(done) break;
        if((size+=value.length)>max){await reader.cancel();return null;}
        chunks.push(value);
    }
    const data=new Uint8Array(size);
    let at=0;
    for(const chunk of chunks){data.set(chunk,at);at+=chunk.length;}
    try {const x:unknown=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(data));return record(x)?x:null;}
    catch {return null;}
}

function newSession() {
    return {id:crypto.randomUUID(),access:random(32),accessExpiresMs:Date.now()+accessTTL,
        refresh:random(32),refreshExpiresMs:Date.now()+refreshTTL};
}
function insertSession(db:D1Database,id:string,s:ReturnType<typeof newSession>) {
    return db.prepare(`INSERT INTO account_sessions(id,account_id,access_hash,access_expires_ms,refresh_hash,refresh_expires_ms)
        VALUES(?,?,?,?,?,?)`).bind(s.id,id,digest(s.access),s.accessExpiresMs,digest(s.refresh),s.refreshExpiresMs);
}
function recoveryStatements(db:D1Database,id:string) {
    const codes=Array.from({length:8},()=>random(12).match(/.{4}/g)!.join("-"));
    return {codes, statements:codes.map(code=>db.prepare("INSERT INTO account_recovery(account_id,code_hash) VALUES(?,?)")
        .bind(id,digest(code.replaceAll("-",""))))};
}
function passwordHash(password:string,salt:string) {
    return pbkdf2(sha256,encoder.encode(password),unhex(salt),{c:passwordIterations,dkLen:32});
}
function sameHash(a:Uint8Array,b:Uint8Array) {
    let mismatch=a.length ^ b.length;
    for(let i=0;i<32;i++) mismatch|=(a[i] ?? 0) ^ (b[i] ?? 0);
    return mismatch===0;
}
const isUUID=(x:unknown):x is string=>typeof x==="string" && uuidPattern.test(x.toLowerCase());
type Command={action:string;username:string;data:Record<string,unknown>;owner?:string;session?:string};

// Each username is serialized in its own SQLite Durable Object. Its CPU budget
// covers the full OWASP PBKDF2 work factor even on a Workers Free account.
export class PasswordAuth extends DurableObject<Env> {
    async execute(cmd:Command):Promise<{status:number;body:string}> {
        return this.ctx.blockConcurrencyWhile(async()=>{
            const done=(value:unknown,status=200)=>({body:JSON.stringify(value),status});
            const bad=(error:string,status=400)=>done({error},status);
            const now=Date.now();
            const attempt=await this.ctx.storage.get<{start:number;count:number}>("attempt");
            const window=attempt && now-attempt.start<15*60_000 ? attempt:{start:now,count:0};
            if(window.count>=20) return bad("Too many attempts. Try again in 15 minutes.",429);
            await this.ctx.storage.put("attempt",{...window,count:window.count+1});
            const db=this.env.DB;
            const data=cmd.data;
            const existing=await db.prepare("SELECT * FROM accounts WHERE username=?").bind(cmd.username).first<UserRow>();
            if(cmd.action==="register"){
                if(!passwordOK(data.password)||!nicknameOK(data.nickname)) return bad("Use a nickname and a password of 12–128 characters.");
                if(existing) return bad("Username already taken.",409);
                const id=crypto.randomUUID(), salt=random(16), s=newSession(), recovery=recoveryStatements(db,id);
                const u:UserRow={id,username:cmd.username,nickname:data.nickname.trim(),avatar:"music.note",
                    avatar_jpeg:null,created_ms:now,profile_revision:1,password_hash:hex(passwordHash(data.password,salt)),
                    password_salt:salt,password_version:1};
                try { await db.batch([db.prepare(`INSERT INTO accounts(id,username,nickname,password_hash,password_salt,created_ms)
                    VALUES(?,?,?,?,?,?)`).bind(u.id,u.username,u.nickname,u.password_hash,salt,now),
                    insertSession(db,id,s),...recovery.statements]);
                } catch (error) {
                    if (await db.prepare("SELECT 1 FROM accounts WHERE username=?").bind(u.username).first())
                        return bad("Username already taken.",409);
                    throw error;
                }
                return done({profile:profile(u),session:s,recoveryCodes:recovery.codes},201);
            }
            if(cmd.action==="recover"){
                if(!passwordOK(data.newPassword) || typeof data.code!=="string") return bad("Enter a recovery code and a new password.");
                const code=data.code.trim().toLowerCase().replaceAll("-","");
                if(!existing || !/^[0-9a-f]{24}$/.test(code)) return bad("Invalid username or recovery code.",401);
                const hashed=digest(code);
                const match=await db.prepare("SELECT 1 FROM account_recovery WHERE account_id=? AND code_hash=? AND used_ms IS NULL")
                    .bind(existing.id,hashed).first();
                if(!match) return bad("Invalid username or recovery code.",401);
                const salt=random(16), password=hex(passwordHash(data.newPassword,salt)), s=newSession();
                await db.batch([
                    db.prepare("UPDATE account_recovery SET used_ms=? WHERE account_id=? AND code_hash=?").bind(now,existing.id,hashed),
                    db.prepare("UPDATE accounts SET password_hash=?,password_salt=? WHERE id=?").bind(password,salt,existing.id),
                    db.prepare("DELETE FROM account_sessions WHERE account_id=?").bind(existing.id),
                    insertSession(db,existing.id,s),
                ]);
                return done({profile:profile(existing),session:s});
            }
            if(!passwordOK(data.password)) return bad("Invalid username or password.",401);
            if(cmd.action!=="login" && (!existing || existing.id!==cmd.owner || !cmd.session ||
                !await sessionAlive(db,cmd.session,cmd.owner))) return bad("Sign in again.",401);
            if(existing && existing.password_version!==1) return bad("Password format unavailable.",503);
            const calculated=passwordHash(data.password,existing?.password_salt ?? "630b0f668c8a9e0397c1af07dfd80fba");
            if(!existing || !sameHash(calculated,unhex(existing.password_hash))) return bad("Invalid username or password.",401);
            if(cmd.action==="delete"){
                await db.prepare("DELETE FROM accounts WHERE id=?").bind(existing.id).run();
                return done({ok:true});
            }
            if(cmd.action==="codes"){
                const next=recoveryStatements(db,existing.id);
                await db.batch([db.prepare("DELETE FROM account_recovery WHERE account_id=?").bind(existing.id),...next.statements]);
                return done({recoveryCodes:next.codes});
            }
            const s=newSession();
            if(cmd.action==="password"){
                if(!passwordOK(data.newPassword)) return bad("Use a new password of 12–128 characters.");
                const salt=random(16), password=hex(passwordHash(data.newPassword,salt));
                await db.batch([
                    db.prepare("UPDATE accounts SET password_hash=?,password_salt=? WHERE id=?").bind(password,salt,existing.id),
                    db.prepare("DELETE FROM account_sessions WHERE account_id=?").bind(existing.id),
                    insertSession(db,existing.id,s),
                ]);
            }else{
                await db.batch([db.prepare("DELETE FROM account_sessions WHERE account_id=? AND refresh_expires_ms<=?")
                    .bind(existing.id,now),insertSession(db,existing.id,s)]);
            }
            return done({profile:profile(existing),session:s});
        });
    }
}
const soloColumns=["id","fingerprint","difficulty","engine","chartKey","score","perfect","great","cool","miss","combo","seconds","completed","playedMs"] as const;
type Solo={id:string;fingerprint:string;difficulty:string;engine:string;chartKey:string;score:number;
    perfect:number;great:number;cool:number;miss:number;combo:number;seconds:number;completed:boolean;playedMs:number;
    xpSeconds?:number;custom?:boolean};
function validSolo(x:unknown,now:number):x is Solo {
    if(!record(x)||!isUUID(x.id)||typeof x.fingerprint!=="string"||!hexPattern.test(x.fingerprint)||
        !["Easy","Normal","Hard","Expert"].includes(String(x.difficulty))||
        !["Classic","Adaptive","Phonon"].includes(String(x.engine))||typeof x.chartKey!=="string"||x.chartKey.length>100||
        !integer(x.seconds,0,86_400)||!integer(x.playedMs,946684800000,now+300_000)||typeof x.completed!=="boolean") return false;
    if(x.custom!==undefined && typeof x.custom!=="boolean")return false;
    if(x.xpSeconds!==undefined && !integer(x.xpSeconds,0,Math.min(x.seconds,Math.max(0,Math.floor((now-x.playedMs)/1000)+5))))return false;
    const cap=Math.min(100_000,32*(x.seconds+10));
    for(const k of ["perfect","great","cool","miss","combo"]) if(!integer(x[k],0,cap)) return false;
    const s=x as unknown as Solo,hits=s.perfect+s.great+s.cool;
    return hits<=cap && s.combo<=hits && integer(s.score,0,Math.min(4_000_000,12*(s.seconds+10)+3*hits));
}
const settingValidators={
    theme:(v:unknown)=>["Classic","Neon","Glass","Minimal","Adaptive"].includes(String(v)),
    lyricStyle:(v:unknown)=>["Wave","Slide Up","Kinetic","Cinematic"].includes(String(v)),
    particles:(v:unknown)=>number(v,0,1.5),
    lyricOpacity:(v:unknown)=>number(v,0.05,0.22),
    lyricWave:(v:unknown)=>typeof v==="boolean",
    lyricWords:(v:unknown)=>typeof v==="boolean",
    semanticHighlighting:(v:unknown)=>typeof v==="boolean",
    colorWords:(v:unknown)=>typeof v==="boolean",
    beatPulse:(v:unknown)=>typeof v==="boolean",
    rollingScore:(v:unknown)=>typeof v==="boolean",
    floatingPoints:(v:unknown)=>typeof v==="boolean",
    flashes:(v:unknown)=>typeof v==="boolean",
} as const;
async function sync(db:D1Database,who:Identity,x:Record<string,unknown>){
    const records=x.records,settings=x.settings,now=Date.now(),id=who.profile.id;
    if(!Array.isArray(records)||records.length>30||!Array.isArray(settings)||settings.length>16) return fail("Invalid sync batch.");
    const statements:D1PreparedStatement[]=[], accepted:string[]=[], rejected:string[]=[];
    for(const row of records){
        if(!validSolo(row,now)){
            if(record(row)&&isUUID(row.id)) rejected.push(row.id.toLowerCase());
            continue;
        }
        // XP is independent of competitive records, including edited maps.
        // Old clients/history without the new active-time counter earn no XP.
        if((row.xpSeconds ?? 0)>0 && row.perfect+row.great+row.cool>0)
            statements.push(xpActivity(db,id,"solo",row.id.toLowerCase(),row.xpSeconds!,xpDay(now)));
        if(row.custom===true){accepted.push(row.id.toLowerCase());continue;}
        const values=soloColumns.map(k=>k==="id" ? row.id.toLowerCase():k==="completed" ? +row.completed:row[k] as string|number);
        // Keep one coherent snapshot per attempt and accept only monotonically progressing counters.
        statements.push(db.prepare(`INSERT INTO account_play_records VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(account_id,id) DO UPDATE SET score=MAX(score,excluded.score),perfect=excluded.perfect,
            great=excluded.great,cool=excluded.cool,miss=excluded.miss,combo=MAX(combo,excluded.combo),
            seconds=excluded.seconds,completed=MAX(completed,excluded.completed)
            WHERE fingerprint=excluded.fingerprint AND difficulty=excluded.difficulty AND engine=excluded.engine
                AND chart_key=excluded.chart_key AND excluded.seconds>=seconds AND excluded.perfect>=perfect
                AND excluded.great>=great AND excluded.cool>=cool AND excluded.miss>=miss`).bind(id,...values));
        accepted.push(row.id.toLowerCase());
    }
    for(const item of settings){
        if(!record(item)||typeof item.key!=="string"||!Object.hasOwn(settingValidators,item.key)||
            !integer(item.revision,0,2147483647)||!settingValidators[item.key as keyof typeof settingValidators](item.value)) return fail("Invalid setting.");
        if(item.revision===0){
            statements.push(db.prepare("INSERT OR IGNORE INTO account_settings VALUES(?,?,?,1)")
                .bind(id,item.key,JSON.stringify(item.value)));
        }else{
            statements.push(db.prepare(`UPDATE account_settings SET value_json=?,revision=revision+1
                WHERE account_id=? AND setting_key=? AND revision=?`).bind(JSON.stringify(item.value),id,item.key,item.revision));
        }
    }
    if(statements.length) await db.batch(statements);
    const recordFields="id,fingerprint,difficulty,engine,chart_key AS chartKey,score,perfect,great,cool,miss,combo,seconds,completed,played_ms AS playedMs";
    const [stats,local,bests,matches,prefs,xp]=await db.batch<Record<string,unknown>>([
        db.prepare(`WITH rounds AS (
            SELECT completed,combo,seconds,(3.0*perfect+2*great+cool)/MAX(1,3.0*(perfect+great+cool+miss)) AS accuracy,0 AS won
            FROM account_play_records WHERE account_id=?
            UNION ALL
            SELECT completed,combo,seconds,accuracy,won FROM account_match_results WHERE account_id=?
        ) SELECT COUNT(*) AS played,COALESCE(SUM(completed),0) AS completed,
            COALESCE(AVG(accuracy),0) AS accuracy,COALESCE(MAX(combo),0) AS bestCombo,
            COALESCE(SUM(seconds),0) AS seconds,COALESCE(SUM(won),0) AS wins FROM rounds`).bind(id,id),
        db.prepare(`SELECT ${recordFields} FROM account_play_records WHERE account_id=?
            ORDER BY played_ms DESC,id LIMIT 60`).bind(id),
        db.prepare(`SELECT ${recordFields} FROM (
            SELECT *, ROW_NUMBER() OVER(PARTITION BY fingerprint, difficulty, engine, chart_key
                ORDER BY score DESC, played_ms DESC, id) AS position
            FROM account_play_records WHERE account_id=?
        ) WHERE position=1 ORDER BY score DESC, played_ms DESC LIMIT 100`).bind(id),
        db.prepare(`SELECT match_id AS id,played_ms AS playedMs,mode,difficulty,score,accuracy,place,players,won
            FROM account_match_results WHERE account_id=? ORDER BY played_ms DESC,match_id LIMIT 60`).bind(id),
        db.prepare("SELECT setting_key AS key,value_json AS json,revision FROM account_settings WHERE account_id=?").bind(id),
        xpTotals(db,id,now),
    ]);
    return response({profile:who.profile,stats:{...stats.results[0],...xp.results[0]},records:local.results.map(r=>({...r,completed:!!r.completed})),
        bests:bests.results.map(r=>({...r,completed:!!r.completed})),
        matches:matches.results.map(r=>({...r,won:!!r.won})),settings:prefs.results.map(r=>({key:r.key,value:JSON.parse(String(r.json)),revision:r.revision})),
        accepted,rejected});
}

// Restrict uploaded photos to a bounded, metadata-free JPEG. iOS re-encodes
// at 256 px; the server does not trust the extension or the declared MIME.
function validJPEG(x:unknown):x is string{
    if(typeof x!=="string"||x.length<64||x.length>32_768||!/^[A-Za-z0-9+/]+={0,2}$/.test(x))return false;
    let data:string;
    try{data=atob(x);}catch{return false;}
    const b=(i:number)=>data.charCodeAt(i);
    if(b(0)!==255||b(1)!==216||b(data.length-2)!==255||b(data.length-1)!==217)return false;
    let i=2,found=false;
    while(i+4<data.length&&b(i++)===255){
        const m=b(i++),size=b(i)*256+b(i+1);
        if(m===218) return found && size>=6 && i+size<data.length-2;
        if(size<2||i+size>data.length-2||m===254||m>=225&&m<=239)return false;
        if(m===192||m===194){
            const h=b(i+3)*256+b(i+4),w=b(i+5)*256+b(i+6);
            if(found||size<8||w<1||h<1||w>256||h>256)return false;
            found=true;
        }
        i+=size;
    }
    return false;
}

function validAppearance(value:unknown):boolean{
    if(typeof value!=="string"||value.length>512)return false;
    try{
        const a=JSON.parse(value);
        if(!a||typeof a!=="object"||Array.isArray(a))return false;
        const keys=["primary","secondary","particleColor","preset","density","speed","opacity","size"];
        if(Object.keys(a).some(k=>!keys.includes(k)))return false;
        const color=(x:unknown)=>x===undefined||x===null||(typeof x==="string"&&/^#[0-9A-Fa-f]{6}$/.test(x));
        return color(a.primary)&&color(a.secondary)&&color(a.particleColor)&&
            ["Classic","Mixed","Sparkles","Dust","Confetti","Orbits","Auto","Off"].includes(a.preset)&&
            [a.density,a.speed,a.opacity,a.size].every(x=>typeof x==="number"&&Number.isFinite(x)&&x>=0&&x<=1);
    }catch{return false;}
}
export async function accountRoute(request:Request,env:Env,path:string):Promise<Response>{
    const pieces=path.split("/");
    const action=pieces.length===4?pieces[3]:"";
    if(action==="health"&&request.method==="GET"){
        await env.DB.prepare("SELECT username_rename_required,nickname_rename_required FROM accounts LIMIT 1").first();
        return response({ok:true,version:1,moderationVersion});
    }
    if(request.method!=="POST") return fail("Unknown account endpoint.",404);
    const ip=request.headers.get("CF-Connecting-IP") ?? "local";
    const authActions=["register","login","recover","password","codes","delete","refresh","logout"];
    if(authActions.includes(action)&&!(await env.AUTH_LIMIT.limit({key:ip})).success) return fail("Too many requests. Try again in a minute.",429);
    const data=await body(request,action==="profile"?38_000:action==="sync"?32_000:2048);
    if(!data) return fail("Invalid request.");
    const db=env.DB;
    if(action==="refresh"||action==="logout"){
        const token=data.refresh;
        if(typeof token!=="string"||!hexPattern.test(token))return fail("Session expired.",401);
        const hashed=digest(token);
        if(action==="logout"){
            await db.prepare("DELETE FROM account_sessions WHERE refresh_hash=?").bind(hashed).run();
            return response({ok:true});
        }
        const s=newSession(),now=Date.now();
        const swapped=await db.prepare(`UPDATE account_sessions SET access_hash=?,access_expires_ms=?,refresh_hash=?,refresh_expires_ms=?
            WHERE refresh_hash=? AND refresh_expires_ms>? RETURNING id,account_id`)
            .bind(digest(s.access),s.accessExpiresMs,digest(s.refresh),s.refreshExpiresMs,hashed,now).first<{id:string;account_id:string}>();
        if(!swapped)return fail("Session expired. Sign in again.",401);
        const u=await db.prepare("SELECT * FROM accounts WHERE id=?").bind(swapped.account_id).first<UserRow>();
        return u?response({session:{...s,id:swapped.id},profile:profile(u)}):fail("Session expired.",401);
    }
    const publicAuth=["register","login","recover"].includes(action);
    const who=publicAuth?null:await identity(db,request.headers.get("authorization"));
    if(!publicAuth&&!who)return fail("Sign in to your account.",401);
    if(publicAuth||["password","codes","delete"].includes(action)){
        const username=who?.profile.username ?? usernameOf(data.username);
        if(action==="register"){
            if(blockedInput(data.username))return restricted("username");
            if(blockedInput(data.nickname))return restricted("nickname");
        }
        if(!usernamePattern.test(username))return fail("Use 3–24 letters, numbers or underscores for your username.");
        const done=await env.PASSWORD_AUTH.getByName(username).execute({action,username,data,owner:who?.profile.id,session:who?.sessionId});
        return new Response(done.body,{status:done.status,headers:{"Content-Type":"application/json","Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
    }
    if(action.startsWith("social-")){
        try{return await socialRoute(env,who!,action,data);}
        catch(error){
            if(String(error).includes("SOCIAL_NOTICE_LIMIT")){
                return response({error:"You can send up to 5 notifications per minute. Try again shortly.",code:"social_notice_limit"},429);
            }
            throw error;
        }
    }
    if(action==="sync")return sync(db,who!,data);
    if(action==="public-profile"){
        if(typeof data.id!=="string"||!uuidPattern.test(data.id))return fail("Invalid profile.");
        if(!(await env.AUTH_LIMIT.limit({key:"profile:"+who!.profile.id})).success)return fail("Too many requests.",429);
        if(await blockedBetween(db,who!.profile.id,data.id))return fail("Profile not found.",404);
        const row=await db.prepare("SELECT id,username,nickname,avatar,avatar_jpeg,created_ms,profile_revision,appearance_json,username_rename_required,nickname_rename_required FROM accounts WHERE id=?")
            .bind(data.id).first<UserRow>();
        if(!row)return fail("Profile not found.",404);
        // Only aggregate counts are public; individual play records, settings and credentials stay private.
        const stats=await db.prepare(`WITH rounds AS (
            SELECT completed,combo,seconds,(3.0*perfect+2*great+cool)/MAX(1,3.0*(perfect+great+cool+miss)) AS accuracy,0 AS won
            FROM account_play_records WHERE account_id=?
            UNION ALL
            SELECT completed,combo,seconds,accuracy,won FROM account_match_results WHERE account_id=?
        ) SELECT COUNT(*) AS played,COALESCE(SUM(completed),0) AS completed,
            COALESCE(AVG(accuracy),0) AS accuracy,COALESCE(MAX(combo),0) AS bestCombo,
            COALESCE(SUM(seconds),0) AS seconds,COALESCE(SUM(won),0) AS wins FROM rounds`).bind(row.id,row.id).first();
        const experience=await xpTotals(db,row.id).first<{xp:number}>();
        return response({profile:publicProfile(row),stats:{...stats,xp:experience?.xp ?? 0}});
    }
    if(action==="profile"){
        const current=who!.profile;
        const username=data.username===undefined ? current.username : usernameOf(data.username);
        if(blockedInput(data.username)||restrictedName(username)||
            (current.usernameRenameRequired && username===current.username))return restricted("username");
        if(blockedInput(data.nickname)||
            (current.displayNameRenameRequired && typeof data.nickname==="string" && data.nickname.trim()===current.nickname))
            return restricted("nickname");
        if(!usernamePattern.test(username))return fail("Use 3–24 letters, numbers or underscores for your username.");
        if(data.appearance!==undefined&&!validAppearance(data.appearance))return fail("Invalid profile appearance.");
        if(!nicknameOK(data.nickname)||!avatarNames.includes(String(data.avatar))||!integer(data.revision,1,2147483647)||
            !(data.avatarJpeg===null||validJPEG(data.avatarJpeg)))return fail("Invalid nickname or avatar.");
        if(data.revision!==current.revision)return fail("Profile changed on another device. Refresh and retry.",409);
        try {
            const updated=await db.prepare(`UPDATE accounts SET username=?,nickname=?,avatar=?,avatar_jpeg=?,
                appearance_json=COALESCE(?,appearance_json),profile_revision=profile_revision+1,
                username_rename_required=0,nickname_rename_required=0
                WHERE id=? AND profile_revision=? RETURNING *`)
                .bind(username,data.nickname.trim(),data.avatar as string,data.avatarJpeg as string|null,
                    typeof data.appearance==="string"?data.appearance:null,current.id,data.revision).first<UserRow>();
            return updated?response({profile:profile(updated)}):fail("Profile changed on another device. Refresh and retry.",409);
        } catch (error) {
            const taken=await db.prepare("SELECT 1 FROM accounts WHERE username=? AND id<>?").bind(username,current.id).first();
            if(taken)return fail("Username already taken.",409);
            throw error;
        }
    }
    return fail("Unknown account endpoint.",404);
}
