<p align="center">
  <img src="Veo/Assets.xcassets/AppIcon.appiconset/AppIcon-256.png" width="112" height="112" alt="Veo app icon">
</p>

<h1 align="center">Veo</h1>

<p align="center">
  A native macOS workspace for Codex, built around your local projects and your local CLI.
</p>

Veo turns the locally installed Codex CLI into a focused Mac app. Open any project, move between chats without losing their working directories, follow live reasoning and tool activity, review and edit files, browse locally or on the web, answer approval requests, and keep a real terminal beside the conversation.

There is no Veo cloud service between the app and Codex. Veo launches `codex app-server` directly and communicates with it over newline-delimited JSON-RPC on standard input and output.

```text
┌──────────────────────────── Veo.app ────────────────────────────┐
│ Projects · chats · composer · review · terminal · preferences  │
└───────────────────────────────┬─────────────────────────────────┘
                                │ local stdio
                                ▼
                    codex app-server (local CLI)
                                │
                 Codex account · models · tools · history
```

Veo has no hosted backend, subscription, relay, phone companion, or bundled credentials. It is an independent open-source project and is not an official OpenAI product.

In onboarding or Settings → Providers, you can also connect an independently installed coding agent through the Agent Client Protocol (ACP). Install Node.js and the agent or its ACP adapter, sign in with that agent, then choose Connect. The provider picker to the left of the model picker changes which agent receives your message and conversation context. Each agent uses its own account and reports its available models. Veo launches the local executable inside the selected workspace sandbox.

## What Veo gives you

### One workspace across every project

- Keep chats from all local repositories visible in one sidebar.
- Start a projectless chat immediately in an isolated, app-managed workspace, then optionally mark it temporary before its first turn.
- Group chats by project, rename project labels, pin important threads, and search across the catalog.
- Open a new project at any time; selecting a chat restores its recorded `cwd` automatically.
- Optionally show existing Codex CLI history alongside Veo-owned chats.
- See active work at a glance through progress states, shimmering thread titles, and reconnect-aware Stop controls.
- Follow delegated work through live subagent summaries, transcripts, and review status without leaving the parent chat.

### A native conversation timeline

- Stream responses, reasoning, plans, commands, file changes, viewed images, tool calls, and structured activity without flattening their order.
- Answer user-input requests in the composer, and handle approvals, permission prompts, and MCP forms inline.
- Edit, approve, copy, export, and implement durable plan documents in the current task or a new one.
- Inspect grouped activity, review current changes, compact long conversations, fork chats, and manage goals or plans.
- Track the current plan, changed files, GPT-5.6 Auto stages, and active subagents in a compact turn-status surface above the composer.
- Use the thread minimap to navigate long tasks by topic.
- Show context-window usage as a percentage or token count when you want it.

### Review, browse, and edit beside the conversation

- Open Review, Browser, and Files in a resizable right utility panel with Safari-style tabs.
- Inspect unified or split diffs, filter whitespace, stage files or safe hunks, discard with recovery, commit staged work, and start AI reviews inline.
- Browse with a native start page, Safari-like desktop layout, shared website data, downloads, Keychain password AutoFill, and ChatGPT sign-in that stays in Veo’s browser.
- Search and preview the workspace tree, edit existing text files with native undo/find support, and preserve encoding, newlines, permissions, and external-change safety.

### A composer that knows the workspace

- Dictate into the draft with the mic next to Send. Choose Apple Speech, local Whisper, or OpenAI with your API key in **Settings → Voice**.
- Choose Agentic, Plan, or Debug interaction, plus the model, reasoning effort, service tier, and access mode reported by the connected Codex runtime.
- Select GPT-5.6 Auto or 6 Auto to route implementation and review across available family variants with explicit fallbacks when a lane is unavailable.
- Optionally let Auto choose a model, reasoning level, and speed from the first prompt using Jev or your Utility model, then keep that route for the chat. Jev routing sends the first prompt to TypeSafe AI.
- Set a supported model’s context window to a preset or custom token limit; Auto uses the model’s suggested limit.
- Attach files and structured context, mention project files, and queue or steer follow-up messages.
- Type `/` for native commands such as `/model`, `/permissions`, `/review`, `/browser`, `/compact`, `/fork`, `/diff`, `/terminal`, and `/usage`.
- Keep drafts tied to their chats and copy the last response as Markdown.

### Project workflows

