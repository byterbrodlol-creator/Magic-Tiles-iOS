import dictionary from "../moderation/dictionary.json" with { type: "json" };

export const moderationVersion = dictionary.version;
export const usernameRestricted = "This username is restricted. Please choose another one.";
export const displayNameRestricted = "This display name is restricted. Please choose another one.";

const invisible = /\p{Default_Ignorable_Code_Point}/gu;
const separator = /[^\p{L}\p{M}\p{N}]+/gu;
const latinLetter = /\p{Script=Latin}/u;
const cyrillicLetter = /\p{Script=Cyrillic}/u;
const fold = dictionary.fold as Record<string, string>;
const latin = dictionary.latin as Record<string, string>;
const cyrillic = dictionary.cyrillic as Record<string, string>;
const leet: Record<string, string> = {
    "0":"o", "1":"i", "2":"z", "3":"e", "4":"a", "5":"s", "6":"g", "7":"t",
    "8":"b", "9":"g", "@":"a", "$":"s", "!":"i", "+":"t", "€":"e", "£":"l", "|":"i",
};
const alternateLeet = { ...leet, "1":"l", "|":"l", "!":"l" };
const mixedRussian = { u:"и" };
const russianLeet = { ...leet, "0":"о", "3":"з", "4":"ч", "6":"б", "9":"я" };
const transliteration: Record<string, string> = {
    а:"a", б:"b", в:"v", г:"g", д:"d", е:"e", ё:"yo", ж:"zh", з:"z", и:"i",
    й:"y", к:"k", л:"l", м:"m", н:"n", о:"o", п:"p", р:"r", с:"s", т:"t",
    у:"u", ф:"f", х:"kh", ц:"ts", ч:"ch", ш:"sh", щ:"shch", ъ:"", ы:"y",
    ь:"", э:"e", ю:"yu", я:"ya",
};
const map = (value: string, table: Record<string, string>) =>
    [...value].map(character => table[character] ?? character).join("");
const foldName = (value: string) => map(value.normalize("NFKC"), fold)
    .replace(invisible, "").normalize("NFC");
const runs = (value: string) => value.replace(/(\p{L})\1+/gu, "$1");
const tokenize = (value: string) => value.split(separator).filter(Boolean);
const stripLatinAccents = (value: string) => value.normalize("NFD")
    .replace(/(\p{Script=Latin})\p{M}+/gu, "$1").normalize("NFC");
const compact = (value: string) => value.replace(separator, "");

function spellings(value: string) {
    const base = stripLatinAccents(foldName(value));
    const forms = new Set([base, map(base, leet)]);
    const latinLookalike = map(base, latin);
    forms.add(latinLookalike);
    forms.add(map(latinLookalike, leet));
    // Keep an alternate reading of 1, | and ! only in the matching views.
    if (/[1|!]/.test(base)) forms.add(map(latinLookalike, alternateLeet));
    if (cyrillicLetter.test(base)) {
        const russian = map(map(base, russianLeet), cyrillic);
        forms.add(russian);
        forms.add(map(map(base, mixedRussian), cyrillic));
        forms.add(map(russian, transliteration));
        forms.add(map(russian.replaceAll("ё", "е"), transliteration).replaceAll("kh", "h"));
    }
    return forms;
}

