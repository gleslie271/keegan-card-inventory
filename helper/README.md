# Local Claude helper (testing only)

Lets the card stand app read card photos with Claude Code on a Windows computer, using your Claude plan instead of an API key.

1. Install Claude Code and sign in once (run `claude` in a terminal).
2. Put `Start Claude helper.bat` and `claude-helper.ps1` in the same folder, for example `E:\Keegans Inventory App\helper`.
3. Double-click `Start Claude helper.bat` and keep the window open.
4. In the app on the same computer: Settings > Test with Claude on this computer > turn it on.

Limits: it listens only on `http://localhost:8787` and only answers the card stand app, so it works in a browser on that computer, not on a phone. Each scan uses your Claude plan's usage. No keys or passwords are stored in these files.
