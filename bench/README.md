# bench

Performance measurement for OpenVoice's Listen milestone: dictation
latency, start-up time and memory, measured the same way for OpenVoice and
for other dictation apps. Where things stand and what comes next:
[STATUS.md](STATUS.md).

## What is here

| Path | What it does |
|---|---|
| `measure-dictation.py` | Black-box timing. Plays a recording from the test set into BlackHole, presses the app's shortcut, and reads the text the app inserts into TextEdit. It also samples the memory of the app's processes. Covers warm runs and process-cold launches. |
| `harness/main.swift` | The helper that does one dictation: plays into the virtual device, posts the key events and watches TextEdit through Accessibility. It also switches the default input and measures loopback. `measure-dictation.py` builds it on first use. |
| `testset/make_testset.py` | Builds the test set from LibriSpeech test-clean (English) and FLEURS cmn test (Chinese). |
| `testset/v1-manifest.json` | Test set v1: 30 recordings, 5 per language and length tier. Each entry has its source clip, hashes, speech start and end, and reference text. The audio itself is not committed. |
| `products/` | The configuration each competitor was measured with. |

The API-level cold-start script, `apps/macos/scripts/measure-cold-start.py`,
lives on the `perf/245-cold-start-baseline` branch (#286).

## Setup

1. **BlackHole 2ch** ([existential.audio](https://existential.audio/blackhole/),
   0.7.1, sha256 `57b540f2…851400dcf`). The script makes it the default
   input for the session and puts the previous one back afterwards.
2. **Accessibility** for the app that runs the script (Terminal or VS Code).
   It is needed to post the shortcut and to read TextEdit.
3. **The datasets**, then the test set:

   ```sh
   mkdir -p ~/openvoice-bench/datasets/{librispeech,fleurs-cmn} && cd ~/openvoice-bench/datasets
   curl -fLo librispeech/test-clean.tar.gz https://www.openslr.org/resources/12/test-clean.tar.gz   # md5 32fa31d27d2e1cad72775fee3f4849a9
   curl -fLo fleurs-cmn/test.tar.gz https://huggingface.co/datasets/google/fleurs/resolve/main/data/cmn_hans_cn/audio/test.tar.gz
   curl -fLo fleurs-cmn/test.tsv https://huggingface.co/datasets/google/fleurs/resolve/main/data/cmn_hans_cn/test.tsv
   (cd librispeech && tar xzf test-clean.tar.gz) && (cd fleurs-cmn && tar xzf test.tar.gz)
   python3 bench/testset/make_testset.py ~/openvoice-bench/testset/v1
   ```

   Then compare each `sha256` with `testset/v1-manifest.json`. The script
   needs ffmpeg. Both datasets are CC BY 4.0.
4. **The app**, set up with its own defaults. For Voxt see
   `products/voxt-2.2.0.json`.

## Running

```sh
bench/measure-dictation.py --product voxt --reps 5 --out ~/openvoice-bench/runs/voxt-warm
bench/measure-dictation.py --product voxt --state process-cold --runs 10 --out ~/openvoice-bench/runs/voxt-cold
bench/measure-dictation.py --product openvoice --key <shortcut> --out ...
```

Keep hands off the keyboard and mouse while it runs: TextEdit has to stay in
front. Ctrl+C stops the run and restores the default input.

## What is measured

- **Stop to text** is the main latency. It runs from the shortcut press that
  ends the recording to the last change of the inserted text, which counts as
  final once the text has not changed for 2 s.
- **Speech end to text** is reported beside it. It includes the fixed pause
  between the end of speech and the stop press: the 500 ms tail of each
  recording.
- **Process-cold**: the app is quit and every process from its bundle has
  exited. The shortcut is pressed as soon as the app is launched, and the
  first recording is retried until text appears. The run records whether that
  first press was heard, and its stop-to-text time.
- **Memory**: `phys_footprint` of every process whose executable is inside
  the app bundle, grouped by role, sampled every 200 ms. The peak is taken
  during each run, and idle is measured after a cold start.

A run's text is checked against the reference only to tell whether the run
worked. Accuracy is not scored. Every run is kept in `runs.jsonl`,
failures included.

All times use one clock: `mach_absolute_time` in nanoseconds, in both Swift
and Python. Python's `time.monotonic_ns()` is a different clock on macOS:
it was about 960,000 s apart on the test Mac. Loopback through BlackHole
measures 0.03–0.05 ms by timestamp, so the speech end in a recording maps
straight onto that clock.
