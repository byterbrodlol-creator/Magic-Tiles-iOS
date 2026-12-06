#!/usr/bin/env python3
"""Expand the supplied lexicon from dictionary paradigms at build time.
No dependency is shipped into the app and no network call is made at runtime.
The explicit source lexicon is retained for review and local test fixtures."""
import argparse
import json
import re
import unicodedata
from pathlib import Path
from collections import defaultdict

def normalize(s):
    return unicodedata.normalize("NFC",s).lower().replace("ё","е").replace("’","'").replace("‘","'")

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("source",type=Path)
    parser.add_argument("output",type=Path)
    parser.add_argument("--explicit-only",action="store_true")
    args=parser.parse_args()
    data=json.loads(args.source.read_text(encoding="utf-8"))
    if not args.explicit_only:
        import pymorphy3
        from lemminflect import getAllLemmas, getAllInflections
        morph=pymorphy3.MorphAnalyzer(lang="ru")
        for entry in data["entries"]:
            lemma=entry["lemma"]
            forms=set(entry["forms"])
            if entry["language"]=="en" and re.fullmatch(r"[a-z]+",lemma):
                for pos,lemmas in getAllLemmas(lemma).items():
                    if pos not in {"VERB","AUX","NOUN","ADJ","ADV"}:
                        continue
                    # Only dictionary lookup; no OOV guessing.
                    for root in lemmas:
                        forms.add(root)
                        for variants in getAllInflections(root,upos=pos).values():
                            forms.update(variants)
            elif entry["language"]=="ru" and re.fullmatch(r"[а-яё]+",lemma):
                parses=[p for p in morph.parse(lemma) if p.is_known]
                if parses:
                    # Prefer the highest-scoring known paradigm; homonyms
                    # are not expanded through every possible unrelated root.
                    p=parses[0]
                    if p.tag.POS in {"NOUN","ADJF","ADJS","COMP","VERB","INFN","PRTF","PRTS","GRND","NPRO","NUMR"}:
                        forms.update(f.word for f in p.lexeme if f.is_known)
                        forms.add(p.normal_form)
            entry["forms"]=sorted({normalize(f) for f in forms if f and not any(c.isspace() for c in f)})
        data["version"] += "-morph1"
    counts=defaultdict(set)
    bases=defaultdict(int)
    phrases=defaultdict(int)
    for e in data["entries"]:
        counts[e["language"]].update(e["forms"])
        bases[e["language"]]+=1
    for p in data["phrases"]:
        phrases[p["language"]]+=1
    for lang in sorted(bases):
        print(f"Semantic lexicon {lang}: {bases[lang]} entries, {len(counts[lang])} distinct forms, {phrases[lang]} expressions")
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_text(json.dumps(data,ensure_ascii=False,separators=(",",":")),encoding="utf-8")

if __name__=="__main__":
    main()
