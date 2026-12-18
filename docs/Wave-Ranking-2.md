# WaveRanking 2.0

## Architecture and boundaries

The recommendation pipeline still uses the existing Wave caller, source
adapter, ready queue, playback controller and explicit like/dislike actions.
The ranking and history changes do not change Telegram requests, available
sources, Wave UI, themes, gestures or either chart generator.

- **WaveTasteVector / WaveHistory** keep explicit reactions and a bounded,
  deduplicated playback history. Long-term weights decay over 60 days; the
  in-memory session window is 24 actions with a 30-minute half-life. Changing
  mood or exiting resets the session context, not persistent history. At most
  two implicit votes per recording per day affect the long-term vector.
  Missing genre, subgenre, era and mood are not interpreted as dislike.
- **WavePlaybackEvidence / WaveSession** count distinct intervals of audible
  playback and do not count seeks, stalls or suspension gaps. A playback
  exposure logs one eligible terminal signal, or the user's explicit
  reaction instead. Initial weights are like +5, replay +4, ≥90% +3, ≥50%
  +1, early skip −2, a similar-track skip streak −3, and dislike −5. Only an
  explicit early skip during audible playback can be negative. Network,
  load failure and mode or session changes do not create negative signals.
- **WaveRanking / WaveExploration** separate long-term fit, musical
  similarity, session fit and novelty (40/25/20/15 initially). Bounded local
  feedback adjusts the weights only after evidence accumulates. Recent
  artist repeats, adjacent versions and calm/energy jumps have soft costs;
  explicit blocks, known aliases, source IDs, invalid duration and ineligible
  candidates are hard filters. Thompson sampling still chooses among familiar,
  adjacent and discovery, with a cap when closer alternatives exist. Seeded
  randomness is injectable for deterministic testing.
- **Identity and migration:** credit punctuation, accents and featuring
  spellings are normalized; legacy aliases still count. Explicit live, cover,
  remix and version metadata stay distinct identities, but related versions
  are spread out in the queue. A played track has a 14-day cooldown rather
  than a permanent ban. Saved recordings and explicit blocks are preserved.
  Untimed legacy history receives a single migrated cooldown window.
- **WaveAudioFeatures** reads only genuine, versioned local Phonon cache
  output by verified file SHA-256. It uses BPM, attack rate, relative event
  intensity, percussive share, section rate, and when available actual vocal
  and drum RMS from separated stems. It neither guesses instruments/mood nor
  runs audio analysis. Reads are asynchronous, cancellable at defined points
  and bounded. A cache miss or unseen source is ranked on metadata. No
  recordings are downloaded for analysis.

## Verification

- Swift 6 strict-concurrency suites: ranking, exploration, taste/history,
  playback evidence, Phonon-cache decoding/similarity. Tests cover cold start,
  3,000 feedback events, old schema migration, session shift, mock seek/stall,
  missing metadata, hard filters, replay, deterministic sampling, and canceling
  a library index operation.
- Comparative fixture: on the same cold-start tied pair the previous score
  selects a nominally energetic recording by key; adding calm session
  evidence in 2.0 selects the calm alternative. This is a controlled comparison,
  not proof of quality across listeners.
- Linux optimized benchmark: 10,000 candidates → 28, about 0.54 seconds for
  the test dataset. The large library identity index runs off the UI executor;
  the production recommendation batches are bounded. This is not a measured
  iPhone latency or thermal result.
- Portable Phonon core CTest passes without changing Phonon code. Localization,
  cloud configuration and screenshot-classifier checks pass. Native IPA,
  touch interaction, background playback and live Telegram require their
  corresponding CI or device runs; unit fixtures do not establish device behavior.
