# Heimdall

**The All-Seeing File Guardian — an intelligent, learning, conversational file management agent for macOS.**

*Named for the Norse god who watches over the Bifrost bridge, Heimdall stands guard over your files — seeing everything, learning constantly, and acting only when the time is right.*

Heimdall lives in your menu bar, quietly learns how you use your files, identifies the forgotten, groups the related, and archives the unused to AetherSync — all with the warm personality of a thoughtful colleague who knows your workflow.

## Status

This repository is the **open-source reference implementation** of the Heimdall engine: the FSEvents tracker, the on-device Foundation Models scoring layer, the four-stage clustering pipeline, the conversational notifier, the AetherSync FileProvider bridge, and the Karpathy-style autonomous research loop. A polished consumer app is in development separately.

If you want to read the architecture, fork the engine, or use Heimdall as the basis for your own ambient-AI macOS agent — this repo is for you. If you want a one-click signed-and-notarised Mac app, watch this space.

## Requirements

- macOS 15.0 (Sequoia) or later
- Xcode 16.0+
- Apple Silicon Mac (for Apple Intelligence / Foundation Models)
- AetherSync FileProvider extension installed and signed in
- iCloud account (for cross-Mac preference sync)

## Quick Start

```bash
cd ~/Desktop/Heimdall
./scripts/build_and_run.sh
```

Or open in Xcode:
```bash
open Heimdall.xcodeproj
```

## Setup

1. **Sign in to iCloud** in System Settings for cross-Mac sync.
2. **Install AetherSync** and ensure the FileProvider extension is active.
3. **Launch Heimdall** — appears as an eye icon in your menu bar.
4. **Configure in Settings**:
   - **Watched folders** (default: Desktop, Documents)
   - **Archive mode**: Automatic / Ask First / Manual
   - **Personality**: Minimal / Friendly / Chatty
   - **Intelligence features**: idle learning, smart grouping, predictive pull

## How It Works

### Learning Your Patterns

Heimdall uses **FSEvents** to track every file access in your watched folders. When your Mac goes idle (detected via **IOKit HID idle time**), Heimdall runs deep analysis:

1. **Usage Analysis** — Per-file metrics: average daily accesses, peak hours, lifetime access count
2. **AI Scoring** — On-device **Foundation Models** scores importance 0.0→1.0 with natural-language reasoning
3. **Smart Grouping** — 4-stage clustering: directory, file type, temporal, AI semantic similarity
4. **Pattern Storage** — JSON-backed actor in `~/Library/Application Support/Heimdall/`

### Conversational Notifications

Heimdall generates natural-language messages tailored to your personality setting:

- **Minimal**: `"Q3 Budget 2024" — unused 9 days. Archive?`
- **Friendly**: `You haven't accessed your "Q3 Budget 2024" folder in 9 days — mind if I quietly store it in AetherSync so your Desktop stays clean?`
- **Chatty**: `Hey! I noticed your "Q3 Budget 2024" folder has been sitting quietly for 9 days. Since you wrapped up the Q3 review, would you like me to tuck it away?`

Every notification includes contextual actions:
- **Yes, archive it** — Moves to AetherSync Archive
- **No, keep it** — Remembered for future scoring
- **Never ask about this** — Permanently excluded
- **Review all** — Opens the app

### Predictive Pre-Pull

Heimdall monitors AetherSync pull history. When you pull 3+ files from the same folder in a few days:

> "I noticed you pulled 5 files from 'Client Projects' yesterday — would you like me to make the whole folder available offline just in case?"

It also detects day-of-week temporal patterns.

### Smart Grouping

Four clustering strategies:
1. **Directory-based** — All files in a folder are stale
2. **File type** — 5+ unused files of the same extension
3. **Temporal** — Files created in the same month, all inactive
4. **AI Semantic** — Foundation Models identifies project/theme groupings

### Archiving

Uses AetherSync FileProvider APIs:
- **Instant** — Metadata-only move
- **Reversible** — Every archive has "Undo"
- **Cross-device aware** — Checks last-access across all Macs

## Privacy

- **100% on-device** — Apple Intelligence Foundation Models on Neural Engine
- **No telemetry** — Nothing collected or transmitted
- **Heimdall sees all but tells no one** — Local learning only
- **iCloud sync** — Only lightweight preferences; no file content or usage data

## Architecture

