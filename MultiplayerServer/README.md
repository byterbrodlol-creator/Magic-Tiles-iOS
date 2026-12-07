# Magic Tiles Multiplayer

Private rooms for 2–4 people. The Worker routes HTTPS and WSS, and each six-digit room has one SQLite-backed Durable Object. An authenticated socket exchanges room state, ICE signaling and match statistics. It uses Cloudflare’s WebSocket Hibernation API. Binary song data travels over the encrypted WebRTC Data Channel. Rooms expire after 20 minutes without activity and disconnected seats are reserved for 45 seconds. If the host leaves or its reservation expires, the room closes.

## Deploy and play

1. In Workers & Pages, enable a workers.dev subdomain for this Cloudflare account.
2. Keep `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` in GitHub Repository Secrets. The token must have Workers Scripts Edit access for the target account. Use the Cloudflare dashboard’s Edit Cloudflare Workers template, scoped to this account.
3. On a push to main, the Build iOS IPA workflow calls Multiplayer Worker, runs the server tests, deploys to workers.dev, checks `/health`, and embeds the returned HTTPS address in the IPA. After a successful macOS build the IPA appears in Actions and the private GitHub release. The IPA is unsigned and must be sideloaded on each device.
4. Players install the same IPA, then open Multiplayer. The verified default endpoint is `https://magic-tiles-multiplayer.x8k4v9m2q7n6r3w5z1c8t4p6.workers.dev`. The address can be overridden under Server settings. The host chooses a local song and shares the room code. Guests choose Receive Song, or use an identical local audio file by SHA-256. Start Match unlocks when all participants are verified and ready.

Audio up to 80 MiB, a chart and LRC bundle up to 4 MiB, and artwork up to 2 MiB are accepted. Audio is transferred as-is. The exact note order and geometry are verified from the host’s map. Original LRC preserves enhanced timestamps. Transfers use 16 KiB chunks with SHA-256 per block and per file, ordered delivery, a bounded transfer window, and local offsets for retry. Retry resumes the temporary session when the app is still running. Files go to a temporary directory, with opt-in saving to the library. If ICE fails, the host may use Prepare manual match files and share the JSON using the system share sheet. Guests can import that exact JSON and the identical original audio through the lobby.

## Optional TURN

STUN works without any TURN credentials. Cloudflare Realtime meters TURN egress against a shared 1,000 GB monthly free allowance for TURN and SFU. Its listed excess price is $0.05/GB. Enable TURN only if you accept those terms. On Workers Free, SQLite-backed Durable Objects have 100,000 requests/day, 13,000 GB-s/day, 5 million rows read/day, 100,000 rows written/day, and 5 GB of storage.

1. Open Cloudflare Dashboard → Realtime → TURN and create a TURN key for this account.
2. Copy the TURN key ID and the associated API token from the creation screen. These differ from the Workers deployment token.
3. Set `TURN_KEY_ID` and `TURN_API_TOKEN` as secrets on the deployed `magic-tiles-multiplayer` Worker under Settings → Variables and Secrets. Or run `npx wrangler secret put TURN_KEY_ID` and `npx wrangler secret put TURN_API_TOKEN` from this directory. Enter each value when prompted.
4. Open a new room. The Worker requests 10-minute ICE credentials for an authenticated player and returns them over the room socket. Cloudflare TURN peers still see encrypted Data Channel traffic.

See [TURN quickstart](https://developers.cloudflare.com/realtime/turn/), [Realtime pricing](https://developers.cloudflare.com/realtime/sfu/platform/pricing/), and [Durable Objects pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/).

## Match rules

- Score Battle ranks by score, then accuracy. Accuracy Battle ranks by accuracy, then score. Both use a single pass of the host’s map at 1×.
- The weighted accuracy numerator is 3 per Perfect, 2 per Great, and 1 per Cool. The denominator is 3 times the larger of the map size and the number of judged notes plus misses. Skipping notes cannot improve an accuracy result. Continue costs 50 points, floors score at zero, resets combo, and gives two seconds of protection during uninterrupted playback. Each Continue follows a distinct failure.
- In Survival, the last active player wins. A short settlement window lets near-simultaneous eliminations arrive. If multiple players finish or are eliminated, remaining ties are resolved by furthest progress in quarter-second bins, then score and accuracy. Exact ties share a place. A player who leaves is placed last.
- Ensemble supports 2–4 players and requires Phonon 3. The host assigns non-overlapping per-player charts from active stems; if fewer stems are active than players, the busiest playable stem maps are split into disjoint note-row streams while simultaneous chord rows stay together. Everyone hears the original audio. Each player loads their own chart and is scored against its own note count. Any miss or departure ends the whole team match; continues are disabled.
- Judgments and audio are local. The server validates ordering, limits, allowed transitions and plausible aggregate values. Modified clients can fabricate plausible scores.

## Checks

Run `npm ci`, `npm run check` and `npm test` with Node.js 24. Tests start a local Worker and simulate four delayed clients, room limits, verification, signaling, reconnect, a shared start, results, rematch and host departure. Protocol tests also cover scoring, checksum field validation, Continue replay protection, and Ensemble role validation for 2–4 players with split stems. The bundled WebRTC bridge is exercised using a native WebRTC runtime, including binary block transfer, renegotiation, resumption and SHA-256 verification.

For device acceptance install the new IPA on two to four iPhones. Test room sizes of 2, 3 and 4 players, an uncached song, transfer cancellation and retry, then reuse the same audio across Wi-Fi and cellular with TURN permitted. Compare each client’s role map and shared start, try Score, Accuracy, Survival and Ensemble, and return from background mid-match. Exercise a direct-channel failure and manual import using the host’s match JSON. Verify solo gameplay offline separately.

## Accounts and profiles

The existing `magic-tiles-accounts` D1 database is bound as `DB`. CI applies the numbered D1 migrations before deploying the Worker, and checks both health endpoints. For local work, run `npx wrangler d1 migrations apply DB --local`. The accounts integration test creates and migrates an isolated local database automatically.

- Passwords use PBKDF2-HMAC-SHA-256 with 600,000 iterations and an individual 128-bit random salt. Username-scoped Durable Objects serialize password operations within their CPU allowance. Both IP and per-username throttles apply. The Worker stores hashes of opaque access tokens, rotating refresh tokens, and one-time recovery codes. The app stores session credentials in Keychain.
- The V2 room entry and WebSocket upgrade require account authorization. Current clients take the roster identity from D1 and use the established V1 WebSocket framing. Legacy V1 guest rooms are separate for devices still running 0.39.x. Match results are written by the room with a unique ID per round and player.
- Sync uploads bounded solo result summaries and selected presentation settings. Audio, lyrics, track names, libraries, playlists, route calibration and device-specific settings stay local. The server validates solo summaries for plausibility. Solo play stays available offline, so those results are private progress and do not establish publicly verified scores or wins.
- Local attempts keep their persistent IDs and cloud sync is idempotent. Local chart fingerprints associate synced records with a title when the player already has the matching audio. Profile and per-setting revisions protect newer cloud edits from stale uploads. The API returns the most recent 60 solo attempts and 60 matches, plus up to 100 best scores. The profile shows a compact subset. New reward systems can reference the account UUID and immutable result ID without reusing usernames or replaying awards.
