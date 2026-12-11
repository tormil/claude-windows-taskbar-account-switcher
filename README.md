# Claude, ChatGPT and Antigravity account switcher for Windows

Switch the Claude desktop app, the ChatGPT desktop app and Google Antigravity between multiple accounts on Windows from one icon in the taskbar's system tray, next to the clock. Pick an account from the menu, and the app closes and reopens signed in as that account. You don't need to log out, open a browser or type a password.

It's useful when you have a personal and a work account, several Claude Pro, Max, ChatGPT Plus or Google AI subscriptions, or a team account next to your own. For Claude, the switch also covers the Code tab inside the desktop app. For ChatGPT, it covers the Codex features of the ChatGPT app. For Antigravity, it switches the Google account that the Gemini agent runs on.

![The switcher menu open in the Windows system tray, with two Claude accounts, two ChatGPT accounts and two Antigravity accounts](docs/screenshot.png)

The menu has one section per app. A check mark shows the account each app is signed in to now. Click any other account to switch to it. The ChatGPT and Antigravity sections appear only if those apps are installed.

## Why I made this

I liked [claude-account-switcher](https://github.com/Symbioose/claude-account-switcher) by Symbioose, which switches Claude Code and Codex accounts from the macOS menu bar. I wanted something similar on Windows, but it only runs on macOS. The Windows options I found, such as [claude-swap](https://github.com/realiti4/claude-swap) and [CCS](https://github.com/kaitranntt/ccs), work from the command line, and none of them had a simple menu you can click. That makes them hard to use if, like me, you don't remember terminal commands well.

So I made this one. It switches the Claude desktop app, including its Code tab, from the Windows system tray, and you never have to open a terminal. Later I added the ChatGPT desktop app and Google Antigravity to the same menu, because I had the same problem there.

## Where the icon is

Windows calls the area at the right end of the taskbar, next to the clock, the notification area. Most people call it the system tray. The switcher's icon is Claude's logo with a small dark badge with two arrows, so you can tell it apart from Claude's own tray icon.

New tray icons start out hidden. If you don't see it, click the ^ arrow next to the clock and drag the icon onto the taskbar to keep it visible.

Right-click or left-click the icon to open the menu.

## Install

You don't need admin rights, Python, Node.js or any other download. The switcher is a PowerShell script, and PowerShell comes with Windows.

1. On this page, click the green **Code** button, then **Download ZIP**.
2. Extract the ZIP to any folder.
3. Double-click `Install.cmd`.

The installer copies the switcher to `%LOCALAPPDATA%\Programs\ClaudeAccountSwitcher`, adds it to the Start menu and starts it. To start it with Windows, right-click the tray icon and tick **Start with Windows**.

If Windows SmartScreen warns about `Install.cmd`, click **More info**, then **Run anyway**. The warning appears because the files came from the internet. You can read every file in this repository before running it.

## How to use it

### Add your first two Claude accounts

1. Sign in to the Claude desktop app with your first account, as usual.
2. Right-click the tray icon and choose **Add another Claude account...**
3. Name the current account when asked, for example `work`. Claude closes, the switcher saves that sign-in, and Claude reopens on the sign-in screen.
4. Sign in with your second account.

The second account appears in the menu the next time you switch. The switcher asks you to name it then.

### Switch accounts

Right-click the tray icon and click the account you want. Claude closes and reopens signed in as that account. A switch takes a few seconds.

Switching restarts Claude, so it stops anything running inside it, such as a reply being written or a Code task. Your chat history and Code sessions are kept.

### Don't use Log out inside Claude

Claude's Log out button can end the session on Anthropic's side too, and then the saved copy of that account stops working. To add an account, use **Add another Claude account...** instead. It signs Claude out on this computer only.

If an account stops working anyway, sign in to it again in Claude and switch away. The switcher saves the fresh sign-in.

### ChatGPT accounts

The ChatGPT section works the same way, with two differences.

The switcher names ChatGPT accounts for you, with the email and plan from the sign-in, for example `you@example.com (plus)`. You can still rename them.

Saving a ChatGPT account doesn't restart ChatGPT. When you sign in with a new account, open the tray menu and click **Save** next to it. The switcher also refreshes the saved copy of the signed-in account each time you open the menu.

To add a second ChatGPT account, choose **Add another ChatGPT account...** and sign in when ChatGPT reopens. As with Claude, avoid the Log out button inside ChatGPT.

### Antigravity accounts

The Antigravity section works like the ChatGPT one. The switcher names each account by its Google email and saves the signed-in account each time you open the menu, without restarting Antigravity.

To add a second Google account, choose **Add another Antigravity account...** and sign in when Antigravity reopens. Avoid the Sign out option inside Antigravity.

Antigravity is an editor, so the switcher closes its windows the normal way, the same as clicking the X. Open files and unsaved changes come back when it reopens. If Antigravity asks whether to save a file, the switcher stops and changes nothing. Answer the prompt, close Antigravity, then pick the account again. An agent task that is running stops when Antigravity closes.

This covers the app called Antigravity. The separate Antigravity IDE app is not touched.

### Other menu items

- **Rename** and **Remove** change or delete saved accounts. Removing an account deletes only the switcher's copy.
- **Open Claude**, **Open ChatGPT** and **Open Antigravity** start the apps.
- **Start with Windows** starts the switcher when you log in.
- **About** opens this page.
- **Quit switcher** closes the tray icon. The apps keep running.

## How it works

The Claude desktop app keeps its sign-in in its data folder, `%APPDATA%\Claude`. The sign-in is spread across a few places:

- the `oauth:tokenCache`, `oauth:tokenCacheV2` and `lastKnownAccountUuid` entries in `config.json`
- the `Network\Cookies` database
- the `Local Storage`, `Session Storage`, `IndexedDB` and `WebStorage` folders

To switch, the switcher closes Claude and copies the current account's versions of these into its own folder. It then copies the chosen account's saved versions back and starts Claude again. It reads `lastKnownAccountUuid` to tell which saved account is signed in, and puts the check mark next to it.

Claude can refresh its sign-in tokens while you use it. The switcher saves the current account every time you switch away from it, so the saved copy keeps the newest tokens.

The switcher leaves everything else in the Claude folder alone, including your settings, Code sessions, extensions and the Claude Code CLI.

The ChatGPT desktop app keeps its whole sign-in in one file, `%USERPROFILE%\.codex\auth.json`, or in the folder that the `CODEX_HOME` environment variable names. To switch, the switcher closes ChatGPT and the helper programs it started, saves the current `auth.json`, puts the chosen account's copy in its place and starts ChatGPT again. It reads the email and plan from the sign-in token on your computer. It doesn't send the token anywhere.

The Codex CLI uses the same `auth.json`, so switching ChatGPT also switches the account the Codex CLI uses. If you run the Codex CLI in a terminal, close it before you switch, or it may write its own sign-in back over the new one.

Antigravity keeps its sign-in in Windows Credential Manager, in an entry named `gemini:antigravity`. Antigravity's language server writes it, and it holds the Google OAuth token and the account's email. To switch, the switcher closes Antigravity and its language server, saves the current entry, writes the chosen account's saved entry in its place and starts Antigravity again. It reads the email from the entry to name the account. Your projects, conversations, extensions and settings stay as they are.

## Privacy and safety

- The switcher doesn't connect to the internet. The only exception is **About**, which opens this page in your browser.
- Saved accounts stay on your computer, in `%LOCALAPPDATA%\ClaudeAccountSwitcher`, inside your Windows user profile. The switcher copies Claude's files as they are and doesn't read or decrypt the tokens in them. Saved Antigravity sign-ins are encrypted for your Windows account with DPAPI, the same protection Credential Manager uses.
- Before every switch it keeps a backup of the current sign-in. The last five backups per app are in `%LOCALAPPDATA%\ClaudeAccountSwitcher\backups`.
- It closes only the app you're switching: the Claude desktop app, the ChatGPT desktop app with the helper programs it started from its own folder, or Antigravity with its language server. It never closes the Claude Code CLI, a Codex CLI you installed yourself, Antigravity IDE or other programs. It never force-closes an Antigravity window.
- Anyone who can read files in your Windows user profile could copy the saved sign-ins. That's the same exposure Claude's own sign-in files have.

## Requirements

- Windows 10 or Windows 11
- At least one of: the Claude desktop app from [claude.ai/download](https://claude.ai/download) or the Microsoft Store, the ChatGPT desktop app from the Microsoft Store, or Google Antigravity from [antigravity.google](https://antigravity.google)

Claude switching has been tested on Windows 10 with the Microsoft Store version of Claude. The classic installer version keeps its data in the same folder and should work too, but it hasn't been tested yet.

ChatGPT support was added in version 1.1.0 and Antigravity support in version 1.2.0. Both have been tested against test data and with the apps installed, but not yet with many real accounts. If an app gives you trouble, please open an issue with the result.

## Uninstall

Double-click `Uninstall.cmd` in the folder you extracted. It stops the switcher and removes its files and shortcuts. It asks whether to delete your saved accounts too. The apps and the accounts signed in to them aren't changed.

## Troubleshooting

### The icon isn't in the tray

Click the ^ arrow next to the clock. If it isn't there either, start it again from the Start menu by searching for **Claude Account Switcher**.

### An app opens on the sign-in screen after a switch

That account's saved sign-in has expired or was logged out. Sign in to it again in the app, then switch to another account. The switcher saves the fresh sign-in on the way out.

### Antigravity didn't switch and says it is still open

Antigravity was asking whether to save a file, or a window didn't close in 30 seconds. Nothing was changed. Save or discard your changes, close Antigravity, then pick the account again.

### Something else went wrong

The switcher writes a log to `%LOCALAPPDATA%\ClaudeAccountSwitcher\switcher.log`. Please include the relevant lines when you open an issue. The log contains account names and times. It doesn't contain tokens.

## FAQ

### Can I use two Claude, ChatGPT or Antigravity accounts on one Windows PC?

Yes. Each app signs in to one account at a time, and this switcher swaps between saved accounts in a few seconds.

### Can both accounts be open at the same time?

No. Each app runs with one sign-in. For Claude and ChatGPT, you can open a second account in a browser at claude.ai or chatgpt.com.

### Can Claude, ChatGPT and Antigravity use different accounts at the same time?

Yes. The sections are independent. Switching one app never changes another app's account.

### Does it switch the Gemini CLI or Antigravity IDE?

No. It switches the Antigravity app only. The Gemini CLI and Antigravity IDE keep their own sign-ins.

### Does this work for the Claude Code CLI or the Codex CLI?

Not for the Claude Code CLI. This switcher is for the Claude desktop app, including its Code tab. For the command-line `claude` tool, look at [claude-swap](https://github.com/realiti4/claude-swap).

The Codex CLI shares its sign-in file with the ChatGPT desktop app, so switching ChatGPT switches the Codex CLI too.

### Is there a version for Mac?

This one is Windows only. On macOS, [claude-account-switcher](https://github.com/Symbioose/claude-account-switcher) does a similar job from the menu bar.

### Will an app update break it?

It might. The switcher depends on where each desktop app stores its sign-in, and Anthropic, OpenAI or Google can change that in any update. If a switch fails after an update, please open an issue.

### Is this made by Anthropic, OpenAI or Google?

No. This is an unofficial community tool. Anthropic, OpenAI and Google haven't reviewed or endorsed it. Claude is a trademark of Anthropic. ChatGPT and Codex are trademarks of OpenAI. Gemini and Antigravity are trademarks of Google.

## For developers

The switcher has three files:

- `ClaudeAccountSwitcher.Core.ps1` holds the logic that saves, clears and restores a sign-in. It has no UI.
- `ClaudeAccountSwitcher.ps1` is the tray icon and menu, built with Windows Forms.
- `Start-ClaudeAccountSwitcher.vbs` starts the tray icon without a console window.

Run the tests with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Core.ps1
```

The tests use fake Claude and ChatGPT folders in your temp directory and a throwaway Credential Manager entry for Antigravity, which they delete at the end. They never touch your real data. To run the tray icon against test data, set `CLAUDE_SWITCHER_DATA` to a fake Claude folder, `CODEX_HOME` to a fake ChatGPT folder, `ANTIGRAVITY_CRED_TARGET` to a throwaway Credential Manager entry name and `CLAUDE_SWITCHER_HOME` to a scratch folder before starting `ClaudeAccountSwitcher.ps1`.

Pull requests are welcome. Please run the tests first.

## License

MIT. See [LICENSE](LICENSE).
