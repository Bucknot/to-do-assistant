#!/bin/bash
set -euo pipefail

# ─── Release build instructions ──────────────────────────────────────────────
# Ad-hoc / dev build (default):
#   ./build.sh
#
# Developer ID distribution build with notarization:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   NOTARYTOOL_APPLE_ID="you@example.com" \
#   NOTARYTOOL_PASSWORD="@keychain:AC_PASSWORD" \
#   NOTARYTOOL_TEAM_ID="TEAMID" \
#   ./build.sh
#
# The NOTARYTOOL_* variables are read only when SIGN_IDENTITY is not "-".
#
# Build and install into /Applications (quits the running app, replaces it, relaunches):
#   ./build.sh --install
# ─────────────────────────────────────────────────────────────────────────────

INSTALL=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done
INSTALL_DIR="/Applications"

# Default to ad-hoc signing; override by setting SIGN_IDENTITY in the environment
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

# ─── Configuration ───────────────────────────────────────────────────────────
APP_NAME="Todo Assistant"
BUNDLE_ID="com.todoassistant.app"
EXECUTABLE_NAME="TodoAssistant"

PROJECT_ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_VERSION="$(cat "$PROJECT_ROOT/VERSION" | tr -d '[:space:]')"
BUILD_NUMBER="$(git -C "$PROJECT_ROOT" rev-list --count HEAD 2>/dev/null || echo 0)"
GIT_COMMIT="$(git -C "$PROJECT_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [ -n "$(git -C "$PROJECT_ROOT" status --porcelain -- TodoAssistant 2>/dev/null)" ]; then
    GIT_COMMIT="${GIT_COMMIT}-dirty"
fi
SWIFT_SRC_DIR="$PROJECT_ROOT/TodoAssistant/TodoAssistant"
BUILD_DIR="$PROJECT_ROOT/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

SDK_PATH="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macosx26.0"
SWIFT_PLUGIN_SERVER="$(xcrun --find swift-plugin-server)"
SWIFT_PLUGIN_PATH="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
SWIFT_EXTERNAL_PLUGIN_PATH="${SWIFT_PLUGIN_PATH}#${SWIFT_PLUGIN_SERVER}"

# ─── Colors ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

step() { echo -e "${CYAN}▸${NC} $1"; }
ok()   { echo -e "${GREEN}✓${NC} $1"; }
fail() { echo -e "${RED}✗ $1${NC}"; exit 1; }

