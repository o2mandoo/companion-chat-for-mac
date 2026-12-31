# Companion Chat for Mac

[한국어](README.ko.md) | English

**Ask once, compare answers side by side, then get back to your work.**

Press **⌃⌥⌘Space** to bring a floating chat window over your current app. Press it again to return. Mandoo opens the web accounts you already use, with no API keys required.

![Actual answers from ChatGPT, Grok and Gemini on cutting an hour-long meeting to 30 minutes, with a shared follow-up draft](docs/screenshots/compare.png)

*We sent the same prompt once in a new, signed-in chat on each service. The screenshot shows the actual replies and an unsent follow-up in the shared editor. Personal profile details are hidden.*

## Build and launch

The app is named **Mandoo Chat**. Version 1.7.3 runs on Apple silicon Macs with macOS 14 or later. The UI is in Korean. Install Apple’s Command Line Tools, then run these commands in Terminal.

```sh
git clone https://github.com/o2mandoo/companion-chat-for-mac.git
cd companion-chat-for-mac
./build.sh
open "build/Mandoo Chat.app"
```

Mandoo uses Swift, AppKit and WebKit. The build uses ad hoc signing and no third-party packages. The screenshots show optional local service icons. The repository excludes the logo files, so a standard build uses SF Symbols and initials.

## Compare three answers, then follow up in one tab

1. Press **⇧⌘S**, select ChatGPT, Grok and Gemini, then click **나란히 보기** (side by side). Sign in on each website.
2. Press **⇧⌘E** and type “How can we cut an hour-long meeting to 30 minutes? Give three short, numbered tips.” Check the three recipients and press **⇧⌘Return** to review before sending.
3. Choose the tab with the answer you want to develop. Press **⌘L** and ask “Can you draft a two-sentence note proposing this to the team?” Press **Return** to send the follow-up to that tab only.

| **⌘L** Write to one tab | **⇧⌘S** Organize tabs |
| --- | --- |
| <img src="docs/screenshots/quick-input.png" alt="A follow-up in the native Mac editor addressed only to ChatGPT" width="380"> | <img src="docs/screenshots/tabs.png" alt="Tab manager with visibility, ordering and website controls" width="380"> |

## Window and tabs

Mandoo stays above other apps by default and follows you across Mac desktops. Press **⇧⌘P** to toggle always on top.

- Click **+** or press **⇧⌘S** to manage tabs. The initial six are ChatGPT, Grok, Gemini, Claude, Codex Cloud and GenA. Enable Perplexity or Kimi here. Select up to **nine** tabs and save with **탭으로 보기** for one at a time or **나란히 보기** for two or more side by side.
- Drag tabs to reorder them. Right-click a tab to hide it. Mandoo remembers the order and visibility.

**To move the window**, hold the left mouse button on a blank part of the chat background and drag at least 5 points. This gesture skips sign-in pages, text, interactive elements and areas it cannot identify as blank. It is on by default. Toggle it under **… → 채팅 여백 드래그로 창 이동**. You can always drag the top center handle or hold **⌥** while dragging inside the window.

The **bottom toolbar** appears when the pointer enters the bottom 10 points of the window and hides when you move away. To keep it visible, open **…** or right-click the menu bar icon and enable **하단 도구 막대 항상 표시**. This setting is separate from keeping the window above other apps.

If the global shortcut is busy, Mandoo tries **⌃⌥⌘A** and retries the preferred shortcut periodically. Click the menu bar icon to show or hide the window. Right-click to see the active shortcut.

## Type in a native Mac editor

Press **⌘L** or click the pencil on the bottom toolbar. Your text stays in the Mac editor until you press **Return** to request a send or **⌘Return** to place a draft on the current site. Existing website drafts are protected. Press **Esc** to close the editor.

Quick drafts are separate for each service and login profile, and kept in memory until you quit. Check the current conversation before sending, especially after changing conversations in a tab. You can start typing the next question while the first request is pending. Additional sends are disabled until it finishes. The same service limits below apply.

## Ask several services

Press **⇧⌘E** to open the shared editor. With multiple tabs enabled, this opens the comparison view. **Check the highlighted recipients and their current conversations before pressing Return.** Eligible services may already be selected.

| Destination | Shared editor support |
| --- | --- |
| ChatGPT, Grok, Gemini, Claude, GenA | Fill a draft or send to the open conversation |
| Codex Cloud, Perplexity, Kimi | Fill a draft with ⌘Return, then review and send on the site |
| Websites you add | Type or paste directly on the site |

