import test from "node:test";
import assert from "node:assert/strict";
import { createNameModerator, restrictedName } from "../src/moderation.ts";

test("restricted words, context, moderation categories and obfuscation", () => {
    for (const name of [
        "FUCK", "f🍎u.c_k", "ＦＵＣＫ", "𝐟𝐮𝐜𝐤", "fu\u200dck", "fuuuuck",
        "fuсk", "fυck", "f*ck", "sh1t", "\$h!t", "5h1t_99", "fuckhead",
        "блять", "ПиЗдА", "п💥и.з_д-а", "п\u200bизда", "пиздда", "пиздили",
        "пи3да", "пuзда", "пиздa", "pizda", "khuy", "huy", "долбоеб", "урод_сука",
        "n1gger", "beaner", "faggot", "tranny", "bl0wjob", "сукин сын",
        "player_white_power_fan", "слава гитлеру", "I’ll kill you", "я тебя убью",
        "Admin", "Аdm1n", "аdmin", "4dm1n99", "Administrator",
        "MagicTiles", "Magic Tiles", "Mаgic✨Tiles", "OfficialPhonon", "ГлавныйМодератор",
        "Official", "Moderator", "Support", "System", "Developer", "Staff",
    ]) assert.equal(restrictedName(name), true, JSON.stringify(name));
});

test("normal names, accidental substrings and neutral identities", () => {
    for (const name of [
        "Scunthorpe", "Dick Grayson", "Richard", "Cissy", "Van Dyke", "Kike", "Pansy",
        "assassin", "class-act", "classic", "Grasshopper", "Shiitake", "Cockburn",
        "Manuscript", "Sussex", "Essex", "Nigerian", "Pakistani", "Gay", "Jewish",
        "Muslim", "Buddhist", "TransPlayer", "BlackPlayer", "Русский", "татарин",
        "Хулио", "Ху Ли", "Кирилл", "Хабаровск", "Люблю музыку", "Ёжик", "PhononFan",
        "DeveloperTools", "Stafford", "Tea Bag", "Élodie", "𐐀Player", "花子🎵",
    ]) assert.equal(restrictedName(name), false, JSON.stringify(name));
});

test("index swaps between dictionary versions with no carryover", () => {
    const previous = createNameModerator([{ words:["evil unicorn"], labels:["en/insult"] }]);
    const updated = createNameModerator([{ words:["evil pony"], labels:["en/insult"] }]);
    assert.equal(previous("EvilUnicorn"), true);
    assert.equal(updated("EvilUnicorn"), false);
    assert.equal(updated("EvilPony"), true);
    assert.equal(updated("Admin"), true);
});

test("10,000-term policy builds once and checks names within a generous CPU budget", () => {
    const start = performance.now();
    const check = createNameModerator(Array.from({ length: 10_000 }, (_, i) => ({
        words:[`sample${i.toString(36)}word`], labels:["en/insult"],
    })));
    assert.equal(check("sample7prword"), true);
    for (let i=0;i<1_000;i++) assert.equal(check("Alice fun rhythm "+i), false);
    assert.ok(performance.now()-start < 2_500, "moderation exceeded CPU budget");
});
