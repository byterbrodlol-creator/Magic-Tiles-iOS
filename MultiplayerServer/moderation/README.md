# Account name moderation

The Worker uses a versioned dictionary bundled at deploy time. iOS receives an
HTTP 422 with `username_restricted` or `display_name_restricted` and a generic
message. A username conflict is HTTP 409. The account ID stays the same on
rename. Existing username syntax and lowercase storage still apply. Display
names keep their case and characters, with outer whitespace trimmed as before.

## Dictionary and provenance

- [LDNOOBW](https://github.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words) supplies reviewed English and Russian expressions under CC BY 4.0. Magic Tiles selected and categorized entries, normalized their spelling and removed duplicates.
- [dsojevic/profanity-list](https://github.com/dsojevic/profanity-list) supplies reviewed English entries under MIT, copyright 2021 David Sojevic. Magic Tiles selects entries by ID and extracts literal spelling variants.
- [Unicode 16.0.0](https://www.unicode.org/versions/Unicode16.0.0/) supplies case-fold mappings and confusables under Unicode License V3. It supplies no prohibited words.

Original notices are in [licenses](licenses), and pinned upstream URLs and SHA-256
digests are in [sources.json](sources.json). The V2 list incorporates multiple
third-party lists with unclear per-entry provenance, despite its repository
CC0 label. The bars38 and for-publishing repositories had no redistribution
license identified. The supplied RU-MAT repository URL returned 404.
Project-authored entries cover gaps in threats, extremism and Russian
inflections. English and Russian are the supported languages.

The filter uses exact, whole-token and windowed phrase checks, including a
compact view for split spellings. Finite inflection and affix rules apply to
selected strong roots. Reserved titles have separate rules, and the exception
list applies to complete names. Ambiguous phrases and names can still need
review. For example, deliberately ambiguous slurs with alternate meanings may
be allowed in isolation, and arbitrary compounds, slang and unfamiliar
transliterations can evade matching. The filter does not infer a player's
intent or assess sentence meaning.

## Operations

Edit `policy.json` to change terms, exceptions or reserved names. For a dictionary
update, review any newly selected upstream entries and their license, then run
`node scripts/prepare-moderation.mjs` from MultiplayerServer with Node 24.
Increment the policy revision when changing matching semantics. Review the
generated assets and run `npm run check` and `npm test` before deploying the Worker.
Use `node scripts/prepare-moderation.mjs --check` to verify reproducibility.
Account requests perform no dictionary downloads or dictionary D1 queries.
The IPA contains no dictionary and the API returns only generic errors.

The deployment workflow applies migration 0003, verifies the dictionary version
and checks a direct registration rejection. It scans existing accounts in
pages and writes candidates to a private D1 review table. The scan records
candidates only. Protected D1 access is required to list candidates or flag
names. Run these commands from MultiplayerServer with Wrangler authenticated
to the Cloudflare account with D1 permissions:

```sh
node scripts/audit-names.mjs --remote scan
node scripts/audit-names.mjs --remote list
node scripts/audit-names.mjs --remote flag ACCOUNT_UUID username PROFILE_REVISION
node scripts/audit-names.mjs --remote flag ACCOUNT_UUID nickname PROFILE_REVISION
```

An operator reviews the name in context before flagging it. Flagging requires
the reviewed profile revision, which prevents applying a decision after a
concurrent edit. Flagging both fields requires the new revision for the second
decision. Existing reviews from other dictionary versions are omitted.
Flagging preserves sessions, records, settings and account relationships.
New public profile responses and new account room entries show placeholders
for flagged fields. Active rooms can still display a nickname snapshot until
it is replaced or the room expires.