- Configure per-project model and reasoning defaults in **Settings → Projects**, while other projects inherit the global selection.
- Save named shell actions and run them from the toolbar or a custom shortcut. Each action opens a separate terminal. Setup actions can be offered when creating a worktree.
- Use **Worktrees** in the toolbar to create an isolated branch and checkout, choose its base branch and location, or start a chat in an existing checkout.
- Add comments on selected patch lines to your draft from **Review**. Comments include the file, staged/unstaged side, line numbers, and captured text.
- Open linked pull requests from **Review** to inspect GitHub status, checks, and comments. Creating a draft PR explicitly pushes committed changes through the local Git and GitHub CLIs; sign in using `gh auth login` first.
- Save prompts and media from **Composer options**, then restore them into an existing draft. Restored media is copied into the workspace's `Attachments` folder; file mentions keep their original paths.
- Quote an assistant response from its context menu, trim the passage, and add a comment. Sent quotes retain a source-navigation button and their captured text.
- Customize commands and project action shortcuts in **Settings → Keyboard Shortcuts**.

For chats using supported paginated Codex history, **Edit from here** restores an earlier prompt and removes later conversation. When a workspace checkpoint exists, it can also restore tracked and nonignored files and the staged split. Checkpoints are optional per project, require an existing Git commit, and do not support submodules. Older or server-queued turns may not have checkpoints. **Review → Workspace checkpoints** exposes file-only restoration and recovery copies. Restoration refuses changed branches/commits or files changed since its recovery capture; it cannot undo external actions.

### A real docked terminal

The terminal is a SwiftTerm-backed interactive PTY, not a command text box. It supports shell editing, multiple tabs, live terminal resizing, and full-screen terminal applications in the current project. Expand it into a terminal workspace with up to six adjustable panes, grid presets, drag-to-rearrange, and a dedicated session sidebar.

Claude and Codex commands are gated separately from ordinary shell commands. When Agent CLIs are disabled, Veo asks before allowing one to run. Terminal settings can also opt new tabs into the CLIs' full-access bypass flags; those settings are explicit and disabled by default.

### Mac-native appearance and controls

- Follow the system appearance or choose Light or Dark.
- Pick a Veo accent color.
- Choose Solid, Mica, or Liquid Glass treatments independently for the left sidebar, right utility panel, composer, notifications, and main canvas.
- Use the normal macOS toolbar, menus, keyboard shortcuts, Finder integration, and menu bar extra.
- Respect Reduce Motion for animated status treatments.

### Runtime and account visibility

Veo exposes the capabilities the connected Codex CLI actually reports. Runtime settings surface managed access requirements, experimental features, hooks, thread subscriptions, integrations, and protocol activity without inventing support for unavailable features. Account settings provide local sign-in state, usage, limits, and login controls through Codex.

When a turn reaches a reported usage limit, Veo can retain the interrupted turn and continue it after the reset window. Continuation is opt-in, stored locally, and can either wait for the next launch or use an approved background login item to wake Veo quietly.

## Requirements