```
Heimdall/
├── App/
│   ├── HeimdallApp.swift              # @main entry point
│   └── AppDelegate.swift              # Service orchestrator, menu bar, scheduling
├── Models/
│   ├── UsageRecord.swift              # Access events, daily records, file patterns
│   ├── FileCluster.swift              # Smart grouping model
│   ├── LearningStore.swift            # Persistent learning database (actor)
│   └── UserPreferences.swift          # iCloud-synced preferences
├── Services/
│   ├── IdleTimeMonitor.swift          # IOKit HID idle detection
│   ├── UsageTracker.swift             # FSEvents file monitoring
│   ├── ArchiveService.swift           # Safe reversible archival (actor)
│   └── PredictivePullService.swift    # Pull pattern detection (actor)
├── Intelligence/
│   ├── LearningEngine.swift           # Foundation Models AI scoring (actor)
│   └── SmartGroupingEngine.swift      # 4-stage clustering pipeline (actor)
├── Integration/
│   └── AetherSyncBridge.swift         # FileProvider API bridge
├── Notifications/
│   └── ConversationalNotifier.swift   # Rich natural-language notifications
├── Sync/
│   └── CloudSyncManager.swift         # iCloud KVS observer
├── Views/
│   ├── MenuBarView.swift              # Popover with stats & actions
│   └── SettingsView.swift             # 6-tab settings
├── Intents/
│   └── HeimdallIntents.swift          # 4 Siri shortcuts
├── Assets.xcassets/
├── Heimdall.entitlements
└── Info.plist
```

## Siri Shortcuts

| Phrase | Action |
|---|---|
| "Clean my desktop with Heimdall" | Archives all stale Desktop files |
| "What has Heimdall learned?" | Shows top patterns and candidates |
| "Pause Heimdall" | Toggle on/off |
| "Show archived items in Heimdall" | Lists archived files |

## Research Loop (Grok + Vast.ai)

Heimdall includes a **Karpathy-style autonomous research loop** adapted from AetherSync's proven `autoresearch_loop.py`. It uses xAI Grok to iteratively optimize Heimdall's heuristics toward 97% user satisfaction.

### Architecture (identical patterns to AetherSync)

| Pattern | Implementation | File |
|---|---|---|
| **Grok char limits** | `max_tokens: 2000`, terse system prompts, top-5 leaderboard only | `autoresearch_loop.py:100` |
| **Throttling** | Minimum 20s between API calls via `time.sleep()` | `autoresearch_loop.py:310` |
| **Aggressive JSON parsing** | Strip markdown fences → extract `json` blocks → brace extraction fallback | `autoresearch_loop.py:243-260` |
| **nohup for stability** | `nohup python3 ... > research.log 2>&1 &` | `vastai_setup.sh:92-93` |

### What It Optimizes

- **Scoring weights** — recency, frequency, file type, size, age, AI override
- **Thresholds** — auto-archive cutoff, ask-user cutoff, inactivity days
- **Notification tuning** — personality, cooldown, daily caps
- **Clustering parameters** — min size, confidence threshold
- **Predictive pull** — trigger count, lookback window

### Running the Research Loop

```bash
# On Vast.ai (one-command setup with nohup):
curl -sSL <raw-url> | bash -s -- YOUR_GROK_API_KEY

# Locally (dry run):
export GROK_API_KEY=your_key
python3 heimdall_orchestrator/autoresearch_loop.py --dry-run

# Full 4-hour loop:
python3 heimdall_orchestrator/autoresearch_loop.py
```

### Target Metrics

| Metric | Target | Measurement |
|---|---|---|
| Undo rate | < 3% | Auto-archives user reverses |
| Override rate | < 5% | Suggestions user declines |
| Cluster accuracy | > 90% | Clusters user accepts |
| Pull relevance | > 85% | Pre-pull suggestions accepted |
| **Overall "feels-like-a-real-assistant"** | **> 97%** | Composite HeimdallScore |

### Files

```
heimdall_orchestrator/
├── autoresearch_loop.py       # Main research loop (Python, stdlib only)
├── results/
│   ├── leaderboard.json       # Ranked experiment results
│   └── exp_XXXX_*.json        # Individual experiment data
└── research.log               # Full loop output (when run via nohup)

scripts/
├── build_and_run.sh           # Build & launch the macOS app
└── vastai_setup.sh            # One-command Vast.ai setup with nohup
```

## Multi-Mac Setup

Each Mac runs its own Heimdall. They share via iCloud:
- Preferences, exclusions, archive mode
- User feedback ("keep forever", "never ask")

They do NOT share raw usage data — each Mac learns independently.

## Related work

Heimdall is part of a wider portfolio of agentic-AI tooling and Pacific-first products. Companion repositories worth a look:

- **[AetherSync](https://github.com/RenLes/Aethersync)** — open-source S3-backed cloud storage for Mac and iOS, validated through 405 automated experiments. Heimdall's archive backend.
- **[bbp-kl](https://github.com/RenLes/bbp-kl)** — Bucketed Breadcrumb Protocol with Karpathy Loop. A clone-and-go context-engineering template for Claude Code.
- **[agent-memory-system](https://github.com/RenLes/agent-memory-system)** — File-based activity log protocol so AI coding agents stop forgetting what they did last session.
- **[chameleon-protocol](https://github.com/RenLes/chameleon-protocol)** — Open standard for humanoid robot–object interaction; same Karpathy-loop primitive applied to robotics.

## License

MIT — see [LICENSE](LICENSE).
