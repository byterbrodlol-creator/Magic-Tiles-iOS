# Remaining VION routes: test-only, staged, not dispatched

Do not rerun the previous mixed suite or re-certify its two observed facts. Android 15 run **50958409837**, artifact **17505488794** (SHA `19b4a86168e30c0b5a433fbc2fe2089a3163c07947756cbfa7b6767929052c78`), independently recorded a successful physical Ready Exit and a second exact Adaptive Normal authored play (five native notes). Its overall suite was red. Continue only the four missing cases below; none is accepted by this draft.

| Separate case | User path and required evidence |
| --- | --- |
| `adaptive-hard` | Install the original signed Normal-only VION. Physically choose the song in Adaptive, select Hard, read the game's own persisted `HARD` selection, then start real playback. The guest attempt after a natural miss must be non-custom, match the eight ordered iOS Adaptive Hard notes, and use `Adaptive\|Hard\|2\|918093e6…cf476`. |
| `phonon-saved` | Using a fresh copy of the same signed file, physically choose Phonon in game settings and return to Play. Confirm the real `Phonon` setting and guest score category. The Normal chart must use all five authored notes, custom, at `Phonon\|Normal\|p1\|fbd390a6…574dd5`. |
| `phonon-hybrid` | On a fresh disposable fixture, remove only the Phonon Normal bank through the normal chart storage API; confirm the Adaptive bank still contains the original five notes and the Phonon bank is empty. Physically select Phonon and play. Require the exact ten ordered native Hybrid notes, non-custom, `Phonon\|Normal\|p2\|3a21cbb9…d6d1a`. The real mono fixture has ten independent DSP notes too, but its exact key differs (`a338ff34…63f1`); the DSP fallback indicator, that key, or any mismatch cannot pass. |
| `silent-hard` | From a zero-score guest installation, a generated valid silent WAV plus saved Normal chart reaches real enabled Ready. Return with actual Android Back (not a test of the separately verified physical Exit). Tap Hard, read actual `HARD`, require the actual no-attacks message and no selected song or Start. Tap Play, witness the real chooser with the still-installed silent song and no Start/MISS, close it, and require the unselected menu again and completely unchanged guest score rows. |

Material FilterChip text nodes in the actual Android hierarchy were visible but neither selected nor checked even when tapping Hard really cleared the song and displayed “No playable attacks.” Both last tests ended on that fixture assert. The remaining runner uses actual enabled same-app hit bounds for touches and reads the game's observable preference written by the click; a readback alone cannot pass. Exact game-generated score keys or the full real chooser/return and stable-score checks must also pass.

After approval to run a particular case, build the debug app and AndroidTest APK from the **same** checkout and debug signer, provision one clean API 35 `vion-game-qa` AVD as done by the tested diagnostic workflow, and run exactly:

```bash
bash android/qa/run_vion_game_route.sh <one-case>
```

Refuses a missing/unknown case. No automatic combined workflow is staged here. **Do not fast-forward the historical triggered QA branch**: its older no-argument workflow is not part of this plan. A future approved caller must name one scoped case and upload its fresh output directory even on failure. For each signed case, use `prepare_vion_game_route.py` with the original authenticated archive bytes **17488884311** (native VION) and **17492127268** (native chart receipt), outputting to `$RUNNER_TEMP/vion-game-input`. It validates original outer/member hashes, and the same waveform SHA; silent Hard needs neither iOS archive. The runner verifies both APK signers match and verifies two independent offline samples before installation and again before/after ART.

Artifacts are isolated under `$RUNNER_TEMP/vion-game-art-<one-case>`. The scorer records after genuine natural MISS and the persisted exact guest record, before any navigation cleanup. An unrelated case cannot erase or turn that receipt into a skip. The independent host verifier only accepts one named live ART test with an actual pass and the corresponding precise receipt. The source branch, user APK, and prior tests are unchanged in their original refs. Fixture, JVM and validation checks do not establish device parity.
