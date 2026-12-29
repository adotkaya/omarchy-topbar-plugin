# Omarchy Center Hub

A unified center-bar clock and dashboard popup plugin for the [Omarchy](https://omarchy.org/) shell (`adot.center-hub`).

![Omarchy Center Hub](preview.png)

## Features

- **Day & Time Clock** in the center of the bar (automatically follows `omarchy region formats` / `LC_TIME`, falling back to Omarchy's display language; right-click to cycle formats, middle-click for timezone menu).
- **One-Click Unified Popup:**
  - **Quick Controls:** Stay Awake (idle lock toggle), Screen Recording, Night Light, Do Not Disturb, and Reminders — with active indicator lights and subtle animations.
  - **Weather & World Clock:** On-demand Open-Meteo current conditions + 3-day forecast (click the weather card to search/change city or reset to auto location) and clickable World Clocks (click any city to edit people tags or change/remove the city, or click `+` to add a new city; persisted to `shell.json`, zero background polling).
  - **Music (MPRIS):** Album art, track/artist info, transport controls, and player switcher.
  - **Calendar:** Month grid with ISO week numbers, year progress bar, and scroll/keyboard navigation.
  - **Notifications:** Recent notification history with per-item dismiss and Clear All.

## Installation

```bash
cp -r . ~/.config/omarchy/plugins/adot.center-hub
omarchy-shell shell rescanPlugins
omarchy plugin enable adot.center-hub --section center
```

## Locale

The clock and calendar automatically resolve their locale in this order:
1. Optional `"locale"` setting on the `adot.center-hub` entry in `~/.config/omarchy/shell.json` (e.g. `"locale": "tr_TR"`)
2. System `LC_TIME` (set via `omarchy region formats`)
3. Omarchy's display language (`I18n.formatLocale`)

## Removal

```bash
omarchy plugin disable adot.center-hub
rm -rf ~/.config/omarchy/plugins/adot.center-hub
omarchy-shell shell rescanPlugins
```

## Dependencies

- Built-in Omarchy / Quickshell services (`omarchy-shell`, `Quickshell.Services.Mpris`, `omarchy-toggle-idle`, `omarchy-weather-location`, `omarchy-reminder`, `omarchy-capture-screenrecording`)
- `curl` (used on demand when opening the popup or searching for a city via Open-Meteo / `geo.omarchy.org`)

## License

MIT — see [LICENSE](LICENSE).

