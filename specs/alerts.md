# Alerts

Status: the code and the settings are tested. **No channel has been tested live.** (See BACKLOG.)

- A plugin is on when its `[plugins.<name>]` section exists in the Engine TOML file.
- Plugins: email, Telegram, webhook, ntfy, Slack, Discord.
- For each new Incident, the Dispatcher sends one alert to every enabled plugin.
- A plugin that fails should not stop the others or the detection. (unchecked live)

## Telegram

- `AUTOANGEL_TELEGRAM_BOT_TOKEN` and `AUTOANGEL_TELEGRAM_CHAT_ID` turn it on with no file. Both are needed. If one is missing, the Engine refuses to start and names the field.
- `AUTOANGEL_TELEGRAM_FEEDBACK_BUTTONS=false` removes the "mute" and "this was normal" buttons.
- A variable overrides the same setting in the file.
- With buttons on, the plugin polls Telegram for presses. (unchecked live)
