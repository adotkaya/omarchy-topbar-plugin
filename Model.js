var MS_PER_DAY = 86400000
var WEEKDAY_NAMES = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

var CLOCK_FORMATS = [
  "dddd HH:mm",
  "ddd d MMM HH:mm",
  "dddd d MMMM HH:mm",
  "dddd HH:mm:ss",
  "HH:mm",
  "d MMMM 'W'ww yyyy",
  "yyyy-MM-dd HH:mm"
]

var VERTICAL_CLOCK_FORMATS = [
  "HH\n—\nmm",
  "dd\nMMM\n'W'ww\n''yy",
  "HH\nmm"
]

function clockNeedsSeconds(format) {
  var text = String(format === undefined || format === null ? "" : format)
  return /s/.test(text.replace(/'[^']*'?/g, ""))
}

function clockFormats(vertical) {
  return vertical ? VERTICAL_CLOCK_FORMATS.slice() : CLOCK_FORMATS.slice()
}

function clockFormatRing(configured, configuredAlt, presets) {
  var ring = []
  var candidates = (presets || []).concat([configuredAlt, configured])
  for (var i = 0; i < candidates.length; i++) {
    var format = String(candidates[i] === undefined || candidates[i] === null ? "" : candidates[i])
    if (format === "" || ring.indexOf(format) !== -1) continue
    ring.push(format)
  }
  return ring.length > 0 ? ring : ["dddd HH:mm"]
}

function nextClockFormat(ring, current) {
  if (!ring || ring.length === 0) return ""
  var index = ring.indexOf(String(current === undefined || current === null ? "" : current))
  return ring[(index + 1) % ring.length]
}

function isoWeekLiteral(year, month, day) {
  return pad2(isoWeek(year, month, day))
}

function pad2(value) {
  var n = Number(value)
  return (n < 10 ? "0" : "") + n
}

function dateKey(year, month, day) {
  return year + "-" + pad2(Number(month) + 1) + "-" + pad2(day)
}

function keyForDate(date) {
  return dateKey(date.getFullYear(), date.getMonth(), date.getDate())
}

function coerceWeekStart(value) {
  if (value === undefined || value === null) return null
  if (typeof value === "number")
    return isFinite(value) ? ((Math.round(value) % 7) + 7) % 7 : null

  var text = String(value).replace(/^\s+|\s+$/g, "").toLowerCase()
  if (text === "") return null

  for (var i = 0; i < WEEKDAY_NAMES.length; i++)
    if (WEEKDAY_NAMES[i] === text || WEEKDAY_NAMES[i].substr(0, 3) === text) return i

  var parsed = parseInt(text, 10)
  return isFinite(parsed) ? ((parsed % 7) + 7) % 7 : null
}

function normalizedWeekStart(value, fallback) {
  var configured = coerceWeekStart(value)
  if (configured !== null) return configured
  var fallbackStart = coerceWeekStart(fallback)
  return fallbackStart === null ? 1 : fallbackStart
}

function toggledWeekStart(index) {
  return normalizedWeekStart(index, 1) === 1 ? 0 : 1
}

function weekdayOrder(weekStart) {
  var start = normalizedWeekStart(weekStart, 1)
  var out = []
  for (var i = 0; i < 7; i++) out.push((start + i) % 7)
  return out
}

function isoWeek(year, month, day) {
  var date = new Date(Date.UTC(year, month, day))
  var weekday = date.getUTCDay() || 7
  date.setUTCDate(date.getUTCDate() + 4 - weekday)
  var yearStart = new Date(Date.UTC(date.getUTCFullYear(), 0, 1))
  return Math.ceil(((date.getTime() - yearStart.getTime()) / MS_PER_DAY + 1) / 7)
}

function dayOfYear(year, month, day) {
  return Math.round((Date.UTC(year, month, day) - Date.UTC(year, 0, 1)) / MS_PER_DAY) + 1
}

function daysInYear(year) {
  return dayOfYear(year, 11, 31)
}

function yearProgress(year, month, day) {
  var total = daysInYear(year)
  if (total <= 0) return 0
  return Math.max(0, Math.min(1, (dayOfYear(year, month, day) - 1) / total))
}

function yearProgressPercent(year, month, day) {
  return Math.round(yearProgress(year, month, day) * 100)
}

function monthGrid(year, month, weekStart, todayKey) {
  var start = normalizedWeekStart(weekStart, 1)
  var leading = (new Date(Date.UTC(year, month, 1)).getUTCDay() - start + 7) % 7
  var cursor = new Date(Date.UTC(year, month, 1 - leading))
  var today = String(todayKey || "")
  var weeks = []

  for (var w = 0; w < 6; w++) {
    var days = []
    var thursday = null
    for (var d = 0; d < 7; d++) {
      var cellYear = cursor.getUTCFullYear()
      var cellMonth = cursor.getUTCMonth()
      var cellDay = cursor.getUTCDate()
      var weekday = cursor.getUTCDay()
      var key = dateKey(cellYear, cellMonth, cellDay)
      if (weekday === 4) thursday = { year: cellYear, month: cellMonth, day: cellDay }
      days.push({
        key: key,
        year: cellYear,
        month: cellMonth,
        day: cellDay,
        weekday: weekday,
        inMonth: cellMonth === month && cellYear === year,
        weekend: weekday === 0 || weekday === 6,
        today: key === today
      })
      cursor.setUTCDate(cursor.getUTCDate() + 1)
    }
    var anchor = thursday || days[0]
    weeks.push({
      week: isoWeek(anchor.year, anchor.month, anchor.day),
      days: days
    })
  }
  return weeks
}

function msUntilNextTick(nowMs, step) {
  return step - nowMs % step
}

function stepMonth(year, month, delta) {
  var target = new Date(Date.UTC(year, Number(month) + Number(delta), 1))
  return { year: target.getUTCFullYear(), month: target.getUTCMonth() }
}

function resolveLocaleName(configured, lcTime, fallback) {
  var custom = String(configured === undefined || configured === null ? "" : configured).trim()
  if (custom !== "") return custom
  var sys = String(lcTime === undefined || lcTime === null ? "" : lcTime).trim()
  if (sys !== "" && sys !== "C" && sys !== "POSIX") {
    var base = sys.split(".")[0].split("@")[0].trim()
    if (base !== "" && base !== "C" && base !== "POSIX") return base
  }
  var fb = String(fallback === undefined || fallback === null ? "" : fallback).trim()
  return fb !== "" ? fb : "en-US"
}

function weatherIconForWmo(code, isDay) {
  var c = Number(code)
  var day = isDay !== false && isDay !== 0
  if (c === 0) return day ? "\udb81\udda8" : "\udb81\udd94"
  if (c === 1 || c === 2) return day ? "\udb81\udd95" : "\udb81\udd90"
  if (c === 3) return "\udb81\udd90"
  if (c === 45 || c === 48) return "\udb81\udd91"
  if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) return "\udb81\udd97"
  if ((c >= 71 && c <= 77) || c === 85 || c === 86) return "\udb81\udd98"
  if (c >= 95 && c <= 99) return "\udb81\udd93"
  return "\udb81\udd90"
}

