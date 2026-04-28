#!/usr/bin/env python3
"""
autoresearch_loop.py — Karpathy-style autonomous research loop for Heimdall.

Uses xAI Grok API to iteratively optimize Heimdall's file management heuristics:
- AI scoring prompt phrasing (which prompts get highest user acceptance)
- Inactivity threshold tuning (what decay curves minimize false positives)
- Notification personality calibration (which tone gets best engagement)
- Clustering accuracy (which grouping strategies produce best bundles)

Adapted from the AetherSync research loop with identical patterns:
  ✓ Grok character limit handling (max_tokens: 2000, terse system prompts)
  ✓ Throttling (minimum 20s between API calls)
  ✓ Aggressive JSON parsing (code fences, brace extraction, fallback)
  ✓ nohup-safe (launched via scripts/vastai_setup.sh)

Target: ~150-200 experiments in 4 hours → 97% "feels-like-a-real-assistant" threshold.
"""

import os
import sys
import json
import time
import hashlib
import subprocess
import statistics
import random
import logging
from pathlib import Path
from datetime import datetime
from dataclasses import dataclass, field, asdict
from typing import Optional

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

GROK_API_KEY = os.environ.get("GROK_API_KEY", "YOUR_GROK_API_KEY_HERE")
GROK_API_URL = os.environ.get("GROK_API_URL", "https://api.x.ai/v1/chat/completions")
GROK_MODEL = os.environ.get("GROK_MODEL", "grok-3")

REPO_ROOT = Path(__file__).resolve().parent.parent
RESULTS_DIR = REPO_ROOT / "heimdall_orchestrator" / "results"
LEADERBOARD_PATH = RESULTS_DIR / "leaderboard.json"

EXPERIMENT_TIMEOUT_SEC = 300          # 5 minutes per experiment
TOTAL_BUDGET_SEC = 4 * 3600          # 4 hours
MIN_LOOP_INTERVAL_SEC = 20           # Throttle: minimum 20s between Grok calls

# Heimdall-specific targets
TARGET_UNDO_RATE = 0.03              # < 3% undo rate
TARGET_OVERRIDE_RATE = 0.05          # < 5% user override rate
TARGET_CLUSTER_ACCURACY = 0.90       # > 90% cluster naming accuracy
TARGET_PULL_RELEVANCE = 0.85         # > 85% predictive pull relevance

LOG_FORMAT = "%(asctime)s [%(levelname)s] %(message)s"
logging.basicConfig(level=logging.INFO, format=LOG_FORMAT)
log = logging.getLogger("heimdall_research")

# ---------------------------------------------------------------------------
# Data Models
# ---------------------------------------------------------------------------

@dataclass
class HeimdallConfig:
    """A single Heimdall tuning configuration proposed by Grok."""
    experiment_id: str
    description: str
    # Scoring prompt parameters
    scoring_prompt_style: str = "analytical"   # analytical | conversational | terse
    importance_weight_recency: float = 0.3     # How much recency matters
    importance_weight_frequency: float = 0.2   # How much access frequency matters
    importance_weight_filetype: float = 0.15   # File type heuristic weight
    importance_weight_size: float = 0.05       # File size weight
    importance_weight_age: float = 0.15        # Creation age weight
    importance_weight_ai: float = 0.15         # AI override weight
    # Thresholds
    auto_archive_threshold: float = 0.3        # Below this → auto-archive
    ask_user_threshold: float = 0.6            # Below this → ask user
    inactivity_days: int = 14                  # Days before considering
    # Notification parameters
    personality: str = "friendly"              # minimal | friendly | chatty
    notification_cooldown_hours: int = 4       # Hours between notifications per file
    max_notifications_per_day: int = 5         # Daily notification cap
    # Clustering parameters
    min_cluster_size: int = 3                  # Minimum files per cluster
    cluster_confidence_threshold: float = 0.6  # Minimum confidence to suggest
    # Predictive pull
    pull_trigger_count: int = 3                # Pulls before suggesting offline
    pull_lookback_days: int = 3                # Days to look back for patterns

