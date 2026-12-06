#!/usr/bin/env python3
"""Build a separate named-color lexicon with verified dictionary forms."""
import json,re,sys,unicodedata
from pathlib import Path
from functools import lru_cache
import pymorphy3
morph=pymorphy3.MorphAnalyzer(lang="ru")
def norm(s):
    return unicodedata.normalize("NFC",s).lower().replace("ё","е").replace("’","'")
@lru_cache(maxsize=None)
def forms(word):
    word=norm(word)
    result={word}
    if re.fullmatch(r"[а-я]+",word):
        parses=[p for p in morph.parse(word) if p.is_known]
        if parses and parses[0].tag.POS in {"NOUN","ADJF","ADJS","COMP","VERB","INFN","PRTF","PRTS","GRND"}:
            result.update(norm(f.word) for f in parses[0].lexeme if f.is_known)
    elif "-" in word and re.fullmatch(r"[а-я-]+",word):
        prefix,last=word.rsplit("-",1)
        result.update(prefix+"-"+v for v in forms(last))
    return sorted(result)
src,dst=map(Path,sys.argv[1:3])
data=json.loads(src.read_text(encoding="utf-8"))
for e in data:
    parts=e["term"].split()
    e["parts"]=[forms(p) for p in parts]
    if len(parts)==1:
        e["forms"]=sorted(set(e["forms"]+e["parts"][0]))
dst.write_text(json.dumps(data,ensure_ascii=False,separators=(",",":")),encoding="utf-8")
print("Color lexicon:",len(data),"named shades /",sum(len(e["forms"]) for e in data),"explicit or dictionary forms")
