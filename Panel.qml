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
  property bool editingWeather: false
  readonly property string openMeteoUserAgent: "omarchy-shell (+https://github.com/omacom/omarchy)"

  // ---- World Clock state (offsets probed only on open, cached 5m)
  readonly property var defaultWorldCities: [
    { name: "Izmir", zone: "Europe/Istanbul", people: ["Adotkaya"] },
    { name: "London", zone: "Europe/London", people: [] },
    { name: "Dubai", zone: "Asia/Dubai", people: [] },
    { name: "Tokyo", zone: "Asia/Tokyo", people: [] },
    { name: "Los Angeles", zone: "America/Los_Angeles", people: [] }
  ]
  readonly property var worldCities: {
    var cfg = setting("cities", null)
    return (Array.isArray(cfg) && cfg.length > 0) ? cfg : defaultWorldCities
  }
  property var tzOffsets: ({})
  property bool tzOffsetsLoaded: false
  property double lastTzFetchMs: 0
  // -2 = closed, -1 = adding new city, >= 0 = editing city at index
  property int editingWorldIndex: -2
  readonly property var worldClockRows: Model.formatWorldClocks(
    worldCities, tzOffsets, clock.date.getTime(), -(new Date().getTimezoneOffset())
  )
  readonly property bool hasAnyPeople: {
    for (var i = 0; i < worldClockRows.length; i++) {
      if (worldClockRows[i].peopleText !== "") return true
    }
    return false
  }

  // ---- Shared inline geocoding search (only active when user types)
  property string geoSearchMode: ""
  property var geoSuggestions: []
  property string geoPendingQuery: ""
  property string geoActiveQuery: ""

  // ---- Notifications state (read-only view of history.json; never mutates shared file)
  readonly property int maxHttpBytes: 65536
  readonly property int maxHistoryBytes: 262144
  readonly property string historyPath: Quickshell.env("HOME") + "/.local/state/omarchy/notifications/history.json"
  property var rawHistory: []
  property var dismissedKeys: ({})
  readonly property var visibleHistory: {
    var out = []
    for (var i = 0; i < rawHistory.length; i++) {
      var entry = rawHistory[i]
      if (!dismissedKeys[notifEntryKey(entry)]) out.push(entry)
    }
    return out
  }
  readonly property var recentNotifications: visibleHistory.slice(0, 6)

  function boundedCurlCommand(timeoutSecs, userAgent, url, maxBytes) {
    var cap = Number(maxBytes) > 0 ? Number(maxBytes) : root.maxHttpBytes
    return [
      "bash", "-c",
      'set -o pipefail; curl -fsS --max-time "$1" --max-filesize "$2" -A "$3" "$4" | head -c "$5"',
      "bash", String(timeoutSecs), String(cap), String(userAgent), String(url), String(cap + 1)
    ]
  }

  function open() {
    refresh()
    root.controller.show()
  }

  function close() {
    cancelEditingWeather()
    cancelEditingWorld()
    root.controller.hide()
  }

  function persistSettings(values) {
    var entry = { id: root.moduleName }
    for (var existing in root.settings) if (existing !== "id") entry[existing] = root.settings[existing]
    for (var key in values) {
      if (values[key] === undefined) delete entry[key]
      else entry[key] = values[key]
    }
    root.settings = entry
    if (root.hostWidget && "settings" in root.hostWidget) root.hostWidget.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function scheduleGeoSearch(mode, query) {
    var q = String(query || "").trim()
    geoSearchMode = mode
    if (q.length < 2) {
      geoSuggestions = []
      geoDebounce.stop()
      return
    }
    geoPendingQuery = q
    geoDebounce.restart()
  }

  function runGeoSearch() {
    if (geoPendingQuery.length < 2 || geoSearchProc.running) return
    geoActiveQuery = geoPendingQuery
    var url = "https://geocoding-api.open-meteo.com/v1/search?name="
      + encodeURIComponent(geoActiveQuery) + "&count=5&language=en&format=json"
    geoSearchProc.resetState()
    geoSearchProc.command = root.boundedCurlCommand(5, root.openMeteoUserAgent, url, root.maxHttpBytes)
    geoSearchProc.running = true
  }

  function startEditingWeather() {
    cancelEditingWorld()
    editingWeather = true
    geoSearchMode = "weather"
    geoSuggestions = []
    Qt.callLater(function() {
      var f = panel.loadedContent ? panel.loadedContent.weatherSearchField : null
      if (!f) return
      f.text = ""
      f.forceActiveFocus()
    })
  }

  function cancelEditingWeather() {
    editingWeather = false
    if (geoSearchMode === "weather") {
      geoSearchMode = ""
      geoSuggestions = []
      geoDebounce.stop()
    }
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }

  function pickWeatherCity(item) {
    if (!item) return
    var args = ["omarchy-weather-location", "--set", item.name, item.latitude + "," + item.longitude]
    if (item.country) args = args.concat(["--country", item.country])
    weatherSaveProc.command = args
    weatherSaveProc.running = true
    weatherLocationName = item.name
    weatherLat = item.latitude
    weatherLon = item.longitude
    lastWeatherFetchMs = 0
    cancelEditingWeather()
    fetchWeatherIfStale()
  }

  function useAutoWeatherLocation() {
    weatherSaveProc.command = ["omarchy-weather-location", "--clear"]
    weatherSaveProc.running = true
    weatherLocationName = ""
    weatherLat = NaN
    weatherLon = NaN
    geoTried = false
    weatherData = null
    lastWeatherFetchMs = 0
    cancelEditingWeather()
    fetchWeatherIfStale()
  }

  function startEditingWorldCity(index) {
    cancelEditingWeather()
    editingWorldIndex = index
    geoSearchMode = "world"
    geoSuggestions = []
    Qt.callLater(function() {
      var c = panel.loadedContent
      if (!c) return
      var pf = c.worldPeopleField
      var cf = c.worldCityField
      if (pf && index >= 0 && index < worldCities.length) {
        pf.text = Model.formatPeopleLine(worldCities[index].people)
        pf.selectAll()
        pf.forceActiveFocus()
      }
      if (cf) cf.text = ""
    })
  }

  function startAddingWorldCity() {
    cancelEditingWeather()
    editingWorldIndex = -1
    geoSearchMode = "world"
    geoSuggestions = []
    Qt.callLater(function() {
      var c = panel.loadedContent
      if (!c) return
      if (c.worldCityField) {
        c.worldCityField.text = ""
        c.worldCityField.forceActiveFocus()
      }
    })
  }

  function cancelEditingWorld() {
    editingWorldIndex = -2
    if (geoSearchMode === "world") {
      geoSearchMode = ""
      geoSuggestions = []
      geoDebounce.stop()
    }
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }

  function saveWorldPeople() {
    if (editingWorldIndex < 0 || editingWorldIndex >= worldCities.length) return
    var c = panel.loadedContent
    var pf = c ? c.worldPeopleField : null
    if (!pf) return
    var next = []
    for (var i = 0; i < worldCities.length; i++) {
      var item = Object.assign({}, worldCities[i])
      if (i === editingWorldIndex) item.people = Model.parsePeopleInput(pf.text)
      next.push(item)
    }
    persistSettings({ cities: next })
    cancelEditingWorld()
  }

  function pickWorldCity(item) {
    if (!item || !item.zone) return
    var next = []
    for (var i = 0; i < worldCities.length; i++) next.push(Object.assign({}, worldCities[i]))
    if (editingWorldIndex === -1) {
      next.push({ name: item.name, zone: item.zone, people: [] })
    } else if (editingWorldIndex >= 0 && editingWorldIndex < next.length) {
      next[editingWorldIndex] = {
        name: item.name,
        zone: item.zone,
        people: Array.isArray(next[editingWorldIndex].people) ? next[editingWorldIndex].people : []
      }
    }
    persistSettings({ cities: next })
    tzOffsetsLoaded = false
    lastTzFetchMs = 0
    cancelEditingWorld()
    fetchTzIfStale()
  }

  function removeWorldCity(index) {
    if (worldCities.length <= 1 || index < 0 || index >= worldCities.length) return
    var next = []
    for (var i = 0; i < worldCities.length; i++) {
      if (i !== index) next.push(Object.assign({}, worldCities[i]))
    }
    persistSettings({ cities: next })
    cancelEditingWorld()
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
      loadHistory()
    }
  }

  function loadHistory() {
    if (!root.bar || historyReadProc.running) return
    historyReadProc.resetState()
    historyReadProc.command = [
      "bash", "-c",
      'f="$1"; cap="$2"; [ -f "$f" ] || { printf "[]"; exit 0; }; sz=$(wc -c < "$f" 2>/dev/null) || exit 1; if [ "$sz" -gt "$cap" ]; then exit 2; fi; head -c "$((cap + 1))" "$f"',
      "bash", root.historyPath, String(root.maxHistoryBytes)
    ]
    historyReadProc.running = true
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
        geoFallbackProc.resetState()
        geoFallbackProc.command = root.boundedCurlCommand(4, root.openMeteoUserAgent, "https://geo.omarchy.org/", root.maxHttpBytes)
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
    weatherProc.resetState()
    weatherProc.command = root.boundedCurlCommand(5, root.openMeteoUserAgent, url, root.maxHttpBytes)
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

  function notifEntryKey(entry) {
    if (!entry || typeof entry !== "object") return ""
    if (entry.key) return String(entry.key)
    return String(entry.ts || "") + "|" + String(entry.summary || "")
  }

  function dismissNotification(entry) {
    var k = notifEntryKey(entry)
    if (!k) return
    var next = {}
    var keys = Object.keys(dismissedKeys)
    var start = Math.max(0, keys.length - 199)
    for (var i = start; i < keys.length; i++) next[keys[i]] = true
    next[k] = true
    dismissedKeys = next
  }

  function clearAllNotifications() {
    var next = {}
    var keys = Object.keys(dismissedKeys)
    var start = Math.max(0, keys.length - 180)
    for (var i = start; i < keys.length; i++) next[keys[i]] = true
    for (var j = 0; j < rawHistory.length; j++) {
      var k = notifEntryKey(rawHistory[j])
      if (k) next[k] = true
    }
    dismissedKeys = next
    Quickshell.execDetached(["omarchy-shell", "notifications", "dismissAll"])
  }

  function parseHistoryJson(rawText) {
    var text = String(rawText || "")
    if (text.length > root.maxHistoryBytes) {
      rawHistory = []
      return
    }
    text = text.trim()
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

  Process {
    id: historyReadProc
    property string pendingOutput: ""
    property bool streamDone: false
    property bool procDone: false
    property int procExitCode: -1
    function resetState() {
      pendingOutput = ""
      streamDone = false
      procDone = false
      procExitCode = -1
    }
    function finish() {
      if (!streamDone || !procDone) return
      var raw = pendingOutput
      pendingOutput = ""
      if (procExitCode === 0 && raw.length <= root.maxHistoryBytes)
        root.parseHistoryJson(raw)
      else
        root.rawHistory = []
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        historyReadProc.pendingOutput = String(text || "")
        historyReadProc.streamDone = true
        historyReadProc.finish()
      }
    }
    onExited: function(exitCode) {
      procExitCode = exitCode
      procDone = true
      finish()
    }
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
    property string pendingOutput: ""
    property bool streamDone: false
    property bool procDone: false
    property int procExitCode: -1
    function resetState() {
      pendingOutput = ""
      streamDone = false
      procDone = false
      procExitCode = -1
    }
    function finish() {
      if (!streamDone || !procDone) return
      var raw = pendingOutput
      pendingOutput = ""
      if (procExitCode === 0 && raw.length > 0 && raw.length <= root.maxHttpBytes) {
        root.parseWeatherLocation(raw)
        if (!isNaN(root.weatherLat) && !isNaN(root.weatherLon)) root.fetchWeatherIfStale()
        else root.weatherLoading = false
      } else {
        if (isNaN(root.weatherLat)) root.weatherLoading = false
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        geoFallbackProc.pendingOutput = String(text || "")
        geoFallbackProc.streamDone = true
        geoFallbackProc.finish()
      }
    }
    onExited: function(exitCode) {
      procExitCode = exitCode
      procDone = true
      finish()
    }
  }

  Process {
    id: weatherProc
    property string pendingOutput: ""
    property bool streamDone: false
    property bool procDone: false
    property int procExitCode: -1
    function resetState() {
      pendingOutput = ""
      streamDone = false
      procDone = false
      procExitCode = -1
    }
    function finish() {
      if (!streamDone || !procDone) return
      var raw = pendingOutput
      pendingOutput = ""
      root.weatherLoading = false
      if (procExitCode !== 0 || raw.length === 0 || raw.length > root.maxHttpBytes) return
      var parsed = Model.parseWeatherResponse(raw)
      if (parsed) {
        root.weatherData = parsed
        root.lastWeatherFetchMs = Date.now()
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        weatherProc.pendingOutput = String(text || "")
        weatherProc.streamDone = true
        weatherProc.finish()
      }
    }
    onExited: function(exitCode) {
      procExitCode = exitCode
      procDone = true
      finish()
    }
  }

  Process {
    id: weatherSaveProc
  }

  Timer {
    id: geoDebounce
    interval: 300
    onTriggered: root.runGeoSearch()
  }

  Process {
    id: geoSearchProc
    property string pendingOutput: ""
    property bool streamDone: false
    property bool procDone: false
    property int procExitCode: -1
    function resetState() {
      pendingOutput = ""
      streamDone = false
      procDone = false
      procExitCode = -1
    }
    function finish() {
      if (!streamDone || !procDone) return
      var raw = pendingOutput
      pendingOutput = ""
      if (procExitCode === 0 && raw.length > 0 && raw.length <= root.maxHttpBytes && (root.editingWeather || root.editingWorldIndex >= -1))
        root.geoSuggestions = Model.parseGeocodingResults(raw)
      else if (procExitCode !== 0 || (!root.editingWeather && root.editingWorldIndex < -1))
        root.geoSuggestions = []
      if (root.geoPendingQuery !== root.geoActiveQuery && (root.editingWeather || root.editingWorldIndex >= -1))
        Qt.callLater(root.runGeoSearch)
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        geoSearchProc.pendingOutput = String(text || "")
        geoSearchProc.streamDone = true
        geoSearchProc.finish()
      }
    }
    onExited: function(exitCode) {
      procExitCode = exitCode
      procDone = true
      finish()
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
      property alias weatherSearchField: weatherSearchField
      property alias worldPeopleField: worldPeopleField
      property alias worldCityField: worldCityField
      implicitHeight: hubColumn.implicitHeight
      anchors.fill: parent
      blocked: root.editingWeather || root.editingWorldIndex >= -1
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

            // Weather strip (clickable to change city)
            BorderSurface {
              id: weatherCard
              width: parent.width
              height: Style.space(62)
              radius: Style.spacing.labelGap
              color: root.editingWeather
                ? Style.selectedFillFor(root.contentForeground, Commons.Color.accent)
                : (weatherMouse.containsMouse ? Style.hoverFillFor(root.contentForeground, Commons.Color.accent) : Style.normalFillFor(root.contentForeground, Commons.Color.accent))
              borderSpec: Border.controlSpec(root.editingWeather ? "selected" : "normal", root.contentForeground, Commons.Color.accent)

              MouseArea {
                id: weatherMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.editingWeather ? root.cancelEditingWeather() : root.startEditingWeather()

                PanelToolTip {
                  visible: weatherMouse.containsMouse && !root.editingWeather
                  text: strings.t("weather.clickToChange")
                  fontFamily: root.contentFontFamily
                }
              }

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

            // Inline Weather location editor
            BorderSurface {
              visible: root.editingWeather
              width: parent.width
              height: weatherEditCol.implicitHeight + Style.space(14)
              radius: Style.spacing.labelGap
              color: Style.normalFillFor(root.contentForeground, Commons.Color.accent)
              borderSpec: Border.controlSpec("selected", root.contentForeground, Commons.Color.accent)

              Column {
                id: weatherEditCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(7)
                spacing: Style.space(6)

                Row {
                  width: parent.width
                  spacing: Style.space(6)

                  TextField {
                    id: weatherSearchField
                    width: parent.width - weatherAutoBtn.width - weatherCancelBtn.width - Style.space(12)
                    placeholderText: strings.t("weather.searchCity")
                    foreground: root.contentForeground
                    font.family: root.contentFontFamily
                    onTextChanged: if (root.editingWeather) root.scheduleGeoSearch("weather", text)
                    Keys.onPressed: function(event) {
                      if (event.key === Qt.Key_Escape) {
                        root.cancelEditingWeather()
                        event.accepted = true
                      } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && root.geoSuggestions.length > 0) {
                        root.pickWeatherCity(root.geoSuggestions[0])
                        event.accepted = true
                      }
                    }
                  }

                  PanelActionButton {
                    id: weatherAutoBtn
                    anchors.verticalCenter: parent.verticalCenter
                    iconText: "\udb80\udda4"
                    tooltipText: strings.t("weather.useAuto")
                    foreground: root.contentForeground
                    fontFamily: root.contentFontFamily
                    onClicked: root.useAutoWeatherLocation()
                  }

                  PanelActionButton {
                    id: weatherCancelBtn
                    anchors.verticalCenter: parent.verticalCenter
                    iconText: "✕"
                    fontSize: Style.font.caption
                    tooltipText: strings.t("world.cancel")
                    foreground: root.contentForeground
                    fontFamily: root.contentFontFamily
                    onClicked: root.cancelEditingWeather()
                  }
                }

                Column {
                  visible: root.geoSearchMode === "weather" && root.geoSuggestions.length > 0
                  width: parent.width
                  spacing: Style.space(2)

                  Repeater {
                    model: root.geoSearchMode === "weather" ? root.geoSuggestions : []

                    BorderSurface {
                      required property var modelData
                      width: parent.width
                      height: Style.space(28)
                      radius: Style.spacing.labelGap
                      color: wSugMouse.containsMouse ? Style.hoverFillFor(root.contentForeground, Commons.Color.accent) : "transparent"
                      borderSpec: Border.none()

                      Row {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Style.space(8)
                        anchors.rightMargin: Style.space(8)
                        spacing: Style.space(6)

                        Text {
                          textFormat: Text.PlainText
                          text: modelData.name
                          color: root.contentForeground
                          font.family: root.contentFontFamily
                          font.pixelSize: Style.font.bodySmall
                          font.bold: true
                        }
                        Text {
                          textFormat: Text.PlainText
                          text: modelData.detail
                          color: Qt.darker(root.contentForeground, 1.5)
                          font.family: root.contentFontFamily
                          font.pixelSize: Style.font.caption
                          elide: Text.ElideRight
                        }
                      }

                      MouseArea {
                        id: wSugMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.pickWeatherCity(modelData)
                      }
                    }
                  }
                }
              }
            }

            // World Clocks header + add button
            Item {
              width: parent.width
              height: Math.max(worldTitleTxt.implicitHeight, addCityBtn.implicitHeight)

              Text {
                id: worldTitleTxt
                textFormat: Text.PlainText
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("world.title").toUpperCase()
                color: Qt.darker(root.contentForeground, 1.5)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1
                font.bold: true
              }

              PanelActionButton {
                id: addCityBtn
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                iconText: "+"
                fontSize: Style.font.body
                tooltipText: strings.t("world.addCity")
                foreground: root.contentForeground
                fontFamily: root.contentFontFamily
                onClicked: root.editingWorldIndex === -1 ? root.cancelEditingWorld() : root.startAddingWorldCity()
              }
            }

            // World Clocks grid (clickable tiles)
            Flow {
              id: worldRow
              width: parent.width
              spacing: Style.space(6)
              readonly property int cols: Math.min(5, Math.max(1, root.worldClockRows.length))
              readonly property real tileW: Math.floor((width - spacing * (cols - 1)) / cols)

              Repeater {
                model: root.worldClockRows

                BorderSurface {
                  id: worldTile
                  required property var modelData
                  required property int index
                  readonly property bool isEditing: root.editingWorldIndex === index

                  width: worldRow.tileW
                  height: root.hasAnyPeople ? Style.space(58) : Style.space(46)
                  radius: Style.spacing.labelGap
                  color: worldTile.isEditing
                    ? Style.selectedFillFor(root.contentForeground, Commons.Color.accent)
                    : (worldTileMouse.containsMouse ? Style.hoverFillFor(root.contentForeground, Commons.Color.accent) : Style.normalFillFor(root.contentForeground, Commons.Color.accent))
                  borderSpec: Border.controlSpec(worldTile.isEditing ? "selected" : "normal", root.contentForeground, Commons.Color.accent)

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

                    Text {
                      visible: modelData.peopleText !== ""
                      textFormat: Text.PlainText
                      anchors.horizontalCenter: parent.horizontalCenter
                      width: parent.width
                      horizontalAlignment: Text.AlignHCenter
                      elide: Text.ElideRight
                      text: modelData.peopleText
                      color: Commons.Color.accent
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }

                  MouseArea {
                    id: worldTileMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: worldTile.isEditing ? root.cancelEditingWorld() : root.startEditingWorldCity(worldTile.index)

                    PanelToolTip {
                      visible: worldTileMouse.containsMouse && !worldTile.isEditing
                      text: strings.t("world.clickToEdit")
                      fontFamily: root.contentFontFamily
                    }
                  }
                }
              }
            }

            // Inline World Clock editor (edit people / change city / add city)
            BorderSurface {
              visible: root.editingWorldIndex >= -1
              width: parent.width
              height: worldEditCol.implicitHeight + Style.space(14)
              radius: Style.spacing.labelGap
              color: Style.normalFillFor(root.contentForeground, Commons.Color.accent)
              borderSpec: Border.controlSpec("selected", root.contentForeground, Commons.Color.accent)

              Column {
                id: worldEditCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(7)
                spacing: Style.space(6)

                Row {
                  visible: root.editingWorldIndex >= 0
                  width: parent.width
                  spacing: Style.space(6)

                  TextField {
                    id: worldPeopleField
                    width: parent.width - savePeopleBtn.width - (removeCityBtn.visible ? removeCityBtn.width + Style.space(6) : 0) - cancelWorldBtn.width - Style.space(12)
                    placeholderText: strings.t("world.peoplePlaceholder")
                    foreground: root.contentForeground
                    font.family: root.contentFontFamily
                    Keys.onPressed: function(event) {
                      if (event.key === Qt.Key_Escape) {
                        root.cancelEditingWorld()
                        event.accepted = true
                      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        root.saveWorldPeople()
                        event.accepted = true
                      }
                    }
                  }

                  Button {
                    id: savePeopleBtn
                    anchors.verticalCenter: parent.verticalCenter
                    text: strings.t("world.save")
                    foreground: root.contentForeground
                    horizontalPadding: Style.space(8)
                    verticalPadding: Style.space(4)
                    onClicked: root.saveWorldPeople()
                  }

                  PanelActionButton {
                    id: removeCityBtn
                    visible: root.worldCities.length > 1
                    anchors.verticalCenter: parent.verticalCenter
                    iconText: "\udb82\ude79"
                    tooltipText: strings.t("world.remove")
                    foreground: root.contentForeground
                    fontFamily: root.contentFontFamily
                    onClicked: root.removeWorldCity(root.editingWorldIndex)
                  }

                  PanelActionButton {
                    id: cancelWorldBtn
                    anchors.verticalCenter: parent.verticalCenter
                    iconText: "✕"
                    fontSize: Style.font.caption
                    tooltipText: strings.t("world.cancel")
                    foreground: root.contentForeground
                    fontFamily: root.contentFontFamily
                    onClicked: root.cancelEditingWorld()
                  }
                }

                Row {
                  width: parent.width
                  spacing: Style.space(6)

                  TextField {
                    id: worldCityField
                    width: root.editingWorldIndex === -1 ? (parent.width - cancelAddBtn.width - Style.space(6)) : parent.width
                    placeholderText: strings.t("world.searchCity")
                    foreground: root.contentForeground
                    font.family: root.contentFontFamily
                    onTextChanged: if (root.editingWorldIndex >= -1) root.scheduleGeoSearch("world", text)
                    Keys.onPressed: function(event) {
                      if (event.key === Qt.Key_Escape) {
                        root.cancelEditingWorld()
                        event.accepted = true
                      } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && root.geoSuggestions.length > 0) {
                        root.pickWorldCity(root.geoSuggestions[0])
                        event.accepted = true
                      }
                    }
                  }

                  PanelActionButton {
                    id: cancelAddBtn
                    visible: root.editingWorldIndex === -1
                    anchors.verticalCenter: parent.verticalCenter
                    iconText: "✕"
                    fontSize: Style.font.caption
                    tooltipText: strings.t("world.cancel")
                    foreground: root.contentForeground
                    fontFamily: root.contentFontFamily
                    onClicked: root.cancelEditingWorld()
                  }
                }

                Column {
                  visible: root.geoSearchMode === "world" && root.geoSuggestions.length > 0
                  width: parent.width
                  spacing: Style.space(2)

                  Repeater {
                    model: root.geoSearchMode === "world" ? root.geoSuggestions : []

                    BorderSurface {
                      required property var modelData
                      width: parent.width
                      height: Style.space(28)
                      radius: Style.spacing.labelGap
                      color: cSugMouse.containsMouse ? Style.hoverFillFor(root.contentForeground, Commons.Color.accent) : "transparent"
                      borderSpec: Border.none()

                      Row {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Style.space(8)
                        anchors.rightMargin: Style.space(8)
                        spacing: Style.space(6)

                        Text {
                          textFormat: Text.PlainText
                          text: modelData.name
                          color: root.contentForeground
                          font.family: root.contentFontFamily
                          font.pixelSize: Style.font.bodySmall
                          font.bold: true
                        }
                        Text {
                          textFormat: Text.PlainText
                          text: modelData.detail
                          color: Qt.darker(root.contentForeground, 1.5)
                          font.family: root.contentFontFamily
                          font.pixelSize: Style.font.caption
                          elide: Text.ElideRight
                        }
                      }

                      MouseArea {
                        id: cSugMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.pickWorldCity(modelData)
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
                  + (root.visibleHistory.length > 0 ? " (" + root.visibleHistory.length + ")" : "")
                color: Qt.darker(root.contentForeground, 1.5)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1
                font.bold: true
              }

              Button {
                id: clearBtn
                visible: root.visibleHistory.length > 0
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
                    onClicked: root.dismissNotification(notifRow.modelData)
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
