import { createHash } from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";

const directory = new URL("../moderation/", import.meta.url);
const policy = JSON.parse(await readFile(new URL("policy.json", directory), "utf8"));
const ld = "LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words";
const dso = "dsojevic/profanity-list";
const raw = (repo, ref) => `https://raw.githubusercontent.com/${repo}/${ref}/`;
const ldURL = raw(ld, "5faf2ba42d7b1c0977169ec3611df25a3c08eb13");
const dsoURL = raw(dso, "c27924319aa9bd6f917e3782b4f4b6604a50b652");
const sources = [
    { name: ld, license: "CC-BY-4.0", files: { en: ldURL+"en", ru: ldURL+"ru", "LDNOOBW.txt": ldURL+"LICENSE" } },
    { name: dso, license: "MIT", files: { "en.json": dsoURL+"en.json", "dsojevic.txt": dsoURL+"LICENSE" } },
    { name: "Unicode 16.0.0", license: "Unicode-3.0", files: {
        "confusables.txt": "https://www.unicode.org/Public/security/16.0.0/confusables.txt",
        "CaseFolding.txt": "https://www.unicode.org/Public/16.0.0/ucd/CaseFolding.txt",
        "Unicode.txt": "https://www.unicode.org/license.txt",
    } },
];
const sha = value => createHash("sha256").update(value).digest("hex");
async function download(url) {
    const response = await fetch(url, { signal: AbortSignal.timeout(30_000) });
    if (!response.ok) throw Error(`${response.status} fetching ${url}`);
    const bytes = Buffer.from(await response.arrayBuffer());
    return { text: new TextDecoder("utf-8", { fatal: true }).decode(bytes), sha256: sha(bytes) };
}
const assets = new Map(await Promise.all(sources.flatMap(source => Object.entries(source.files)
    .map(async ([name, url]) => [name, await download(url)]))));
const get = name => assets.get(name).text;
const mappings = name => get(name).split(/\r?\n/).map(line => line.split("#")[0].trim())
    .filter(Boolean).map(line => line.split(";").map(field => field.trim()));
const fromHex = value => String.fromCodePoint(...value.split(/\s+/).map(code => parseInt(code, 16)));
const fold = Object.fromEntries(mappings("CaseFolding.txt")
    .filter(([, status]) => status === "F" || status === "C")
    .map(([source, , target]) => [fromHex(source), fromHex(target)]));
const unicodeSkeleton = new Map(mappings("confusables.txt").map(([source, target]) => [fromHex(source), fromHex(target)]));
const scriptMap = alphabet => {
    const letters = new Map([...alphabet].map(letter => [unicodeSkeleton.get(letter) ?? letter, letter]));
    return Object.fromEntries([...unicodeSkeleton].flatMap(([source, target]) =>
        letters.has(target) && !alphabet.includes(source) ? [[source, letters.get(target)]] : []));
};
const canonical = value => [...value.normalize("NFKC")].map(c => fold[c] ?? c).join("")
    .normalize("NFC").replace(/[’`]/g, "'").trim().replace(/\s+/g, " ");
const valid = value => /^[\p{L}\p{N}][\p{L}\p{N}\p{M} '\-]*[\p{L}\p{N}]$/u.test(value) && value.length <= 60;
const entries = new Map();
function add(language, category, value) {
    const term = canonical(value);
    if (!valid(term)) return;
    const key = term.replace(/[^\p{L}\p{N}\p{M}]+/gu, "");
    const entry = entries.get(key) ?? { terms: new Set(), labels: new Set() };
    entry.terms.add(term);
    entry.labels.add(`${language}/${category}`);
    entries.set(key, entry);
}
for (const [language, groups] of Object.entries(policy.reviewedLDNOOBW)) {
    const pool = new Set(get(language).split(/\r?\n/).map(canonical));
    for (const [category, terms] of Object.entries(groups)) {
        for (const term of terms) {
            if (!pool.has(canonical(term))) throw Error(`Missing reviewed LDNOOBW term in ${language}`);
            add(language, category, term);
        }
    }
}
const dsoEntries = JSON.parse(get("en.json"));
for (const [category, ids] of Object.entries(policy.reviewedDsojevic)) {
    for (const id of ids) {
        const matches = dsoEntries.filter(entry => entry.id === id);
        if (!matches.length) throw Error("Missing reviewed dsojevic ID: "+id);
        for (const entry of matches) {
            for (const term of entry.match.split("|")) {
                // In this dataset '*' denotes repeatable letters, not arbitrary wildcards.
                add("en", category, term.replaceAll("*", ""));
            }
        }
    }
}
for (const [language, groups] of Object.entries(policy.local)) {
    for (const [category, terms] of Object.entries(groups)) {
        for (const term of terms) add(language, category, term);
    }
}
const licenses = ["LDNOOBW.txt", "dsojevic.txt", "Unicode.txt"];
const dictionary = {
    expressions: [...entries].sort(([a],[b]) => a < b ? -1 : a === b ? 0 : 1)
        .map(([,entry]) => [[...entry.terms].sort(), [...entry.labels].sort()]),
    exceptions: policy.exceptions,
    reserved: policy.reserved,
    fold,
    latin: scriptMap("abcdefghijklmnopqrstuvwxyz"),
    cyrillic: scriptMap("абвгдежзийклмнопрстуфхцчшщъыьэюя"),
};
const version = `${policy.revision}-${sha(JSON.stringify(dictionary)).slice(0, 12)}`;
const outputs = new Map([
    [new URL("dictionary.json", directory), JSON.stringify({ version, ...dictionary })+"\n"],
    [new URL("sources.json", directory), JSON.stringify(sources.map(source => ({
        name: source.name, license: source.license, files: Object.fromEntries(Object.entries(source.files)
            .map(([name, url]) => [name, { url, sha256: assets.get(name).sha256 }])),
    })), null, 2)+"\n"],
    ...licenses.map(name => [new URL("licenses/"+name, directory), get(name)]),
]);
for (const [url, contents] of outputs) {
    if (process.argv.includes("--check")) {
        if (await readFile(url, "utf8") !== contents) throw Error(`Outdated generated asset: ${url.pathname}`);
    } else await writeFile(url, contents);
}
console.log(`${version}: ${entries.size} unique expressions, ${Buffer.byteLength(outputs.values().next().value)} bytes`);