function parseWeatherResponse(rawText) {
  var text = String(rawText || "").trim()
  if (!text) return null
  try {
    var data = JSON.parse(text)
    if (!data || !data.current) return null
    var cur = data.current
    var days = []
    if (data.daily && Array.isArray(data.daily.time)) {
      var times = data.daily.time
      var codes = data.daily.weather_code || []
      var maxes = data.daily.temperature_2m_max || []
      var mins = data.daily.temperature_2m_min || []
      // Skip index 0 (today) and keep next 3 days
      for (var i = 1; i < times.length && days.length < 3; i++) {
        days.push({
          date: String(times[i] || ""),
          code: Number(codes[i] || 0),
          max: Math.round(Number(maxes[i] || 0)),
          min: Math.round(Number(mins[i] || 0))
        })
      }
    }
    return {
      temp: Math.round(Number(cur.temperature_2m || 0)),
      feelsLike: Math.round(Number(cur.apparent_temperature || 0)),
      code: Number(cur.weather_code || 0),
      isDay: Number(cur.is_day !== undefined ? cur.is_day : 1) !== 0,
      days: days
    }
  } catch (e) {
    return null
  }
}

function parseTzOffsets(rawText) {
  var out = {}
  var lines = String(rawText || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim()
    if (!line) continue
    var parts = line.split("\t")
    if (parts.length < 2) continue
    var zone = parts[0].trim()
    var z = parts[1].trim()
    var m = /^([+-])(\d{2})(\d{2})$/.exec(z)
    if (!m) continue
    var sign = m[1] === "-" ? -1 : 1
    var mins = sign * (parseInt(m[2], 10) * 60 + parseInt(m[3], 10))
    out[zone] = mins
  }
  return out
}

