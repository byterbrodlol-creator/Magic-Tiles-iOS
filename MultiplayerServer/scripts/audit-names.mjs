import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { moderationVersion, restrictedName } from "../src/moderation.ts";

const directory = fileURLToPath(new URL("../", import.meta.url));
const [target, command, id, field, revision] = process.argv.slice(2);
const fields = { username: "username_rename_required", nickname: "nickname_rename_required" };
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const version = moderationVersion;
if (!["--local", "--remote"].includes(target) || !["scan", "list", "flag"].includes(command) ||
    (command === "flag" && (!uuid.test(id) || !Object.hasOwn(fields, field) ||
        !/^\d{1,10}$/.test(revision) || Number(revision) > 2147483647))) {
    throw Error("Usage: node scripts/audit-names.mjs (--local|--remote) (scan|list|flag UUID username|nickname REVISION)");
}
const persist = process.env.NAME_AUDIT_LOCAL_STORAGE;
const storage = target === "--local" && persist ? ["--persist-to", persist] : [];

function execute(sql) {
    // All interpolated values are either generated versions, validated identifiers, or integers.
    const stdout = execFileSync(process.execPath, ["node_modules/wrangler/bin/wrangler.js",
        "d1", "execute", "DB", target, ...storage, "--json", "--command", sql], {
        cwd: directory, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"],
        env: { ...process.env, WRANGLER_SEND_METRICS: "false" },
    });
    const parsed = JSON.parse(stdout);
    if (!Array.isArray(parsed) || parsed.some(result => !result.success)) throw Error("D1 moderation query failed.");
    return parsed;
}

if (command === "scan") {
    let checked = 0;
    let candidates = 0;
    let cursor = "";
    for (;;) {
        const [page] = execute(`SELECT id, username, nickname, profile_revision FROM accounts
            WHERE id > '${cursor}' ORDER BY id LIMIT 250`);
        if (!page.results.length) break;
        const values = [];
        for (const row of page.results) {
            if (!uuid.test(row.id) || !Number.isSafeInteger(row.profile_revision)) throw Error("Invalid account identifier or revision.");
            for (const name of Object.keys(fields)) {
                if (restrictedName(row[name])) values.push(`('${row.id}','${name}',${row.profile_revision})`);
            }
        }
        // Record only names that have not changed since their scan. Do not copy
        // names into command-line arguments or automatically flag accounts.
        if (values.length) {
            const [write] = execute(`WITH hits(account_id, field, revision) AS (VALUES ${values.join(",")})
                INSERT INTO account_name_reviews (account_id, field, candidate, dictionary_version)
                SELECT a.id, h.field, CASE h.field WHEN 'username' THEN a.username ELSE a.nickname END, '${version}'
                FROM hits h JOIN accounts a ON a.id=h.account_id AND a.profile_revision=h.revision
                WHERE 1 ON CONFLICT(account_id,field) DO UPDATE SET
                    candidate=excluded.candidate,dictionary_version=excluded.dictionary_version RETURNING account_id`);
            candidates += write.results.length;
        }
        checked += page.results.length;
        cursor = page.results.at(-1).id;
    }
    console.log(`Moderation ${version}: scanned ${checked} accounts, queued ${candidates} name candidates.`);
} else if (command === "list") {
    const [result] = execute(`SELECT r.account_id, r.field, r.candidate, a.profile_revision AS revision
        FROM account_name_reviews r JOIN accounts a ON a.id=r.account_id
        WHERE r.dictionary_version='${version}' AND
            ((r.field='username' AND r.candidate=a.username AND a.username_rename_required=0)
            OR (r.field='nickname' AND r.candidate=a.nickname AND a.nickname_rename_required=0))
        ORDER BY r.account_id,r.field`);
    console.log(JSON.stringify(result.results, null, 2));
} else {
    const column = fields[field];
    const [result] = execute(`UPDATE accounts SET ${column}=1, profile_revision=profile_revision+1
        WHERE id='${id}' AND profile_revision=${Number(revision)} AND ${column}=0 RETURNING id`);
    if (result.results.length !== 1) throw Error("Account changed, is already flagged, or no longer exists.");
    console.log("Account name marked for mandatory change.");
}
