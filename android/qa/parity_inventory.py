"""Inventory iOS source ownership, not whether an Android feature works.

Keep this explicit. A new unmatched Native Swift file makes CI fail so a future
iOS feature cannot silently escape review. Patterns are source *references*,
not promises about compatibility. Use --list to print the actual file paths.
"""
from pathlib import Path
from fnmatch import fnmatchcase
import argparse
import sys

ROOT = Path(__file__).resolve().parents[2]
GROUPS = {
    "startup": "MagicTiles AppLifecycle ContentView FirstExperience* SpectrumModeHost SpectrumModePanel",
    "a11y-style": "InterfacePolish Localization MotionLifetime ThemeStyle SpectrumVisuals SpectrumIcons SpectrumPanels SpectrumSettings SemanticHighlighting",
    "accounts": "AccountModels Accounts Profile* VisitorProfileView Social",
    "library": "ArchiveSourceCredit AudioImportFiles CustomMapStore Library* PlayerArtist* Playlist* SavedTrack SongArtwork SongDocumentPicker SongLibrary* SongMetadataEditor SongPreparation SpectrumLibrary TrackLookup",
    "player": "AudioClock AudioWaveform Crossfade* LyricsPresentation MotionArtwork* MusicAppearance MusicMotionRenderer Offline* SelectedMotionCover SmartCrossfadeView SmartShuffle",
    "weekly": "Weekly/*",
    "catalogs": "OnlineMusic* OnlineTransferState InternetArchive*",
    "telegram": "Telegram*",
    "wave": "Wave/*",
    "cloud": "Cloud/*",
    "charts": "ChartDiagnostics ChartService* MusicAnalysis Phonon*",
    "rhythm": "ExtraScreens FrameClock GameFrameUpdates GamePanels GamePlayback GameSession GameThemeEditor Gameplay* GoldenHUD HoldTracking RhythmPolish RoundCountdowns Tile* TouchBoard",
    "match": "EnsembleRolePlanner MatchStartGate MP* Multiplayer*",
    "progress": "Progress* SessionProgress",
    "studio": "Vion*",
}
STATIC_REFS = ("Native/MultiplayerRTC.html", "MultiplayerServer/src/protocol.ts",
               "PhononCore/CMakeLists.txt", "Native/Localization/en.lproj/Localizable.strings",
               "Native/Localization/ru.lproj/Localizable.strings")
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args()
    base = ROOT / "Native"
    files = sorted(p.relative_to(base).with_suffix("").as_posix() for p in base.rglob("*.swift"))
    if not files:
        raise SystemExit("Cannot find iOS source")
    matched = {key: set() for key in GROUPS}
    problems = []
    for path in files:
        keys = [k for k, specs in GROUPS.items() if any(fnmatchcase(path, p) for p in specs.split())]
        if len(keys) != 1:
            problems.append(f"Unmapped/ambiguous: Native/{path}.swift ⇒ {keys}")
        for key in keys:
            matched[key].add(path)
    for key, group in matched.items():
        if not group:
            problems.append("Empty source group: " + key)
        print(f"{key:12s} {len(group):>3} iOS sources" + (": " + ", ".join(sorted(group)) if args.list else ""))
    for ref in STATIC_REFS:
        if not (ROOT / ref).is_file():
            problems.append("Native adjunct moved: " + ref)
    if problems:
        sys.exit("\n".join(problems))
    print(f"Mapped {len(files)} Swift sources; {len(STATIC_REFS)} adjunct entry points present. No parity inference.")

if __name__ == "__main__":
    main()