echo ""
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${CYAN}  Building $APP_NAME${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""

# ─── Step 1: Build Application ───────────────────────────────────────────────
if command -v xcodebuild >/dev/null 2>&1 && [ -f "$PROJECT_ROOT/TodoAssistant/TodoAssistant.xcodeproj/project.pbxproj" ]; then
    step "Building via xcodebuild (including AppIntents metadata, Sparkle & Assets)…"
    rm -rf "$APP_BUNDLE"
    xcodebuild -project "$PROJECT_ROOT/TodoAssistant/TodoAssistant.xcodeproj" \
        -scheme TodoAssistant \
        -configuration Release \
        CONFIGURATION_BUILD_DIR="$BUILD_DIR" \
        build
    ok "xcodebuild succeeded"

    # Info.plist hardcodes the version, so every build used to report "2.0 (2)" and an old
    # copy was indistinguishable from a new one. Stamp the real version and source commit.
    step "Stamping version $APP_VERSION (build $BUILD_NUMBER, commit $GIT_COMMIT)…"
    PLIST="$CONTENTS/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$PLIST"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
    /usr/libexec/PlistBuddy -c "Delete :TAGitCommit" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :TAGitCommit string $GIT_COMMIT" "$PLIST"
    if [ "$SIGN_IDENTITY" = "-" ]; then
        # Editing Info.plist invalidates the signature; re-sign ad hoc, keeping entitlements.
        codesign --force --sign - --preserve-metadata=entitlements,requirements,flags,runtime "$APP_BUNDLE"
    fi
    ok "Version stamped"
else
    step "Creating app bundle structure…"
    rm -rf "$APP_BUNDLE"
    mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
    ok "Bundle structure created at $APP_BUNDLE"

    step "Compiling Swift sources (release)…"

    SWIFT_FILES=(
        "$SWIFT_SRC_DIR/FileLogger.swift"
        "$SWIFT_SRC_DIR/Services/AssistantNotifications.swift"
        "$SWIFT_SRC_DIR/Services/CrashReporter.swift"
        "$SWIFT_SRC_DIR/Services/SparkleHost.swift"
        "$SWIFT_SRC_DIR/HotkeyManager.swift"
        "$SWIFT_SRC_DIR/FloatingPanel.swift"
        "$SWIFT_SRC_DIR/Models/TodoModels.swift"
        "$SWIFT_SRC_DIR/Models/HotkeyConfig.swift"
        "$SWIFT_SRC_DIR/Models/TodoStore.swift"
        "$SWIFT_SRC_DIR/Models/TodoStoreHistory.swift"
        "$SWIFT_SRC_DIR/Models/LinkRule.swift"
        "$SWIFT_SRC_DIR/Tools/AddTaskTool.swift"
        "$SWIFT_SRC_DIR/Tools/AddSubtaskTool.swift"
        "$SWIFT_SRC_DIR/Tools/AddSubSubtaskTool.swift"
        "$SWIFT_SRC_DIR/Tools/CompleteSubtaskTool.swift"
        "$SWIFT_SRC_DIR/Tools/CompleteTaskTool.swift"
        "$SWIFT_SRC_DIR/Tools/UpdateTool.swift"
        "$SWIFT_SRC_DIR/Tools/SetStatusTool.swift"
        "$SWIFT_SRC_DIR/Services/KeychainStore.swift"
        "$SWIFT_SRC_DIR/Providers/PromptContext.swift"
        "$SWIFT_SRC_DIR/Providers/SystemPrompt.swift"
        "$SWIFT_SRC_DIR/Providers/ToolSchemas.swift"
        "$SWIFT_SRC_DIR/Providers/ModelProvider.swift"
        "$SWIFT_SRC_DIR/Providers/ModelListFetcher.swift"
        "$SWIFT_SRC_DIR/Providers/ToolExecutor.swift"
        "$SWIFT_SRC_DIR/Providers/APIKeyValidator.swift"
        "$SWIFT_SRC_DIR/Providers/FoundationModelProvider.swift"
        "$SWIFT_SRC_DIR/Providers/ChatGPTProvider.swift"
        "$SWIFT_SRC_DIR/Providers/ClaudeProvider.swift"
        "$SWIFT_SRC_DIR/Providers/GeminiProvider.swift"
        "$SWIFT_SRC_DIR/Providers/OllamaProvider.swift"
        "$SWIFT_SRC_DIR/Providers/OllamaManager.swift"
        "$SWIFT_SRC_DIR/Views/ResponseView.swift"
        "$SWIFT_SRC_DIR/Views/TaskBoardView.swift"
        "$SWIFT_SRC_DIR/Views/SettingsView.swift"
        "$SWIFT_SRC_DIR/Views/HotkeyRecorderViews.swift"
        "$SWIFT_SRC_DIR/Models/LinkRuleEngine.swift"
        "$SWIFT_SRC_DIR/Views/LinkRuleEditorView.swift"
        "$SWIFT_SRC_DIR/Services/APIServer.swift"
        "$SWIFT_SRC_DIR/PanelController.swift"
        "$SWIFT_SRC_DIR/SettingsWindowController.swift"
        "$SWIFT_SRC_DIR/AppIntents/Enums/TaskAppEnums.swift"
        "$SWIFT_SRC_DIR/AppIntents/Entities/TaskEntities.swift"
        "$SWIFT_SRC_DIR/AppIntents/Queries/TaskQueries.swift"
        "$SWIFT_SRC_DIR/AppIntents/Spotlight/SpotlightIndexer.swift"
        "$SWIFT_SRC_DIR/AppIntents/Views/TaskSnippetViews.swift"
        "$SWIFT_SRC_DIR/AppIntents/Intents/QueryIntents.swift"
        "$SWIFT_SRC_DIR/AppIntents/Intents/CreateIntents.swift"
        "$SWIFT_SRC_DIR/AppIntents/Intents/EditIntents.swift"
        "$SWIFT_SRC_DIR/AppIntents/Intents/DeleteIntents.swift"
        "$SWIFT_SRC_DIR/AppIntents/Intents/HistoryIntents.swift"
        "$SWIFT_SRC_DIR/AppIntents/Shortcuts/TodoShortcutsProvider.swift"
        "$SWIFT_SRC_DIR/PanelContentView.swift"
        "$SWIFT_SRC_DIR/TodoAssistantApp.swift"
    )

    echo "  Sources:"
    for f in "${SWIFT_FILES[@]}"; do
        echo "    $(basename "$f")"
    done

    # ─── T2 guard: warn about any Swift files not in SWIFT_FILES ────────────────
    while IFS= read -r -d '' f; do
        if [[ ! " ${SWIFT_FILES[*]} " =~ " $f " ]]; then
            echo -e "${YELLOW}WARNING: $f is not in SWIFT_FILES — it will NOT be compiled${NC}"
        fi
    done < <(find "$SWIFT_SRC_DIR" -name "*.swift" -print0)
    # Verify all declared sources actually exist
    for f in "${SWIFT_FILES[@]}"; do
        [[ -f "$f" ]] || fail "Declared source not found: $f"
    done

    swiftc \
        -O \
        -whole-module-optimization \
        -target "$TARGET" \
        -sdk "$SDK_PATH" \
        -external-plugin-path "$SWIFT_EXTERNAL_PLUGIN_PATH" \
        -framework Carbon \
        -framework Network \
        -framework FoundationModels \
        -framework MetricKit \
        -framework AppIntents \
        -framework CoreSpotlight \
        -o "$MACOS_DIR/$EXECUTABLE_NAME" \
        "${SWIFT_FILES[@]}" \
        2>&1

    ok "Swift compilation succeeded"

    # Verify executable
    file "$MACOS_DIR/$EXECUTABLE_NAME" | grep -q "Mach-O" || fail "Swift executable is not valid"
    EXEC_SIZE=$(du -h "$MACOS_DIR/$EXECUTABLE_NAME" | cut -f1 | xargs)
    ok "Executable: $EXEC_SIZE"

    # ─── Step 3: Write Info.plist ────────────────────────────────────────────────
    step "Writing Info.plist…"
    cat > "$CONTENTS/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>TodoAssistant</string>
    <key>CFBundleIdentifier</key>
    <string>com.todoassistant.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Todo Assistant</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSUserNotificationsUsageDescription</key>
    <string>Show assistant replies when the chat panel is closed.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
    <!-- Sparkle auto-update feed. MUST be updated before distribution. -->
    <key>SUFeedURL</key>
    <string>https://YOUR_HOSTNAME/appcast.xml</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUScheduledCheckInterval</key>
    <integer>86400</integer>
</dict>
</plist>
EOF
    ok "Info.plist written"
fi

# ─── Step 4: Sign the app ────────────────────────────────────────────────────
if [ "$SIGN_IDENTITY" != "-" ]; then
    step "Code-signing with identity: $SIGN_IDENTITY…"
    codesign --force --deep --sign "$SIGN_IDENTITY" --options runtime --entitlements "$PROJECT_ROOT/TodoAssistant/TodoAssistant/TodoAssistant.entitlements" "$APP_BUNDLE" 2>&1
    ok "App signed"
fi

# ─── Step 5: Notarize (Developer ID builds only) ─────────────────────────────
if [ "$SIGN_IDENTITY" != "-" ]; then
    step "Notarizing…"
    NOTARIZE_ZIP="$BUILD_DIR/TodoAssistant-notarize.zip"
    ditto -c -k --keepParent "$APP_BUNDLE" "$NOTARIZE_ZIP"
    xcrun notarytool submit "$NOTARIZE_ZIP" \
        --apple-id "${NOTARYTOOL_APPLE_ID}" \
        --password "${NOTARYTOOL_PASSWORD}" \
        --team-id  "${NOTARYTOOL_TEAM_ID}" \
        --wait
    rm -f "$NOTARIZE_ZIP"
    step "Stapling notarization ticket…"
    xcrun stapler staple "$APP_BUNDLE"
    ok "Notarization complete"
fi

# ─── Step 6: Verify ──────────────────────────────────────────────────────────
step "Verifying bundle…"
codesign --verify --deep --strict "$APP_BUNDLE" 2>&1
ok "Bundle verification passed"

# ─── Step 7: Register with LaunchServices & Siri ─────────────────────────────
step "Registering with LaunchServices & Siri…"
/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -f -R -trusted "$APP_BUNDLE" 2>/dev/null || true
ok "LaunchServices registered"

# ─── Step 8: Install into /Applications (optional) ───────────────────────────
if [ "$INSTALL" = "1" ]; then
    INSTALLED="$INSTALL_DIR/$APP_NAME.app"
    step "Installing to $INSTALLED…"
    if pgrep -x "$APP_NAME" >/dev/null; then
        osascript -e "quit app \"$APP_NAME\"" >/dev/null 2>&1 || true
        for _ in $(seq 1 20); do pgrep -x "$APP_NAME" >/dev/null || break; sleep 0.5; done
        pgrep -x "$APP_NAME" >/dev/null && fail "$APP_NAME is still running; quit it and retry"
    fi
    if [ -d "$INSTALLED" ]; then
        # Move the old copy to the Trash rather than deleting it outright.
        osascript -e "tell application \"Finder\" to delete POSIX file \"$INSTALLED\"" >/dev/null 2>&1 \
            || rm -rf "$INSTALLED"
    fi
    ditto "$APP_BUNDLE" "$INSTALLED"
    codesign --verify --deep --strict "$INSTALLED" 2>&1
    /System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -f -R -trusted "$INSTALLED" 2>/dev/null || true
    # The built copy in ./build is also registered; drop it so Spotlight/Dock/Siri
    # resolve "Todo Assistant" to the installed one.
    /System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -u "$APP_BUNDLE" 2>/dev/null || true
    open "$INSTALLED"
    ok "Installed and launched $APP_VERSION (build $BUILD_NUMBER, commit $GIT_COMMIT)"
fi

TOTAL_SIZE=$(du -sh "$APP_BUNDLE" | cut -f1 | xargs)

echo ""
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  Build complete!${NC}"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""
echo "  App:      $APP_BUNDLE"
echo "  Version:  $APP_VERSION (build $BUILD_NUMBER, commit $GIT_COMMIT)"
echo "  Size:     $TOTAL_SIZE"
echo ""
echo "  To run:   open \"$APP_BUNDLE\""
echo "  Logs:     ~/Library/Application Support/TodoAssistant/logs/"
echo "  Crashes:  ~/Library/Application Support/TodoAssistant/crash-reports/"
echo "  Data:     ~/Library/Application Support/TodoAssistant/todos.json"
echo ""
echo -e "  ${YELLOW}Note: Global show/hide shortcut is configurable in Settings (default ⌘⇧Z).${NC}"
echo -e "  ${YELLOW}Note: Requires macOS 26.0+ with Apple Intelligence for on-device model.${NC}"
echo -e "  ${YELLOW}      ChatGPT and Ollama backends work on any supported macOS version.${NC}"
echo ""
