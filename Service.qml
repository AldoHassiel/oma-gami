import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Geometry.js" as G

// oma-gami: an encrypted drawer behind the top-right corner of the desktop.
//
// One fold is live at a time, on one screen. Its free corner is the point
// (px, py) in that screen's coordinates; (width, 0) is the corner at rest.
//
// phase:
//   closed  nothing mapped but the corner hotspots
//   lift    a file is being dragged onto the corner: the page lifts a little
//   pull    the page follows the pointer
//   rest    the page stays open where it was let go
//   prompt  locked, stopped halfway, asking for the password
//   anim    settling somewhere on its own
Item {
  id: root

  property var shell: null
  property var manifest: null

  // OMA_GAMI_CLI swaps the backend, for tests.
  readonly property string cli: Quickshell.env("OMA_GAMI_CLI")
    || decodeURIComponent(Qt.resolvedUrl("bin/oma-gami").toString().replace(/^file:\/\//, ""))
  readonly property string home: Quickshell.env("HOME")

  Commons.Translations { id: translations; directory: Qt.resolvedUrl("i18n") }
  readonly property alias strings: translations

  // ------------------------------------------------------------ bar side
  // The drawer only lives in the top-right corner while the bar is at the
  // bottom; with the bar at the top or on a side, that corner is the bar's.
  property string barPosition: "top"
  readonly property bool allowed: barPosition === "bottom"

  FileView {
    id: shellConfigFile
    path: root.home + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var cfg = JSON.parse(text())
        var pos = cfg && cfg.bar && cfg.bar.position ? String(cfg.bar.position) : "top"
        root.barPosition = pos
      } catch (e) { }
    }
    onLoadFailed: root.barPosition = "top"
  }

  // ------------------------------------------------------------ settings
  // The back of the page: the screen as it was when the corner was taken,
  // windows and all (true), or the wallpaper alone (false).
  property bool flapWindows: true
  readonly property string settingsPath: root.home + "/.local/state/oma-gami/settings.json"

  FileView {
    id: settingsFile
    path: root.settingsPath
    printErrors: false
    onLoaded: {
      try {
        var cfg = JSON.parse(text())
        if (typeof cfg.flapWindows === "boolean") root.flapWindows = cfg.flapWindows
        if (cfg.setupOffered === true) root.setupOffered = true
      } catch (e) { }
      root.settingsKnown = true
      root.offerSetup()
    }
    onLoadFailed: { root.settingsKnown = true; root.offerSetup() }
  }

  // The first time the plugin runs with no drawer yet, it opens its setup by
  // itself, so installing it is a single command. Only once: after that, the
  // corner offers it.
  property bool settingsKnown: false
  property bool setupOffered: false
  function offerSetup() {
    if (!settingsKnown || !statusKnown || configured || setupOffered) return
    setupOffered = true
    saveSettings()
    openSetup()
  }

  function saveSettings() {
    settingsFile.setText(JSON.stringify({ flapWindows: flapWindows, setupOffered: setupOffered }) + "\n")
  }

  function setFlapWindows(on) {
    flapWindows = !!on
    saveSettings()
  }

  // Asks a screen's stage to take a still of the screen for the back of the
  // page, before the page is drawn over it.
  signal captureRequested(string screen)

  onAllowedChanged: {
    if (!allowed && phase !== "closed") slam()
  }

  // Shuts and locks at once, with no animation.
  function slam() {
    settle.stop()
    failTimer.stop()
    phase = "closed"
    screenName = ""
    lockNow()
  }

  // The screen the page is on went away or changed size: with nothing left to
  // drag back, the drawer would stay open and unlocked out of sight.
  Connections {
    target: Quickshell
    function onScreensChanged() { root.checkScreen() }
  }
  function checkScreen() {
    if (phase === "closed") return
    for (var i = 0; i < Quickshell.screens.length; i++) {
      var s = Quickshell.screens[i]
      if (String(s.name) === screenName && s.width === screenW && s.height === screenH) return
    }
    slam()
  }

  // ---------------------------------------------------------------- state
  property string runtimePath: ""
  property bool configured: false
  property bool unlocked: false
  property bool statusKnown: false
  property var items: []
  // The drawer folder being looked at ("" is the top level), and what is in it:
  // folders first, then files, newest first.
  property string currentFolder: ""
  readonly property var visibleItems: {
    var folders = [], files = []
    for (var i = 0; i < items.length; i++) {
      var it = items[i]
      if (String(it.parent || "") !== currentFolder) continue
      if (it.kind === "folder") folders.push(it); else files.push(it)
    }
    return folders.concat(files)
  }
  readonly property var currentFolderItem: itemById(currentFolder)
  property bool listing: false
  property bool busy: false

  property string screenName: ""
  property real screenW: 1920
  property real screenH: 1080
  property string phase: "closed"
  property real px: screenW
  property real py: 0
  readonly property var fold: G.fold(screenW, screenH, px, py)
  readonly property real diag: Math.sqrt(screenW * screenW + screenH * screenH)

  // The pull is grabbed on the stage (dragging the flap) rather than on the
  // corner hotspot.
  property bool grabOnStage: false
  // The press on the flap was held still before dragging: closing it now
  // keeps the drawer unlocked for the grace period. graceHint lights the
  // crease while that is armed.
  property bool graceGesture: false
  property bool graceHint: false
  property double graceUntil: 0
  readonly property int graceMinutes: 10

  property bool passwordChecking: false
  property bool passwordError: false
  property string wallpaperUrl: ""

  // Geometry of the gestures, in logical pixels.
  readonly property real hotspotSize: 4
  readonly property real liftSize: 190
  readonly property real liftDistance: 150
  readonly property real closeDistance: 140
  readonly property real lockStop: diag * 0.5
  readonly property real fullDistance: diag * 0.78
  readonly property real fullKeep: 90

  readonly property bool locked: !unlocked
  readonly property bool fullyOpen: phase === "rest" && fold.d >= fullDistance * 0.98
  readonly property bool atLockStop: !unlocked && fold.d >= lockStop - 1
  readonly property bool showPassword: configured && !unlocked && (phase === "prompt" || (phase === "pull" && atLockStop))
  readonly property bool showSetup: statusKnown && !configured && (phase === "prompt" || (phase === "pull" && atLockStop))
  readonly property bool showFiles: unlocked && (phase === "rest" || phase === "pull" || phase === "anim")
  readonly property bool wantsKeyboard: phase === "prompt" || phase === "rest"

  // ------------------------------------------------------------- backend
  Component { id: runnerComponent; Runner { } }

  function run(args, callback, input) {
    var options = { command: [root.cli].concat(args), callback: callback || null }
    if (input !== undefined) { options.input = input; options.hasInput = true }
    var proc = runnerComponent.createObject(root, options)
    if (proc) proc.running = true
    return proc
  }

  function notify(text, glyph) {
    Quickshell.execDetached(["omarchy-notification-send", "-g", glyph || "\u{F033E}", "oma-gami", String(text)])
  }

  function refreshStatus(then) {
    run(["status"], function(code, out) {
      try {
        var s = JSON.parse(out)
        root.configured = !!s.configured
        root.unlocked = !!s.unlocked
        root.runtimePath = String(s.runtime || "")
        if (s.graceUntil) root.graceUntil = Math.max(root.graceUntil, s.graceUntil * 1000)
      } catch (e) {
        console.warn("oma-gami: bad status:", out)
      }
      root.statusKnown = true
      root.offerSetup()
      if (then) then()
    })
  }

  function refreshWallpaper() {
    var link = home + "/.local/state/omarchy/current/background"
    var proc = runnerComponent.createObject(root, {
      command: ["readlink", "-f", link],
      callback: function(code, out) {
        var path = String(out).trim()
        if (code === 0 && path !== "") root.wallpaperUrl = root.fileUrl(path)
      }
    })
    if (proc) proc.running = true
  }

  // Goes up with every change made on screen ahead of the backend and with
  // every lock, so a listing asked for before that is not taken for current.
  property int epoch: 0

  function loadItems() {
    if (!unlocked) { items = []; return }
    listing = true
    var asked = ++epoch
    run(["list", "--json", "--previews"], function(code, out) {
      if (!root.unlocked) { root.listing = false; return }
      if (asked !== root.epoch) return
      root.listing = false
      if (code === 3) { root.unlocked = false; root.items = []; return }
      if (code !== 0) return
      try {
        var parsed = JSON.parse(out)
        root.items = Array.isArray(parsed) ? parsed : []
      } catch (e) {
        root.items = []
      }
      var kept = ({})
      for (var i = 0; i < root.items.length; i++) {
        var id = String(root.items[i].id)
        if (root.paths[id]) kept[id] = root.paths[id]
      }
      root.paths = kept
      if (root.currentFolder !== "" && !root.itemById(root.currentFolder)) root.currentFolder = ""
      root.warmRecent()
      root.learnApps()
    })
  }

  // Decrypted copies in tmpfs, by id, ready to open or drag out at once. The
  // most recent items are decrypted right after listing, in one call; the
  // rest on hover. All of it is wiped on lock.
  property var paths: ({})
  readonly property int warmCount: 24
  readonly property real warmItemLimit: 20 * 1024 * 1024
  readonly property real warmTotalLimit: 64 * 1024 * 1024

  function rememberPaths(ids, list) {
    var next = ({})
    for (var k in paths) next[k] = paths[k]
    for (var i = 0; i < ids.length && i < list.length; i++) next[ids[i]] = list[i]
    paths = next
  }

  // After a drag out: some file managers move the copy rather than copy it,
  // and take a moment to. The next use decrypts it again if it is gone.
  function forgetPath(id) { forgetTimer.ids.push(id); forgetTimer.restart() }
  Timer {
    id: forgetTimer
    property var ids: []
    interval: 1500
    onTriggered: {
      var next = ({})
      for (var k in root.paths) if (ids.indexOf(k) === -1) next[k] = root.paths[k]
      ids = []
      root.paths = next
    }
  }

  function warmRecent() {
    var ids = []
    var total = 0
    for (var i = 0; i < items.length && ids.length < warmCount; i++) {
      var it = items[i]
      var size = Number(it.size || 0)
      if (it.kind === "folder" || paths[it.id] || size > warmItemLimit || total + size > warmTotalLimit) continue
      total += size
      ids.push(String(it.id))
    }
    if (ids.length === 0) return
    run(["path", "--json"].concat(ids), function(code, out) {
      if (code !== 0 || !root.unlocked) return
      try { root.rememberPaths(ids, JSON.parse(out)) } catch (e) { }
    })
  }

  function runLock() {
    run(["lock"], function(code) {
      if (code !== 0) root.notify(root.strings.t(code === 6 ? "notify.editsKept" : code === 7 ? "notify.lockPartial" : "notify.lockFailed"), "\u{F0026}")
    })
  }

  function lockNow() {
    unlocked = false
    epoch++
    listing = false
    unlockTurn++
    passwordChecking = false
    passwdOpen = false
    items = []
    currentFolder = ""
    paths = ({})
    graceUntil = 0
    graceTimer.stop()
    runLock()
  }

  // ------------------------------------------------------------- gestures
  function now() { return Date.now() }

  function beginPull(name, w, h, onStage) {
    if (shell && shell.sessionLocked) return false
    if (!allowed) return false
    if (!onStage && phase !== "closed" && phase !== "lift") return false
    settle.stop()
    if (!onStage) {
      screenName = name
      screenW = w
      screenH = h
      px = w
      py = 0
      graceGesture = false
      passwordError = false
      // Before anything is drawn: the timer does not run while the computer
      // sleeps, so the 10 minutes may be long over.
      if (unlocked && graceUntil <= now()) lockNow()
      refreshStatus(function() {
        if (root.unlocked && root.graceUntil <= root.now()) root.lockNow()
        if (root.unlocked) root.loadItems()
      })
    }
    grabOnStage = !!onStage
    phase = "pull"
    return true
  }

  function movePull(x, y) {
    if (phase !== "pull") return
    var cx = Math.min(screenW, x)
    var cy = Math.max(0, y)
    if (!unlocked) {
      var c = G.clampPull(screenW, cx, cy, lockStop)
      cx = c.x
      cy = c.y
    }
    px = cx
    py = cy
  }

  function endPull() {
    if (phase !== "pull") return
    grabOnStage = false
    var d = fold.d
    if (d < closeDistance) {
      closeDrawer(graceGesture)
    } else if (!unlocked) {
      var stop = G.clampPull(screenW, px + (px - screenW) * 4, py * 5, lockStop)
      settleTo(stop.x, stop.y, "prompt")
    } else if (d >= fullDistance) {
      var full = G.fullOpenPoint(screenW, screenH, fullKeep)
      settleTo(full.x, full.y, "rest")
    } else {
      phase = "rest"
    }
    graceGesture = false
  }

  function closeDrawer(withGrace) {
    passwordChecking = false
    unlockTurn++
    settleTo(screenW, 0, "closed", function() {
      if (withGrace && root.unlocked) {
        root.graceUntil = root.now() + root.graceMinutes * 60 * 1000
        root.run(["grace", String(Math.floor(root.graceUntil / 1000))])
        root.armGrace()
      } else if (root.unlocked || root.configured) {
        root.lockNow()
      }
      root.screenName = ""
      root.refreshWallpaper()
    })
  }

  // A file dragged onto the corner lifts the page just enough to drop it,
  // without asking for the password or showing what is inside.
  function lift(name, w, h) {
    if (!allowed || phase !== "closed" || (shell && shell.sessionLocked)) return
    screenName = name
    screenW = w
    screenH = h
    px = w
    py = 0
    var target = G.clampPull(w, w - 1000, 1000, liftDistance)
    settleTo(target.x, target.y, "lift")
  }

  function unlift() {
    if (phase !== "lift" && !(phase === "anim" && settle.nextPhase === "lift")) return
    settleTo(screenW, 0, "closed", function() { root.screenName = "" })
  }

  property var settleDone: null
  property alias settleNext: settle.nextPhase
  function settleTo(x, y, nextPhase, done) {
    settle.stop()
    settle.nextPhase = nextPhase
    settleDone = done || null
    var distance = Math.sqrt((x - px) * (x - px) + (y - py) * (y - py))
    var closing = nextPhase === "closed"
    settleX.to = x
    settleY.to = y
    settleX.duration = Style.duration(Math.min(closing ? 200 : 260, 90 + distance * 0.25))
    settleY.duration = settleX.duration
    phase = "anim"
    settle.start()
  }

  ParallelAnimation {
    id: settle
    property string nextPhase: "rest"
    NumberAnimation { id: settleX; target: root; property: "px"; easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    NumberAnimation { id: settleY; target: root; property: "py"; easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    onFinished: {
      root.phase = settle.nextPhase
      var done = root.settleDone
      root.settleDone = null
      if (done) done()
    }
  }

  // ------------------------------------------------------------- password
  // Which attempt is current: closing or locking ends it.
  property int unlockTurn: 0

  function submitPassword(password) {
    if (passwordChecking || password === "") return
    passwordChecking = true
    passwordError = false
    var turn = ++unlockTurn
    run(["unlock", "--quiet"], function(code) {
      if (turn !== root.unlockTurn) {
        // Called off while it was being checked: it may have unlocked after
        // the lock that followed.
        if (code === 0 && !root.unlocked) root.runLock()
        return
      }
      root.passwordChecking = false
      if (code === 0) {
        settle.stop()
        root.unlocked = true
        root.phase = "rest"
        root.loadItems()
      } else {
        root.passwordError = true
        failTimer.restart()
      }
    }, password + "\n")
  }

  // ------------------------------------------------------ change password
  // The card that changes the drawer password, from the gap's menu.
  property bool passwdOpen: false
  property bool passwdBusy: false
  // "", "wrong" (current password), "weak" (too short or the same) or "failed".
  property string passwdError: ""
  readonly property int minPassword: 8

  function openPasswd() {
    if (!unlocked || phase !== "rest") return
    passwdError = ""
    passwdOpen = true
  }
  function closePasswd() {
    if (passwdBusy) return
    passwdOpen = false
    passwdError = ""
  }
  function changePassword(current, next) {
    if (passwdBusy || !unlocked) return
    passwdBusy = true
    passwdError = ""
    run(["passwd", "--stdin"], function(code) {
      root.passwdBusy = false
      if (code === 0) {
        root.passwdOpen = false
        // A new password ends the 10 minutes without one.
        root.graceUntil = 0
        graceTimer.stop()
        root.notify(root.strings.t("passwd.done"), "\u{F0773}")
      } else {
        root.passwdError = code === 1 ? "wrong" : code === 5 ? "weak" : "failed"
      }
    }, current + "\n" + next + "\n")
  }

  function cancelPrompt() {
    passwordError = false
    closeDrawer(false)
  }

  // A wrong password shows for a moment, then the page goes back.
  Timer {
    id: failTimer
    interval: 650
    onTriggered: {
      root.passwordError = false
      if (root.phase === "prompt") root.closeDrawer(false)
    }
  }

  function openSetup() {
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", "'" + root.cli.replace(/'/g, "'\\''") + "' setup"])
    if (phase !== "closed") closeDrawer(false)
  }

  // ---------------------------------------------------------------- grace
  function armGrace() {
    var left = graceUntil - now()
    if (left <= 0) { graceTimer.stop(); return }
    graceTimer.interval = Math.min(left, 2147483647)
    graceTimer.restart()
  }

  Timer {
    id: graceTimer
    repeat: false
    // With the page open nothing happens: it locks when the page goes back.
    // Lifted for a dragged file it is not open.
    onTriggered: {
      var shut = root.phase === "closed" || root.phase === "lift"
        || (root.phase === "anim" && (settle.nextPhase === "closed" || settle.nextPhase === "lift"))
      if (root.unlocked && shut && root.graceUntil <= root.now()) root.lockNow()
    }
  }

  Connections {
    target: root.shell
    ignoreUnknownSignals: true
    function onSessionLockedChanged() {
      if (root.shell && root.shell.sessionLocked) root.slam()
    }
  }

  // --------------------------------------------------------- putting in
  // Our own items dragged back onto the page are already inside.
  function decodeUrl(url) {
    // A name that is not UTF-8 does not decode, and is not one of ours.
    try { return decodeURIComponent(String(url)) } catch (e) { return String(url) }
  }
  // Unlike encodeURI, this keeps a # or a ? in a file name part of the name.
  function fileUrl(path) {
    return "file://" + String(path).split("/").map(encodeURIComponent).join("/")
  }

  function isOwnFile(url) {
    return runtimePath !== "" && decodeUrl(url).indexOf("file://" + runtimePath + "/") === 0
  }

  // folder: the drawer folder to put them in ("" is the top level). Our own
  // items dragged onto a folder are moved there instead.
  function putUrls(urls, folder) {
    var into = folder || ""
    var own = []
    if (!configured) refreshStatus()
    var files = []
    var web = []
    for (var i = 0; i < urls.length; i++) {
      var u = String(urls[i])
      if (u.indexOf("file://") === 0) {
        var ownId = idOfOwnFile(u)
        if (ownId !== "") own.push(ownId)
        else if (!isOwnFile(u)) files.push(u)
      }
      else if (u.indexOf("https://") === 0 || u.indexOf("http://") === 0) web.push(u)
    }
    if (own.length > 0 && into !== "") moveItems(own, into)
    var where = into !== "" && unlocked ? ["--folder", into] : []
    if (files.length > 0) {
      busy = true
      run(["put", "--json"].concat(where).concat(files), function(code, out, err) {
        root.busy = false
        if (code === 0) {
          root.notify(root.strings.tn("notify.stored", files.length).arg(Commons.I18n.formatNumber(files.length))
                      + "\n" + root.strings.t(root.anyKept(out) ? "notify.kept" : "notify.snapshots"), "\u{F033E}")
        } else {
          var some = false
          try { some = JSON.parse(out).length > 0 } catch (e) { }
          root.notify(root.strings.t(code === 4 ? "notify.unset" : some ? "notify.partly" : "notify.notStored"), "\u{F0026}")
        }
        root.loadItems()
      })
    }
    for (var j = 0; j < web.length; j++) {
      run(["put-url", "--json"].concat(where).concat([web[j]]), function(code) {
        if (code === 0) root.notify(root.strings.tn("notify.stored", 1).arg(Commons.I18n.formatNumber(1)), "\u{F033E}")
        else root.notify(root.strings.t(code === 4 ? "notify.unset" : "notify.failed"), "\u{F0026}")
        root.loadItems()
      })
    }
  }

  // Whether some original is still in place: it changed while it was going in,
  // or could not be deleted.
  function anyKept(out) {
    try { return JSON.parse(out).some(function(it) { return it.kept === true }) } catch (e) { return false }
  }

  function paste() {
    if (!unlocked) return
    run(["paste", "--json"].concat(folderArgs()), function(code) {
      if (code !== 0) root.notify(root.strings.t("notify.failed"), "\u{F0026}")
      root.loadItems()
    })
  }

  // --------------------------------------------------------- taking out
  function materialize(id, then) {
    if (paths[id]) { then(paths[id]); return }
    run(["path", "--json", id], function(code, out) {
      if (code !== 0 || !root.unlocked) return
      try {
        var path = JSON.parse(out)[0]
        root.rememberPaths([id], [path])
        then(path)
      } catch (e) { }
    })
  }

  function itemById(id) {
    if (!id) return null
    for (var i = 0; i < items.length; i++) if (String(items[i].id) === id) return items[i]
    return null
  }

  // The default app of each type in the drawer, learned once per listing, so
  // a file opens with the app for the type recorded from its name: xdg-open
  // goes by the contents, and an empty new note is "inode/x-empty" to it.
  property var apps: ({})
  function learnApps() {
    var wanted = []
    for (var i = 0; i < items.length; i++) {
      var mime = String(items[i].mime || "")
      if (items[i].kind === "folder" || mime === "" || mime in apps || wanted.indexOf(mime) !== -1) continue
      wanted.push(mime)
    }
    if (wanted.length === 0) return
    run(["apps"].concat(wanted), function(code, out) {
      if (code !== 0) return
      try {
        var found = JSON.parse(out)
        var next = ({})
        for (var k in root.apps) next[k] = root.apps[k]
        for (var m in found) next[m] = found[m] || ""
        root.apps = next
      } catch (e) { }
    })
  }

  // A folder opens in place; a file opens straight from its decrypted copy
  // when there is one, else through the backend.
  function openItem(id) {
    var it = itemById(id)
    if (it && it.kind === "folder") { enterFolder(id); return }
    var entry = it ? apps[String(it.mime || "")] : ""
    if (paths[id] && entry) {
      // The copy may be gone: an app it was dragged to can have moved it.
      Quickshell.execDetached(["sh", "-c", '[ -e "$2" ] && exec gio launch "$1" "$2"; exec "$3" open "$4"',
                               "sh", entry, paths[id], root.cli, id])
      return
    }
    run(["open", id], function(code, out) {
      var path = String(out).trim()
      if (code !== 0) root.notify(root.strings.t("notify.notOpened"), "\u{F0026}")
      else if (path !== "" && root.unlocked) root.rememberPaths([id], [path])
    })
  }

  function enterFolder(id) { if (itemById(id)) currentFolder = id }
  function leaveFolder() {
    var here = itemById(currentFolder)
    currentFolder = here ? String(here.parent || "") : ""
  }

  function folderArgs() { return currentFolder !== "" ? ["--folder", currentFolder] : [] }

  function makeFolder(name) {
    var clean = String(name || "").replace(/[\/\u0000]/g, "").trim()
    if (clean === "" || !unlocked) return
    run(["mkdir", "--json"].concat(folderArgs()).concat(["--", clean]), function(code) {
      if (code !== 0) root.notify(root.strings.t("notify.failed"), "\u{F0026}")
      root.loadItems()
    })
  }

  // A copy of items with some changed in place, so the grid answers at once
  // while the backend saves the change.
  function patchItems(change) {
    epoch++
    listing = false
    var next = []
    for (var i = 0; i < items.length; i++) {
      var copy = ({})
      for (var k in items[i]) copy[k] = items[i][k]
      change(copy)
      next.push(copy)
    }
    items = next
  }

  // Moves drawer items into a folder ("" is the top level); there they take
  // the first free cell.
  function moveItems(ids, folder) {
    var list = []
    for (var i = 0; i < ids.length; i++) if (ids[i] && ids[i] !== folder) list.push(ids[i])
    if (list.length === 0 || !unlocked) return
    patchItems(function(it) {
      if (list.indexOf(String(it.id)) !== -1) { it.parent = folder; delete it.pos }
    })
    run(["move"].concat(list).concat(["--to", folder === "" ? "root" : folder]), function(code) {
      if (code !== 0) root.notify(root.strings.t("notify.failed"), "\u{F0026}")
      root.loadItems()
    })
  }

  // Pins items to grid cells: [{ id, col, row }].
  function placeItems(cells) {
    if (cells.length === 0 || !unlocked) return
    var at = ({})
    var specs = []
    for (var i = 0; i < cells.length; i++) {
      at[cells[i].id] = [cells[i].col, cells[i].row]
      specs.push(cells[i].id + "=" + cells[i].col + "," + cells[i].row)
    }
    patchItems(function(it) { if (at[it.id]) it.pos = at[it.id] })
    run(["place"].concat(specs), function(code) {
      if (code !== 0) root.notify(root.strings.t("notify.failed"), "\u{F0026}")
      root.loadItems()
    })
  }

  // The drawer id of one of its own decrypted copies, from its path
  // (<runtime>/open/<id>/<name>), or "".
  function idOfOwnFile(url) {
    if (!isOwnFile(url)) return ""
    var rest = decodeUrl(url).substring(("file://" + runtimePath + "/").length)
    var parts = rest.split("/")
    return parts.length >= 3 && parts[0] === "open" ? parts[1] : ""
  }

  // A new, empty file made right in the drawer, then opened to write in it.
  function createFile(name) {
    var clean = String(name || "").replace(/[\/\u0000]/g, "").trim()
    if (clean === "" || !unlocked) return
    run(["put", "-", "--name=" + clean, "--kind", "created", "--origin", "drawer", "--json"].concat(folderArgs()), function(code, out) {
      if (code !== 0) { root.notify(root.strings.t("notify.failed"), "\u{F0026}"); return }
      var id = ""
      try { id = String(JSON.parse(out)[0].id) } catch (e) { }
      root.loadItems()
      if (id !== "") root.run(["open", id], function(c, o) {
        var path = String(o).trim()
        if (c === 0 && path !== "" && root.unlocked) root.rememberPaths([id], [path])
      })
    }, "")
  }

  // A name not taken yet in the drawer: "Note.md", "Note (2).md", …
  function freeName(name) {
    var taken = ({})
    var here = visibleItems
    for (var i = 0; i < here.length; i++) taken[String(here[i].name)] = true
    if (!taken[name]) return name
    var dot = name.lastIndexOf(".")
    var stem = dot > 0 ? name.substring(0, dot) : name
    var ext = dot > 0 ? name.substring(dot) : ""
    for (var n = 2; ; n++) {
      var candidate = stem + " (" + n + ")" + ext
      if (!taken[candidate]) return candidate
    }
  }

  // Edits saved in an opened copy go back into the drawer every few seconds
  // (and always when it locks).
  property bool syncing: false
  Timer {
    interval: 4000
    repeat: true
    running: root.unlocked && Object.keys(root.paths).length > 0
    onTriggered: {
      if (root.syncing) return
      root.syncing = true
      root.run(["sync", "--json"], function(code, out) {
        root.syncing = false
        var changed = []
        try { changed = JSON.parse(out) } catch (e) { }
        if (code === 0 && changed.length > 0 && root.phase !== "closed") root.loadItems()
      })
    }
  }

  function restoreItem(id) {
    run(["restore", "--json", id], function(code, out) {
      if (code === 0) {
        try { root.notify(root.strings.t("notify.restored").arg(JSON.parse(out)[0]), "\u{F0450}") } catch (e) { }
      } else {
        root.notify(root.strings.t("notify.notRestored"), "\u{F0026}")
      }
      root.loadItems()
    })
  }

  function deleteItem(id) {
    run(["delete", id], function(code) {
      if (code !== 0) root.notify(root.strings.t("notify.notDeleted"), "\u{F0026}")
      root.loadItems()
    })
  }

  // ------------------------------------------------------------------ IPC
  //   omarchy-shell oma-gami state|close|lock|refresh
  //   omarchy-shell oma-gami preview <x> <y>   (draws the fold, for testing)
  IpcHandler {
    target: "oma-gami"
    function state(): string {
      return JSON.stringify({ phase: root.phase, unlocked: root.unlocked, configured: root.configured,
                              d: Math.round(root.fold.d || 0), items: root.items.length,
                              graceLeft: Math.max(0, Math.round((root.graceUntil - Date.now()) / 1000)),
                              wallpaper: root.wallpaperUrl })
    }
    function close(): string { root.closeDrawer(false); return "ok" }
    function lock(): string { root.slam(); return "ok" }
    function enter(id: string): string { if (id === "") root.currentFolder = ""; else root.enterFolder(id); return root.currentFolder }
    function passwd(): string { root.openPasswd(); return root.passwdOpen ? "open" : "unavailable" }
    function version(): string { return root.manifest && root.manifest.version ? String(root.manifest.version) : "dev" }
    function hint(on: bool): string { root.graceHint = on; return "ok" }
    function refresh(): string { root.refreshStatus(function() { root.loadItems() }); return "ok" }
    function preview(x: real, y: real): string { return previewPhase(x, y, "rest") }
    function previewPhase(x: real, y: real, phase: string): string {
      var s = Quickshell.screens[0]
      if (!s) return "no screen"
      if (root.shell && root.shell.sessionLocked) return "locked"
      if (["rest", "prompt", "pull", "lift"].indexOf(phase) === -1) return "no such phase"
      if (root.unlocked && root.phase === "closed" && root.graceUntil <= root.now()) root.lockNow()
      settle.stop()
      if (root.phase === "closed") root.captureRequested(String(s.name))
      root.screenName = String(s.name)
      root.screenW = s.width
      root.screenH = s.height
      root.px = x
      root.py = y
      root.phase = phase
      root.refreshStatus(function() { if (root.unlocked) root.loadItems() })
      return "ok"
    }
  }

  // ---------------------------------------------------------------- views
  Variants {
    model: Quickshell.screens
    Corner { service: root }
  }

  Component.onCompleted: {
    refreshWallpaper()
    refreshStatus(function() {
      if (root.unlocked && root.graceUntil > root.now()) root.armGrace()
      else if (root.unlocked) root.lockNow()
    })
  }
}
