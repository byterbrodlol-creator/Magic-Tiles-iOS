import type { Env } from "./index";
import type { Identity } from "./accounts";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const noticeID=/^[0-9a-f]{32}$/;
const respond=(x:unknown,status=200)=>Response.json(x,{status,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
const fail=(error:string,status=400)=>respond({error},status);
const ok=()=>respond({ok:true});
const unblocked="NOT EXISTS (SELECT 1 FROM social_blocks WHERE (owner=? AND target=?) OR (owner=? AND target=?))";
const pair=(a:string,b:string)=>a<b?[a,b]:[b,a];
const blockArgs=(a:string,b:string)=>[a,b,b,a];
const columns="u.id,u.username,u.nickname,u.avatar,u.avatar_jpeg,u.username_rename_required,u.nickname_rename_required,p.last_seen_ms,p.playing";
const presenceJoin="LEFT JOIN social_presence p ON p.account_id=u.id";
type PersonRow={id:string;username:string;nickname:string;avatar:string;avatar_jpeg:string|null;
    username_rename_required:number;nickname_rename_required:number;last_seen_ms:number|null;playing:number|null;
    link_state?:string|null;requester?:string|null;blocked?:number};
type NoticeRow=PersonRow & {notice_id:string;kind:string;notice_state:string;created_ms:number;read_ms:number|null;room_code:string|null;expires_ms:number|null};
function person(row:PersonRow,me:string,now:number,withPhoto=true){
    const relationship=row.blocked?"blocked":row.link_state==="accepted"?"friend":row.link_state==="pending"?(row.requester===me?"outgoing":"incoming"):"none";
    return {id:row.id,username:row.username_rename_required?"player_"+row.id.slice(0,8):row.username,
        nickname:row.nickname_rename_required?"Player":row.nickname,avatar:row.avatar,avatarJpeg:withPhoto?row.avatar_jpeg:null,
        relationship,presence:relationship==="friend" && (row.last_seen_ms ?? 0)>now-90_000?(row.playing?"Playing":"Online"):"Offline"};
}
export async function blockedBetween(db:D1Database,a:string,b:string){
    return !!await db.prepare("SELECT 1 FROM social_blocks WHERE (owner=? AND target=?) OR (owner=? AND target=?)").bind(...blockArgs(a,b)).first();
}
export async function resolveInvitation(db:D1Database,recipient:string,id:unknown,code:string){
    if(typeof id!=="string"||!noticeID.test(id))return null;
    return db.prepare(`SELECT n.id,n.actor,n.room_instance AS instance FROM social_notices n
        JOIN social_links l ON l.a=MIN(n.actor,n.recipient) AND l.b=MAX(n.actor,n.recipient)
        WHERE n.id=? AND n.recipient=? AND n.kind='invite' AND n.state='pending' AND n.room_code=?
        AND n.expires_ms>? AND l.state='accepted'
        AND NOT EXISTS(SELECT 1 FROM social_blocks b WHERE (b.owner=n.actor AND b.target=n.recipient) OR (b.owner=n.recipient AND b.target=n.actor))`)
        .bind(id,recipient,code,Date.now()).first<{id:string;actor:string;instance:string}>();
}
export async function consumeInvitation(db:D1Database,id:string,recipient:string){
    await db.prepare("UPDATE social_notices SET state='accepted',read_ms=COALESCE(read_ms,?) WHERE id=? AND recipient=? AND state='pending'")
        .bind(Date.now(),id,recipient).run();
}
async function pulse(db:D1Database,me:string,playing:boolean,now:number){
    await db.prepare(`INSERT INTO social_presence(account_id,last_seen_ms,playing) VALUES(?,?,?)
        ON CONFLICT(account_id) DO UPDATE SET last_seen_ms=excluded.last_seen_ms,playing=excluded.playing`).bind(me,now,+playing).run();
}
export async function socialRoute(env:Env,who:Identity,action:string,data:Record<string,unknown>):Promise<Response>{
    const db=env.DB,me=who.profile.id,now=Date.now();
    const group=action==="social-search"?"search":action==="social-snapshot"||action==="social-pulse"?"read":"write";
    if(!(await env.AUTH_LIMIT.limit({key:"social:"+group+":"+me})).success)return fail("Too many requests. Try again shortly.",429);
    if(action==="social-pulse"||action==="social-snapshot"){
        await pulse(db,me,data.playing===true,now);
        if(action==="social-pulse")return ok();
        const [links,notices,blocks]=await Promise.all([
            db.prepare(`SELECT ${columns},l.state AS link_state,l.requester FROM social_links l
                JOIN accounts u ON u.id=CASE WHEN l.a=? THEN l.b ELSE l.a END ${presenceJoin}
                WHERE (l.a=? OR l.b=?) AND NOT EXISTS(SELECT 1 FROM social_blocks b
                    WHERE (b.owner=? AND b.target=u.id) OR (b.owner=u.id AND b.target=?))
                ORDER BY u.username LIMIT 100`).bind(me,me,me,me,me).all<PersonRow>(),
            db.prepare(`SELECT u.id,u.username,u.nickname,u.avatar,NULL AS avatar_jpeg,u.username_rename_required,u.nickname_rename_required,
                p.last_seen_ms,p.playing,n.id AS notice_id,n.kind,n.state AS notice_state,n.created_ms,n.read_ms,n.room_code,n.expires_ms
                FROM social_notices n JOIN accounts u ON u.id=n.actor ${presenceJoin}
                WHERE n.recipient=? AND NOT EXISTS(SELECT 1 FROM social_blocks b
                    WHERE (b.owner=? AND b.target=u.id) OR (b.owner=u.id AND b.target=?))
                ORDER BY n.created_ms DESC,n.id DESC LIMIT 100`).bind(me,me,me).all<NoticeRow>(),
            db.prepare(`SELECT ${columns},1 AS blocked FROM social_blocks b JOIN accounts u ON u.id=b.target ${presenceJoin}
                WHERE b.owner=? ORDER BY u.username LIMIT 100`).bind(me).all<PersonRow>()
        ]);
        return respond({people:links.results.map(r=>person(r,me,now)),blocked:blocks.results.map(r=>person(r,me,now,false)),
            notices:notices.results.map(r=>({id:r.notice_id,actor:person(r,me,now,false),kind:r.kind,
                state:r.notice_state==="pending" && r.expires_ms!==null && r.expires_ms<=now?"expired":r.notice_state,
                createdMs:r.created_ms,read:r.read_ms!==null,roomCode:r.room_code,expiresMs:r.expires_ms}))});
    }
    if(action==="social-search"){
        const name=typeof data.username==="string"?data.username.trim().toLowerCase().replace(/^@/,""):"";
        if(!/^[a-z0-9_]{3,24}$/.test(name))return respond({people:[]});
        const row=await db.prepare(`SELECT ${columns},l.state AS link_state,l.requester FROM accounts u ${presenceJoin}
            LEFT JOIN social_links l ON l.a=MIN(?,u.id) AND l.b=MAX(?,u.id)
            WHERE u.username=? AND u.username_rename_required=0 AND u.id<>?
            AND NOT EXISTS(SELECT 1 FROM social_blocks b WHERE (b.owner=? AND b.target=u.id) OR (b.owner=u.id AND b.target=?))`)
            .bind(me,me,name,me,me,me).first<PersonRow>();
        return respond({people:row?[person(row,me,now)]:[]});
    }
    if(action==="social-read"){
        await db.prepare("UPDATE social_notices SET read_ms=? WHERE recipient=? AND read_ms IS NULL AND created_ms<=?")
            .bind(now,me,typeof data.through==="number"&&Number.isFinite(data.through)?Math.min(now,data.through):now).run();
        return ok();
    }
    if(action==="social-dismiss-invite"){
        if(typeof data.id!=="string"||!noticeID.test(data.id))return fail("Invalid invitation.");
        await db.prepare("UPDATE social_notices SET state='dismissed',read_ms=COALESCE(read_ms,?) WHERE id=? AND recipient=? AND kind='invite' AND state='pending'")
            .bind(now,data.id,me).run();
        return ok();
    }
    const target=data.target;
    if(typeof target!=="string"||!uuid.test(target)||target===me)return fail("Invalid player.");
    const [a,b]=pair(me,target);
    if(action==="social-request"){
        if(who.profile.usernameRenameRequired||who.profile.displayNameRenameRequired)return fail("Change your restricted profile name first.",422);
        const result=await db.prepare(`INSERT OR IGNORE INTO social_links(a,b,requester,state,updated_ms)
            SELECT ?,?,?,'pending',? WHERE EXISTS(SELECT 1 FROM accounts WHERE id=? AND username_rename_required=0)
            AND ${unblocked} AND (SELECT COUNT(*) FROM social_links WHERE a=? OR b=?)<100
            AND (SELECT COUNT(*) FROM social_links WHERE a=? OR b=?)<100`)
            .bind(a,b,me,now,target,...blockArgs(me,target),me,me,target,target).run();
        if(!result.meta.changes){
            if(await blockedBetween(db,me,target))return fail("Player unavailable.",404);
            const existing=await db.prepare("SELECT state FROM social_links WHERE a=? AND b=?").bind(a,b).first();
            if(!existing)return fail("Player unavailable or friend limit reached.",409);
        }
        return ok();
    }
    if(action==="social-accept"){
        const r=await db.prepare(`UPDATE social_links SET state='accepted',updated_ms=? WHERE a=? AND b=? AND requester=? AND state='pending' AND ${unblocked}`)
            .bind(now,a,b,target,...blockArgs(me,target)).run();
        if(!r.meta.changes){
            if(await blockedBetween(db,me,target))return fail("Player unavailable.",404);
            const existing=await db.prepare("SELECT state FROM social_links WHERE a=? AND b=?").bind(a,b).first<{state:string}>();
            if(existing?.state!=="accepted")return fail("Request is no longer available.",409);
        }
        return ok();
    }
    if(action==="social-decline"||action==="social-cancel"||action==="social-remove"){
        const state=action==="social-remove"?"accepted":"pending";
        const requester=action==="social-decline"?target:me;
        const statement=action==="social-remove"?db.prepare("DELETE FROM social_links WHERE a=? AND b=? AND state=?").bind(a,b,state):
            db.prepare("DELETE FROM social_links WHERE a=? AND b=? AND state=? AND requester=?").bind(a,b,state,requester);
        await statement.run();return ok();
    }
    if(action==="social-block"){
        if(!await db.prepare("SELECT 1 FROM accounts WHERE id=?").bind(target).first())return fail("Player unavailable.",404);
        await db.batch([
            db.prepare("INSERT OR IGNORE INTO social_blocks(owner,target) VALUES(?,?)").bind(me,target),
            db.prepare("DELETE FROM social_links WHERE a=? AND b=?").bind(a,b),
            db.prepare("DELETE FROM social_notices WHERE (recipient=? AND actor=?) OR (recipient=? AND actor=?)").bind(me,target,target,me)
        ]);return ok();
    }
    if(action==="social-unblock"){
        await db.prepare("DELETE FROM social_blocks WHERE owner=? AND target=?").bind(me,target).run();return ok();
    }
    if(action==="social-report"){
        const reason=data.reason;
        if(typeof reason!=="string"||!["name","avatar","harassment","other"].includes(reason))return fail("Invalid report reason.");
        if(!await db.prepare("SELECT 1 FROM accounts WHERE id=?").bind(target).first())return fail("Player unavailable.",404);
        await db.prepare("INSERT OR IGNORE INTO social_reports(reporter,target,reason,created_ms) SELECT ?,id,?,? FROM accounts WHERE id=?")
            .bind(me,reason,now,target).run();return ok();
    }
    if(action==="social-invite"){
        if(typeof data.code!=="string"||!/^\d{6}$/.test(data.code))return fail("Open a room first.");
        if(!await db.prepare(`SELECT 1 FROM social_links WHERE a=? AND b=? AND state='accepted' AND ${unblocked}`)
            .bind(a,b,...blockArgs(me,target)).first())return fail("Only friends can be invited.",403);
        const info=await env.ROOM.getByName("account:"+data.code).invitationInfo(me,target);
        if(!info)return fail("Room is not available for invitations.",409);
        const r=await db.prepare(`INSERT INTO social_notices(id,recipient,actor,kind,state,created_ms,room_code,room_instance,expires_ms)
            SELECT lower(hex(randomblob(16))),?,?,'invite','pending',?,?,?,?
            WHERE EXISTS(SELECT 1 FROM social_links WHERE a=? AND b=? AND state='accepted')
              AND ${unblocked} AND NOT EXISTS(SELECT 1 FROM social_notices WHERE recipient=? AND actor=? AND kind='invite'
                AND state='pending' AND room_instance=? AND expires_ms>?)`)
            .bind(target,me,now,data.code,info.instance,now+120_000,a,b,...blockArgs(me,target),target,me,info.instance,now).run();
        if(!r.meta.changes && await blockedBetween(db,me,target))return fail("Player unavailable.",404);
        if(!r.meta.changes && !await db.prepare("SELECT 1 FROM social_links WHERE a=? AND b=? AND state='accepted'").bind(a,b).first())
            return fail("Only friends can be invited.",403);
        return ok();
    }
    return fail("Unknown social endpoint.",404);
}