- macOS 14 or later
- A locally installed and authenticated [Codex CLI](https://github.com/openai/codex)
- Xcode 26 or later to build with native Liquid Glass controls or package a release. Xcode 16 can build the app with the older system appearance.

## Install a release

Download the DMG from the [latest stable release](https://github.com/itsasheruwu/Veo/releases/latest), open it, and drag **Veo** to the **Applications** shortcut. A macOS `.pkg` installer is also attached.

Veo is currently distributed with a hardened-runtime ad-hoc signature, not a Developer ID signature or Apple notarization. On first launch, right-click **Veo** in Applications and choose **Open**. If macOS still blocks it, use **System Settings → Privacy & Security → Open Anyway**. Only download installers from this repository.

Confirm that Codex is ready:

```sh
codex --version
codex login status
```

Veo discovers Codex from, in order:

1. An explicit `CODEX_EXECUTABLE` environment variable
2. The GUI process `PATH`
3. Standard Homebrew and common local binary locations

If discovery fails, set `CODEX_EXECUTABLE` to the absolute path of the `codex` binary before opening Veo.

## Windows beta

The [Windows x64 beta](https://github.com/itsasheruwu/Veo/releases/tag/v2.6.0-windows-beta.1) is a portable ZIP for Windows 11 24H2 or later. Extract it and run `Veo.Windows.exe` inside the `Veo` folder. Install and authenticate Codex locally. The [Windows beta branch](https://github.com/itsasheruwu/Veo/tree/codex/windows-beta/windows) contains the source and build instructions.

## Build and run

Clone the repository and use the included helper:

```sh
git clone https://github.com/itsasheruwu/Veo.git
cd Veo
./script/build_and_run.sh --verify
```

`--verify` builds Veo, opens the app, and confirms that its process remains running. Other development modes are available:

```sh
./script/build_and_run.sh              # build and open
./script/build_and_run.sh --debug      # build under LLDB
./script/build_and_run.sh --logs       # stream process logs
./script/build_and_run.sh --telemetry  # stream Veo subsystem telemetry
```

To build manually:

```sh
xcodebuild \
  -project Veo.xcodeproj \
  -scheme Veo \
  -configuration Debug \
  -derivedDataPath /tmp/veo-derived \
  build \
  CODE_SIGNING_ALLOWED=NO

open /tmp/veo-derived/Build/Products/Debug/Veo.app
```

The repository contains one shared scheme and one product target: the native macOS app `Veo`.

## First run

1. Open Veo and wait for the local runtime indicator to become ready.
2. Choose **New Chat** for a projectless workspace, or choose **Open Project** and select a folder.
3. Choose an access level. New chats default to **Workspace**.
4. Select a model and any supported reasoning or collaboration options.
5. Send a message. Veo uses the chat's managed scratch directory or selected project as its working directory.

Projectless chats keep their scratch files until permanent deletion. Opening a project remains the explicit route to project-backed work and never filters other repositories out of the sidebar.

## Access levels

| Mode | Filesystem access |
| --- | --- |
| **Read only** | Inspect files and local state without workspace writes |
| **Workspace** | Write inside the selected project and approved temporary locations |
| **Full access** | Operate outside the selected project without filesystem sandboxing |

Full access is always an explicit choice and may also be restricted by managed Codex requirements. Keep important work under version control or backed up, and review approval requests before accepting them.

## Useful shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘N` | New chat |
| `⌘O` | Open project |
| `⇧⌘R` | Refresh chats |
| `⌘.` | Stop the active turn |
| `⌘,` | Open settings |
| `⇧⌘S` | Save prompt for later |
| `⇧⌥⌘W` | Project worktrees |
| `⌃\`` | Show or hide the docked terminal |
| `⌥⌘I` | Show or hide the inspector |
| `Return` | Send a message |
| `Shift-Return` | Insert a newline |

The configurable shortcuts above can be changed or cleared in Settings. Typing and terminal control keys remain reserved.

## Local data and network behavior

GPT-6 Astra async questions appear above the composer while the agent continues working. Choose a suggestion or type an answer, then select **Send answers** to steer the active turn or continue an idle chat. **Dismiss** closes the question without sending anything. Pending questions and answer drafts survive restarts; answers enter the normal retryable message queue. This uses the local runtime's async assistant-message protocol and does not require Plan mode.

Veo stores interface preferences—including the selected project, chat, access mode, appearance, terminal options, and model choices—in macOS preferences. Veo-owned chats and timeline items live under Application Support in `com.ash.Veo/Threads`.

Saved prompt media lives under `com.ash.Veo/PromptLibrary` in Application Support. Workspace checkpoints use local `refs/veo/checkpoints/` Git refs, with their metadata in macOS preferences. They remain local and are not part of ordinary branch pushes.

Async questions, answer drafts, and their dismissal state are stored in macOS preferences and removed when their chat is deleted.

Codex credentials and Codex-owned history remain under the control of the locally installed CLI. Veo does not display or retain your authentication secrets.

Veo does not operate an analytics service or a product backend. The Codex subprocess may contact OpenAI or another configured provider, and tools may access external services. Configured external models make direct provider requests. If you opt into Auto routing with Jev, Veo sends up to the first 24,000 characters of a new chat’s first prompt to TypeSafe AI to choose its model, reasoning, and speed; the Utility router instead uses your selected utility model. API keys and tokens for optional providers are stored in macOS Keychain. Browser pages, updates, GitHub integration, and interface resources may also make network requests. See the Privacy Notice for details.

Read the [Privacy Notice](Legal/PRIVACY_POLICY.md) and [Terms of Use](Legal/TERMS_OF_USE.md) for details.

## Architecture

```text
Veo.xcodeproj/             Xcode project and shared Veo scheme
BuildSupport/              Bundle metadata and background wake helper
Veo/
  App/                     SwiftUI app entry point and scenes
  Models/                  Protocol, preference, and navigation models
  Services/                App-server transport, PTY, Git, and utility services
  Stores/                  Thread, runtime, timeline, and interaction coordination
  Views/                   Workspace, composer, terminal, review, and settings UI
script/build_and_run.sh     Build, launch, logging, and verification helper
Legal/                     Privacy notice and terms
```

The app owns one local Codex runtime per process. JSON-RPC responses are correlated by request ID, app-server stdout remains protocol-only, and diagnostics stay on stderr. Veo keeps thread and project identity separate so switching chats can switch local context without hiding the rest of the workspace.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) before proposing a change. Keep Veo Mac-native, local-first, and centered on the direct local Codex transport. Do not add hosted relays, mobile companions, subscription gates, or compatibility layers for an earlier architecture.

## License

Veo is available under the [Apache License 2.0](LICENSE).
