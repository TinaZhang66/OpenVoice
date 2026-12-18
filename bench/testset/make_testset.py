"""Picks the v1 dictation test set from LibriSpeech test-clean (en) and FLEURS cmn test (zh),
writes 16 kHz mono WAV copies, and marks speech start and end by frame energy."""
import csv, glob, hashlib, json, os, random, subprocess, sys, wave, array, math
DS = os.path.expanduser("~/openvoice-bench/datasets")
OUT = os.path.expanduser(sys.argv[1])
TIERS = {"short": (2.0, 5.0), "medium": (8.0, 15.0), "long": (20.0, 40.0)}   # seconds of speech
PER_TIER = 5
LEAD_MS, TAIL_MS = 300, 500   # kept around the speech
rng = random.Random(20261218)

def flac_secs(p):
    h = open(p, "rb").read(42); b = int.from_bytes(h[18:26], "big")
    return (b & ((1 << 36) - 1)) / (b >> 44)

def candidates_en():
    trans = {}
    for t in glob.glob(f"{DS}/librispeech/LibriSpeech/test-clean/*/*/*.trans.txt"):
        for line in open(t):
            k, txt = line.rstrip("\n").split(" ", 1); trans[k] = txt
    for p in sorted(glob.glob(f"{DS}/librispeech/LibriSpeech/test-clean/*/*/*.flac")):
        k = os.path.basename(p)[:-5]
        yield dict(source="librispeech/test-clean", src_id=k, path=p, speaker=k.split("-")[0],
                   secs=flac_secs(p), text=trans[k].capitalize())

def candidates_zh():
    rows = csv.reader(open(f"{DS}/fleurs-cmn/test.tsv", encoding="utf-8"), delimiter="\t", quoting=csv.QUOTE_NONE)
    for r in rows:
        p = glob.glob(f"{DS}/fleurs-cmn/**/{r[1]}", recursive=True)[0]
        yield dict(source="google/fleurs cmn_hans_cn/test", src_id=r[1], path=p, speaker=f"{r[6]}:{r[0]}",
                   secs=int(r[5]) / 16000, text=r[2], sentence_id=r[0])

def pick(cands, lo, hi, iid_prefix):
    """Shuffles clips whose file is long enough, then keeps those whose speech, after trimming, falls in the tier."""
    pool = [c for c in cands if lo <= c["secs"] < hi + 10]; rng.shuffle(pool)
    out, spk, sent = [], set(), set()
    for c in pool:   # one clip per speaker, and per sentence for FLEURS
        if c["speaker"] in spk or (c.get("sentence_id") and c["sentence_id"] in sent): continue
        tmp = f"{OUT}/audio/.tmp.wav"
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", c["path"], "-ac", "1", "-ar", "16000",
                        "-sample_fmt", "s16", tmp], check=True)
        s, e, _ = speech_bounds(tmp)
        if not lo <= (e - s) / 1000 < hi: continue
        dst = f"{OUT}/audio/{iid_prefix}-{len(out) + 1}.wav"
        trim(tmp, dst, s - LEAD_MS, e + TAIL_MS); os.remove(tmp)
        c.update(src_speech_start_ms=s, src_speech_end_ms=e, wav=dst)
        out.append(c); spk.add(c["speaker"]); sent.add(c.get("sentence_id"))
        if len(out) == PER_TIER: break
    return out

def trim(src, dst, a_ms, b_ms):
    w = wave.open(src); sr = w.getframerate(); x = w.readframes(w.getnframes()); w.close()
    a, b = a_ms * sr // 1000 * 2, b_ms * sr // 1000 * 2
    pad_a, pad_b = b"\0" * max(0, -a), b"\0" * max(0, b - len(x))
    o = wave.open(dst, "wb"); o.setnchannels(1); o.setsampwidth(2); o.setframerate(sr)
    o.writeframes(pad_a + x[max(0, a):min(len(x), b)] + pad_b); o.close()

def speech_bounds(wav):
    w = wave.open(wav); sr = w.getframerate(); a = array.array("h", w.readframes(w.getnframes()))
    hop = sr // 100; rms = [math.sqrt(sum(x * x for x in a[i:i + hop]) / hop) + 1e-9 for i in range(0, len(a) - hop, hop)]
    thr = max(rms) * 10 ** (-35 / 20)
    on = [i for i, v in enumerate(rms) if v > thr]
    return on[0] * 10, (on[-1] + 1) * 10, len(a) * 1000 // sr

os.makedirs(f"{OUT}/audio", exist_ok=True)
items = []
for lang, cands in (("en", list(candidates_en())), ("zh", list(candidates_zh()))):
    for tier, (lo, hi) in TIERS.items():
        for n, c in enumerate(pick(cands, lo, hi, f"{lang}-{tier}"), 1):
            iid = f"{lang}-{tier}-{n}"; dst = c["wav"]
            s_, e_, d = speech_bounds(dst)
            items.append(dict(id=iid, lang=lang, tier=tier, file=f"audio/{iid}.wav",
                              sha256=hashlib.sha256(open(dst, "rb").read()).hexdigest(),
                              duration_ms=d, speech_start_ms=s_, speech_end_ms=e_, text=c["text"],
                              source=c["source"], source_id=c["src_id"],
                              source_sha256=hashlib.sha256(open(c["path"], "rb").read()).hexdigest(),
                              source_cut_ms=[c["src_speech_start_ms"] - LEAD_MS, c["src_speech_end_ms"] + TAIL_MS]))
json.dump(dict(name="openvoice-dictation-v1", created="2026-12-18", license="CC BY 4.0 (LibriSpeech: Panayotov et al. 2015; FLEURS: Conneau et al. 2022)",
               speech_bounds="10 ms frames, first and last frame within 35 dB of the clip's loudest; clips cut to 300 ms before and 500 ms after the speech, zero-padded where the source is shorter", seed=20261218,
               tiers={k: list(v) for k, v in TIERS.items()}, items=items),
          open(f"{OUT}/manifest.json", "w"), ensure_ascii=False, indent=1)
for i in items:
    print(f'{i["id"]:12} {i["duration_ms"]/1000:5.1f}s speech {i["speech_start_ms"]/1000:4.2f}-{i["speech_end_ms"]/1000:5.2f}  {i["text"][:70]}')
