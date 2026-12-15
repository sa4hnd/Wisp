<p align="center">
  <img src="website/assets/icon.png" width="112" alt="Wisp app icon">
</p>

<h1 align="center">Wisp</h1>

<p align="center">
  An open-source iPhone and Apple Watch client for your ChatGPT and Claude subscriptions.<br>
  <a href="https://wisp-apple.vercel.app">Website</a> ·
  <a href="SECURITY.md">Security</a> ·
  <a href="CONTRIBUTING.md">Contributing</a>
</p>

<p align="center">
  <img src="website/assets/chat.png" width="190" alt="Chat screen">
  <img src="website/assets/picker.png" width="190" alt="Model and effort picker">
  <img src="website/assets/settings.png" width="190" alt="Settings screen">
  <img src="website/assets/usage.png" width="190" alt="Usage screen">
</p>

*Screenshots from a real iPhone with sample data. Unrelated status-bar items have been removed.*

Wisp is a local, open source client. There is no Wisp server and no Wisp account. You connect your own ChatGPT/Codex and Claude subscriptions, and the app talks to those providers directly from your iPhone. Conversations, memories and files stay on the device unless you send them to a provider in a chat or share them yourself.

> Wisp is an independent project. It is not affiliated with, endorsed by or supported by OpenAI, Anthropic, Apple or AssemblyAI. It relies on provider endpoints and model availability that can change or stop working at any time.

## Features

- **Chat** with streaming replies, Markdown, math (KaTeX and SwiftMath), web search with sources, photo, PDF and text attachments, and a local calculator.
- **Export Chat** from the chat title menu or by long-pressing a sidebar chat. Save a PDF, Word document, Markdown, plain text or JSON transcript through the iOS share sheet. Exports include source references where available. Images, files and interactive views appear as labels. JSON contains transcript data only.
- **Spaces** that group chats with their own files and instructions.
- **Files on request**: ask for a PDF, Word document (.docx), Markdown, CSV or text file. The model returns the contents and Wisp renders the file locally.
- **Interactive answers** with charts, controls and animated diagrams through the bundled OpenUI renderer.
- **Temporary chats** that skip history, titles, Live Activities and memory writes.
- **Past chat search** that finds relevant excerpts from your saved chats when you ask.
- **Usage** view with remaining allowances, reset times and local API-equivalent cost estimates.
- **Apple Watch** companion for dictated chats and usage at a glance.
- **Optional voice** dictation and read-aloud using your own AssemblyAI key, with a system voice fallback.

## Requirements

