# Claude Account Switcher for Windows

Switch the Claude desktop app between multiple Claude accounts on Windows from an icon in the taskbar's system tray, next to the clock. Pick an account from the menu, and Claude closes and reopens signed in as that account. You don't need to log out, open a browser or type a password.

It's useful when you have a personal and a work Claude account, several Claude Pro or Max subscriptions, or a team account next to your own. The switch also covers the Code tab inside the desktop app, because the Code tab uses the app's own sign-in.

![The Claude Account Switcher menu open in the Windows system tray, with Work, Personal and Side project accounts](docs/screenshot.png)

The account with the check mark is the one Claude is signed in to now. Click any other account to switch to it.

## Why I made this

I liked [claude-account-switcher](https://github.com/Symbioose/claude-account-switcher) by Symbioose, which switches Claude Code and Codex accounts from the macOS menu bar. I wanted something similar on Windows, but it only runs on macOS. The Windows options I found, such as [claude-swap](https://github.com/realiti4/claude-swap) and [CCS](https://github.com/kaitranntt/ccs), work from the command line, and none of them had a simple menu you can click. That makes them hard to use if, like me, you don't remember terminal commands well.

So I made this one. It switches the Claude desktop app, including its Code tab, from the Windows system tray, and you never have to open a terminal.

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

### Add your first two accounts

1. Sign in to the Claude desktop app with your first account, as usual.
2. Right-click the tray icon and choose **Add another account...**
3. Name the current account when asked, for example `work`. Claude closes, the switcher saves that sign-in, and Claude reopens on the sign-in screen.
4. Sign in with your second account.

The second account appears in the menu the next time you switch. The switcher asks you to name it then.

### Switch accounts

Right-click the tray icon and click the account you want. Claude closes and reopens signed in as that account. A switch takes a few seconds.

Switching restarts Claude, so it stops anything running inside it, such as a reply being written or a Code task. Your chat history and Code sessions are kept.

### Don't use Log out inside Claude

Claude's Log out button can end the session on Anthropic's side too, and then the saved copy of that account stops working. To add an account, use **Add another account...** instead. It signs Claude out on this computer only.

If an account stops working anyway, sign in to it again in Claude and switch away. The switcher saves the fresh sign-in.

### Other menu items

- **Rename** and **Remove** change or delete saved accounts. Removing an account deletes only the switcher's copy.
- **Open Claude** starts the desktop app.
- **Start with Windows** starts the switcher when you log in.
- **About** opens this page.
- **Quit switcher** closes the tray icon. Claude keeps running.

## How it works

The Claude desktop app keeps its sign-in in its data folder, `%APPDATA%\Claude`. The sign-in is spread across a few places:

- the `oauth:tokenCache`, `oauth:tokenCacheV2` and `lastKnownAccountUuid` entries in `config.json`
- the `Network\Cookies` database
- the `Local Storage`, `Session Storage`, `IndexedDB` and `WebStorage` folders

To switch, the switcher closes Claude and copies the current account's versions of these into its own folder. It then copies the chosen account's saved versions back and starts Claude again. It reads `lastKnownAccountUuid` to tell which saved account is signed in, and puts the check mark next to it.

Claude can refresh its sign-in tokens while you use it. The switcher saves the current account every time you switch away from it, so the saved copy keeps the newest tokens.

The switcher leaves everything else in the Claude folder alone, including your settings, Code sessions, extensions and the Claude Code CLI.

## Privacy and safety

- The switcher doesn't connect to the internet. The only exception is **About**, which opens this page in your browser.
- Saved accounts stay on your computer, in `%LOCALAPPDATA%\ClaudeAccountSwitcher`, inside your Windows user profile. The switcher copies Claude's files as they are and doesn't read or decrypt the tokens in them.
- Before every switch it keeps a backup of the current sign-in. The last five backups are in `%LOCALAPPDATA%\ClaudeAccountSwitcher\backups`.
- It closes only the Claude desktop app. It never touches the Claude Code CLI or other programs.
- Anyone who can read files in your Windows user profile could copy the saved sign-ins. That's the same exposure Claude's own sign-in files have.

## Requirements

- Windows 10 or Windows 11
- The Claude desktop app from [claude.ai/download](https://claude.ai/download) or the Microsoft Store

It has been tested on Windows 10 with the Microsoft Store version of Claude. The classic installer version keeps its data in the same folder and should work too, but it hasn't been tested yet. If you try it, please open an issue with the result.

## Uninstall

Double-click `Uninstall.cmd` in the folder you extracted. It stops the switcher and removes its files and shortcuts. It asks whether to delete your saved accounts too. Claude and the account signed in to it aren't changed.

## Troubleshooting

### The icon isn't in the tray

Click the ^ arrow next to the clock. If it isn't there either, start it again from the Start menu by searching for **Claude Account Switcher**.

### Claude opens on the sign-in screen after a switch

That account's saved sign-in has expired or was logged out. Sign in to it again in Claude, then switch to another account. The switcher saves the fresh sign-in on the way out.

### Something else went wrong

The switcher writes a log to `%LOCALAPPDATA%\ClaudeAccountSwitcher\switcher.log`. Please include the relevant lines when you open an issue. The log contains account names and times. It doesn't contain tokens.

## FAQ

### Can I use two Claude accounts on one Windows PC?

Yes. The Claude desktop app signs in to one account at a time, and this switcher swaps between saved accounts in a few seconds.

### Can both accounts be open at the same time?

No. The desktop app runs as one window with one sign-in. To use a second account at the same time, open it in a browser at claude.ai.

### Does this work for the Claude Code CLI?

No. This switcher is for the desktop app, including its Code tab. For the command-line `claude` tool, look at [claude-swap](https://github.com/realiti4/claude-swap).

### Is there a version for Mac?

This one is Windows only. On macOS, [claude-account-switcher](https://github.com/Symbioose/claude-account-switcher) does a similar job from the menu bar.

### Will a Claude update break it?

It might. The switcher depends on where the desktop app stores its sign-in, and Anthropic can change that in any update. If a switch fails after an update, please open an issue.

### Is this made by Anthropic?

No. This is an unofficial community tool. Anthropic hasn't reviewed or endorsed it. Claude is a trademark of Anthropic.

## For developers

The switcher has three files:

- `ClaudeAccountSwitcher.Core.ps1` holds the logic that saves, clears and restores a sign-in. It has no UI.
- `ClaudeAccountSwitcher.ps1` is the tray icon and menu, built with Windows Forms.
- `Start-ClaudeAccountSwitcher.vbs` starts the tray icon without a console window.

Run the tests with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Core.ps1
```

The tests use a fake Claude folder in your temp directory and never touch your real Claude data. To run the tray icon against test data, set `CLAUDE_SWITCHER_DATA` to a fake Claude folder and `CLAUDE_SWITCHER_HOME` to a scratch folder before starting `ClaudeAccountSwitcher.ps1`.

Pull requests are welcome. Please run the tests first.

## License

MIT. See [LICENSE](LICENSE).
