export const version = 1;
export const modes = ["Score Battle", "Accuracy Battle", "Survival", "Ensemble"] as const;
export type Mode = typeof modes[number];
export const avatarNames = ["music.note", "star.fill", "bolt.fill", "moon.fill", "heart.fill", "flame.fill"];
export const limits = { audio: 80 * 1024 * 1024, map: 4 * 1024 * 1024, cover: 2 * 1024 * 1024 };
export type Part = { sha: string; size: number };
export type Role = { player:string; stems:string[]; count:number; part?:string };
export type Song = { id: string; title: string; artist: string; ext: string; duration: number; count: number;
    difficulty: string; engine: string; mode: Mode; format: number; audio: Part; map: Part; cover?: Part; roles?: Role[] };
export type Stats = { score: number; combo: number; perfect: number; great: number; cool: number; miss: number;
    progress: number; state: "playing" | "continue" | "eliminated" | "finished" | "left"; continues: number; xpSeconds?:number };
export const initialStats = (): Stats => ({
    score: 0, combo: 0, perfect: 0, great: 0, cool: 0, miss: 0, progress: 0, state: "playing", continues: 0,
});
export const integer = (x: unknown, min: number, max: number): x is number =>
    typeof x === "number" && Number.isSafeInteger(x) && x >= min && x <= max;
export const number = (x: unknown, min: number, max: number): x is number =>
    typeof x === "number" && Number.isFinite(x) && x >= min && x <= max;
export const str = (x: unknown, max: number): x is string =>
    typeof x === "string" && x.length > 0 && x.length <= max;
export const record = (x: unknown): x is Record<string, unknown> => !!x && typeof x === "object" && !Array.isArray(x);
export const terminal = (s: Stats) => ["eliminated", "finished", "left"].includes(s.state);
const part = (x: unknown, max: number) => record(x) && typeof x.sha === "string" &&
    /^[a-f0-9]{64}$/.test(x.sha) && integer(x.size, 1, max);