- Xcode 26 or later on macOS
- iOS 26 or later on iPhone (iPad is supported)
- watchOS 10 or later for the optional Watch app
- An Apple developer account for signing (a free account works for personal device builds, with Apple's limits)
- At least one subscription you are entitled to use with Wisp (see [Provider terms](#provider-terms))
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) to regenerate the project, Node 24+ to rebuild OpenUI

## Build and run

The repository includes both `project.yml` and a generated `Prism.xcodeproj`. The Xcode project and folder are still named `Prism`; the app is Wisp.

```sh
git clone https://github.com/sa4hnd/Wisp.git
cd Wisp
open Prism.xcodeproj
```

To regenerate the project after editing `project.yml`:

```sh
brew install xcodegen
xcodegen generate
```

### Signing and bundle identifiers

The project ships with placeholder identifiers under `org.example.wisp` and no development team. Before building for a device:

1. Choose a unique prefix you control, such as `com.yourname.wisp`.
2. In `project.yml` (or each target's **Signing & Capabilities** tab in Xcode), set your team and replace `org.example.wisp` in every bundle identifier. Keep the suffixes so the targets stay related:
   - iOS app: `<prefix>`
   - Widgets / Live Activities: `<prefix>.widgets`
   - Watch app: `<prefix>.watchkitapp`
   - UI tests: `<prefix>.uitests`
3. Set the Watch app's `WKCompanionAppBundleIdentifier` to the iOS app identifier.
4. If you use `project.yml`, run `xcodegen generate` again.

Then select the **Prism** scheme and your iPhone and run. The Prism scheme embeds the Watch app. No secrets file is required.

## Connect your accounts

Open **Settings → Subscription & usage**, or tap the ring in the sidebar.

| Plan | How it is used |
| --- | --- |
| Codex (ChatGPT Pro) | Codex requests, priority configurable |
| Codex (ChatGPT Plus) | Codex requests, priority configurable |
| Claude | Only when you choose a Claude model. Never used as a fallback |

Use credentials only when your provider authorizes this client. Wisp does not sign you in, generate tokens or obtain credentials for you. You can import a subscription JSON export or, for Claude, paste a token you are authorized to use. Wisp checks a Claude token with Anthropic before saving it. Keep exports and tokens out of source control, issues and chat messages.

Credentials are stored in the iOS Keychain with device-only access. Importing replaces that plan's credentials. A Codex session refreshes automatically when a refresh token is present. Otherwise, import a fresh export, or replace the Claude token, when a session expires. Disconnecting a plan keeps your conversations.

For an authorized JSON export, the app recognizes these top-level fields. Never paste an export into a GitHub issue or a website.

| Provider | Fields |
| --- | --- |
| Codex | `account_id`, `access_token`, `plan_type` and optional `refresh_token`. The value `plus` selects the Plus slot. |
| Claude | `type` set to `claude`, `account_uuid` and `access_token`. |

## Settings

### Codex priority

In **Settings → Subscription & usage → Codex priority**, choose the plan to try first. A plan with an active exhausted usage window can be skipped until it resets. The order applies to both the iPhone and Watch. If the first plan fails before any output streams, Wisp resends the same request, including the conversation and attachments, through the other plan. Once output has started, Wisp does not switch plans. Disconnect a plan to disable fallback.

### Claude

Claude is separate from Codex routing. Pick a Claude model with the brain button in the composer. Claude requests stay on Claude and never fall back to a Codex plan, and Codex requests never fall back to Claude.

### New chat defaults

Open **Settings → New Chat Defaults** to set the model, reasoning effort, Codex priority and mode for new chats. Choose Standard, Temporary or Temporary with past context. The mode applies to new iPhone chats. Watch chats are always saved. Codex priority applies across chats. You can still change the model and effort per chat from the brain button, and the Watch can override model and effort without changing the iPhone.

Reasoning effort ranges from Low to Ultra. Ultra sends the provider's highest setting and asks the model to double-check its work in the same reply. It does not make extra requests.

### Other settings

- **Show Thinking** and **Summarize Long Chats**. Full history is sent by default; summarizing older turns is opt-in and keeps the original transcript on the device.
- **Tools**: Web Search, Past Chat Search, OpenUI and Calculator can each be turned off.
- **Memory, About You and Custom Instructions** are stored locally and sent with requests when enabled.
- **Voice**: add an AssemblyAI API key to enable cloud dictation and read-aloud. The key is stored in the Keychain.
- **Haptics** and **Live Activities**.

## Apple Watch

Install Wisp on the paired iPhone. If automatic installation is off, open the Watch app on iPhone and install Wisp from **Available Apps**. For development builds, select the paired Watch with the **WispWatch** scheme once so Xcode registers it for signing.

- **Chat**: dictate, type or use Scribble, review the draft, then send. Continue one of the 20 most recent saved chats from the history button.
- **Usage**: swipe left for plan badges, remaining allowances, reset times and estimated costs.

The Watch needs the paired iPhone in reach. The iPhone runs the request and saves the chat. Only visible text, status and chat metadata travel over WatchConnectivity. The Watch receives no credentials and cannot open temporary chats. Only the usage summary is stored on the Watch.

Watch animations are frame strips rendered from the iPhone Metal shaders. After editing the shaders, regenerate and check them on a Mac:

```sh
swift Scripts/render-watch-effects.swift
swiftc Companion/*.swift Scripts/check-watch.swift -o /tmp/wisp-watch-check && /tmp/wisp-watch-check
```

## Data flow and privacy

```
iPhone (Wisp) ──HTTPS──▶ OpenAI (Codex)      your Codex plan
              ──HTTPS──▶ Anthropic (Claude)  your Claude plan
              ──HTTPS──▶ AssemblyAI          only if you add a voice key
              ◀──WatchConnectivity──▶ Apple Watch
```

- **No Wisp backend, analytics or telemetry.** The app makes no requests to the project or its website.
- **Stored on the device:** conversations, spaces and their files, memories, settings, usage readings and cost estimates. Credentials are in the Keychain.
- **Sent to a provider when you chat:** the conversation, attachments, enabled instructions and memories, and any past chat excerpts Wisp retrieves for that reply. Codex requests set `store: false`, but each provider's own retention and privacy policies still apply.
- **Usage checks** call each provider's usage endpoints with your credentials. Automatic checks are cached for 90 seconds and respect provider cooldowns.
- **Temporary chats** stay in memory and are cleared when you switch chats, start a new one or quit. They are excluded from history, past chat search, titles, Live Activities and the Watch, and they cannot write memories. Past context is off by default and, when turned on, is read-only.
- **Generated files** are created on the device. They leave it only if you save or share them.

## Limitations

- Wisp depends on provider endpoints that are not public APIs for third-party apps. They can change, rate limit or block access without notice, and some features may break.
- Model names, reasoning settings, web search options and usage windows depend on what each provider offers your plan.
- Cost figures are estimates of the equivalent API price, based on reported token counts and public price lists. They are not your bill. Subscription charges are separate.
- Scanned PDFs without a text layer cannot be searched.
- iOS may suspend long replies in the background. Wisp keeps the partial reply; choose Retry or ask it to continue.
- The Watch app cannot chat without the paired iPhone.
- Not available on the App Store. You build and sign it yourself.

## Troubleshooting

| Problem | What to try |
| --- | --- |
| Signing or provisioning error | Set your team and replace every `org.example.wisp` identifier. Bundle IDs must be unique to your account. |
| Watch app does not install | Check `WKCompanionAppBundleIdentifier`, run the **WispWatch** scheme once on the paired Watch, and confirm watchOS 10 or later. |
| "Session expired" or 401 | Import a fresh export or replace the Claude token. Codex refreshes automatically only when a refresh token exists. |
| Requests fail on one Codex plan | Check the plan in Usage. With both plans connected, Wisp retries on the other plan when no output has streamed yet. |
| Usage shows a cooldown | The provider limited usage checks. Wisp waits for the stated retry time. |
| A model is missing | The provider catalog changes by plan and over time. Pick another model or try later. |
| Voice does nothing | Check microphone and speech permissions, and your AssemblyAI key in Settings. Read-aloud falls back to the system voice. |
| Interactive answers are blank | Make sure OpenUI is on in Settings → Tools. If you edited `OpenUI/`, rebuild it (below). |
| Build fails after changing `project.yml` | Run `xcodegen generate` again, then clean the build folder. |

### Rebuilding OpenUI

The compiled OpenUI renderer is checked in under `Prism/Web`. To rebuild it after editing `OpenUI/`:

```sh
cd OpenUI
npm ci && npm run build
```

## Provider terms

You are responsible for using Wisp in line with the terms of every service you connect, including the [OpenAI Terms of Use](https://openai.com/policies/terms-of-use/), [Anthropic's Consumer Terms](https://www.anthropic.com/legal/consumer-terms) and usage policies, and [AssemblyAI's terms](https://www.assemblyai.com/legal/terms-of-service). Use only accounts and credentials that belong to you, do not share them, and do not use Wisp to get around rate limits, usage limits or other provider restrictions. If a provider does not permit your use, do not connect that account.

## Third-party software and attribution

| Component | License |
| --- | --- |
| [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui) (vendored in `Vendor/`) | MIT |
| [SwiftMath](https://github.com/mgriebling/SwiftMath) | MIT |
| [KaTeX](https://katex.org) (bundled in `Prism/Web/katex`) | MIT |
| [Open Intelligent UI](https://github.com/thesysdev/open-intelligent-ui) and OpenUI Lang by Thesys | MIT (`Prism/Web/THESYS-LICENSE.txt`) |
| React, esbuild, zod and other OpenUI build dependencies | See [bundled notices](Prism/Web/THIRD-PARTY-NOTICES.txt) |

The ChatGPT and Claude marks shown next to provider names are trademarks of OpenAI and Anthropic and are used only to identify those services. They are not covered by this project's license. The Wisp icon and pixel artwork are original to this project.

## License

Wisp's own code is released under the [MIT License](LICENSE). Copyright © Wisp contributors. Third-party components keep their own licenses.
