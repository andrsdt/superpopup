<div align="center">

<img src="assets/logo.svg" width="120" alt="">

# Superpopup

**Claude Code needs you. Read one line, answer, get back to work.**

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111?logo=apple)](#quick-start)
[![Claude Code plugin](https://img.shields.io/badge/Claude%20Code-plugin-d97757)](#quick-start)
[![Dependencies: 0](https://img.shields.io/badge/dependencies-0-3fb950)](src)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<img src="assets/demo.gif" width="800" alt="A popup drops out of the notch to ask a question, request a permission and report a finished task. Each answer lands in the Claude Code session behind it.">

</div>

## Quick start

```bash
claude plugin marketplace add andrsdt/superpopup && claude plugin install superpopup@superpopup
```

Start a new Claude Code session. That's it.

## When it pops up

- **Claude asks a question.** Pick an option or type your own answer.
- **Claude needs a permission.** Allow it, always allow it, or say no and why.
- **Something is waiting on you.** One plain sentence when a long job ends. Your reply wakes the session.

Not on every turn. Several sessions waiting? One popup at a time.

## In the notch, or floating

<p align="center"><img src="assets/notch.gif" width="520" alt="The popup shrinks to a dot beside the notch, opens again, detaches into a floating window and goes back into the notch."></p>

- **Out of the notch.** That is where it opens. On a screen without a notch, a small pill at the top does the same job.
- **Minimize it.** Only a dot and a count of what is waiting stay beside the notch. Click to open it again.
- **Or let it float.** One click detaches it into a window you can drag anywhere, and one click sends it back. It opens the same way next time.

## Keys

| | |
|---|---|
| <kbd>1</kbd> <kbd>↵</kbd> | Pick an option (<kbd>1,3</kbd> for several), or just click |
| Type, <kbd>↵</kbd> | Answer in your own words |
| <kbd>esc</kbd> | Dismiss and answer in the terminal |

It waits for a pause in your typing before it opens, so a stray key never approves anything.

## Good to know

- **Mute a folder:** `/superpopup off`. Everywhere: `SUPERPOPUP=0`.
- **From your own scripts:** `bin/superpopup notify "Backup finished"`.
- **Private:** runs on your Mac and makes no network calls.
- **Build it yourself:** `./build.sh` (needs Xcode).
- **Uninstall:** `claude plugin uninstall superpopup@superpopup`

Tested with Claude Code 2.1.351.

## License

[MIT](LICENSE). Inspired by the agent popup in [Superwhisper](https://superwhisper.com), not affiliated with it or with Anthropic.
