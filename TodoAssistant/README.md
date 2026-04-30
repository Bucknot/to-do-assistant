# Todo Assistant — macOS Menu Bar App

A lightweight macOS menu-bar application that provides a Spotlight-like floating panel for managing todos via a local AI-powered backend.

## Architecture

**Two-process system:**
1. **Swift app** — SwiftUI menu-bar app with a floating panel UI
2. **Go backend** — ReAct agent server bundled inside the `.app`, communicating over `localhost:8080`

## Requirements

- macOS 14.0 (Sonoma) or later
- Apple Silicon (arm64)
- Xcode 15+ with Swift 5.9+
- Go 1.22+ (for building the backend)
- [Ollama](https://ollama.ai) running locally with the `llama3.2` model
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (for project generation)

## Quick Start

### 1. Build the Go backend

```bash
cd /path/to/todo-assistant
GOOS=darwin GOARCH=arm64 go build -o todo-assistant .
```

### 2. Generate the Xcode project

```bash
cd TodoAssistant
xcodegen generate
```

### 3. Open in Xcode

```bash
open TodoAssistant.xcodeproj
```

### 4. Build & Run

Press **⌘R** in Xcode. The build phase script will automatically:
- Compile the Go binary (if source changed)
- Copy it into the app bundle's `Resources/` folder

### 5. Grant Accessibility Permission

On first launch, the app will ask for Accessibility permission to register the global hotkey.
Go to **System Settings → Privacy & Security → Accessibility** and enable **Todo Assistant**.

## Usage

| Action | Shortcut |
|---|---|
| Toggle panel | **⌥ Space** |
| Send prompt | **Enter** |
| Insert newline | **⌘ Enter** |
| Dismiss panel | **Escape** |
| Clear response | **⌘ K** |
| Previous prompt | **↑** (when input empty) |
| Quit | **⌘ Q** (from menu bar) |

## Project Structure

```
TodoAssistant/
├── project.yml                          ← XcodeGen spec
├── Scripts/
│   └── copy_backend.sh                  ← Build phase: compile & bundle Go binary
├── TodoAssistant/
│   ├── TodoAssistantApp.swift           ← @main, MenuBarExtra, AppDelegate
│   ├── BackendManager.swift             ← Go process lifecycle (spawn/monitor/kill)
│   ├── APIClient.swift                  ← HTTP client for /execute and /health
│   ├── HotkeyManager.swift             ← Global ⌥Space via CGEvent tap
│   ├── FloatingPanel.swift             ← NSPanel subclass (floating, non-activating)
│   ├── PanelContentView.swift          ← SwiftUI: input field + response area
│   ├── MarkdownWebView.swift           ← WKWebView with inline Markdown renderer
│   ├── Info.plist                      ← LSUIElement=true (no Dock icon)
│   ├── TodoAssistant.entitlements      ← App Sandbox OFF
│   └── Assets.xcassets/
└── README.md
```

## Data Storage

Todos are stored in `~/Library/Application Support/TodoAssistant/todos.json`.

## Dependencies

**Zero third-party Swift dependencies.** Only Apple frameworks:
- SwiftUI, AppKit, WebKit, Foundation, CoreGraphics

The Go backend is the only external component, bundled as a pre-built binary.

## Troubleshooting

- **"Backend binary not found"** — Ensure the Go binary was built and the build phase script ran successfully.
- **"Backend failed to start"** — Check if port 8080 is already in use: `lsof -i :8080`.
- **Hotkey not working** — Verify Accessibility permission is granted in System Settings.
- **Ollama errors in response** — Make sure Ollama is running (`ollama serve`) with the `llama3.2` model pulled (`ollama pull llama3.2`).
