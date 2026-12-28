# Omarchy Center Hub

A unified center-bar clock and dashboard popup plugin for the [Omarchy](https://omarchy.org/) shell (`adot.center-hub`).

## Features

- **Day & Time Clock** in the center of the bar (currently configured with `tr_TR` locale; right-click to cycle formats, middle-click for timezone menu).
- **One-Click Unified Popup:**
  - **Quick Controls:** Stay Awake (idle lock toggle), Screen Recording, Night Light, Do Not Disturb, and Reminders — with active indicator lights and subtle animations.
  - **Music (MPRIS):** Album art, track/artist info, transport controls, and player switcher.
  - **Calendar:** Month grid with ISO week numbers, year progress bar, and scroll/keyboard navigation.
  - **Notifications:** Recent notification history with per-item dismiss and Clear All.

## Installation

```bash
cp -r . ~/.config/omarchy/plugins/adot.center-hub
omarchy-shell shell rescanPlugins
omarchy plugin enable adot.center-hub --section center
```

## Notes

- To make the clock and calendar follow the system's Omarchy language setting instead of `tr_TR`, replace `Qt.locale("tr_TR")` with `Qt.locale(I18n.formatLocale)` in `BarWidget.qml` and `Qt.locale(Commons.I18n.formatLocale)` in `Panel.qml`.