**Return sends immediately** to selected services that support sending. It skips draft-only sites. Use **⇧⌘Return** to review first, **⌘Return** to fill selected drafts without sending, and **⇧Return** for a new line. Click a recipient or use **⌥1–9** by visible tab position to change the selection.

Mandoo looks for an empty editor and an unambiguous send button. A click does not confirm delivery. If a site fails or the result is unclear, check each conversation before retrying. A site can read or sync a draft as soon as it appears in its editor.

ChatGPT opens the regular chat website. Mandoo prefers Chat when it recognizes a mode selector and blocks known Work and Codex routes. Site changes can affect mode detection, sign-in, drafts and sending. Codex Cloud opens the web service and has no access through Mandoo to local Codex projects.

## Add a website

In **⇧⌘S → 웹사이트 추가**, enter a public HTTPS start address and an optional name of up to 18 characters. Click **추가**, then save with either view button. If nine tabs are visible, uncheck another tab to show the new one. Use a stable start page without credentials, sign-in links, query strings or fragments. Only the default HTTPS port is supported. The address check runs locally without a DNS lookup.

Each custom site has its own persistent WebKit profile in every login mode. Mandoo excludes these sites from the shared editor and its input scripts. When background dragging is enabled, the web view checks whether the spot you click is blank, including on custom sites. This check returns only true or false to the app and collects no screen content.

The trash button removes the entry after you save and confirm. **Removal closes the page and can lose drafts. It leaves the account and stored website data intact.** Adding the address again creates a fresh profile.

## Sessions and network activity

- Mandoo does not import browser profiles. The eight built-in services share an app-specific WebKit profile by default. **로그인 프로필** lets you separate GenA or isolate each service. Changing profiles reopens affected pages without merging stored data. Save drafts first.
- Mandoo loads a website when its pane is first displayed. Comparison view loads every displayed pane. The websites communicate with their own servers and may load third-party resources. Mandoo runs no chat relay. External web links clicked in chat open in the default Mac browser, including links requesting a new window. Mandoo keeps the chat in place and handles sign-in windows and supported downloads separately.
- Hiding the window or switching tabs detaches inactive web views for reuse. WebKit throttles them, but network requests can continue. With **빈 탭 자동 정리** enabled, Mandoo can release an untouched, detached start page it recognizes as empty after about eight minutes or under memory pressure.
- **백그라운드 탭 닫기…** closes eligible background views after confirmation. Manual cleanup, reloading, quitting or an expired session can lose unsent drafts and temporary conversations.

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘1–9 | Select a visible tab by position |
| ⇧⌘T | Restore recently hidden tabs |
| ⌘L | Toggle quick input for the current tab |
| ⌘N | Open the selected service’s start page |
| ⇧⌘D | Toggle side-by-side view |
| ⇧⌘M | Toggle the compact draft window |
| ⇧⌘P | Toggle always on top, enabled by default |
| ⌘W / ⌘Q | Hide the window / quit |
| ⌘/ | Show shortcuts |

## Check typing in the ChatGPT web editor

Choose **… → ChatGPT 입력 지연 확인 → 15초 측정 시작** and type into the original web editor for 15 seconds. No message needs to be sent. The menu shows the last 95th percentile time for each interval from `beforeinput` to `input` and from `input` to the next animation frame callback. These intervals exclude physical keyboard and operating system input latency and do not measure completed screen presentation. This optional check reads no keys or text and stores only a summary in memory. It writes no logs and sends no data.

## Run the checks

From the repository root in a logged-in macOS desktop session, run the following commands.

```sh
./build.sh "$PWD/build" --check
./build/MandooChecks.app/Contents/MacOS/MandooChat
```

Append `--latency` to compare a plain WebKit view with Mandoo using the same offline editor. Append `--typing-only` to the last command to measure document searches and geometry reads during synthetic Korean editing. This measures app overhead and excludes live site rendering and physical keyboard latency.

The checks use temporary WebKit profiles and local fixtures for sending. Adding `--live` to the last command also loads public service pages. It does not test signed-in accounts or send live questions.

## License

The source is available under the [MIT License](LICENSE). Mandoo is independent of the service providers. Their websites, trademarks and artwork belong to their respective owners.
