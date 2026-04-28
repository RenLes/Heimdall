#!/usr/bin/env bash
# vastai_setup.sh — One-command Vast.ai setup for Heimdall research loop
# Usage: curl -sSL <raw-url> | bash -s -- <GROK_API_KEY> [REPO_URL]
set -euo pipefail

# ---------------------------------------------------------------------------
# Args
# ---------------------------------------------------------------------------
GROK_API_KEY="${1:-YOUR_GROK_API_KEY_HERE}"
REPO_URL="${2:-https://github.com/RenLes/AetherSync.git}"
BRANCH="${3:-main}"

echo "╔══════════════════════════════════════════════════════╗"
echo "║   Heimdall — Vast.ai Research Loop Setup             ║"
echo "║   The All-Seeing File Guardian                       ║"
echo "╚══════════════════════════════════════════════════════╝"

# ---------------------------------------------------------------------------
# System Dependencies
# ---------------------------------------------------------------------------
echo "[1/6] Installing system dependencies..."
apt-get update -qq && apt-get install -y -qq \
    python3 python3-pip python3-venv git curl jq htop \
    > /dev/null 2>&1
echo "  ✅ System packages installed"

# ---------------------------------------------------------------------------
# Clone Repository
# ---------------------------------------------------------------------------
echo "[2/6] Cloning repository..."
WORKDIR="/workspace/Heimdall"
if [ -d "$WORKDIR" ]; then
    echo "  ℹ️  Repo already exists, pulling latest..."
    cd "$WORKDIR" && git pull origin "$BRANCH"
else
    git clone --branch "$BRANCH" "$REPO_URL" "$WORKDIR"
    cd "$WORKDIR"
fi
echo "  ✅ Repository ready at $WORKDIR"

# ---------------------------------------------------------------------------
# Python Environment
# ---------------------------------------------------------------------------
echo "[3/6] Setting up Python environment..."
python3 -m venv .venv
source .venv/bin/activate
pip install --quiet --upgrade pip
# No external dependencies — uses stdlib only (same pattern as AetherSync)
echo "  ✅ Python venv activated"

# ---------------------------------------------------------------------------
# Environment Variables
# ---------------------------------------------------------------------------
echo "[4/6] Configuring environment..."
cat > .env <<EOF
GROK_API_KEY=${GROK_API_KEY}
GROK_API_URL=https://api.x.ai/v1/chat/completions
GROK_MODEL=grok-3
EOF

export GROK_API_KEY="${GROK_API_KEY}"
export GROK_API_URL="https://api.x.ai/v1/chat/completions"
export GROK_MODEL="grok-3"
echo "  ✅ Environment configured"

# ---------------------------------------------------------------------------
# Git Config (for auto-commits)
# ---------------------------------------------------------------------------
echo "[5/6] Configuring git for auto-commits..."
git config user.email "autoresearch@heimdall.dev"
git config user.name "Heimdall AutoResearch"
echo "  ✅ Git configured"

# ---------------------------------------------------------------------------
# Launch Research Loop (nohup for unstable connections)
# ---------------------------------------------------------------------------
echo "[6/6] Launching research loop..."
echo ""
echo "╔══════════════════════════════════════════════════════╗"
echo "║   ⚡ Starting 4-hour autonomous research loop        ║"
echo "║   Monitor: tail -f heimdall_orchestrator/research.log║"
echo "║   Leaderboard: cat heimdall_orchestrator/results/    ║"
echo "║        leaderboard.json | python3 -m json.tool       ║"
echo "╚══════════════════════════════════════════════════════╝"
echo ""

# Source env and run
set -a && source .env && set +a

mkdir -p heimdall_orchestrator/results

# -----------------------------------------------------------------------
# nohup launch — survives SSH disconnections and unstable Vast.ai
# connections. All output captured to research.log for review.
# Same pattern as AetherSync's vastai_setup.sh.
# -----------------------------------------------------------------------
nohup python3 heimdall_orchestrator/autoresearch_loop.py \
    > heimdall_orchestrator/research.log 2>&1 &

LOOP_PID=$!
echo "  ✅ Research loop started (PID: $LOOP_PID)"
echo "  📋 Log: tail -f $WORKDIR/heimdall_orchestrator/research.log"
echo ""
echo "To run interactively instead:"
echo "  cd $WORKDIR && source .venv/bin/activate && source .env"
echo "  python3 heimdall_orchestrator/autoresearch_loop.py"
echo ""
echo "To do a dry run (1 experiment):"
echo "  python3 heimdall_orchestrator/autoresearch_loop.py --dry-run"
