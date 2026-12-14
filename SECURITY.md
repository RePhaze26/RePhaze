# Security

## Reporting a problem

Please email **security@rephaze.app** rather than opening a public issue, so the problem can be fixed before it's widely known. Include the RePhaze version (in About RePhaze), your macOS version, and the steps to reproduce it.

You'll get a reply within a few days. RePhaze is a one-person project, so there's no bug bounty, but reporters are credited in the changelog if they'd like to be.

## Downloads aren't notarized

RePhaze releases aren't notarized by Apple, because it isn't distributed through Apple's paid developer program. Each GitHub release lists the SHA-256 checksum of `RePhaze.dmg`; compare it with `shasum -a 256 RePhaze.dmg` before opening. Building from source avoids the download entirely.

## Supported versions

Only the latest release gets fixes.

## What RePhaze does and doesn't do

- It makes no network connections and collects no data.
- It runs no other programs.
- It changes only default-app settings through macOS's own APIs, plus its own files in `~/Library/Application Support/Rephaze`.

The code was written with Claude Opus 5.5, an AI model from Anthropic. It has been through three security reviews by a different AI model (Google's Gemini 4 Neon), with every finding fixed (see `CHANGELOG.md`), but it hasn't had an independent human audit.
