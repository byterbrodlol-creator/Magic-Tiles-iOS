import test from "node:test";
import assert from "node:assert/strict";
import {spawn,execFileSync} from "node:child_process";
import {mkdtemp,rm} from "node:fs/promises";
import {setTimeout as wait} from "node:timers/promises";
import WebSocket from "ws";

test("D1 accounts, recovery, idempotent progress and authenticated rooms", {timeout:70_000}, async t=>{
    const folder=await mkdtemp("/tmp/magic-account-");
    const config="node_modules/wrangler/bin/wrangler.js";
    const env={...process.env,WRANGLER_SEND_METRICS:"false"};
    execFileSync(process.execPath,[config,"d1","migrations","apply","DB","--local","--persist-to",folder],{env,stdio:"pipe"});
    const worker=spawn(process.execPath,[config,"dev","--ip","127.0.0.1","--port","18766","--persist-to",folder],{env});
    let logs="";
    worker.stderr.on("data",b=>logs+=b);
    const origin="http://127.0.0.1:18766";
    const sockets:WebSocket[]=[];
    t.after(async()=>{
        for(const socket of sockets)socket.terminate();
        worker.kill();
        await rm(folder,{recursive:true,force:true});
    });
    for(let i=0;;i++){
        if(await fetch(origin+"/v1/accounts/health").then(x=>x.ok).catch(()=>false))break;
        if(i===90 || worker.exitCode!==null)throw new Error(logs || "Worker did not start");
        await wait(120);
    }
    const api=async(path:string,body:object,access?:string,status=200)=>{
        const headers:Record<string,string>={"Content-Type":"application/json"};
        if(access) headers.Authorization="Bearer "+access;
        const r=await fetch(origin+path,{method:"POST",headers,body:JSON.stringify(body)});
        const result=await r.json();
        assert.equal(r.status,status,JSON.stringify(result));
        return result;
    };
    const account=(path:string,body:object,access?:string,status=200)=>api("/v1/accounts/"+path,body,access,status);
    const ws=async(code:string,room:string,access:string)=>{
        const socket=new WebSocket(origin.replace("http","ws")+"/v2/rooms/"+code+"/connect",
            {headers:{Authorization:"Bearer "+room,"X-Account-Authorization":"Bearer "+access}});
        sockets.push(socket);
        const inbox:any[]=[];
        socket.on("message",raw=>inbox.push(JSON.parse(raw.toString())));
        await new Promise<void>((ok,fail)=>{socket.once("open",ok);socket.once("error",fail);});
        let seq=0;
        return {send:(type:string,extra:object={})=>socket.send(JSON.stringify({v:1,type,seq:++seq,...extra})),
            async read(predicate:(x:any)=>boolean){
                for(let i=0;i<150;i++){
                    const at=inbox.findIndex(predicate);
                    if(at>=0)return inbox.splice(at,1)[0];
                    await wait(30);
                }
                throw Error("room message not received");
            }};
    };
    const password="initial test password!",newPassword="replacement test password!";
    const register={username:"Account_A",nickname:"One",password};
    const restrictedUsername=await account("register",{...register,username:"Аdm1n"},undefined,422);
    assert.deepEqual(restrictedUsername,{error:"This username is restricted. Please choose another one.",code:"username_restricted"});
    const restrictedDisplayName=await account("register",{...register,nickname:"п💥и.з_д-а"},undefined,422);
    assert.deepEqual(restrictedDisplayName,{error:"This display name is restricted. Please choose another one.",code:"display_name_restricted"});
    const a=await account("register",register,undefined,201);
    assert.equal(a.profile.username,"account_a");
    assert.equal(a.recoveryCodes.length,8);
    await account("register",register,undefined,409);
    const second=await account("login",{username:"account_a",password});
    assert.equal(a.profile.id,second.profile.id);
    assert.notEqual(a.session.access,second.session.access);
    const avatar="/9j/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AJwAf//Z";
    const appearance=JSON.stringify({preset:"Auto",density:0.35,speed:0.25,opacity:0.6,size:0.5,primary:"#AA88FF"});
    const patch={nickname:"Updated",avatar:"heart.fill",avatarJpeg:avatar,revision:1,appearance};
    assert.equal((await account("profile",{...patch,username:"5h1t_99"},a.session.access,422)).code,"username_restricted");
    assert.equal((await account("profile",{...patch,nickname:"fu\u200dck"},a.session.access,422)).code,"display_name_restricted");
    await account("profile",{...patch,username:"renamed"},undefined,401);
    const edited=await account("profile",patch,a.session.access);
    assert.equal(edited.profile.avatarJpeg,avatar);
    assert.equal(edited.profile.appearance,appearance);
    await account("profile",{...patch,revision:2,appearance:JSON.stringify({preset:"bad"})},a.session.access,400);
    await account("public-profile",{id:a.profile.id},undefined,401);
    await account("profile",patch,second.session.access,409);
    const fake={...patch,avatarJpeg:"data:image/png;base64,abc",revision:2};
    await account("profile",fake,second.session.access,400);
    const record={id:crypto.randomUUID(),fingerprint:"ab".repeat(32),difficulty:"Easy",engine:"Classic",chartKey:"Classic|Easy|1",
        score:9,perfect:3,great:0,cool:0,miss:1,combo:3,seconds:10,completed:true,playedMs:Date.now()};
    const body={records:[record,{...record,id:crypto.randomUUID(),score:999_999}],
        settings:[{key:"theme",value:"Glass",revision:0}]};
    const one=await account("sync",body,a.session.access);
    const two=await account("sync",body,second.session.access);
    assert.equal(two.profile.nickname,"Updated");
    assert.equal(two.profile.avatarJpeg,avatar);
    assert.equal(two.profile.appearance,appearance);
    assert.equal(one.rejected.length,1);
    assert.deepEqual(one.stats,two.stats);
    assert.equal(two.stats.played,1);
    assert.equal(two.stats.completed,1);
    assert.equal(two.stats.wins,0);
    const newSettings=await account("sync",{records:[],settings:[{key:"theme",value:"Neon",revision:1}]},a.session.access);
    assert.equal(newSettings.settings[0].revision,2);
    const conflict=await account("sync",{records:[],settings:[{key:"theme",value:"Classic",revision:1}]},second.session.access);
    assert.equal(conflict.settings[0].value,"Neon");
    await api("/v2/rooms",{v:1},undefined,401);
    const firstRoom=await api("/v2/rooms",{v:1,chartFormat:2,name:"spoof",avatar:"star.fill"},a.session.access);
    assert.equal(firstRoom.id,a.profile.id);
    const b=await account("register",{username:"account_b",nickname:"Two",password},undefined,201);
    const visitor=await account("public-profile",{id:a.profile.id},b.session.access);
    assert.equal(visitor.profile.appearance,appearance);
    assert.equal(visitor.profile.nickname,"Updated");
    assert.equal(visitor.profile.password_hash,undefined);
    assert.equal(visitor.profile.session,undefined);
    assert.equal(visitor.stats.played,1);
    assert.equal(visitor.records,undefined);
    assert.equal(visitor.settings,undefined);
    assert.equal(visitor.matches,undefined);
    const bRoom=await api(`/v2/rooms/${firstRoom.code}/join`,{v:1},b.session.access);
    const retry=await api(`/v2/rooms/${firstRoom.code}/join`,{v:1,chartFormat:2},second.session.access);
    assert.equal(firstRoom.id,retry.id);
    const [host,guest]=await Promise.all([ws(firstRoom.code,retry.token,second.session.access),ws(firstRoom.code,bRoom.token,b.session.access)]);
    const lobby=await host.read(x=>x.type==="room" && x.members.length===2);
    assert.equal(lobby.members.find((m:any)=>m.id===a.profile.id).name,"Updated");
    assert.equal(lobby.members.find((m:any)=>m.id===a.profile.id).avatarJpeg,avatar);
    const part={sha:"aa".repeat(32),size:2000};
    const song={id:crypto.randomUUID(),title:"Local Song",artist:"Fixture",ext:"wav",duration:1,count:5,format:1,
        difficulty:"Easy",engine:"Classic",mode:"Score Battle",audio:part,map:part};
    const phonon={...song,format:2,engine:"Phonon"};
    host.send("song",{song:phonon});
    const rejected=await host.read(x=>x.type==="error");
    assert.match(rejected.message,/Phonon-compatible/);
    host.send("song",{song});await guest.read(x=>x.type==="room"&&x.song?.id===song.id);
    guest.send("loaded",{song:song.id,audio:part.sha,map:part.sha});
    host.send("ready",{song:song.id,ready:true});guest.send("ready",{song:song.id,ready:true});
    await host.read(x=>x.type==="room"&&x.members.every((m:any)=>m.ready));
    host.send("start");
    const match=await host.read(x=>x.type==="room"&&x.phase==="match");
    await wait(Math.max(0,match.start-Date.now()+1100));
    const stats={score:9,combo:3,perfect:3,great:0,cool:0,miss:0,progress:1,continues:0,state:"finished"};
    host.send("stats",{round:match.round,stats});guest.send("stats",{round:match.round,stats:{...stats,score:8}});
    await host.read(x=>x.type==="room"&&x.phase==="results");
    let result:any;
    for(let i=0;i<15;i++){
        result=await account("sync",{records:[],settings:[]},a.session.access);
        if(result.stats.wins)break;
        await wait(50);
    }
    assert.equal(result.stats.wins,1);
    assert.equal(result.matches.length,1);
    host.send("rematch");
    await host.read(x=>x.type==="room"&&x.phase==="lobby"&&x.round===1);
    const upgraded=await api(`/v2/rooms/${firstRoom.code}/join`,{v:1,chartFormat:2},b.session.access);
    const phononGuest=await ws(firstRoom.code,upgraded.token,b.session.access);
    host.send("song",{song:phonon});
    await phononGuest.read(x=>x.type==="room" && x.song?.format===2 && x.song?.engine==="Phonon");
    await api(`/v2/rooms/${firstRoom.code}/join`,{v:1},b.session.access,409);
    const renewed=await account("refresh",{refresh:second.session.refresh});
    assert.equal(renewed.session.id,second.session.id);
    await account("sync",{records:[],settings:[]},second.session.access,401);
    await account("logout",{refresh:renewed.session.refresh});
    await account("sync",{records:[],settings:[]},renewed.session.access,401);
    const usernameConflict=await account("profile",{...patch,username:"account_b",revision:2},a.session.access,409);
    assert.equal(usernameConflict.error,"Username already taken.");
    const d1=(sql:string)=>JSON.parse(execFileSync(process.execPath,
        [config,"d1","execute","DB","--local","--persist-to",folder,"--json","--command",sql],{env,encoding:"utf8"}));
    d1(`UPDATE accounts SET username='admin',nickname='Old Display',profile_revision=3 WHERE id='${a.profile.id}'`);
    const audit=(...args:string[])=>execFileSync(process.execPath,["scripts/audit-names.mjs","--local",...args],
        {env:{...env,NAME_AUDIT_LOCAL_STORAGE:folder},encoding:"utf8"});
    assert.match(audit("scan"),/scanned 2 accounts, queued 1 name candidates/);
    const pending=JSON.parse(audit("list"));
    assert.deepEqual(pending,[{account_id:a.profile.id,field:"username",candidate:"admin",revision:3}]);
    const before=await account("sync",{records:[],settings:[]},a.session.access);
    assert.equal(before.profile.usernameRenameRequired,false);
    audit("flag",a.profile.id,"username","3");
    audit("flag",a.profile.id,"nickname","4");
    const publicAfterFlag=await account("public-profile",{id:a.profile.id},b.session.access);
    assert.equal(publicAfterFlag.profile.nickname,"Player");
    assert.equal(publicAfterFlag.profile.id,a.profile.id);
    assert.match(publicAfterFlag.profile.username,/^player_/);
    assert.deepEqual(JSON.parse(audit("list")),[]);
    const required=await account("sync",{records:[],settings:[]},a.session.access);
    assert.equal(required.profile.usernameRenameRequired,true);
    assert.equal(required.profile.displayNameRenameRequired,true);
    await account("profile",{...patch,nickname:"Old Display",username:"account_renamed",revision:5},a.session.access,422);
    await account("profile",{...patch,username:"account_renamed",revision:4},a.session.access,409);
    const renamed=await account("profile",{...patch,username:"Account_Renamed",revision:5},a.session.access);
    assert.equal(renamed.profile.username,"account_renamed");
    assert.equal(renamed.profile.id,a.profile.id);
    assert.equal(renamed.profile.usernameRenameRequired,false);
    assert.equal(renamed.profile.displayNameRenameRequired,false);
    const after=await account("sync",{records:[],settings:[]},a.session.access);
    assert.deepEqual(after.stats,required.stats);
    assert.deepEqual(after.matches,required.matches);
    assert.deepEqual(after.records,required.records);
    assert.deepEqual(after.settings,required.settings);
    const recovered=await account("recover",{username:"account_renamed",newPassword,code:a.recoveryCodes[0]});
    await account("recover",{username:"account_renamed",newPassword,code:a.recoveryCodes[0]},undefined,401);
    await account("sync",{records:[],settings:[]},a.session.access,401);
    const changed=await account("password",{password:newPassword,newPassword:password},recovered.session.access);
    await account("delete",{password},changed.session.access);
    await account("sync",{records:[],settings:[]},changed.session.access,401);
});