type Term = { words: readonly string[]; labels: readonly string[] };
export function createNameModerator(expressions: readonly Term[]) {
    const exact = new Set<string>();
    const repeated = new Set<string>();
    const phrases = new Set<string>();
    let maxPhraseWords = 1;

    const addTerm = (words: string[], allowRepeated: boolean) => {
        if (!words.length) return;
        const joined = words.join("");
        exact.add(joined);
        if (allowRepeated && joined.length >= 4) repeated.add(runs(joined));
        if (words.length > 1) {
            phrases.add(words.join(" "));
            phrases.add(runs(words.join(" ")));
            maxPhraseWords = Math.max(maxPhraseWords, words.length);
        }
    };
    for (const { words: terms, labels } of expressions) {
        for (const term of terms) {
            const base = foldName(term).replace(/[’']/g, "");
            const words = tokenize(base);
            const strong = labels.some(label => !label.endsWith("/insult"));
            addTerm(words, strong);
            if (cyrillicLetter.test(base) && !latinLetter.test(base)) {
                addTerm(words.map(word => map(word, transliteration)), strong);
                addTerm(words.map(word => map(word.replaceAll("ё", "е"), transliteration).replaceAll("kh", "h")), strong);
            }
        }
    }

    const reserved = new Set(dictionary.reserved.map(name => compact(foldName(name))));
    const reservedRuns = new Set([...reserved].map(runs));
    const exceptions = new Set(dictionary.exceptions.map(name => compact(foldName(name))));
    const role = /^(?:(?:real|the|senior|head|lead|game|mt)?(?:admin(?:istrator)?|moderator|support|staff|developer)|(?:official|real|the)?(?:magictiles|phonon)(?:official|admin|support|staff|team|developer)?|(?:главный|старший)?(?:админ(?:истратор)?|модератор))$/u;
    // Explicit inflections and compound forms for high-confidence roots.
    const strongRoot = /^(?:xx|super|mega)?(?:(?:mother|cluster|dumb|mind)?fuck(?:s|er|ers|ed|ing|in|head|heads|tard|tards|wit|wits|wad|wads)?|(?:о|на|по|про|от|за|пере|ни|до|без)?ху[йеяюиё](?:ня|йн[яиюеё]|ло|вый|во|та|к|чить|ть|м|ми|й)?|(?:за|про|от|рас|на|до|с|вы|пере|при)?пизд(?:а|ы|е|у|ой|ец|еть|ить|ил|ила|или|атый|ато|ёж|еж|юк|юки|юлей|юлина)|(?:за|на|вы|пере|от|про|до|по|под|у|раз|об|съ|въ)?[её]б(?:ать|ал|ала|али|ало|аный|анный|анутая|анутый|ануть|анул|анат|лан|ло|ля|учий|учая|ок|ки)|бля(?:дь|дей|дина|дский|ди|ть|дство))(?:xx|gamer|player)?$/u;
    function candidates(value: string) {
        const numbered = value.replace(/\p{N}+$/u, "");
        return numbered === value ? [value] : [value, numbered];
    }
    function isReserved(value: string) {
        return candidates(value).some(candidate => reserved.has(candidate) ||
            reservedRuns.has(runs(candidate)) || role.test(candidate));
    }
    function isBlocked(value: string) {
        return candidates(value).some(candidate => candidate.length >= 3 &&
            (exact.has(candidate) || repeated.has(runs(candidate)) || strongRoot.test(candidate)));
    }

    return (value: string): boolean => {
        // Account fields are capped at 24 UTF-16 units. Leave room for legacy input in audits.
        if (value.length > 96) return false;
        const base = foldName(value);
        const forms = spellings(value);
        const separated = value.normalize("NFKC").replace(/([\p{Ll}\p{N}])(\p{Lu})/gu, "$1 $2");
        if (separated !== value) for (const form of spellings(separated)) forms.add(form);
        // Keep the numeric-suffix test available even when leet converts the suffix into letters.
        if (/\p{N}$/u.test(base)) {
            for (const form of spellings(base.replace(/\p{N}+$/u, ""))) forms.add(form);
        }
        for (const form of forms) {
            if (isReserved(compact(form))) return true;
        }
        if (exceptions.has(compact(base))) return false;
        for (const form of forms) {
            const words = tokenize(form);
            if (words.some(isBlocked) || isBlocked(words.join(""))) return true;
            for (let start = 0; start < words.length - 1; start++) {
                for (let end = start + 2; end <= Math.min(words.length, start + maxPhraseWords); end++) {
                    const phrase = words.slice(start, end).join(" ");
                    if (phrases.has(phrase) || phrases.has(runs(phrase))) return true;
                }
            }
        }
        return false;
    };
}

export const restrictedName = createNameModerator(dictionary.expressions.map(([words, labels]) => ({ words, labels })));
