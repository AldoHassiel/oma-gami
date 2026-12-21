import QtQuick
import Quickshell
import Quickshell.Wayland
import "Geometry.js" as G

// One screen's corner: a few pixels that wait for a press dragged out of the
// corner or a dragged file, and the full-screen stage the fold is drawn on.
Scope {
  id: corner

  required property var modelData
  property var service: null

  readonly property string screenName: modelData ? String(modelData.name) : ""

  function capture() { drawer.capture() }

  Connections {
    target: corner.service
    function onCaptureRequested(name) { if (name === corner.screenName) corner.capture() }
  }
  // A change of size does not change the list of screens. Later, so both
  // sides of it are in.
  Connections {
    target: corner.modelData
    function onWidthChanged() { Qt.callLater(corner.service.checkScreen) }
    function onHeightChanged() { Qt.callLater(corner.service.checkScreen) }
  }
  readonly property bool active: !!service && service.screenName === screenName && service.phase !== "closed"

  // ------------------------------------------------------------- hotspot
  PanelWindow {
    id: hotspot
    screen: corner.modelData
    visible: !!corner.service && corner.service.allowed
    anchors { top: true; right: true }
    implicitWidth: corner.service ? corner.service.liftSize : 190
    implicitHeight: implicitWidth
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "oma-gami-corner"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    readonly property bool lifted: corner.active && (corner.service.phase === "lift"
      || (corner.service.phase === "anim" && corner.service.fold.d > 1 && !corner.service.showFiles && corner.service.settleNext === "lift"))

    // Only the very corner takes input, so it eats no clicks meant for the
    // bar; while a file hovers there the whole lift area takes the drop.
    mask: Region {
      x: hotspot.lifted ? 0 : hotspot.width - corner.service.hotspotSize
      y: 0
      width: hotspot.lifted ? hotspot.width : corner.service.hotspotSize
      height: hotspot.lifted ? hotspot.height : corner.service.hotspotSize
    }

    MouseArea {
      id: grab
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton
      hoverEnabled: false
      preventStealing: true

      property bool armed: false
      property bool pulling: false
      property real startX: 0
      property real startY: 0

      function screenPoint(mouse) {
        return { x: corner.modelData.width - hotspot.width + mouse.x, y: mouse.y }
      }

      // A press held and dragged out of the corner opens the page. It is
      // documented as a double click with the second one held, which works
      // everywhere: on a touchpad, libinput's tap-and-drag turns "tap, touch
      // again and slide" into one held press, and with a mouse the second
      // press is a press like any other. This window takes the clicks in the
      // corner, so the desktop's own double and triple clicks never see them.
      onPressed: function(mouse) {
        // The back of the page shows the screen as it is now.
        corner.capture()
        armed = true
        pulling = false
        startX = mouse.x
        startY = mouse.y
      }

      onPositionChanged: function(mouse) {
        if (!armed) return
        if (!pulling) {
          if (Math.abs(mouse.x - startX) + Math.abs(mouse.y - startY) < 4) return
          var s = corner.modelData
          pulling = corner.service.beginPull(corner.screenName, s.width, s.height, false)
          // While it is being locked, a moment, the pull waits.
          if (!pulling) { armed = corner.service.locking; return }
        }
        var p = screenPoint(mouse)
        corner.service.movePull(p.x, p.y)
      }

      onReleased: {
        if (pulling) corner.service.endPull()
        pulling = false
        armed = false
      }

      onCanceled: {
        if (pulling) corner.service.endPull()
        pulling = false
        armed = false
      }
    }

    DropArea {
      anchors.fill: parent
      keys: ["text/uri-list"]
      onEntered: function(drag) {
        corner.capture()
        var s = corner.modelData
        corner.service.lift(corner.screenName, s.width, s.height)
      }
      onExited: corner.service.unlift()
      onDropped: function(drop) {
        if (drop.hasUrls) corner.service.putUrls(drop.urls)
        // As a copy: the backend deletes the original, once it is stored, and
        // the app it came from must not do it before.
        drop.accept(Qt.CopyAction)
        corner.service.unlift()
      }
    }
  }

  StillOpen { service: corner.service; screen: corner.modelData }

  // --------------------------------------------------------------- stage
  PanelWindow {
    id: stage
    screen: corner.modelData
    visible: corner.active
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "oma-gami"
    // Nothing about this surface may change while the flap is being dragged:
    // a change of keyboard focus or of the input region under the pointer
    // makes the compositor end the drag after a few pixels. So the focus is
    // the one the page had at rest, and the input region is the whole screen.
    WlrLayershell.keyboardFocus: {
      if (!corner.active) return WlrKeyboardFocus.None
      var phase = corner.service.phase
      if (phase === "prompt") return WlrKeyboardFocus.Exclusive
      if (phase === "rest") return WlrKeyboardFocus.OnDemand
      if (corner.service.grabOnStage) return corner.service.unlocked ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive
      if (phase === "anim" && corner.service.settleNext === "rest") return WlrKeyboardFocus.OnDemand
      if (phase === "anim" && corner.service.settleNext === "prompt") return WlrKeyboardFocus.Exclusive
      return WlrKeyboardFocus.None
    }

    // While the corner hotspot holds the pointer, or the page lifts for a
    // dropped file, the stage takes no input at all. Resting open, it takes
    // the gap and the flap (as a staircase of strips), or everything once the
    // page is fully unfolded.
    readonly property string maskMode: {
      if (!corner.active) return "none"
      var phase = corner.service.phase
      if (phase === "lift" || (phase === "pull" && !corner.service.grabOnStage)) return "none"
      if (corner.service.grabOnStage) return "full"
      if (phase === "anim" && !corner.service.grabOnStage && corner.service.settleNext !== "rest" && corner.service.settleNext !== "prompt") return "none"
      if (corner.service.fullyOpen) return "full"
      return "strips"
    }
    readonly property var strips: maskMode === "strips" ? G.strips(corner.service.fold, 16) : G.strips(G.fold(1, 1, 1, 0), 16)
    function strip(i) { return strips[i] }

    mask: Region {
      width: stage.maskMode === "full" ? stage.width : 0
      height: stage.maskMode === "full" ? stage.height : 0
      Region { x: stage.strip(0).x; y: stage.strip(0).y; width: stage.strip(0).w; height: stage.strip(0).h }
      Region { x: stage.strip(1).x; y: stage.strip(1).y; width: stage.strip(1).w; height: stage.strip(1).h }
      Region { x: stage.strip(2).x; y: stage.strip(2).y; width: stage.strip(2).w; height: stage.strip(2).h }
      Region { x: stage.strip(3).x; y: stage.strip(3).y; width: stage.strip(3).w; height: stage.strip(3).h }
      Region { x: stage.strip(4).x; y: stage.strip(4).y; width: stage.strip(4).w; height: stage.strip(4).h }
      Region { x: stage.strip(5).x; y: stage.strip(5).y; width: stage.strip(5).w; height: stage.strip(5).h }
      Region { x: stage.strip(6).x; y: stage.strip(6).y; width: stage.strip(6).w; height: stage.strip(6).h }
      Region { x: stage.strip(7).x; y: stage.strip(7).y; width: stage.strip(7).w; height: stage.strip(7).h }
      Region { x: stage.strip(8).x; y: stage.strip(8).y; width: stage.strip(8).w; height: stage.strip(8).h }
      Region { x: stage.strip(9).x; y: stage.strip(9).y; width: stage.strip(9).w; height: stage.strip(9).h }
      Region { x: stage.strip(10).x; y: stage.strip(10).y; width: stage.strip(10).w; height: stage.strip(10).h }
      Region { x: stage.strip(11).x; y: stage.strip(11).y; width: stage.strip(11).w; height: stage.strip(11).h }
      Region { x: stage.strip(12).x; y: stage.strip(12).y; width: stage.strip(12).w; height: stage.strip(12).h }
      Region { x: stage.strip(13).x; y: stage.strip(13).y; width: stage.strip(13).w; height: stage.strip(13).h }
      Region { x: stage.strip(14).x; y: stage.strip(14).y; width: stage.strip(14).w; height: stage.strip(14).h }
      Region { x: stage.strip(15).x; y: stage.strip(15).y; width: stage.strip(15).w; height: stage.strip(15).h }
    }

    Drawer {
      id: drawer
      anchors.fill: parent
      service: corner.service
      active: corner.active
      screen: corner.modelData
    }
  }
}