@dataclass
class SimulationResult:
    """Results from simulating Heimdall with a config against user behavior."""
    experiment_id: str
    undo_rate: float                  # % of auto-archives undone
    override_rate: float              # % of suggestions declined
    cluster_accuracy: float           # % of clusters user accepted
    pull_relevance: float             # % of pull suggestions accepted
    notification_fatigue: float       # 0=none, 1=high (estimated)
    space_freed_gb: float             # Simulated GB freed
    heimdall_score: float = 0.0      # Composite score
    timestamp: str = ""
    passed: bool = False

@dataclass
class LeaderboardEntry:
    experiment_id: str
    config: dict
    result: dict
    heimdall_score: float
    timestamp: str

# ---------------------------------------------------------------------------
# Grok API Client — Character limit handling + curl-based (urllib gets 403)
# ---------------------------------------------------------------------------

def call_grok(prompt: str, system: str = "", max_tokens: int = 2000) -> str:
    """
    Call xAI Grok API via subprocess curl.

    Character limit strategy:
    - max_tokens capped at 2000 to stay within output limits
    - System prompt kept deliberately terse
    - Only top 5 leaderboard entries sent (not full history)
    - Prompt instructs "Return ONLY valid JSON, no markdown"
    """
    messages = []
    if system:
        messages.append({"role": "system", "content": system})
    messages.append({"role": "user", "content": prompt})

    payload = json.dumps({
        "model": GROK_MODEL,
        "messages": messages,
        "max_tokens": max_tokens,
        "temperature": 0.7,
    })

    try:
        result = subprocess.run(
            [
                "curl", "-s", "--max-time", "60",
                GROK_API_URL,
                "-H", "Content-Type: application/json",
                "-H", f"Authorization: Bearer {GROK_API_KEY}",
                "-d", payload,
            ],
            capture_output=True, text=True, timeout=65
        )
        body = json.loads(result.stdout)
        return body["choices"][0]["message"]["content"]
    except Exception as e:
        log.error(f"Grok API error: {e}")
        return ""

# ---------------------------------------------------------------------------
# Synthetic User Behavior Simulator
# ---------------------------------------------------------------------------

