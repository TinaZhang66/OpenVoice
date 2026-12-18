# Performance benchmark: status and plan

Last updated 2026-12-18. Part of #215 (macOS capture, playback and UI) and
#245.

## Scope

- **Goals, in order**:
  1. Baselines for the current release and competitors.
  2. Optimization targets, set from those baselines.
  3. Regression checks in CI.

  Internal work and competitor comparison carry equal weight. There is no
  deadline: the work iterates.
- **Performance only.** Accuracy, punctuation and clean-up quality are left
  to functional verification. A run's text is checked only to tell whether
  the run worked.
- **Three metrics**, plus an engine benchmark:

  | Metric | What it covers |
  |---|---|
  | **Dictation latency** | Stop press (or end of speech) to final text, with and without clean-up. Clean-up covers rule-based filler removal, the gate and the LLM. |
  | **Start-up time** | Launch to the first usable dictation, and the time until each model is ready. |
  | **Resources** | Memory (idle and peak) and CPU. |

- **Machine**: every performance run is on one Mac Studio: M3 Ultra, 28
  cores, 96 GiB, macOS 27.2.1 (26B131). A 16 GiB Mac is not covered yet.
- **Thresholds**: none set in advance. We measure first, then set targets.
- **Competitors**: run with their out-of-box defaults. Voxt comes first, then
  Handy.

## Done

### 1. API-level cold-start script and baseline: #286, branch `perf/245-cold-start-baseline`

`apps/macos/scripts/measure-cold-start.py` replaces the shell script and
addresses the review findings on #286 (F1–F7). The baseline is release
**macos-v0.1.256**, with ten runs per row:

| State | First dictation (median) | LLM ready | Idle memory |
|---|---:|---:|---:|
| process-cold | 1.88 s | 11.2 s | 10.3 GiB |
| true-cold (`purge`) | 3.77 s | 14.3 s | 10.3 GiB |
| kept-loaded | 0.87 s | — | 10.3 GiB |
| process-cold, `speed: fast` | 4.35 s | 11.3 s | 10.3 GiB |

That branch is committed locally (392f333) and **not pushed yet**.

Findings:

- **Clean-up is silently skipped while the LLM loads.** The first result
  comes at 1.9 s, but it is uncleaned text flagged `polish_failed`. The
  first cleaned result comes at 11.95 s.
- **`speed: fast` is slower at cold start** (4.35 s against 1.88 s): the
  first dictation waits for the fast model.
- **Kept-loaded is bounded by host start-up** (0.6 s). Its first dictation
  is slower than process-cold (278 ms against 197 ms), and its peak memory
  is 1.2 GiB higher.
- **Idle memory is 10.3 GiB**:

  | Component | Memory |
  |---|---:|
  | ASR model | 4.1 GiB |
  | LLM | 4.4 GiB |
  | Fast ASR model | 1.8 GiB |
  | App and host | under 0.1 GiB |

  All three models load at launch, whatever the mode.

### 2. Test set v1

`testset/v1-manifest.json` holds 30 recordings: English from LibriSpeech
test-clean and Chinese from FLEURS cmn test. Each language has 5 recordings
in each speech-length tier:

| Tier | Speech length |
|---|---|
| Short | 2.6–4.9 s |
| Medium | 8.5–14.3 s |
| Long | 20–27 s |

Clips are cut to 300 ms before and 500 ms after the speech. FLEURS clips
carry up to 6.7 s of silence that would otherwise count as latency. The
selection is seeded, so anyone can rebuild the same set.

### 3. Black-box harness (this folder)

The harness works end to end against Voxt: warm runs and process-cold
launches, with memory by process and Voxt's own timing record kept beside
ours.

### 4. Voxt 2.2.0, set up with its defaults

- **Version**: Voxt 2.2.0, the latest stable release, verified by DMG
  sha256 and notarization.
- **Setup**: fresh data, and the guide followed with every default:

  | Setting | Default |
  |---|---|
  | Speech model | `mlx-community/Qwen3-ASR-1.7B-8bit`, with a `Qwen3-ASR-1.7B-dflash` draft model and silero-vad |
  | Language model | **None**: out of the box, Voxt types the recognised text without clean-up |
  | Shortcut | Right Option: press to start, press again to stop |

  The full configuration is in `products/voxt-2.2.0.json`.

First results, smoke runs only:

| | Voxt 2.2.0 |
|---|---|
| Stop to text, warm (en and zh, short and medium) | 130–180 ms |
| Process-cold: shortcut pressed 0.5 s after launch | heard 4/4; stop to text about 130 ms |
| Idle memory | 2.9 GiB |
| Peak memory | about 4.4 GiB |

Voxt starts recording half a second after launch and loads its model while
you speak, so a user never waits for its cold start. It inserts the whole
text once recording stops. Its live text appears only in its own overlay.

### Model comparison

| | OpenVoice 0.1.256 | Voxt 2.2.0 |
|---|---|---|
| ASR | `Qwen/Qwen3-ASR-1.7B`, MLX, full precision | `Qwen3-ASR-1.7B-8bit`, with speculative decoding (dflash draft) |
| Other resident models | fast ASR (4-bit), Qwen3-4B-Instruct 4-bit | none |
| Idle memory | 10.3 GiB | 2.9 GiB |

The product comparison keeps each app's defaults and reports the models.
Engine-level speed is compared separately, with weights and quantization held
fixed (plan item 6).

## Plan

1. **Voxt full run.** Warm: 30 recordings × 5, about 45 min. Process-cold:
   10 launches.
2. **OpenVoice through the same harness.** Use the same shortcut-driven
   method on release 0.1.256, in two configurations:
   - default (`polish`);
   - `transcribe`, clean-up off. This is the like-for-like row against
     Voxt's defaults.

   Run warm and process-cold. The difference from the API-level numbers is
   the cost of capture and paste.
3. **Comparison report**: OpenVoice against Voxt, per language and length
   tier, plus memory.
4. **Handy**: install, set up with defaults, and run the same protocol.
5. **Own recordings**: about 10 conversational clips with Chinese–English
   mixing and fillers, and true 30–60 s long-form clips. These are the cases
   public read speech does not cover.
6. **Engine benchmark**: ASR and LLM alone, with weights, quantization,
   decoding and context fixed. Includes the vLLM runtime (config E).
7. **Trace PR**: an `OPENVOICE_TRACE` JSONL log in the app and host, giving
   per-stage timing inside a real dictation.
8. **CI**:
   - PR checks on hosted runners, without models;
   - nightly on the Mac Studio for `dev` only (needs a self-hosted runner,
     registered by an org admin);
   - a weekly or pre-release full run.

## Open decisions

- Push `perf/245-cold-start-baseline` and update #286. The skill-file
  change on that branch needs a maintainer.
- Wording in #215: performance acceptance now runs on the Mac Studio, not a
  16 GiB Mac.
- A memory budget. OpenVoice's 10.3 GiB idle is well above the 8 GiB
  discussed.
- Whether to report the silent `polish_failed` during cold start as an
  issue.
- `sudo` for `purge` (NOPASSWD), so true-cold runs can be unattended.
