import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// The mark in the corner while the page is shut and the drawer is still
// unlocked: an open padlock that does not go away until it locks. At first,
// after the screen is unlocked, and under the pointer, it says which file is
// open and offers to lock anyway.
PanelWindow {
  id: mark

  property var service: null

  readonly property bool shown: !!service && service.lockWanted && service.phase === "closed"
  property bool unfolded: false
  property bool sure: false
  readonly property bool wide: unfolded || hover.hovered
  readonly property color accent: Commons.Color.polkit.accent
  readonly property color textColor: Commons.Color.polkit.text

  function t(key) { return service ? service.strings.t(key) : "" }

  function unfold() {
    sure = false
    unfolded = true
    foldTimer.restart()
  }

  visible: shown
  onShownChanged: if (shown) unfold()
  onWideChanged: if (!wide) sure = false
  Connections {
    target: mark.service ? mark.service.shell : null
    ignoreUnknownSignals: true
    function onSessionLockedChanged() { if (mark.shown && !mark.service.shell.sessionLocked) mark.unfold() }
  }
  Timer { id: foldTimer; interval: 8000; onTriggered: mark.unfolded = false }

  anchors { top: true; right: true }
  margins { top: Style.space(8); right: Style.space(8) }
  implicitWidth: pill.width
  implicitHeight: pill.height
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.namespace: "oma-gami-unlocked"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  Rectangle {
    id: pill
    width: row.implicitWidth + Style.space(mark.wide ? 24 : 16)
    height: Style.space(32)
    radius: Style.cornerRadius
    color: Commons.Color.polkit.background
    border.width: Math.max(1, Style.space(2))
    border.color: mark.accent

    HoverHandler { id: hover }

    Row {
      id: row
      anchors.centerIn: parent
      spacing: Style.space(10)

      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: "󰿆"
        color: mark.accent
        font.family: Style.font.family
        font.pixelSize: Style.font.body + 4
      }

      Text {
        visible: mark.wide
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, Style.space(420))
        elide: Text.ElideMiddle
        maximumLineCount: 1
        textFormat: Text.PlainText
        text: {
          var names = mark.service ? mark.service.stillOpen : []
          if (names.length === 0) return mark.t("still.failed")
          if (names.length === 1) return mark.t("still.one").arg(names[0])
          return mark.t("still.more").arg(names[0]).arg(Commons.I18n.formatNumber(names.length - 1))
        }
        color: mark.textColor
        font.family: Style.font.menuFamily
        font.pixelSize: Style.font.body
      }

      Rectangle {
        visible: mark.wide && !!mark.service && mark.service.stillOpen.length > 0
        anchors.verticalCenter: parent.verticalCenter
        width: label.implicitWidth + Style.space(16)
        height: Style.space(22)
        radius: Style.cornerRadius
        color: Util.alpha(mark.accent, press.containsMouse ? 0.35 : 0.18)

        Text {
          id: label
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: mark.t(mark.sure ? "still.sure" : "still.anyway")
          color: mark.textColor
          font.family: Style.font.menuFamily
          font.pixelSize: Style.font.body
        }

        // The second click does it: the first says what may be lost.
        MouseArea {
          id: press
          anchors.fill: parent
          hoverEnabled: true
          onClicked: {
            if (!mark.sure) { mark.sure = true; return }
            mark.sure = false
            mark.service.lockNow(true)
          }
        }
      }
    }
  }
}
