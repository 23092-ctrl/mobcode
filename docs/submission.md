# Devpost submission: MobCode

- **Project name:** MobCode
- **Tagline:** A real code editor for students whose only computer is a phone: write, preview and
  share a website from the phone, nothing to install.
- **Repository:** https://github.com/23092-ctrl/mobcode
- **APK:** https://github.com/23092-ctrl/mobcode/releases (Android 7+)
- **Video:** (YouTube link)
- **Built with:** flutter, dart, rust, android, webview, lsp, ssh, proot, alpine-linux

---

## Inspiration

Where I study, in Nouakchott, Mauritania, many students learn to code on a phone, because a
phone is the only computer they have. Mobile code editors tend to be text boxes with colors. They
give no errors as you type, there's no easy way to see your web page, and no way to show it to a
friend sitting next to you. I wanted something like a desktop IDE that fits in a pocket.

## What it does

MobCode is an Android code editor for real projects:

- **Instant preview (new):** a web server built into the app serves an HTML/CSS/JS project and
  reloads the page on every save. It works on a fresh phone, with no Linux, Node or Python to
  install.
- **Share on Wi-Fi (new):** one tap shows a QR code. A friend on the same Wi-Fi, or on your
  hotspot, scans it and gets your site on their phone. When you save, their page reloads too.
- **English and French (new):** the whole app, the 228 extensions and the project templates.
  It follows the phone's language.
- **Already there before the event:**
  - code intelligence through language servers (errors as you type, completion, go to
    definition, rename);
  - a visual debugger (C/C++/Rust, Python, JS/TS), git and a test view;
  - a built-in Linux (Alpine under proot, no root) to run Python, Node, gcc or Go on the phone;
  - SSH projects to edit and build big repositories on a server.

## How we built it

- Flutter app, with a Rust core for the text buffer, plugin validation, task resolution and
  search.
- The instant preview is a small HTTP server inside the app (`dart:io`). It reads files through
  the same layer as the editor (local disk or SFTP) and injects a tiny Server-Sent Events script
  into HTML pages. Each save sends a reload event.
- The Wi-Fi share is a TCP relay on all network interfaces that forwards to the preview server on
  the phone's loopback. Live reload therefore works through it too. It picks the Wi-Fi address
  over hotspot and mobile data.
- Translation: about 550 UI strings now go through `tr(en, fr)`. The extension catalog
  generator writes English with the French original kept beside it.

## Challenges we ran into

- **The share died while typing.** On the emulator I found that opening the keyboard hides the
  preview panel. That destroyed the widget that owned the share, so a friend's page went dead as
  soon as you started editing. The editor screen now owns the share, and a test covers it.
- **Path safety:** the web server must never serve files outside the project, whatever the
  encoding of `..`. Tests send raw requests that no client normalizes first.
- **Translating a 19,000-line Dart app in a day without breaking it:** I wrote a small Dart-aware
  string extractor (it handles nested `${}` and adjacent literals). Then a loop removed `const`
  wherever the analyzer complained. The existing French tests still run in French.

## Accomplishments that we're proud of

On a phone with nothing installed, you can go from "New project" to a live site on a friend's
phone in about a minute. And editing stays live on both screens.

## What we learned

Removing setup matters more than adding features. The editor had a static-server task before
the event, but it needed Linux, then Node, then a download. That is three walls for a beginner.

## What's next

- Publishing to a free public URL (GitHub Pages) from the phone.
- Arabic UI.
- Testing with students at my school.

## Built before and during the event (please read)

The base of MobCode (editor, language servers, debugger, Linux environment, SSH, plugins) was
written **Oct 18–20, 2026, before the hackathon**. It was moved from a private repository whose
history was not kept. Commit `8003cd1` holds that base unchanged. **Everything after it was built
during the event (Dec 9–10):** English UI, instant preview, Wi-Fi sharing, their tests, the app
icon, and fixes found while testing.

**Team:** solo, Cheikh Elghadi: design, development, testing.

**Tools:** Flutter, Rust, Android emulator. Built with help from Claude Code (Anthropic's
Claude) for the hackathon changes, directed, reviewed and tested by me. Video narration: Piper
TTS with the public-domain LJ Speech voice.

**Testing:**
- 109 Flutter tests and 28 Rust tests pass.
- The new features were checked by hand on the Android 14 emulator.
- In the video, the "friend's phone" is a second browser on the PC that reaches the emulator
  through adb port forwarding, because the emulator has no real Wi-Fi.