function formatWorldClocks(cities, offsets, nowMs, localOffsetMinutes) {
  var list = Array.isArray(cities) ? cities : []
  var map = offsets || {}
  var out = []
  var localOff = Number(localOffsetMinutes || 0)
  for (var i = 0; i < list.length; i++) {
    var c = list[i]
    if (!c || !c.zone) continue
    var zone = String(c.zone)
    var name = String(c.name || zone.split("/").pop().replace(/_/g, " "))
    var people = Array.isArray(c.people) ? c.people : []
    var peopleText = formatPeopleLine(people)
    var off = map[zone]
    if (off === undefined) {
      out.push({ name: name, zone: zone, people: people, peopleText: peopleText, time: "--:--", isDay: true, deltaLabel: "" })
      continue
    }
    var d = new Date(Number(nowMs) + off * 60000)
    var hh = d.getUTCHours()
    var mm = d.getUTCMinutes()
    var timeStr = pad2(hh) + ":" + pad2(mm)
    var isDay = hh >= 6 && hh < 20
    var diffMins = off - localOff
    var deltaLabel = ""
    if (diffMins === 0) {
      deltaLabel = "0h"
    } else {
      var sign = diffMins > 0 ? "+" : "-"
      var absMins = Math.abs(diffMins)
      var hrs = Math.floor(absMins / 60)
      var rem = absMins % 60
      deltaLabel = sign + hrs + (rem > 0 ? ":" + pad2(rem) : "h")
    }
    out.push({ name: name, zone: zone, people: people, peopleText: peopleText, time: timeStr, isDay: isDay, deltaLabel: deltaLabel })
  }
  return out
}

function parsePeopleInput(rawText) {
  var parts = String(rawText === undefined || rawText === null ? "" : rawText).split(",")
  var out = []
  for (var i = 0; i < parts.length && out.length < 6; i++) {
    var item = parts[i].replace(/^\s+|\s+$/g, "")
    if (item === "") continue
    if (item.length > 32) item = item.substr(0, 32)
    out.push(item)
  }
  return out
}

function formatPeopleLine(people) {
  if (!Array.isArray(people) || people.length === 0) return ""
  var clean = []
  for (var i = 0; i < people.length; i++) {
    var p = String(people[i] || "").trim()
    if (p !== "") clean.push(p)
  }
  return clean.join(", ")
}

function parseGeocodingResults(rawText) {
  var text = String(rawText || "").trim()
  if (!text) return []
  try {
    var parsed = JSON.parse(text)
    if (!parsed || !Array.isArray(parsed.results)) return []
    var out = []
    for (var i = 0; i < parsed.results.length && out.length < 5; i++) {
      var r = parsed.results[i]
      if (!r || !r.name) continue
      var lat = parseFloat(String(r.latitude))
      var lon = parseFloat(String(r.longitude))
      if (!isFinite(lat) || !isFinite(lon)) continue
      var detailParts = []
      if (r.admin1) detailParts.push(String(r.admin1))
      if (r.country_code) detailParts.push(String(r.country_code).toUpperCase())
      else if (r.country) detailParts.push(String(r.country))
      out.push({
        name: String(r.name),
        detail: detailParts.join(", "),
        country: r.country_code ? String(r.country_code).toUpperCase() : "",
        zone: r.timezone ? String(r.timezone) : "",
        latitude: lat,
        longitude: lon
      })
    }
    return out
  } catch (e) {
    return []
  }
}