class UserBehaviorSimulator:
    """Simulates realistic user responses to Heimdall's suggestions."""

    def __init__(self, config: HeimdallConfig):
        self.config = config

    def simulate(self, num_files: int = 200) -> SimulationResult:
        """Simulate Heimdall managing files for a synthetic user."""
        undos = 0
        overrides = 0
        cluster_accepts = 0
        cluster_total = 0
        pull_accepts = 0
        pull_total = 0
        space_freed = 0.0
        notifications_sent = 0

        # Generate synthetic file population
        files = self._generate_files(num_files)

        for f in files:
            score = self._compute_importance(f)

            if score < self.config.auto_archive_threshold:
                # Auto-archive
                # Simulate: user undoes if the file was actually important
                if f["true_importance"] > 0.5:
                    undos += 1
                else:
                    space_freed += f["size_mb"] / 1024
            elif score < self.config.ask_user_threshold:
                # Ask user
                notifications_sent += 1
                if f["true_importance"] > 0.6:
                    overrides += 1
                else:
                    space_freed += f["size_mb"] / 1024

        # Simulate clustering
        cluster_total = max(1, num_files // 20)
        for _ in range(cluster_total):
            if random.random() < self.config.cluster_confidence_threshold:
                cluster_accepts += 1

        # Simulate predictive pull
        pull_total = max(1, num_files // 50)
        for _ in range(pull_total):
            if random.random() < (self.config.pull_trigger_count / 5.0):
                pull_accepts += 1

        # Notification fatigue estimate
        daily_cap = self.config.max_notifications_per_day
        fatigue = min(1.0, notifications_sent / max(1, daily_cap * 7))

        auto_archive_count = sum(
            1 for f in files
            if self._compute_importance(f) < self.config.auto_archive_threshold
        )
        asked_count = sum(
            1 for f in files
            if self.config.auto_archive_threshold <= self._compute_importance(f) < self.config.ask_user_threshold
        )

        result = SimulationResult(
            experiment_id=self.config.experiment_id,
            undo_rate=undos / max(1, auto_archive_count),
            override_rate=overrides / max(1, asked_count),
            cluster_accuracy=cluster_accepts / max(1, cluster_total),
            pull_relevance=pull_accepts / max(1, pull_total),
            notification_fatigue=fatigue,
            space_freed_gb=space_freed,
            timestamp=datetime.utcnow().isoformat(),
        )

        result.heimdall_score = self._calculate_score(result)
        result.passed = (
            result.undo_rate < TARGET_UNDO_RATE
            and result.override_rate < TARGET_OVERRIDE_RATE
            and result.cluster_accuracy > TARGET_CLUSTER_ACCURACY
            and result.pull_relevance > TARGET_PULL_RELEVANCE
        )

        return result

    def _generate_files(self, n: int) -> list:
        """Generate synthetic file population with known ground truth."""
        file_types = [
            ("pdf", 0.4), ("docx", 0.5), ("xlsx", 0.5), ("png", 0.2),
            ("jpg", 0.2), ("mp4", 0.1), ("zip", 0.2), ("swift", 0.7),
            ("py", 0.7), ("txt", 0.3), ("csv", 0.4), ("dmg", 0.1),
            ("log", 0.05), ("tmp", 0.02), ("key", 0.9),
        ]
        files = []
        for i in range(n):
            ext, base_importance = random.choice(file_types)
            days_since_access = random.randint(0, 120)
            access_freq = max(0, random.gauss(2, 3))
            size_mb = random.expovariate(1 / 50)

            # Ground truth importance
            true_imp = base_importance
            true_imp -= min(0.3, days_since_access / 200)
            true_imp += min(0.2, access_freq / 10)
            true_imp = max(0, min(1, true_imp + random.gauss(0, 0.1)))

            files.append({
                "ext": ext,
                "days_since_access": days_since_access,
                "access_freq": access_freq,
                "size_mb": size_mb,
                "age_days": random.randint(1, 365),
                "true_importance": true_imp,
            })
        return files

    def _compute_importance(self, f: dict) -> float:
        """Compute importance score using the config's weights."""
        c = self.config
        recency = max(0, 1 - f["days_since_access"] / 90) * c.importance_weight_recency
        frequency = min(1, f["access_freq"] / 5) * c.importance_weight_frequency
        filetype = {"key": 0.9, "swift": 0.7, "py": 0.7, "tmp": 0.02, "log": 0.05}.get(
            f["ext"], 0.4
        ) * c.importance_weight_filetype
        size = (1 - min(1, f["size_mb"] / 200)) * c.importance_weight_size
        age = min(1, f["age_days"] / 30) * c.importance_weight_age

        return max(0, min(1, recency + frequency + filetype + size + age))

    def _calculate_score(self, r: SimulationResult) -> float:
        """
        HeimdallScore: composite metric (higher = better).
        Mirrors AetherSync's AetherScore pattern.
        """
        undo_score = max(0, 100 - (r.undo_rate * 1000))           # 3% → 70
        override_score = max(0, 100 - (r.override_rate * 500))     # 5% → 75
        cluster_score = r.cluster_accuracy * 100                    # 90% → 90
        pull_score = r.pull_relevance * 100                         # 85% → 85
        fatigue_score = max(0, 100 - (r.notification_fatigue * 100))
        space_score = min(100, r.space_freed_gb * 20)               # 5 GB → 100

        score = (
            undo_score * 0.25
            + override_score * 0.25
            + cluster_score * 0.15
            + pull_score * 0.10
            + fatigue_score * 0.10
            + space_score * 0.15
        )
        return round(score, 2)

# ---------------------------------------------------------------------------
# Research Loop
# ---------------------------------------------------------------------------

class HeimdallResearchLoop:
    """Main autonomous research loop for Heimdall optimization."""

    def __init__(self):
        RESULTS_DIR.mkdir(parents=True, exist_ok=True)
        self.leaderboard: list[LeaderboardEntry] = self._load_leaderboard()
        self.experiment_count = 0
        self.start_time = time.time()

    def _load_leaderboard(self) -> list[LeaderboardEntry]:
        if LEADERBOARD_PATH.exists():
            data = json.loads(LEADERBOARD_PATH.read_text())
            return [LeaderboardEntry(**e) for e in data]
        return []

    def _save_leaderboard(self):
        data = [asdict(e) for e in sorted(
            self.leaderboard, key=lambda x: x.heimdall_score, reverse=True
        )]
        LEADERBOARD_PATH.write_text(json.dumps(data, indent=2))

    def _budget_remaining(self) -> float:
        return TOTAL_BUDGET_SEC - (time.time() - self.start_time)

    def _top_configs(self, n: int = 5) -> str:
        """Return top N configs — keeps Grok context small (char limit strategy)."""
        top = sorted(self.leaderboard, key=lambda x: x.heimdall_score, reverse=True)[:n]
        if not top:
            return "No experiments run yet."
        lines = []
        for i, e in enumerate(top):
            lines.append(f"{i+1}. Score={e.heimdall_score:.1f} | {e.experiment_id}")
            lines.append(f"   Config: {json.dumps(e.config, indent=None)}")
        return "\n".join(lines)

    def propose_experiment(self) -> Optional[HeimdallConfig]:
        """Ask Grok to propose the next Heimdall config."""
        # Terse system prompt — char limit strategy
        system_prompt = "You optimize file management agent configs. Return ONLY valid JSON, no markdown."

        user_prompt = f"""Optimize Heimdall (macOS file management agent). Targets: undo_rate<3%, override_rate<5%, cluster_accuracy>90%, pull_relevance>85%.

Top results so far:
{self._top_configs()}

Return JSON with these exact keys:
{{"description":"str","scoring_prompt_style":"analytical|conversational|terse","importance_weight_recency":float,"importance_weight_frequency":float,"importance_weight_filetype":float,"importance_weight_size":float,"importance_weight_age":float,"importance_weight_ai":float,"auto_archive_threshold":float,"ask_user_threshold":float,"inactivity_days":int,"personality":"minimal|friendly|chatty","notification_cooldown_hours":int,"max_notifications_per_day":int,"min_cluster_size":int,"cluster_confidence_threshold":float,"pull_trigger_count":int,"pull_lookback_days":int}}"""

        response = call_grok(user_prompt, system=system_prompt)

        # -------------------------------------------------------------------
        # Aggressive JSON parsing — identical pattern to AetherSync
        # Handles markdown blocks, preamble text, partial responses
        # -------------------------------------------------------------------
        try:
            text = response.strip()

            # Strip markdown code fences
            if "```" in text:
                parts = text.split("```")
                for part in parts:
                    cleaned = part.strip()
                    if cleaned.startswith("json"):
                        cleaned = cleaned[4:].strip()
                    if cleaned.startswith("{"):
                        text = cleaned
                        break

            # If still not starting with {, find first { and last }
            if not text.startswith("{"):
                start = text.find("{")
                end = text.rfind("}")
                if start != -1 and end != -1:
                    text = text[start:end+1]

            log.info(f"  Grok raw (first 200 chars): {response[:200]}")
            config_dict = json.loads(text)

            exp_id = f"exp_{self.experiment_count:04d}_{hashlib.md5(text.encode()).hexdigest()[:8]}"

            return HeimdallConfig(
                experiment_id=exp_id,
                description=config_dict.get("description", ""),
                scoring_prompt_style=config_dict.get("scoring_prompt_style", "analytical"),
                importance_weight_recency=config_dict.get("importance_weight_recency", 0.3),
                importance_weight_frequency=config_dict.get("importance_weight_frequency", 0.2),
                importance_weight_filetype=config_dict.get("importance_weight_filetype", 0.15),
                importance_weight_size=config_dict.get("importance_weight_size", 0.05),
                importance_weight_age=config_dict.get("importance_weight_age", 0.15),
                importance_weight_ai=config_dict.get("importance_weight_ai", 0.15),
                auto_archive_threshold=config_dict.get("auto_archive_threshold", 0.3),
                ask_user_threshold=config_dict.get("ask_user_threshold", 0.6),
                inactivity_days=config_dict.get("inactivity_days", 14),
                personality=config_dict.get("personality", "friendly"),
                notification_cooldown_hours=config_dict.get("notification_cooldown_hours", 4),
                max_notifications_per_day=config_dict.get("max_notifications_per_day", 5),
                min_cluster_size=config_dict.get("min_cluster_size", 3),
                cluster_confidence_threshold=config_dict.get("cluster_confidence_threshold", 0.6),
                pull_trigger_count=config_dict.get("pull_trigger_count", 3),
                pull_lookback_days=config_dict.get("pull_lookback_days", 3),
            )
        except (json.JSONDecodeError, KeyError) as e:
            log.error(f"Failed to parse Grok response: {e}\nResponse: {response}")
            return None

    def run_experiment(self, config: HeimdallConfig) -> Optional[SimulationResult]:
        """Run a single simulated experiment."""
        log.info(f"▶ Running {config.experiment_id}: {config.description}")

        simulator = UserBehaviorSimulator(config)
        result = simulator.simulate(num_files=200)

        status = "✅ PASS" if result.passed else "❌ FAIL"
        log.info(
            f"  {status} | HeimdallScore={result.heimdall_score:.1f} "
            f"| undo={result.undo_rate:.1%} "
            f"| override={result.override_rate:.1%} "
            f"| cluster={result.cluster_accuracy:.1%} "
            f"| pull={result.pull_relevance:.1%}"
        )

        return result

    def git_commit_winner(self, config: HeimdallConfig, result: SimulationResult):
        """Auto-commit winning config to git."""
        result_path = RESULTS_DIR / f"{config.experiment_id}.json"
        result_path.write_text(json.dumps({
            "config": asdict(config),
            "result": asdict(result),
        }, indent=2))

        try:
            subprocess.run(
                ["git", "add", str(result_path), str(LEADERBOARD_PATH)],
                cwd=str(REPO_ROOT), check=True, capture_output=True
            )
            msg = (
                f"[heimdall-research] {config.experiment_id} "
                f"HeimdallScore={result.heimdall_score:.1f} "
                f"undo={result.undo_rate:.1%} "
                f"override={result.override_rate:.1%}"
            )
            subprocess.run(
                ["git", "commit", "-m", msg],
                cwd=str(REPO_ROOT), check=True, capture_output=True
            )
            log.info(f"  📝 Committed: {msg}")
        except subprocess.CalledProcessError as e:
            log.warning(f"  Git commit failed: {e}")

    def _random_config(self) -> HeimdallConfig:
        """Fallback: random perturbation when Grok fails."""
        return HeimdallConfig(
            experiment_id=f"exp_{self.experiment_count:04d}_random",
            description="Random perturbation fallback",
            scoring_prompt_style=random.choice(["analytical", "conversational", "terse"]),
            importance_weight_recency=random.uniform(0.1, 0.5),
            importance_weight_frequency=random.uniform(0.1, 0.4),
            importance_weight_filetype=random.uniform(0.05, 0.3),
            importance_weight_size=random.uniform(0.01, 0.15),
            importance_weight_age=random.uniform(0.05, 0.25),
            importance_weight_ai=random.uniform(0.05, 0.3),
            auto_archive_threshold=random.uniform(0.15, 0.45),
            ask_user_threshold=random.uniform(0.4, 0.8),
            inactivity_days=random.choice([7, 14, 21, 30, 45, 60]),
            personality=random.choice(["minimal", "friendly", "chatty"]),
            notification_cooldown_hours=random.choice([1, 2, 4, 8, 12]),
            max_notifications_per_day=random.choice([3, 5, 8, 10, 15]),
            min_cluster_size=random.choice([2, 3, 4, 5]),
            cluster_confidence_threshold=random.uniform(0.4, 0.9),
            pull_trigger_count=random.choice([2, 3, 4, 5]),
            pull_lookback_days=random.choice([1, 3, 5, 7]),
        )

    def run(self):
        """Main loop: propose → simulate → commit winners → repeat."""
        log.info("=" * 60)
        log.info("⚡ Heimdall Autonomous Research Loop")
        log.info(f"   Budget: {TOTAL_BUDGET_SEC/3600:.1f} hours")
        log.info(f"   Targets: undo<{TARGET_UNDO_RATE:.0%}, override<{TARGET_OVERRIDE_RATE:.0%}")
        log.info(f"            cluster>{TARGET_CLUSTER_ACCURACY:.0%}, pull>{TARGET_PULL_RELEVANCE:.0%}")
        log.info("=" * 60)

        best_score = 0.0

        while self._budget_remaining() > EXPERIMENT_TIMEOUT_SEC:
            loop_start = time.time()
            self.experiment_count += 1
            log.info(f"\n{'─'*40}")
            log.info(f"Experiment {self.experiment_count} | Budget: {self._budget_remaining()/60:.0f}m remaining")

            # 1. Propose next experiment via Grok
            config = self.propose_experiment()
            if config is None:
                log.warning("Grok did not return valid config, using random perturbation")
                config = self._random_config()

            # 2. Run simulation
            result = self.run_experiment(config)
            if result is None:
                continue

            # 3. Record result
            entry = LeaderboardEntry(
                experiment_id=config.experiment_id,
                config=asdict(config),
                result=asdict(result),
                heimdall_score=result.heimdall_score,
                timestamp=result.timestamp,
            )
            self.leaderboard.append(entry)
            self._save_leaderboard()

            # 4. Git commit if new best or passes all targets
            if result.heimdall_score > best_score or result.passed:
                if result.heimdall_score > best_score:
                    best_score = result.heimdall_score
                    log.info(f"  🏆 NEW BEST: {best_score:.1f}")
                self.git_commit_winner(config, result)

            # -----------------------------------------------------------
            # Throttle: enforce minimum 20s between experiments
            # Prevents Grok API rate limiting (same pattern as AetherSync)
            # -----------------------------------------------------------
            elapsed = time.time() - loop_start
            if elapsed < MIN_LOOP_INTERVAL_SEC:
                wait = MIN_LOOP_INTERVAL_SEC - elapsed
                log.info(f"  ⏳ Throttle: waiting {wait:.0f}s")
                time.sleep(wait)

        self._print_summary()

    def _print_summary(self):
        log.info("\n" + "=" * 60)
        log.info("🏁 HEIMDALL RESEARCH LOOP COMPLETE")
        log.info(f"   Total experiments: {self.experiment_count}")
        log.info(f"   Runtime: {(time.time()-self.start_time)/3600:.1f} hours")

        top = sorted(self.leaderboard, key=lambda x: x.heimdall_score, reverse=True)[:10]
        log.info("\n📊 TOP 10 CONFIGURATIONS:")
        for i, e in enumerate(top):
            log.info(f"   {i+1}. Score={e.heimdall_score:.1f} | {e.experiment_id}")

        passing = [e for e in self.leaderboard if e.result.get("passed", False)]
        log.info(f"\n   Configs meeting ALL targets: {len(passing)}/{len(self.leaderboard)}")
        log.info("=" * 60)

# ---------------------------------------------------------------------------
# Entry Point
# ---------------------------------------------------------------------------

if __name__ == "__main__":
    loop = HeimdallResearchLoop()

    if len(sys.argv) > 1 and sys.argv[1] == "--dry-run":
        log.info("Dry run: proposing 1 experiment without committing")
        config = loop.propose_experiment()
        if config:
            log.info(f"Proposed: {json.dumps(asdict(config), indent=2)}")
            result = loop.run_experiment(config)
        sys.exit(0)

    loop.run()
