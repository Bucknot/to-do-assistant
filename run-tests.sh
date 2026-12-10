#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# run-tests.sh  –  Build and run the Todo Assistant LLM test suite
#
# Usage:
#   ./run-tests.sh [options]
#
# Options:
#   --provider    ollama|apple|openai-compatible|all  (default: ollama)
#   --model       <model-name>          (default: llama3.2)
#   --models      <m1,m2,...>           comma-separated list; runs each model and
#                                       produces a comparison report; implies
#                                       --provider openai-compatible when provider
#                                       is not set explicitly
#   --api-token   <token>               API token for OpenAI-compatible endpoint
#   --api-host    <url>                 base URL for OpenAI-compatible endpoint
#                                       (default: https://api.openai.com/v1)
#   --runs        <n>                   runs per test (default: 3)
#   --ollama-url  <url>                 (default: http://127.0.0.1:11434)
#   --build-only                        build but don't run
#
# Environment variables (override CLI options):
#   TEST_PROVIDER   TEST_MODEL   TEST_MODELS   TEST_RUNS
#   TEST_OLLAMA_URL TEST_REPORT_DIR
#   TEST_API_TOKEN  TEST_API_HOST
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_SRC="$SCRIPT_DIR/TodoAssistant/TodoAssistant"
TEST_SRC="$SCRIPT_DIR/TodoAssistant/TodoAssistantTests"
BUILD_DIR="$SCRIPT_DIR/build/tests"

APP_NAME="Todo Assistant Tests"
BUNDLE_ID="com.todoassistant.tests"
EXECUTABLE="TodoAssistantTests"

SDK_PATH="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macosx26.0"
SWIFT_PLUGIN_SERVER="$(xcrun --find swift-plugin-server)"
SWIFT_PLUGIN_PATH="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
SWIFT_EXTERNAL_PLUGIN_PATH="${SWIFT_PLUGIN_PATH}#${SWIFT_PLUGIN_SERVER}"

# ── Colors ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
step() { echo -e "${CYAN}▸${NC} $1"; }
ok()   { echo -e "${GREEN}✓${NC} $1"; }
fail() { echo -e "${RED}✗ $1${NC}"; exit 1; }

# ── Defaults ──────────────────────────────────────────────────────────────────
PROVIDER="${TEST_PROVIDER:-ollama}"
MODEL="${TEST_MODEL:-llama3.2}"
MODELS="${TEST_MODELS:-}"
RUNS="${TEST_RUNS:-3}"
OLLAMA_URL="${TEST_OLLAMA_URL:-http://127.0.0.1:11434}"
API_TOKEN="${TEST_API_TOKEN:-}"
API_HOST="${TEST_API_HOST:-https://api.openai.com/v1}"
BUILD_ONLY=0
PROVIDER_EXPLICIT=0

while [[ $# -gt 0 ]]; do
    case $1 in
        --provider)   PROVIDER="$2"; PROVIDER_EXPLICIT=1; shift 2 ;;
        --model)      MODEL="$2";    shift 2 ;;
        --models)     MODELS="$2";   shift 2 ;;
        --runs)       RUNS="$2";     shift 2 ;;
        --ollama-url) OLLAMA_URL="$2"; shift 2 ;;
        --api-token)  API_TOKEN="$2"; shift 2 ;;
        --api-host)   API_HOST="$2";  shift 2 ;;
        --build-only) BUILD_ONLY=1;  shift ;;
        *)            shift ;;
    esac
done

# Auto-select openai-compatible when --models is given without an explicit provider
if [[ -n "$MODELS" && $PROVIDER_EXPLICIT -eq 0 ]]; then
    PROVIDER="openai-compatible"
fi

