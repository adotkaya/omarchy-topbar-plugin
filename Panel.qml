import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "adot.center-hub"
  ipcTarget: "adot.center-hub"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property color contentForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family

  // ---- Quick controls state (driven by omarchy-shell IPC + CLI)
  property bool stayAwake: false
  property bool nightLightOn: false
  property bool dndOn: false
  property bool screenRecording: false
  property int reminderCount: 0

  // ---- Media state (direct MPRIS)
  property string selectedPlayerKey: ""
  function mprisKey(p) {
    return p ? String(p.dbusName || p.identity || p.desktopEntry || "") : ""
  }
  readonly property var sourcePlayers: {
    var list = Mpris.players ? Mpris.players.values : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var p = list[i]
      if (p && (p.trackTitle || p.trackArtist || p.isPlaying)) out.push(p)
    }
    return out
  }
  readonly property var activePlayer: {
    if (sourcePlayers.length === 0) return null
    if (selectedPlayerKey !== "") {
      for (var i = 0; i < sourcePlayers.length; i++) {
        if (mprisKey(sourcePlayers[i]) === selectedPlayerKey) return sourcePlayers[i]
      }
    }
    for (var j = 0; j < sourcePlayers.length; j++) {
      if (sourcePlayers[j].isPlaying) return sourcePlayers[j]
    }
    return sourcePlayers[0]
  }
  readonly property bool hasMedia: activePlayer !== null && (!!activePlayer.trackTitle || !!activePlayer.trackArtist)
  readonly property string trackTitle: activePlayer ? String(activePlayer.trackTitle || "") : ""
  readonly property string trackArtist: activePlayer ? String(activePlayer.trackArtist || "") : ""
  readonly property string trackArtUrl: activePlayer && activePlayer.trackArtUrl ? String(activePlayer.trackArtUrl) : ""

  // ---- Calendar state
  readonly property string resolvedLocaleName: Model.resolveLocaleName(setting("locale", ""), Quickshell.env("LC_TIME"), Commons.I18n.formatLocale)
  readonly property var displayLocale: Qt.locale(resolvedLocaleName)
  property date today: new Date()
  readonly property string todayKey: Model.keyForDate(today)
  property int viewYear: today.getFullYear()
  property int viewMonth: today.getMonth()
  property real wheelAccumulator: 0
  readonly property date viewDate: new Date(viewYear, viewMonth, 1, 12)
  readonly property bool viewingCurrentMonth: viewYear === today.getFullYear() && viewMonth === today.getMonth()
  readonly property int weekStart: 1
  readonly property var weekdays: Model.weekdayOrder(weekStart)
  readonly property var weeks: Model.monthGrid(viewYear, viewMonth, weekStart, todayKey)
  readonly property real yearDone: Model.yearProgress(today.getFullYear(), today.getMonth(), today.getDate())
  readonly property int yearDonePercent: Model.yearProgressPercent(today.getFullYear(), today.getMonth(), today.getDate())
  readonly property string monthYearLabel: displayLocale.standaloneMonthName(viewMonth, Locale.LongFormat).toUpperCase()
    + " " + viewDate.toLocaleDateString(displayLocale, "yyyy")
  readonly property string todayHeroLabel: today.toLocaleDateString(displayLocale, "d MMMM yyyy")

  readonly property int cellWidth: Style.space(52)
  readonly property int cellHeight: Style.space(30)
  readonly property int cellSpacing: Style.space(2)
  readonly property int weekColumnWidth: Style.space(28)
  readonly property int gutterWidth: Style.space(12)

  // ---- Weather state (fetched only on open, cached 15m)
  property string weatherLocationName: ""
  property real weatherLat: NaN
  property real weatherLon: NaN
  property bool geoTried: false
  property var weatherData: null
  property bool weatherLoading: false
  property double lastWeatherFetchMs: 0
  readonly property string openMeteoUserAgent: "omarchy-shell (+https://github.com/omacom/omarchy)"

  // ---- World Clock state (offsets probed only on open, cached 5m)
  readonly property var defaultWorldCities: [
    { name: "Izmir", zone: "Europe/Istanbul" },
    { name: "London", zone: "Europe/London" },
    { name: "Dubai", zone: "Asia/Dubai" },
    { name: "Tokyo", zone: "Asia/Tokyo" },
    { name: "Los Angeles", zone: "America/Los_Angeles" }
  ]
  readonly property var worldCities: {
    var cfg = setting("cities", null)
    return (Array.isArray(cfg) && cfg.length > 0) ? cfg : defaultWorldCities
  }
  property var tzOffsets: ({})
  property bool tzOffsetsLoaded: false
  property double lastTzFetchMs: 0
  readonly property var worldClockRows: Model.formatWorldClocks(
    worldCities, tzOffsets, clock.date.getTime(), -(new Date().getTimezoneOffset())
  )

  // ---- Notifications state
  property var rawHistory: []
  readonly property var recentNotifications: rawHistory.slice(0, 6)

  function open() {
    refresh()
    root.controller.show()
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function refresh() {
    root.today = new Date()
    root.goToToday()
    refreshStatus()
  }

  function resync() {
    clock.resync()
    refreshStatus()
  }

  function refreshStatus() {
    if (root.bar) {
      if (!idleStatusProc.running) idleStatusProc.running = true
      if (!nlStatusProc.running) nlStatusProc.running = true
      if (!dndStatusProc.running) dndStatusProc.running = true
      if (!recStatusProc.running) recStatusProc.running = true
      if (!reminderProc.running) reminderProc.running = true
      fetchWeatherIfStale()
      fetchTzIfStale()
    }
    historyFile.reload()
  }

  function parseWeatherLocation(rawText) {
    var text = String(rawText || "").trim()
    if (!text) return
    try {
      var parsed = JSON.parse(text)
      if (!parsed || typeof parsed !== "object") return
      var lat = parseFloat(String(parsed.latitude))
      var lon = parseFloat(String(parsed.longitude))
      if (isFinite(lat) && isFinite(lon)) {
        root.weatherLocationName = String(parsed.name || "")
        root.weatherLat = lat
        root.weatherLon = lon
      }
    } catch (e) {}
  }

  function fetchWeatherIfStale() {
    var now = Date.now()
    if (root.weatherData && (now - root.lastWeatherFetchMs) < 15 * 60 * 1000) return
    if (isNaN(root.weatherLat) || isNaN(root.weatherLon)) {
      if (!root.geoTried && !geoFallbackProc.running) {
        root.geoTried = true
        root.weatherLoading = true
        geoFallbackProc.running = true
      }
      return
    }
    if (weatherProc.running) return
    root.weatherLoading = true
    var url = "https://api.open-meteo.com/v1/forecast"
      + "?latitude=" + encodeURIComponent(String(root.weatherLat))
      + "&longitude=" + encodeURIComponent(String(root.weatherLon))
      + "&current=temperature_2m,apparent_temperature,weather_code,is_day"
      + "&daily=weather_code,temperature_2m_max,temperature_2m_min"
      + "&forecast_days=4&timezone=auto"
    weatherProc.command = ["curl", "-fsS", "--max-time", "5", "-A", root.openMeteoUserAgent, url]
    weatherProc.running = true
  }

  function fetchTzIfStale() {
    var now = Date.now()
    if (root.tzOffsetsLoaded && (now - root.lastTzFetchMs) < 5 * 60 * 1000) return
    if (tzProbeProc.running) return
    var zones = []
    for (var i = 0; i < root.worldCities.length; i++) {
      var z = root.worldCities[i] && root.worldCities[i].zone ? String(root.worldCities[i].zone) : ""
      if (z !== "" && zones.indexOf(z) < 0) zones.push(z)
    }
    if (zones.length === 0) return
    tzProbeProc.command = ["bash", "-c", 'for z in "$@"; do printf "%s\\t%s\\n" "$z" "$(TZ="$z" date +%z)"; done', "bash"].concat(zones)
    tzProbeProc.running = true
  }

  function forecastWeekday(dateStr) {
    var parts = String(dateStr || "").split("-")
    if (parts.length !== 3) return ""
    var d = new Date(parseInt(parts[0], 10), parseInt(parts[1], 10) - 1, parseInt(parts[2], 10), 12)
    return String(displayLocale.standaloneDayName(d.getDay(), Locale.ShortFormat))
  }

  function goToToday() {
    root.viewYear = today.getFullYear()
    root.viewMonth = today.getMonth()
  }

  function moveMonth(delta) {
    var next = Model.stepMonth(viewYear, viewMonth, delta)
    root.viewYear = next.year
    root.viewMonth = next.month
  }

  function moveYear(delta) {
    moveMonth(delta * 12)
  }

  function weekdayLabel(weekday) {
    return String(displayLocale.dayName(weekday, Locale.ShortFormat)).toUpperCase()
  }

  function formatNotifTime(ts) {
    var n = Number(ts)
    if (!isFinite(n) || n <= 0) return ""
    return new Date(n * 1000).toLocaleTimeString(displayLocale, "HH:mm")
  }

  function dismissNotification(index) {
    if (!rawHistory || index < 0 || index >= rawHistory.length) return
    var next = rawHistory.slice()
    next.splice(index, 1)
    rawHistory = next
    historyFile.setText(JSON.stringify(next))
  }

  function clearAllNotifications() {
    rawHistory = []
    historyFile.setText("[]")
    Quickshell.execDetached(["omarchy-shell", "notifications", "dismissAll"])
  }

  function parseHistoryJson(rawText) {
    var text = String(rawText || "").trim()
    if (!text) {
      rawHistory = []
      return
    }
    try {
      var parsed = JSON.parse(text)
      if (Array.isArray(parsed)) {
        var clean = []
        for (var i = 0; i < parsed.length && clean.length < 20; i++) {
          if (parsed[i] && typeof parsed[i] === "object") clean.push(parsed[i])
        }
        rawHistory = clean
      } else {
        rawHistory = []
      }
    } catch (e) {
      rawHistory = []
    }
  }

  WallClock {
    id: clock
    onDateChanged: {
      if (Model.keyForDate(clock.date) === String(root.todayKey)) return
      var followToday = root.viewingCurrentMonth
      root.today = clock.date
      if (followToday) root.goToToday()
    }
  }

  FileView {
    id: historyFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy/notifications/history.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parseHistoryJson(text())
    onLoadFailed: root.rawHistory = []
  }

  FileView {
    id: weatherLocationFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy/settings/weather.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.parseWeatherLocation(text())
      root.lastWeatherFetchMs = 0
      if (root.opened) root.fetchWeatherIfStale()
    }
    onLoadFailed: {}
  }

  Process {
    id: geoFallbackProc
    command: ["curl", "-fsS", "--max-time", "4", "https://geo.omarchy.org/"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.parseWeatherLocation(text)
        if (!isNaN(root.weatherLat) && !isNaN(root.weatherLon)) root.fetchWeatherIfStale()
        else root.weatherLoading = false
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 && isNaN(root.weatherLat)) root.weatherLoading = false
    }
  }

  Process {
    id: weatherProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.weatherLoading = false
        var parsed = Model.parseWeatherResponse(text)
        if (parsed) {
          root.weatherData = parsed
          root.lastWeatherFetchMs = Date.now()
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) root.weatherLoading = false
    }
  }

  Process {
    id: tzProbeProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseTzOffsets(text)
        if (Object.keys(parsed).length > 0) {
          root.tzOffsets = parsed
          root.tzOffsetsLoaded = true
          root.lastTzFetchMs = Date.now()
        }
      }
    }
  }

  Process {
    id: idleStatusProc
    command: ["omarchy-shell", "idle", "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(text || "{}"))
          root.stayAwake = (parsed.stayAwake === true)
        } catch (e) {}
      }
    }
  }

  Process {
    id: idleToggleProc
    command: ["omarchy-toggle-idle", "toggle"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var out = String(text || "").trim()
        if (out === "disabled") root.stayAwake = true
        else if (out === "enabled") root.stayAwake = false
      }
    }
  }

  Process {
    id: nlStatusProc
    command: ["omarchy-shell", "nightlight", "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(text || "{}"))
          root.nightLightOn = (parsed.enabled === true)
        } catch (e) {}
      }
    }
  }

  Process {
    id: nlToggleProc
    command: ["omarchy-shell", "nightlight", "toggle"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var out = String(text || "").trim()
        if (out === "enabled") root.nightLightOn = true
        else if (out === "disabled") root.nightLightOn = false
      }
    }
  }

  Process {
    id: dndStatusProc
    command: ["omarchy-shell", "notifications", "isDnd"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.dndOn = (String(text || "").trim() === "on")
      }
    }
  }

  Process {
    id: dndToggleProc
    command: ["omarchy-shell", "notifications", "toggleDnd"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.dndOn = (String(text || "").trim() === "on")
      }
    }
  }

  Process {
    id: recStatusProc
    command: ["omarchy-capture-screenrecording", "--status"]
    onExited: function(exitCode) {
      root.screenRecording = (exitCode === 0)
    }
  }

  Process {
    id: reminderProc
    command: ["omarchy-reminder", "show", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(text || "{}"))
          root.reminderCount = Number(parsed.count || 0)
        } catch (e) {
          root.reminderCount = 0
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) root.reminderCount = 0
    }
  }

  component QuickTile: BorderSurface {
    id: tileRoot
    property bool tileActive: false
    property string tileIcon: ""
    property string tileLabel: ""
    property int badgeCount: 0
    signal clicked()

    height: Style.space(58)
    radius: Style.spacing.labelGap
    scale: tileMouse.pressed ? 0.96 : 1.0
    color: tileRoot.tileActive
      ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
      : (tileMouse.containsMouse ? Style.hoverFillFor(root.contentForeground, Commons.Color.accent) : "transparent")
    borderSpec: tileRoot.tileActive
      ? Border.controlSpec("selected", root.contentForeground, Commons.Color.accent)
      : Border.controlSpec("normal", root.contentForeground, Commons.Color.accent)

    Behavior on scale {
      NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
    }
    Behavior on color {
      ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
    }

    // Glowing status light in top-right corner
    Item {
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.margins: Style.space(6)
      width: Style.space(10)
      height: Style.space(10)

      Rectangle {
        id: lightHalo
        anchors.centerIn: parent
        width: Style.space(10)
        height: Style.space(10)
        radius: width / 2
        color: Commons.Color.accent
        visible: tileRoot.tileActive
        opacity: 0.4

        SequentialAnimation on opacity {
          running: tileRoot.tileActive && panel.visible && !Style.reduceMotion
          loops: Animation.Infinite
          NumberAnimation { from: 0.25; to: 0.65; duration: Style.duration(900); easing.type: Easing.OutCubic }
          NumberAnimation { from: 0.65; to: 0.25; duration: Style.duration(900); easing.type: Easing.OutCubic }
        }
      }

      Rectangle {
        anchors.centerIn: parent
        width: Style.space(6)
        height: Style.space(6)
        radius: width / 2
        color: tileRoot.tileActive
          ? Commons.Color.accent
          : Qt.rgba(root.contentForeground.r, root.contentForeground.g, root.contentForeground.b, 0.18)

        Behavior on color {
          ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
        }
      }
    }

    Column {
      anchors.centerIn: parent
      spacing: Style.space(3)
      width: parent.width - Style.space(8)

      Text {
        textFormat: Text.PlainText
        anchors.horizontalCenter: parent.horizontalCenter
        text: tileRoot.tileIcon + (tileRoot.badgeCount > 0 ? " " + tileRoot.badgeCount : "")
        color: tileRoot.tileActive
          ? Commons.Color.accent
          : root.contentForeground
        font.family: root.contentFontFamily
        font.pixelSize: Style.font.subtitle

        Behavior on color {
          ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
        }
      }

      Text {
        textFormat: Text.PlainText
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        text: tileRoot.tileLabel
        color: tileRoot.tileActive
          ? root.contentForeground
          : Qt.darker(root.contentForeground, 1.35)
        font.family: root.contentFontFamily
        font.pixelSize: Style.font.caption
        font.bold: tileRoot.tileActive

        Behavior on color {
          ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
        }
      }
    }

    // Bottom illuminated bar
    Rectangle {
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Style.space(3)
      anchors.horizontalCenter: parent.horizontalCenter
      height: Style.space(2)
      radius: 1
      color: Commons.Color.accent
      width: tileRoot.tileActive ? Math.round(tileRoot.width * 0.55) : 0
      opacity: tileRoot.tileActive ? 1.0 : 0.0

      Behavior on width {
        NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic }
      }
      Behavior on opacity {
        NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
      }
    }

    MouseArea {
      id: tileMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: tileRoot.clicked()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(520))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      implicitHeight: hubColumn.implicitHeight
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (dx !== 0) root.moveMonth(dx)
        if (dy !== 0) root.moveYear(dy)
      }
      onActivateRequested: root.goToToday()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: hubScroll
        anchors.fill: parent
        contentWidth: hubColumn.width
        contentHeight: hubColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
          id: hubColumn
          width: Math.max(hubScroll.width, gridColumn.width)
          spacing: Style.space(12)

          // ================================================================
          // 1. QUICK CONTROLS (Hidden hover indicators in one place)
          // ================================================================
          Column {
            width: parent.width
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: strings.t("controls.title").toUpperCase()
              color: Qt.darker(root.contentForeground, 1.5)
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.caption
              font.letterSpacing: 1
              font.bold: true
            }

            Row {
              id: quickRow
              width: parent.width
              spacing: Style.space(6)
              readonly property real tileW: Math.floor((width - spacing * 4) / 5)

              QuickTile {
                width: quickRow.tileW
                tileActive: root.stayAwake
                tileIcon: "\uef59"
                tileLabel: strings.t("controls.stayAwake")
                onClicked: {
                  root.stayAwake = !root.stayAwake
                  if (!idleToggleProc.running) idleToggleProc.running = true
                }
              }

              QuickTile {
                width: quickRow.tileW
                tileActive: root.screenRecording
                tileIcon: "\udb83\udec2"
                tileLabel: root.screenRecording ? strings.t("controls.recording") : strings.t("controls.screenRecord")
                onClicked: {
                  if (root.bar) {
                    if (root.screenRecording) {
                      root.bar.run("omarchy-capture-screenrecording --stop-recording")
                      root.screenRecording = false
                    } else {
                      root.close()
                      root.bar.run("omarchy-menu toggle trigger.capture.screenrecord")
                    }
                  }
                }
              }

              QuickTile {
                width: quickRow.tileW
                tileActive: root.nightLightOn
                tileIcon: "\udb81\udd0e"
                tileLabel: strings.t("controls.nightLight")
                onClicked: {
                  root.nightLightOn = !root.nightLightOn
                  if (!nlToggleProc.running) nlToggleProc.running = true
                }
              }

              QuickTile {
                width: quickRow.tileW
                tileActive: root.dndOn
                tileIcon: "\udb80\udc9b"
                tileLabel: strings.t("controls.dnd")
                onClicked: {
                  root.dndOn = !root.dndOn
                  if (!dndToggleProc.running) dndToggleProc.running = true
                }
              }

              QuickTile {
                width: quickRow.tileW
                tileActive: root.reminderCount > 0
                tileIcon: "\udb82\udc8c"
                tileLabel: strings.t("controls.reminders")
                badgeCount: root.reminderCount
                onClicked: {
                  root.close()
                  if (root.reminderCount > 0) Quickshell.execDetached(["omarchy-reminder", "show"])
                  else Quickshell.execDetached(["omarchy-reminder", "-i"])
                }
              }
            }
          }

          PanelSeparator { foreground: root.contentForeground }

          // ================================================================
          // 2. WEATHER & WORLD CLOCK (On-demand, zero background polling)
          // ================================================================
          Column {
            width: parent.width
            spacing: Style.space(8)

            // Weather strip
            BorderSurface {
              width: parent.width
              height: Style.space(62)
              radius: Style.spacing.labelGap
              color: Style.normalFillFor(root.contentForeground, Commons.Color.accent)
              borderSpec: Border.controlSpec("normal", root.contentForeground, Commons.Color.accent)

              Text {
                visible: !root.weatherData
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: root.weatherLoading ? strings.t("weather.loading") : strings.t("weather.unavailable")
                color: Qt.darker(root.contentForeground, 1.5)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Item {
                visible: !!root.weatherData
                anchors.fill: parent
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)

                Row {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(10)

                  Text {
                    textFormat: Text.PlainText
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.weatherData ? Model.weatherIconForWmo(root.weatherData.code, root.weatherData.isDay) : ""
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.displayLarge
                  }

                  Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(1)

                    Row {
                      spacing: Style.space(6)
                      Text {
                        textFormat: Text.PlainText
                        text: root.weatherData ? (root.weatherData.temp + "°C") : ""
                        color: root.contentForeground
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.title
                        font.bold: true
                      }
                      Text {
                        textFormat: Text.PlainText
                        anchors.baseline: parent.children[0].baseline
                        text: root.weatherLocationName
                        color: Qt.darker(root.contentForeground, 1.35)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.bodySmall
                        visible: text !== ""
                      }
                    }

                    Text {
                      textFormat: Text.PlainText
                      text: root.weatherData ? strings.t("weather.feelsLike").arg(root.weatherData.feelsLike + "°C") : ""
                      color: Qt.darker(root.contentForeground, 1.55)
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }
                }

                Row {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(12)

                  Repeater {
                    model: root.weatherData ? root.weatherData.days : []

                    Column {
                      required property var modelData
                      spacing: Style.space(2)
                      width: Style.space(44)

                      Text {
                        textFormat: Text.PlainText
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.forecastWeekday(modelData.date)
                        color: Qt.darker(root.contentForeground, 1.5)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.caption
                      }

                      Text {
                        textFormat: Text.PlainText
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: Model.weatherIconForWmo(modelData.code, true)
                        color: root.contentForeground
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.body
                      }

                      Text {
                        textFormat: Text.PlainText
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: modelData.max + "°/" + modelData.min + "°"
                        color: Qt.darker(root.contentForeground, 1.3)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }
                }
              }
            }

            // World Clocks row
            Row {
              id: worldRow
              width: parent.width
              spacing: Style.space(6)
              readonly property int cityCount: Math.max(1, root.worldClockRows.length)
              readonly property real tileW: Math.floor((width - spacing * (cityCount - 1)) / cityCount)

              Repeater {
                model: root.worldClockRows

                BorderSurface {
                  required property var modelData
                  width: worldRow.tileW
                  height: Style.space(46)
                  radius: Style.spacing.labelGap
                  color: Style.normalFillFor(root.contentForeground, Commons.Color.accent)
                  borderSpec: Border.controlSpec("normal", root.contentForeground, Commons.Color.accent)

                  Column {
                    anchors.centerIn: parent
                    width: parent.width - Style.space(8)
                    spacing: Style.space(2)

                    Row {
                      anchors.horizontalCenter: parent.horizontalCenter
                      spacing: Style.space(3)

                      Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.isDay ? "\udb81\udda8" : "\udb81\udd94"
                        color: modelData.isDay ? "#E5C736" : Qt.darker(root.contentForeground, 1.45)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.caption
                      }

                      Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.name
                        color: Qt.darker(root.contentForeground, 1.35)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, worldRow.tileW - Style.space(24))
                      }
                    }

                    Row {
                      anchors.horizontalCenter: parent.horizontalCenter
                      spacing: Style.space(4)

                      Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.time
                        color: root.contentForeground
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                      }

                      Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        visible: modelData.deltaLabel !== ""
                        text: modelData.deltaLabel
                        color: Qt.darker(root.contentForeground, 1.6)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }
                }
              }
            }
          }

          PanelSeparator { foreground: root.contentForeground }

          // ================================================================
          // 3. MUSIC (MPRIS)
          // ================================================================
          Column {
            width: parent.width
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: strings.t("music.title").toUpperCase()
              color: Qt.darker(root.contentForeground, 1.5)
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.caption
              font.letterSpacing: 1
              font.bold: true
            }

            BorderSurface {
              width: parent.width
              height: root.hasMedia ? Style.space(62) : Style.space(38)
              radius: Style.spacing.labelGap
              color: Style.normalFillFor(root.contentForeground, Commons.Color.accent)
              borderSpec: Border.controlSpec("normal", root.contentForeground, Commons.Color.accent)

              Text {
                visible: !root.hasMedia
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: strings.t("music.nothingPlaying")
                color: Qt.darker(root.contentForeground, 1.5)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Item {
                visible: root.hasMedia
                anchors.fill: parent
                anchors.margins: Style.space(7)

                BorderSurface {
                  id: artBox
                  width: Style.space(48)
                  height: Style.space(48)
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  radius: Style.spacing.labelGap
                  color: "transparent"
                  borderSpec: Border.controlSpec("normal", root.contentForeground, Commons.Color.accent)

                  SizedImage {
                    id: albumArt
                    anchors.fill: parent
                    anchors.margins: Style.space(1)
                    crop: true
                    cache: false
                    url: panel.visible && root.trackArtUrl !== "" ? root.trackArtUrl : ""
                    visible: String(url) !== ""
                  }

                  Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    visible: albumArt.status !== Image.Ready
                    text: "\udb81\udf5a"
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.display
                  }
                }

                Row {
                  id: transportRow
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(4)
                  LayoutMirroring.enabled: false
                  LayoutMirroring.childrenInherit: true

                  Button {
                    iconText: "\udb81\udcae"
                    foreground: root.contentForeground
                    horizontalPadding: Style.spacing.controlPaddingX
                    verticalPadding: Style.spacing.controlPaddingY
                    tooltipText: strings.t("music.previous")
                    enabled: !!root.activePlayer && !!root.activePlayer.canGoPrevious
                    opacity: enabled ? 1.0 : 0.4
                    onClicked: if (root.activePlayer) root.activePlayer.previous()
                  }

                  Button {
                    iconText: root.activePlayer && root.activePlayer.isPlaying ? "\udb80\udfe4" : "\udb81\udc0a"
                    foreground: root.contentForeground
                    horizontalPadding: Style.spacing.controlPaddingX
                    verticalPadding: Style.spacing.controlPaddingY
                    tooltipText: strings.t("music.playPause")
                    enabled: !!root.activePlayer && (!!root.activePlayer.canTogglePlaying || !!root.activePlayer.canPlay || !!root.activePlayer.canPause)
                    opacity: enabled ? 1.0 : 0.4
                    onClicked: {
                      if (!root.activePlayer) return
                      if (root.activePlayer.canTogglePlaying) root.activePlayer.togglePlaying()
                      else if (root.activePlayer.isPlaying) root.activePlayer.pause()
                      else root.activePlayer.play()
                    }
                  }

                  Button {
                    iconText: "\udb81\udcad"
                    foreground: root.contentForeground
                    horizontalPadding: Style.spacing.controlPaddingX
                    verticalPadding: Style.spacing.controlPaddingY
                    tooltipText: strings.t("music.next")
                    enabled: !!root.activePlayer && !!root.activePlayer.canGoNext
                    opacity: enabled ? 1.0 : 0.4
                    onClicked: if (root.activePlayer) root.activePlayer.next()
                  }
                }

                Column {
                  anchors.left: artBox.right
                  anchors.right: transportRow.left
                  anchors.leftMargin: Style.space(10)
                  anchors.rightMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(2)

                  Text {
                    textFormat: Text.PlainText
                    text: root.trackTitle
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                    elide: Text.ElideRight
                    width: parent.width
                  }

                  Text {
                    textFormat: Text.PlainText
                    text: root.trackArtist
                    color: Qt.darker(root.contentForeground, 1.35)
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                    width: parent.width
                    visible: text !== ""
                  }
                }
              }
            }

            // Player switcher pills when multiple MPRIS players exist
            Flow {
              visible: root.sourcePlayers.length > 1
              width: parent.width
              spacing: Style.space(4)

              Repeater {
                model: root.sourcePlayers

                BorderSurface {
                  id: playerChip
                  required property var modelData
                  readonly property bool selected: root.activePlayer && modelData
                    && root.mprisKey(root.activePlayer) === root.mprisKey(modelData)
                  readonly property string chipName: modelData
                    ? String(modelData.identity || modelData.desktopEntry || modelData.trackTitle || "Player")
                    : "Player"

                  width: chipText.implicitWidth + Style.space(14)
                  height: Style.space(22)
                  radius: Style.spacing.labelGap
                  color: selected ? Style.selectedFillFor(root.contentForeground, Commons.Color.accent) : "transparent"
                  borderSpec: Border.controlSpec(selected ? "selected" : "normal", root.contentForeground, Commons.Color.accent)

                  Text {
                    id: chipText
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: playerChip.chipName
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                  }

                  MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.selectedPlayerKey = root.mprisKey(playerChip.modelData)
                  }
                }
              }
            }
          }

          PanelSeparator { foreground: root.contentForeground }

          // ================================================================
          // 3. CALENDAR (Turkish)
          // ================================================================
          Column {
            width: parent.width
            spacing: Style.space(8)

            // Header: Today's Turkish date + month navigation
            Item {
              width: parent.width
              height: Math.max(todayBtn.implicitHeight, monthNavRow.implicitHeight)

              Row {
                id: todayBtn
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(6)

                Text {
                  textFormat: Text.PlainText
                  anchors.verticalCenter: parent.verticalCenter
                  text: "\udb80\udced"
                  color: todayMouse.containsMouse && !root.viewingCurrentMonth
                    ? Style.hoverStateColor(root.contentForeground, Commons.Color.accent)
                    : root.contentForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.title
                }

                Text {
                  textFormat: Text.PlainText
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.todayHeroLabel
                  color: todayMouse.containsMouse && !root.viewingCurrentMonth
                    ? Style.hoverStateColor(root.contentForeground, Commons.Color.accent)
                    : root.contentForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.subtitle
                  font.bold: true
                }
              }

              MouseArea {
                id: todayMouse
                x: todayBtn.x
                y: todayBtn.y
                width: todayBtn.width
                height: todayBtn.height
                enabled: !root.viewingCurrentMonth
                hoverEnabled: enabled
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.goToToday()

                PanelToolTip {
                  visible: todayMouse.containsMouse && !root.viewingCurrentMonth
                  text: strings.t("calendar.backToToday")
                  fontFamily: root.contentFontFamily
                }
              }

              Row {
                id: monthNavRow
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(4)

                PanelActionButton {
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "\udb80\udd41"
                  tooltipText: strings.t("calendar.previousMonth")
                  foreground: root.contentForeground
                  fontFamily: root.contentFontFamily
                  onClicked: root.moveMonth(-1)
                }

                Text {
                  textFormat: Text.PlainText
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(126)
                  horizontalAlignment: Text.AlignHCenter
                  text: root.monthYearLabel
                  color: Qt.darker(root.contentForeground, 1.35)
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.letterSpacing: 1
                }

                PanelActionButton {
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "\udb80\udd42"
                  tooltipText: strings.t("calendar.nextMonth")
                  foreground: root.contentForeground
                  fontFamily: root.contentFontFamily
                  onClicked: root.moveMonth(1)
                }
              }
            }

            // Year progress bar
            Item {
              width: parent.width
              height: Math.max(yearLabel.implicitHeight, Style.space(10))

              Text {
                id: yearLabel
                textFormat: Text.PlainText
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: String(root.today.getFullYear())
                color: Qt.darker(root.contentForeground, 1.5)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1
              }

              Text {
                id: yearPercent
                textFormat: Text.PlainText
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: root.yearDonePercent + "%"
                color: root.contentForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.caption
              }

              Rectangle {
                anchors.left: yearLabel.right
                anchors.right: yearPercent.left
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                height: Style.space(5)
                radius: Style.cornerRadius > 0 ? height / 2 : 0
                color: Qt.rgba(root.contentForeground.r, root.contentForeground.g, root.contentForeground.b, 0.12)

                Rectangle {
                  width: Math.round(parent.width * root.yearDone)
                  height: parent.height
                  radius: parent.radius
                  color: Style.selectedStateColor(root.contentForeground, Commons.Color.accent)

                  Behavior on width { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
                }
              }
            }

            // Month grid
            Item {
              width: parent.width
              height: gridColumn.implicitHeight

              WheelHandler {
                onWheel: function(event) {
                  var wheel = Util.wheelSteps(root.wheelAccumulator, event.angleDelta.y)
                  root.wheelAccumulator = wheel.remainder
                  if (wheel.steps !== 0) root.moveMonth(-wheel.steps)
                }
              }

              Column {
                id: gridColumn
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Style.space(2)

                Row {
                  id: headerRow
                  spacing: root.cellSpacing

                  Text {
                    textFormat: Text.PlainText
                    width: root.weekColumnWidth
                    height: Style.space(16)
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: strings.t("calendar.weekShort")
                    color: Qt.darker(root.contentForeground, 1.9)
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                    font.letterSpacing: 1
                    font.bold: true
                  }

                  Item {
                    width: root.gutterWidth
                    height: Style.space(16)
                  }

                  Repeater {
                    model: root.weekdays

                    Text {
                      textFormat: Text.PlainText
                      required property var modelData
                      width: root.cellWidth
                      height: Style.space(16)
                      horizontalAlignment: Text.AlignHCenter
                      verticalAlignment: Text.AlignVCenter
                      text: root.weekdayLabel(modelData)
                      color: Qt.darker(root.contentForeground, 1.5)
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.caption
                      font.letterSpacing: 1
                      font.bold: true
                    }
                  }
                }

                Repeater {
                  model: root.weeks

                  Row {
                    required property var modelData
                    spacing: root.cellSpacing

                    Text {
                      textFormat: Text.PlainText
                      width: root.weekColumnWidth
                      height: root.cellHeight
                      horizontalAlignment: Text.AlignHCenter
                      verticalAlignment: Text.AlignVCenter
                      text: String(modelData.week)
                      color: Qt.darker(root.contentForeground, 1.9)
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.caption
                    }

                    Item {
                      width: root.gutterWidth
                      height: root.cellHeight
                    }

                    Repeater {
                      model: modelData.days

                      Rectangle {
                        required property var modelData

                        width: root.cellWidth
                        height: root.cellHeight
                        radius: Style.cornerRadius
                        color: "transparent"
                        border.width: modelData.today ? Style.spacing.hairline : 0
                        border.color: Style.normalBorderFor(root.contentForeground, Commons.Color.accent)

                        Text {
                          textFormat: Text.PlainText
                          anchors.centerIn: parent
                          text: String(modelData.day)
                          color: modelData.inMonth
                            ? (modelData.weekend ? Qt.darker(root.contentForeground, 1.45) : root.contentForeground)
                            : Qt.darker(root.contentForeground, 2.2)
                          font.family: root.contentFontFamily
                          font.pixelSize: Style.font.bodySmall
                          font.bold: modelData.today
                        }
                      }
                    }
                  }
                }
              }

              Rectangle {
                readonly property real gutterOffset: root.weekColumnWidth + root.cellSpacing + Math.round((root.gutterWidth - width) / 2)
                x: gridColumn.x + gutterOffset
                y: gridColumn.y + headerRow.height + gridColumn.spacing
                width: Style.spacing.hairline
                height: gridColumn.height - headerRow.height - gridColumn.spacing
                color: root.contentForeground
                opacity: 0.1
              }
            }
          }

          PanelSeparator { foreground: root.contentForeground }

          // ================================================================
          // 4. NOTIFICATIONS
          // ================================================================
          Column {
            width: parent.width
            spacing: Style.space(6)

            Item {
              width: parent.width
              height: Math.max(notifTitle.implicitHeight, clearBtn.implicitHeight)

              Text {
                id: notifTitle
                textFormat: Text.PlainText
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("notifications.title").toUpperCase()
                  + (root.rawHistory.length > 0 ? " (" + root.rawHistory.length + ")" : "")
                color: Qt.darker(root.contentForeground, 1.5)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1
                font.bold: true
              }

              Button {
                id: clearBtn
                visible: root.rawHistory.length > 0
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("notifications.clear")
                foreground: root.contentForeground
                horizontalPadding: Style.space(8)
                verticalPadding: Style.space(3)
                onClicked: root.clearAllNotifications()
              }
            }

            BorderSurface {
              visible: root.recentNotifications.length === 0
              width: parent.width
              height: Style.space(36)
              radius: Style.spacing.labelGap
              color: Style.normalFillFor(root.contentForeground, Commons.Color.accent)
              borderSpec: Border.controlSpec("normal", root.contentForeground, Commons.Color.accent)

              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: strings.t("notifications.empty")
                color: Qt.darker(root.contentForeground, 1.5)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.bodySmall
              }
            }

            Column {
              visible: root.recentNotifications.length > 0
              width: parent.width
              spacing: Style.space(4)

              Repeater {
                model: root.recentNotifications

                BorderSurface {
                  id: notifRow
                  required property var modelData
                  required property int index

                  readonly property string appLabel: String(modelData.source || modelData.app || "")
                  readonly property string timeLabel: root.formatNotifTime(modelData.ts)
                  readonly property string summaryText: String(modelData.summary || "")
                  readonly property string bodyText: String(modelData.body || "").replace(/\s+/g, " ").trim()

                  width: parent.width
                  height: notifInner.implicitHeight + Style.space(12)
                  radius: Style.spacing.labelGap
                  color: Style.normalFillFor(root.contentForeground, Commons.Color.accent)
                  borderSpec: Border.controlSpec("normal", root.contentForeground, Commons.Color.accent)

                  Column {
                    id: notifInner
                    anchors.left: parent.left
                    anchors.right: dismissNotifBtn.left
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(6)
                    spacing: Style.space(2)

                    Row {
                      width: parent.width
                      spacing: Style.space(6)

                      Text {
                        textFormat: Text.PlainText
                        visible: notifRow.appLabel !== ""
                        text: notifRow.appLabel
                        color: Qt.darker(root.contentForeground, 1.5)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.caption
                      }

                      Text {
                        textFormat: Text.PlainText
                        visible: notifRow.timeLabel !== ""
                        text: notifRow.timeLabel
                        color: Qt.darker(root.contentForeground, 1.8)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }

                    Text {
                      textFormat: Text.PlainText
                      visible: notifRow.summaryText !== ""
                      text: notifRow.summaryText
                      color: root.contentForeground
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                      elide: Text.ElideRight
                      width: parent.width
                    }

                    Text {
                      textFormat: Text.PlainText
                      visible: notifRow.bodyText !== ""
                      text: notifRow.bodyText
                      color: Qt.darker(root.contentForeground, 1.35)
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                      width: parent.width
                    }
                  }

                  PanelActionButton {
                    id: dismissNotifBtn
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(4)
                    anchors.verticalCenter: parent.verticalCenter
                    iconText: "✕"
                    fontSize: Style.font.caption
                    tooltipText: strings.t("notifications.dismiss")
                    foreground: root.contentForeground
                    fontFamily: root.contentFontFamily
                    onClicked: root.dismissNotification(notifRow.index)
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
