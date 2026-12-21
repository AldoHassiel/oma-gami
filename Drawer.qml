import QtQuick
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "Geometry.js" as G

// The fold, drawn in screen coordinates.
//
//  - the gap: the page lifted off C's side of the crease, flat and almost
//    black; the drawer's contents are drawn there
//  - the flap: the lifted page reflected across the crease, showing the back
//    of the page: the screen as it was when the corner was taken (windows
//    and all) or the wallpaper alone, mirrored, darkened, darker towards
//    the crease
//  - the crease: a thin light edge
Item {
  id: drawer

  property var service: null
  property bool active: false
  // The screen this drawer is on, for the still of the back of the page.
  property var screen: null

  readonly property bool useWindows: !!service && service.flapWindows

  // Takes the screen as it is now. Called on the press in the corner, before
  // the page is drawn, so the still holds the windows and not the fold. It is
  // kept in graphics memory only, never written anywhere.
  function capture() {
    if (useWindows && screen) still.captureFrame()
  }

  readonly property var f: service ? service.fold : G.fold(1, 1, 1, 0)
  readonly property bool shown: active && !f.empty
  readonly property color gapColor: "#0c0f12"

  visible: shown

  // ------------------------------------------------------------------ gap
  Item {
    id: gapClip
    width: G.BIG
    height: 2 * G.BIG
    clip: true
    transform: Matrix4x4 { matrix: drawer.shown ? G.halfPlane(drawer.f, -1) : Qt.matrix4x4() }

    Item {
      id: gap
      width: drawer.width
      height: drawer.height
      transform: Matrix4x4 { matrix: drawer.shown ? G.halfPlaneInverse(drawer.f, -1) : Qt.matrix4x4() }

      Rectangle { anchors.fill: parent; color: drawer.gapColor }

      FileGrid {
        anchors.fill: parent
        focusReturn: keys
        service: drawer.service
        fold: drawer.f
        visible: drawer.service && drawer.service.showFiles
      }

      PasswordCard {
        service: drawer.service
        fold: drawer.f
        shown: drawer.active && drawer.service.showPassword
      }

      PasswdCard {
        service: drawer.service
        fold: drawer.f
        focusReturn: keys
        shown: drawer.active && drawer.service.passwdOpen && drawer.service.showFiles
      }

      SetupCard {
        service: drawer.service
        fold: drawer.f
        shown: drawer.active && drawer.service.showSetup
      }

      DropArea {
        anchors.fill: parent
        enabled: drawer.active && drawer.service.phase === "rest"
        keys: ["text/uri-list"]
        onDropped: function(drop) {
          if (!G.inGap(drawer.f, drop.x, drop.y)) return
          if (drop.hasUrls) drawer.service.putUrls(drop.urls, drawer.service.currentFolder)
          // As a copy: the backend deletes the original, once it is stored, and
          // the app it came from must not do it before.
          drop.accept(Qt.CopyAction)
        }
      }
    }
  }

  // ----------------------------------------------------------------- flap
  Item {
    id: flapClip
    width: G.BIG
    height: 2 * G.BIG
    clip: true
    transform: Matrix4x4 { matrix: drawer.shown ? G.halfPlane(drawer.f, 1) : Qt.matrix4x4() }

    Item {
      width: drawer.width
      height: drawer.height
      transform: Matrix4x4 { matrix: drawer.shown ? G.halfPlaneInverse(drawer.f, 1) : Qt.matrix4x4() }

      // The back of the page, in the page's own coordinates.
      Item {
        width: drawer.width
        height: drawer.height
        clip: true
        transform: Matrix4x4 { matrix: drawer.shown ? G.reflection(drawer.f) : Qt.matrix4x4() }

        Rectangle { anchors.fill: parent; color: "#151a24" }

        ScreencopyView {
          id: still
          anchors.fill: parent
          captureSource: drawer.useWindows ? drawer.screen : null
          live: false
          paintCursor: false
          visible: drawer.useWindows && hasContent
        }

        Image {
          anchors.fill: parent
          visible: !still.visible
          source: drawer.service ? drawer.service.wallpaperUrl : ""
          fillMode: Image.PreserveAspectCrop
          sourceSize.width: drawer.width
          sourceSize.height: drawer.height
          asynchronous: true
          cache: true
          smooth: true
        }

        // The paper is seen from behind: the picture comes through faintly.
        Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.5 }

        // Darker towards the crease.
        Rectangle {
          width: Math.max(40, Math.min(drawer.f.d * 0.45, 340))
          height: 2 * G.BIG
          transform: Matrix4x4 { matrix: drawer.shown ? G.creaseFrame(drawer.f) : Qt.matrix4x4() }
          gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.6) }
            GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0) }
          }
        }
      }
    }
  }

  // ---------------------------------------------------------------- crease
  Rectangle {
    id: crease
    readonly property real thickness: drawer.service && drawer.service.graceHint ? 3 : 1
    width: 2 * G.BIG
    height: thickness
    antialiasing: true
    color: drawer.service && drawer.service.graceHint ? Commons.Color.polkit.accent : Qt.rgba(0.86, 0.88, 0.92, 0.55)
    transform: Matrix4x4 { matrix: drawer.shown ? G.creaseLine(drawer.f, crease.thickness) : Qt.matrix4x4() }
  }

  // -------------------------------------------------------- dragging the flap
  //
  // A press on the flap drags the page: back to the corner closes and locks
  // it, further out opens it more. Holding the press still for a moment
  // first (the crease lights up) closes it with the grace period instead.
  MouseArea {
    id: flapGrab
    anchors.fill: parent
    enabled: drawer.active && (drawer.service.phase === "rest" || drawer.service.phase === "prompt" || drawer.service.grabOnStage)
    acceptedButtons: Qt.LeftButton
    preventStealing: true

    property bool dragging: false
    property real offsetX: 0
    property real offsetY: 0
    property real startX: 0
    property real startY: 0

    onPressed: function(mouse) {
      if (!G.inFlap(drawer.f, mouse.x, mouse.y)) {
        mouse.accepted = false
        return
      }
      offsetX = drawer.service.px - mouse.x
      offsetY = drawer.service.py - mouse.y
      startX = mouse.x
      startY = mouse.y
      dragging = false
      drawer.service.graceHint = false
      if (drawer.service.unlocked) holdTimer.restart()
    }

    onPositionChanged: function(mouse) {
      if (!dragging) {
        if (Math.abs(mouse.x - startX) + Math.abs(mouse.y - startY) < 4) return
        holdTimer.stop()
        dragging = drawer.service.beginPull("", 0, 0, true)
        if (!dragging) return
        drawer.service.graceGesture = drawer.service.graceHint
      }
      // The tip keeps its distance from the grabbed point, shrinking to
      // nothing as the pointer nears the corner, so the corner can always be
      // reached without the pointer leaving the screen.
      var cx = drawer.service.screenW, cy = 0
      var start = Math.sqrt((startX - cx) * (startX - cx) + (startY - cy) * (startY - cy))
      var now = Math.sqrt((mouse.x - cx) * (mouse.x - cx) + (mouse.y - cy) * (mouse.y - cy))
      var k = start > 1 ? Math.max(0, Math.min(1, now / start)) : 0
      drawer.service.movePull(mouse.x + offsetX * k, mouse.y + offsetY * k)
    }

    onReleased: finish()
    onCanceled: finish()

    function finish() {
      holdTimer.stop()
      if (dragging) drawer.service.endPull()
      dragging = false
      drawer.service.graceHint = false
    }

    Timer {
      id: holdTimer
      interval: 500
      onTriggered: if (!flapGrab.dragging) drawer.service.graceHint = true
    }
  }

  // ----------------------------------------------------------------- keys
  Item {
    id: keys
    focus: drawer.active && drawer.service.phase === "rest"
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape) {
        drawer.service.closeDrawer(false)
        event.accepted = true
      } else if (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier)) {
        drawer.service.paste()
        event.accepted = true
      }
    }
  }
}