function splitPart(value:unknown):{index:number;total:number}|null {
    if(typeof value!=="string")return null;
    const match=/^([1-4])\/([2-4])$/.exec(value);
    if(!match)return null;
    const index=Number(match[1]),total=Number(match[2]);
    return index<=total?{index,total}:null;
}
export function rolesValid(x:unknown,count:unknown,allowSplit=true):x is Role[] {
    if(!Array.isArray(x)||x.length<2||x.length>4)return false;
    const ids=new Set<string>(),owners=new Map<string,Role[]>();
    let max=0;
    for(const value of x){
        if(!record(value)||typeof value.player!=="string"||!/^[a-f0-9-]{36}$/i.test(value.player)||ids.has(value.player)||
           !integer(value.count,1,20000)||!Array.isArray(value.stems)||!value.stems.length||value.stems.length>4||
           (value.part!==undefined&&!splitPart(value.part)))return false;
        const role=value as unknown as Role;
        ids.add(role.player);max=Math.max(max,role.count);
        for(const stem of role.stems){
            if(typeof stem!=="string"||!["vocals","drums","bass","other"].includes(stem))return false;
            const assigned=owners.get(stem)??[];
            assigned.push(role);owners.set(stem,assigned);
        }
    }
    for(const assigned of owners.values()){
        if(assigned.length===1){
            if(assigned[0].part!==undefined)return false;
            continue;
        }
        if(!allowSplit||assigned.length>4||assigned.some(role=>role.stems.length!==1))return false;
        const parts=assigned.map(role=>splitPart(role.part));
        if(parts.some(part=>part===null))return false;
        const validParts=parts as {index:number;total:number}[];
        const total=validParts[0].total;
        const indices=new Set(validParts.map(part=>part.index));
        if(total!==assigned.length||validParts.some(part=>part.total!==total)||indices.size!==total)return false;
        for(let index=1;index<=total;index++)if(!indices.has(index))return false;
    }
    return max===count;
}
export function songValid(x: unknown): x is Song {
    return record(x) && str(x.id, 36) && /^[a-f0-9-]{36}$/i.test(x.id) && str(x.title, 160) &&
        typeof x.artist === "string" && x.artist.length <= 160 && ["mp3","wav","m4a","aac","aiff","caf","flac","mp4"].includes(String(x.ext)) &&
        number(x.duration, 1, 1800) && integer(x.count, 1, 20000) &&
        ((x.format === 1 && ["Classic", "Adaptive"].includes(String(x.engine))) ||
         ((x.format===2 || x.format===3 || x.format===4) && x.engine === "Phonon")) &&
        (x.mode==="Ensemble" ? (x.format===3 || x.format===4) && rolesValid(x.roles,x.count,x.format===4) : x.format!==3 && x.format!==4 && x.roles===undefined) && ["Easy","Normal","Hard","Expert"].includes(String(x.difficulty)) &&
        modes.includes(x.mode as Mode) && part(x.audio, limits.audio) && part(x.map, limits.map) &&
        (x.cover === undefined || part(x.cover, limits.cover));
}
export function statsValid(x: unknown, previous: Stats, song: Song, elapsed: number, player?:string): x is Stats {
    if (!record(x) || terminal(previous) || !Number.isFinite(elapsed)) return false;
    const role=song.mode==="Ensemble" ? song.roles?.find(r=>r.player===player):undefined;
    if(song.mode==="Ensemble" && !role)return false;
    const count = role?.count ?? song.count;
    if (!integer(x.score, 0, count * 500) || !integer(x.combo, 0, count) ||
        !integer(x.continues, previous.continues, previous.continues + 1) ||
        !number(x.progress, previous.progress, Math.min(1, (Math.max(0,elapsed) + 2) / song.duration))) return false;
    const judgments = ["perfect","great","cool","miss"] as const;
    if (!judgments.every(k => integer(x[k], previous[k], k === "miss" ? count * 4 : count))) return false;
    const s = x as unknown as Stats;
    if(s.xpSeconds!==undefined){
        if(!integer(s.xpSeconds,previous.xpSeconds ?? 0,Math.floor(Math.min(song.duration,Math.max(0,elapsed)+2,s.progress*song.duration+2))))return false;
    }else if(previous.xpSeconds!==undefined)return false;
    if (s.perfect + s.great + s.cool > count || s.combo > s.perfect + s.great + s.cool ||
        !["playing","continue","eliminated","finished","left"].includes(s.state)) return false;
    // Match charts are peer-to-peer. Without their note timeline the server can
    // enforce physical/scoring bounds, not prove individual hits. Keep these
    // constants in sync with TileRules, TimingRules and Game.completeHold.
    const hits = s.perfect + s.great + s.cool;
    const oldHits = previous.perfect + previous.great + previous.cool;
    const speeds: Record<string, number | undefined> = { Easy: 0.43, Normal: 0.55, Hard: 0.83, Expert: 1.25 };
    const speed = speeds[song.difficulty];
    if (speed === undefined) return false;
    const time = Math.min(song.duration, Math.max(0, elapsed) + 2);
    // Notes are visible before their judgement time: the bottom edge enters
    // at note.time - (hitY + height/2)/speed. Valid rows have at most two
    // notes and do not overlap. Allow numerical slack and one boundary row.
    const visibleThrough = Math.min(song.duration, time + 0.8325 / speed);
    const maxRows = Math.floor((visibleThrough + 0.001) * speed / 0.225) + 1;
    if (hits > 2 * maxRows) return false;
    const base = 3 * s.perfect + 2 * s.great + s.cool;
    const oldBase = 3 * previous.perfect + 2 * previous.great + previous.cool;
    const newJudgments = hits - oldHits + s.miss - previous.miss;
    // At most two holds run simultaneously. Each earns <=4 points per held
    // second, with a two-point minimum for short holds. Failed partial holds
    // can earn a bonus, so misses must be allowed in this conservative bound.
    if (s.score > base + 2 * (hits + s.miss) + Math.ceil(8 * time)) return false;
    if (hits === 0 && s.miss === 0 && s.score !== 0) return false;
    if (s.state === "finished" && (elapsed + 2 < song.duration ||
        s.progress < 0.99 || hits + s.miss < count)) return false;
    if (s.state === "continue" && ["Survival","Ensemble"].includes(song.mode) || s.state === "eliminated" && !["Survival","Ensemble"].includes(song.mode)) return false;
    if(song.mode==="Ensemble" && (s.continues!==0 || (s.state==="finished" && (s.miss!==0 || s.perfect+s.great+s.cool!==count)) ||
        (s.state==="eliminated" && s.miss===0)))return false;
    if (s.continues > previous.continues) {
        return previous.state === "continue" && s.state === "playing" && s.combo === 0 &&
            hits === oldHits && s.score === Math.max(0, previous.score - 50);
    }
    if (previous.state === "continue" && (s.state === "playing" || hits !== oldHits || s.score !== previous.score)) return false;
    const delta = s.score - previous.score;
    // A judgement awards 1–3 points; a hold is limited to 120 seconds on
    // received charts, hence <=480 additional points per resolved note.
    // An update may batch several hits during lag/reconnection.
    return delta >= base - oldBase && delta <= base - oldBase + 480 * newJudgments &&
        s.combo <= previous.combo + hits - oldHits;
}
export function accuracy(s: Stats, count: number) {
    return (3 * s.perfect + 2 * s.great + s.cool) /
        Math.max(1, 3 * Math.max(count, s.perfect + s.great + s.cool + s.miss));
}
export function compare(a: Stats, b: Stats, song: Song) {
    if(song.mode==="Ensemble")return 0;
    if (a.state === "left" || b.state === "left") return Number(a.state === "left") - Number(b.state === "left");
    const quality = accuracy(b, song.count) - accuracy(a, song.count);
    if (song.mode === "Survival") {
        return Number(b.state === "finished") - Number(a.state === "finished") ||
            Math.round(b.progress * song.duration * 4) - Math.round(a.progress * song.duration * 4) ||
            b.score - a.score || quality;
    }
    return song.mode === "Accuracy Battle" ? quality || b.score - a.score : b.score - a.score || quality;
}
