# Foil

**Talk to agents at the speed of thought.**

macOS dictation built for AI-first work - fast, direct prompts for agents and
polished text for humans. Run local models or connect to a transcription API.

[Website](https://foil.neonwatty.com/) ·
[Latest release](https://github.com/usefoil/foil/releases/latest) ·
[Changelog](CHANGELOG.md) ·
[Join the iPhone beta](https://testflight.apple.com/join/uraQHmqj)

[![Foil](https://foil.neonwatty.com/assets/foil-social-card.png?v=20260914-ai-first)](https://foil.neonwatty.com/)

Foil is open source. Hold a hotkey, speak, and release. Foil transcribes your
audio, applies the right cleanup settings for the current app, and pastes the
result where you were typing. With the [iPhone beta](#iphone-dictation-beta),
you can also dictate on your phone using the local Whisper model on your Mac.

## Features

- Hold-to-record, toggle mode, and customizable hotkeys
- Local whisper.cpp, Groq, OpenAI Whisper, and custom OpenAI-compatible providers
- App-specific Cleanup Groups for direct agent prompts or polished human writing
- Optional local Agent Access for reviewed Vocabulary proposals from coding agents
- Automatic paste with history, retry, and clipboard recovery
- Searchable local transcription history
- Local usage insights for words, sessions, time saved, and top apps

## Install

Foil supports macOS 14 or later on Apple Silicon and Intel Macs.

```sh
brew tap mean-weasel/foil https://github.com/mean-weasel/homebrew-foil
brew install --cask foil
```

You can also download the signed and notarized DMG from the
[latest GitHub release](https://github.com/usefoil/foil/releases/latest).

## Get started

1. Launch Foil from Applications. It stays in the menu bar.
2. First-run setup recommends **On this Mac**, which needs no API key. Existing provider choices are preserved.
3. For local transcription, choose your dictation languages and click **Install**. Foil downloads a pinned, verified model, runs its bundled local runtime at `transcribe.foil.localhost`, and lets you switch installed models without an API key or Terminal setup.
4. Prefer cloud transcription? Choose **Groq** or **OpenAI Whisper**. Setup links to the provider's key-management page and official setup guide, explains account requirements, and lets you **Save & Test** inline. Keys are stored in macOS Keychain.
5. Grant Microphone and Accessibility access when prompted.
6. Practice your shortcut and record a short phrase. Your practice transcript appears in Foil without being pasted or saved to History.
7. Try another dictation in a blank Notes or TextEdit document. Foil keeps your confirmation of external insertion separate from the successful practice transcript.
8. Choose **Get Started**, or **Finish setup later** to postpone setup without marking it complete. Reopen the walkthrough from Home -> **Setup and dictation practice**.

Cloud setup resources:

- [Groq API keys](https://console.groq.com/keys) and [official quickstart](https://console.groq.com/docs/quickstart)
- [OpenAI API keys](https://platform.openai.com/api-keys) and [official quickstart / billing guidance](https://developers.openai.com/api/docs/quickstart)

A successful setup connection check does not prove transcription or external
insertion. The practice dictation and insertion steps test those separately.

## Providers

| Provider | Where transcription runs | Credentials |
| --- | --- | --- |
| On this Mac — managed | On your Mac through Foil's bundled local runtime | None |
| External local server — advanced | On your Mac through a server you manage | Optional |
| Groq Whisper | Groq | Groq API key |
| OpenAI Whisper | OpenAI | OpenAI API key |
| Custom OpenAI-compatible | Your configured endpoint | Optional |

Transcription and cleanup are configured separately. Cleanup Groups can route
transcript text through Groq, OpenAI, or a custom OpenAI-compatible chat
endpoint. Unassigned apps stay fast and direct with raw transcripts by default.

- **Groq** is a cloud option and requires a Groq API key. Audio is sent to Groq for
  transcription, and optional cleanup can use Groq chat models.
- **OpenAI Whisper** requires an OpenAI API key. Audio is sent to
  `https://api.openai.com/v1/audio/transcriptions` with the `whisper-1`
  transcription model.
- **On this Mac — managed** downloads only the model you choose, verifies its
  pinned size and SHA-256, and runs Foil's bundled runtime on the loopback-only
  `transcribe.foil.localhost` service. Installed models remain selectable and
  work after relaunch without internet access. Use **Model size** in Settings
  to choose Tiny, Base, Small, Medium, Large V3 Turbo, or Large V3, then
  **Install and use** to download and switch after its server is healthy.
  See [installing and switching local models](docs/local-model-switching.md).
- **External local server — advanced** uses an OpenAI-compatible server that you
  install and manage, defaulting to `http://127.0.0.1:8080/v1`. Settings keeps
  the copyable whisper.cpp build, FFmpeg install, model-download, and launch
  commands in this advanced path. FFmpeg is required for the server's audio
  conversion.
- **Custom OpenAI-compatible** sends audio to the base URL and model you
  configure. API keys are optional when your server allows unauthenticated
  requests.

See the
[local whisper.cpp guide](docs/local-openai-compatible-transcription-e2e.md)
for setup details.

To let a local coding agent inspect Vocabulary and submit proposals or action
requests for your approval in Foil, enable Agent Access in Settings and paste
Foil's copied bootstrap command into the task.
See the [Agent Access guide](docs/agent-access.md) for the complete review, scope,
privacy, and shutdown workflow.

## iPhone dictation (beta)

**The good Whisper models are just too big for your iPhone.**

So run them on your Mac and dictate seamlessly from your iPhone.

**Private. Self-hosted. Free.**

[Join the iPhone beta](https://testflight.apple.com/join/uraQHmqj) in TestFlight.
Requires iOS 17 or later and Foil for Mac 1.17.0 or later.

Start a local model, open **iPhone Dictation** on your Mac and scan the QR code
in Foil on your iPhone. Compare the codes before approving. Both devices must
stay on the same private Wi-Fi network with Foil running on your Mac.

In apps that support custom keyboards, choose Foil Keyboard. Tap the mic to
speak and tap again to finish. Your phone sends the clip to your Mac over an
encrypted connection. Sharing is off by default and you can revoke access per
phone. See the [setup guide](docs/iphone-wifi-dictation.md) for permissions and limits.

## Privacy

- API keys are stored in the macOS Keychain.
- History and usage insights stay on your Mac and can be limited or deleted.
- Turning history off stops new storage; use Clear History to delete previously
  stored records. The latest dictation stays in memory for Copy last result
  until Foil quits or history is cleared.
- Successful recordings are deleted after transcription. Audio from retryable
  failures may be retained locally until its history entry is deleted.
- Local diagnostics are redacted before writing and should not include API keys,
  transcript text, raw audio, or clipboard contents.
- Audio and cleanup text are sent only to the providers you configure.

## Paste Caveats

macOS paste automation depends on Accessibility permission and target-app
behavior. Foil distinguishes verified direct insertion, command-posted paste,
window-choreography paste, and clipboard fallback internally. A command being
posted does not prove every target app accepted it; use History or the clipboard
fallback when a target blocks paste automation.

Try background paste is off by default. It uses lower-level macOS routing when
available and should be treated as an experimental compatibility option, not as
the default reliability path.

## Development

You need Xcode with macOS 14 SDK support. Node.js and npm are used by the
release tooling.

```sh
npm ci
make setup-local-signing
make build
make test
```

For day-to-day development, install and launch the isolated development build:

```sh
make install-dev
make start-dev
```

The dev flavor installs `/Applications/Foil Dev.app` with bundle ID
`com.neonwatty.Foil.Dev`. It keeps separate macOS permissions, preferences,
Keychain entries, diagnostics, and transcription history from production.
Sparkle updates are disabled in the dev flavor so it will not replace itself
with a production release.

To repair or inspect the dev app's macOS permission rows, use:

```sh
make prepare-local-permissions-dev-qa
make prepare-local-permissions-dev-qa-check
```

## Troubleshooting

**Invalid API key:** Use **Add Key** or Settings -> Transcription ->
**Change API Key**. Foil validates the key before saving when the network is
available. If validation fails because the selected provider cannot be reached,
you can save the key anyway and run the setup check later.

**Managed local model unavailable:** Open Settings -> Transcription and use
**Retry**. Foil replaces a corrupt catalog-owned model file with a fresh,
verified download while preserving your selection. Use **Restore selected
model** after a relaunch if the installed model is not active.

**External local server not reachable:** In the advanced external-server path,
start `whisper-server` with the command shown in Settings -> Transcription, then
click **Test connection**. The default endpoint is `http://127.0.0.1:8080/v1`
with compatibility model `whisper-1`.

**Paste command sent but no text appears:** The target app may block synthetic
paste events. Open History to copy or paste the transcript again. If Foil
reports clipboard fallback, the transcript is on the clipboard.

**Copy setup report:** Use **Copy Setup Report** from the menu bar app or
Settings -> Storage -> Support. The report is copied as Markdown with app
version, provider configuration, permission states, setup status, and recent
redacted diagnostics. It does not include API keys, transcript text, audio, or
clipboard contents.

## Requirements

- macOS 14+ (Sonoma)
- A managed local model, a configured advanced external server, or credentials for your selected cloud provider
- Accessibility permission (for global hotkey and paste automation)
- Microphone permission (for recording)

## License

[MIT](LICENSE)
