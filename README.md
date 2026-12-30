# Mandoo — Floating AI Chat for Mac

**One shortcut for your AI chats.** Press **⌃⌥⌘Space** to bring a floating chat window over your work. Press it again to return to what you were doing.

Built by [o2mandoo](https://github.com/o2mandoo) for Apple silicon Macs running macOS 14 or later. [한국어 사용 설명서](README.ko.md)

## How it works

Mandoo is a menu bar app built with Swift, AppKit and WebKit. Open **ChatGPT**, **Claude**, **Gemini**, **Grok**, **Codex Cloud** or **GenA** and sign in on the provider’s website. Use the accounts and subscriptions you already have. Mandoo has no API key setup or separate account.

- **Stay in your workspace.** Pin the window above other apps, drag the center handle, or hold Option and drag anywhere inside the window.
- **Keep just the tabs you need.** Drag to reorder. Right-click a tab to hide it or keep it on its own. Tab order and visibility persist across launches.
- **Compare responses.** Show selected services side by side. Type in each chat separately or use a shared question with an explicit recipient list.
- **Keep drafts while switching.** Mandoo loads services on demand and detaches inactive views. Automatic cleanup only targets untouched, empty start pages.

## Build and run

Install Apple's Command Line Tools first. In a terminal, run the following from the repository root.

```sh
./build.sh
open "build/Mandoo Chat.app"
```

The script builds a locally signed arm64 app. It uses the macOS SDK and has no third-party package dependencies. The app uses SF Symbols by default. Third-party logo files are excluded from this repository.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| ⌃⌥⌘Space | Show or hide Mandoo |
| ⌘1–6 | Select a visible tab by position |
| ⇧⌘S | Choose services |
| ⇧⌘T | Restore hidden tabs |
| ⌘N | Start a new chat in the selected service |
| ⇧⌘D | Toggle side-by-side view |
| ⇧⌘E | Open the shared question editor |
| ⇧⌘P | Toggle always on top |
| ⌘/ | Show all shortcuts |

If the preferred global shortcut is occupied, look for the active shortcut in the menu bar. The fallback is **⌃⌥⌘A**.

## Before sending a shared question

In the shared editor, **Enter immediately sends the question to the selected services**. Check the recipients and the current conversations first. Use **Shift+Enter** for a new line, **⌘Enter** to fill drafts, or **⇧⌘Enter** to review before sending. Codex Cloud only receives drafts. Mandoo skips recognized nonempty editors and ambiguous send controls. Confirm delivery in each chat before retrying.

Mandoo uses an app-specific WebKit profile. It starts with one shared profile for all services. The login profile menu lets you isolate GenA or use a separate profile for every service. Website data stays subject to each provider’s session and sign-in policies. The app does not import your regular browser profile.

The interface is currently in Korean. Provider sign-in restrictions or page changes can affect login, focus, draft placement and sending. Mandoo is an independent project and is not affiliated with those providers.

## Run the checks

```sh
./build.sh "$PWD/build" --check
./build/MandooChecks.app/Contents/MacOS/MandooChat
```

Use a logged-in macOS desktop session. The test app uses invisible windows, temporary WebKit profiles and local fixtures for send tests. Passing `--live` additionally checks public site loading. It does not test paid accounts or submit questions to live services.

## License

Mandoo's source code is available under the [MIT License](LICENSE). Third-party trademarks, websites and optional local artwork belong to their respective owners.
