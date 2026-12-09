import { integer, record, type Song } from './protocol.ts';

// Only a requested, ordered window may travel through the room. No file data
// is persisted in the Durable Object. SHA-256 is checked by the receiving app.
export const chunkSize = 16 * 1024;
export const maxRelayMessage = 24_000;
export type RelayWindow = { song:string; request:string; kind:number; next:number; end:number; opened:number };
export type RelayBudget = { song:string; bytes:number; window?:RelayWindow };
const uuid = (x:unknown):x is string => typeof x==='string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const part = (song:Song,kind:number) => [song.map,song.cover,song.audio][kind];
const total = (song:Song) => song.audio.size+song.map.size+(song.cover?.size??0);
export function openRelay(song:Song, x:unknown, previous:RelayBudget|undefined, now:number):RelayBudget|null {
    if(!record(x)||x.song!==song.id||!uuid(x.request)||!integer(x.kind,0,2)||!integer(x.first,0,Math.ceil(song.audio.size/chunkSize)+Math.ceil(song.map.size/chunkSize)+Math.ceil((song.cover?.size??0)/chunkSize))||!integer(x.count,1,8))return null;
    const p=part(song,x.kind);if(!p)return null;
    const end=x.first+x.count;
    if(end>Math.ceil(p.size/chunkSize))return null;
    const old=previous?.song===song.id?previous:undefined;
    if(old?.window && old.window.next<old.window.end && now-old.window.opened<1200)return null;
    const bytes=old?.bytes??0;
    if(bytes>=3*total(song))return null;
    return {song:song.id,bytes,window:{song:song.id,request:x.request,kind:x.kind,next:x.first,end,opened:now}};
}
export function acceptRelay(song:Song,x:unknown,budget:RelayBudget|undefined):RelayBudget|null {
    const w=budget?.window;
    if(!budget||!w||budget.song!==song.id||w.next>=w.end||!record(x)||x.song!==song.id||x.request!==w.request||typeof x.packet!=='string')return null;
    const p=part(song,w.kind);if(!p)return null;
    const length=Math.min(chunkSize,p.size-w.next*chunkSize);
    if(length<=0||x.packet.length!==4*Math.ceil((length+40)/3)||! /^[A-Za-z0-9+/]+={0,2}$/.test(x.packet))return null;
    let raw:string;try{raw=atob(x.packet)}catch{return null;}
    if(raw.length!==length+40||raw.charCodeAt(0)!==w.kind||raw.charCodeAt(1)!==0||raw.charCodeAt(2)!==0||raw.charCodeAt(3)!==0)return null;
    let index=0;for(let i=4;i<8;i++)index=index*256+raw.charCodeAt(i);
    if(index!==w.next||budget.bytes+length>3*total(song))return null;
    const next=w.next+1;
    return {song:budget.song,bytes:budget.bytes+length,window:next<w.end?{...w,next}:undefined};
}
export function cancelRelay(budget:RelayBudget|undefined):RelayBudget|undefined {
    return budget?{song:budget.song,bytes:budget.bytes}:undefined;
}