echo ""
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${CYAN}  Building Todo Assistant Tests${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""

# ── Create .app bundle ────────────────────────────────────────────────────────
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

step "Creating app bundle structure…"
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
ok "Bundle at $APP_BUNDLE"

# ── Source files ──────────────────────────────────────────────────────────────
step "Compiling Swift sources…"

# Shared app sources (no UI / app-entry files)
SHARED_SOURCES=(
    "$APP_SRC/FileLogger.swift"
    "$APP_SRC/Services/KeychainStore.swift"
    "$APP_SRC/Models/TodoModels.swift"
    "$APP_SRC/Models/TodoStoreHistory.swift"
    "$APP_SRC/Models/TodoStore.swift"
    "$APP_SRC/Models/HotkeyConfig.swift"
    "$APP_SRC/Models/LinkRule.swift"
    "$APP_SRC/Tools/AddTaskTool.swift"
    "$APP_SRC/Tools/AddSubtaskTool.swift"
    "$APP_SRC/Tools/AddSubSubtaskTool.swift"
    "$APP_SRC/Tools/CompleteSubtaskTool.swift"
    "$APP_SRC/Tools/CompleteTaskTool.swift"
    "$APP_SRC/Tools/UpdateTool.swift"
    "$APP_SRC/Tools/SetStatusTool.swift"
    "$APP_SRC/Providers/ModelProvider.swift"
    "$APP_SRC/Providers/SystemPrompt.swift"
    "$APP_SRC/Providers/PromptContext.swift"
    "$APP_SRC/Providers/ToolSchemas.swift"
    "$APP_SRC/Providers/ToolExecutor.swift"
    "$APP_SRC/Providers/APIKeyValidator.swift"
    "$APP_SRC/Providers/ModelListFetcher.swift"
    "$APP_SRC/Providers/FoundationModelProvider.swift"
    "$APP_SRC/Providers/OllamaProvider.swift"
    "$APP_SRC/Providers/OllamaManager.swift"
    "$APP_SRC/Providers/ChatGPTProvider.swift"
    "$APP_SRC/Providers/ClaudeProvider.swift"
    "$APP_SRC/Providers/GeminiProvider.swift"
    "$APP_SRC/AppIntents/Enums/TaskAppEnums.swift"
    "$APP_SRC/AppIntents/Entities/TaskEntities.swift"
    "$APP_SRC/AppIntents/Queries/TaskQueries.swift"
    "$APP_SRC/AppIntents/Spotlight/SpotlightIndexer.swift"
    "$APP_SRC/AppIntents/Views/TaskSnippetViews.swift"
    "$APP_SRC/AppIntents/Intents/QueryIntents.swift"
    "$APP_SRC/AppIntents/Intents/CreateIntents.swift"
    "$APP_SRC/AppIntents/Intents/EditIntents.swift"
    "$APP_SRC/AppIntents/Intents/DeleteIntents.swift"
    "$APP_SRC/AppIntents/Intents/HistoryIntents.swift"
)

# Test-runner-specific sources
TEST_SOURCES=(
    "$TEST_SRC/TestFramework.swift"
    "$TEST_SRC/TestRunner.swift"
    "$TEST_SRC/ReportGenerator.swift"
    "$TEST_SRC/Tests/AllTests.swift"
    "$TEST_SRC/TestRunnerApp.swift"
)

ALL_SOURCES=("${SHARED_SOURCES[@]}" "${TEST_SOURCES[@]}")

echo "  Sources:"
for f in "${ALL_SOURCES[@]}"; do
    echo "    $(basename "$f")"
done
echo ""

swiftc \
    -O \
    -target "$TARGET" \
    -sdk "$SDK_PATH" \
    -external-plugin-path "$SWIFT_EXTERNAL_PLUGIN_PATH" \
    -framework Foundation \
    -framework AppKit \
    -framework SwiftUI \
    -framework FoundationModels \
    -framework Combine \
    -o "$MACOS_DIR/$EXECUTABLE" \
    "${ALL_SOURCES[@]}" \
    2>&1

ok "Swift compilation succeeded"

# ── Info.plist ────────────────────────────────────────────────────────────────
step "Writing Info.plist…"
cp "$TEST_SRC/Info.plist" "$CONTENTS/Info.plist"
# Patch the placeholder values
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $EXECUTABLE"          "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID"           "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName       $APP_NAME"            "$CONTENTS/Info.plist"
ok "Info.plist written"

# ── Code sign (ad-hoc) ────────────────────────────────────────────────────────
step "Code-signing (ad-hoc)…"
codesign --force --deep --sign - "$APP_BUNDLE" 2>&1
ok "Signed"

echo ""
ok "Built: $APP_BUNDLE"
echo ""

[[ $BUILD_ONLY -eq 1 ]] && exit 0

# ── Run ───────────────────────────────────────────────────────────────────────
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${CYAN}  Running tests (provider=$PROVIDER, runs=$RUNS)${NC}"
if [[ -n "$MODELS" ]]; then
    echo -e "${CYAN}  Models: $MODELS${NC}"
else
    echo -e "${CYAN}  Model: $MODEL${NC}"
fi
if [[ -n "$API_HOST" && "$PROVIDER" == "openai-compatible" ]]; then
    echo -e "${CYAN}  API host: $API_HOST${NC}"
fi
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

TEST_PROVIDER="$PROVIDER" \
TEST_MODEL="$MODEL" \
TEST_MODELS="$MODELS" \
TEST_RUNS="$RUNS" \
TEST_OLLAMA_URL="$OLLAMA_URL" \
TEST_API_TOKEN="$API_TOKEN" \
TEST_API_HOST="$API_HOST" \
"$MACOS_DIR/$EXECUTABLE" \
    --provider   "$PROVIDER" \
    --model      "$MODEL" \
    --models     "$MODELS" \
    --runs       "$RUNS" \
    --ollama-url "$OLLAMA_URL" \
    --api-token  "$API_TOKEN" \
    --api-host   "$API_HOST"
