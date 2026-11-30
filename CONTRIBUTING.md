# Contributing to Plume

Thanks for helping! Bug reports, ideas and pull requests are all welcome.

## Build and run

You need Xcode 16 or later (for Swift 6 and the macOS 26 SDK).

```bash
cd app
swift test                 # unit tests
./scripts/build.sh         # builds dist/Plume.app (ad-hoc signed)
open dist/Plume.app
```

With an ad-hoc signed build, macOS forgets the Accessibility permission each time you rebuild. To avoid
that, sign with your own certificate: `SIGN_IDENTITY="Apple Development: …" ./scripts/build.sh`.

Useful flags while developing:

```bash
dist/Plume.app/Contents/MacOS/Plume --status                       # what each provider looks like
dist/Plume.app/Contents/MacOS/Plume --rewrite "teh text" --provider claude --style grammar
open -n dist/Plume.app --args --demo --demo-screen panel           # sample data, writes nothing
```

## Where things live

| Folder | What's inside |
| --- | --- |
| `app/Sources/Plume/App` | App entry, menu bar scene, preferences, demo and command-line modes |
| `app/Sources/Plume/Services` | Global shortcuts, reading/pasting the selection, prompts and styles, rewrite sessions, updater |
| `app/Sources/Plume/Providers` | Claude Code, Codex CLI, local (OpenAI-compatible) and Apple Intelligence engines, detection |
| `app/Sources/Plume/Views` | Panel, onboarding, settings, menu, theme |
| `web/` | The website (GitHub Pages) |

## Adding a provider

1. Add a case to `ProviderID` (`Providers/Provider.swift`) with its name, tagline and setup commands.
2. Write a `RewriteEngine` that yields the full text so far as it streams.
3. Teach `ProviderStore` how to detect it (`refresh`) and which models it offers (`modelOptions`).
4. Add its logo in `Views/ProviderLogo.swift`.

## Guidelines

- Keep the app small, native and dependency-free.
- Never send the user's text anywhere except the provider they chose. No analytics.
- CLI providers must run with tools disabled, so selected text can never trigger actions.
- Write plain, friendly UI text.

## Releasing (maintainers)

```bash
cd app
./scripts/release.sh 1.0.1             # bump version, test, sign, notarize, build DMG + update zip
./scripts/release.sh --publish         # also create the GitHub release (needs `gh`)
```

Release notes go in `.github/release-notes/v<version>.md`. Then update `packaging/homebrew/plume.rb`.
