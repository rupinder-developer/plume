<p align="center">
  <img src="web/assets/icon-256.png" width="120" height="120" alt="Plume icon">
</p>

<h1 align="center">Plume</h1>

<p align="center">
  <b>Select. Press ⌥⌘R. Send something better.</b><br>
  A free, open-source Mac app that rewrites and proofreads text in any app with the AI you already have.<br>
  Claude Code · Codex CLI · Ollama / LM Studio · Apple Intelligence
</p>

<p align="center">
  <a href="https://github.com/rupinder-developer/plume/releases/latest/download/Plume.dmg"><b>Download for Mac</b></a> ·
  <a href="https://rupinder-developer.github.io/plume/">Website</a> ·
  <a href="https://github.com/rupinder-developer/plume/releases">Releases</a>
</p>

<p align="center">
  <img src="web/assets/screens/panel.png" width="460" alt="The Plume panel with a rewritten Slack message, tone chips, a follow-up box and a Replace button">
</p>

Before sending a Slack message or a Jira comment, you probably paste it into a chat app and ask for a
rewrite. Plume does that where you're already typing: select the text, press the shortcut, and replace it.

## Features

- **Works in any app.** Slack, Jira, Linear, Mail, Notes, browsers: anywhere you can select text.
- **Refine with follow-ups.** Type "shorter" or "more formal" and Plume revises its latest version.
  Undo goes back one step.
- **Tones in one click.** Rephrase, Grammar, Professional, Shorter and Friendlier, plus your own styles (⌘1–9).
- **My voice.** Rules added to every rewrite, e.g. "no emojis, British English, keep ticket IDs as written".
- **Bring your own AI.** Uses your signed-in Claude Code or Codex CLI (your existing plan, no API key), a
  local model through Ollama or LM Studio, or Apple's on-device model. You can pick the model and its
  effort (or leave both on Default), enter a custom model ID, and set a fallback provider.
- **Guided setup.** On first launch Plume checks which CLIs are installed and signed in. If one is missing,
  it shows the install and sign-in commands, runs them in Terminal for you, and continues when it's ready.
- **Stays out of the way.** It lives in the menu bar and never appears in the Dock. You can hide the menu bar
  icon too. ⌘Q only closes windows so the shortcut keeps working; **Quit Plume completely** in the menu
  stops it.
- **Updates itself.** It checks GitHub Releases once a day and installs an update only if it's signed by the
  same developer.

| First launch | Follow-ups | Settings |
| --- | --- | --- |
| <img src="web/assets/screens/onboarding-provider.png" width="260" alt="Choose a provider"> | <img src="web/assets/screens/panel-refine.png" width="300" alt="Two follow-up requests"> | <img src="web/assets/screens/settings-providers.png" width="280" alt="Provider settings"> |

## Install

Download [Plume.dmg](https://github.com/rupinder-developer/plume/releases/latest/download/Plume.dmg), open it
and drag **Plume** into Applications. It's signed with a Developer ID and notarized by Apple.

- macOS 14 Sonoma or later, Apple silicon or Intel. Apple Intelligence needs macOS 26.
- On first launch, allow Plume in **System Settings → Privacy & Security → Accessibility**. Plume uses this to
  read your selection and paste the result.
- You need at least one provider:

| Provider | Install | Sign in |
| --- | --- | --- |
| Claude Code | `curl -fsSL https://claude.ai/install.sh \| bash` | `claude auth login` |
| Codex CLI | `brew install codex` or `npm install -g @openai/codex` | `codex login` |
| Ollama | `brew install ollama && ollama pull llama3.2:3b` | none |
| Apple Intelligence | Built into macOS 26 or later | Turn it on in System Settings |

## Privacy

- Plume has no server, no account and no analytics.
- It reads the selected text only when you press the shortcut. The text goes only to the provider you chose.
  With a local model or Apple Intelligence, it never leaves your Mac.
- Claude Code and Codex run with every tool turned off, in an empty folder, without saving sessions. That
  means a selected message can't make them run commands or read files.
- When Plume copies or pastes for you, it restores your clipboard afterwards.

## Your accounts

Plume runs the official, unmodified tools, and you sign in to each one yourself. It never asks for, reads or stores
your passwords or tokens. Rewrites count towards your own plan, and each company's terms apply to how you use it:
[Claude Code](https://code.claude.com/docs/en/legal-and-compliance), [OpenAI](https://openai.com/policies/).
They can change their rules at any time.

## Build from source

```bash
cd app
swift test
./scripts/build.sh && open dist/Plume.app
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the project layout, debug flags and how to add a provider.

## License

MIT © 2026 Rupinder Singh. Plume is independent and not affiliated with or endorsed by Anthropic, OpenAI, Ollama or Apple.
Their names and logos are trademarks of their owners and only show which service Plume connects to.
