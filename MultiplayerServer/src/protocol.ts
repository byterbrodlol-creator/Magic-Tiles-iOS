export const version = 1;
export const modes = ["Score Battle", "Accuracy Battle", "Survival"] as const;
export type Mode = typeof modes[number];
export const avatarNames = ["music.note", "star.fill", "bolt.fill", "moon.fill", "heart.fill", "flame.fill"];
export const limits = { audio: 80 * 1024 * 1024, map: 4 * 1024 * 1024, cover: 2 * 1024 * 1024 };
export type Part = { sha: string; size: number };
export type Song = { id: string; title: string; artist: string; ext: string; duration: number; count: number;
    difficulty: string; engine: string; mode: Mode; format: number; audio: Part; map: Part; cover?: Part };
export type Stats = { score: number; combo: number; perfect: number; great: number; cool: number; miss: number;
    progress: number; state: "playing" | "continue" | "eliminated" | "finished" | "left"; continues: number };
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
export function songValid(x: unknown): x is Song {
    return record(x) && str(x.id, 36) && /^[a-f0-9-]{36}$/i.test(x.id) && str(x.title, 160) &&
        typeof x.artist === "string" && x.artist.length <= 160 && ["mp3","wav","m4a","aac","aiff","caf","flac","mp4"].includes(String(x.ext)) &&
        number(x.duration, 1, 1800) && integer(x.count, 1, 20000) &&
        ((x.format === 1 && ["Classic", "Adaptive"].includes(String(x.engine))) ||
         (x.format === 2 && x.engine === "Phonon")) && ["Easy","Normal","Hard","Expert"].includes(String(x.difficulty)) &&
        modes.includes(x.mode as Mode) && part(x.audio, limits.audio) && part(x.map, limits.map) &&
        (x.cover === undefined || part(x.cover, limits.cover));
}
export function statsValid(x: unknown, previous: Stats, song: Song, elapsed: number): x is Stats {
    if (!record(x) || terminal(previous)) return false;
    const count = song.count;
    if (!integer(x.score, 0, count * 500) || !integer(x.combo, 0, count) ||
        !integer(x.continues, previous.continues, previous.continues + 1) ||
        !number(x.progress, previous.progress, Math.min(1, (Math.max(0,elapsed) + 2) / song.duration))) return false;
    const judgments = ["perfect","great","cool","miss"] as const;
    if (!judgments.every(k => integer(x[k], previous[k], k === "miss" ? count * 4 : count))) return false;
    const s = x as unknown as Stats;
    if (s.perfect + s.great + s.cool > count || s.combo > s.perfect + s.great + s.cool ||
        !["playing","continue","eliminated","finished","left"].includes(s.state)) return false;
    if (s.state === "finished" && elapsed + 2 < song.duration) return false;
    if (s.state === "continue" && song.mode === "Survival" || s.state === "eliminated" && song.mode !== "Survival") return false;
    if (s.continues > previous.continues) {
        return previous.state === "continue" && s.state === "playing" && s.combo === 0 &&
            s.score === Math.max(0, previous.score - 50);
    }
    if (previous.state === "continue" && s.state === "playing") return false;
    return s.score >= previous.score;
}
export function accuracy(s: Stats, count: number) {
    return (3 * s.perfect + 2 * s.great + s.cool) /
        Math.max(1, 3 * Math.max(count, s.perfect + s.great + s.cool + s.miss));
}
export function compare(a: Stats, b: Stats, song: Song) {
    if (a.state === "left" || b.state === "left") return Number(a.state === "left") - Number(b.state === "left");
    const quality = accuracy(b, song.count) - accuracy(a, song.count);
    if (song.mode === "Survival") {
        return Number(b.state === "finished") - Number(a.state === "finished") ||
            Math.round(b.progress * song.duration * 4) - Math.round(a.progress * song.duration * 4) ||
            b.score - a.score || quality;
    }
    return song.mode === "Accuracy Battle" ? quality || b.score - a.score : b.score - a.score || quality;
}
