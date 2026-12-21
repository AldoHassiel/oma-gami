import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Geometry.js" as G

// The drawer password, in the look of Omarchy's polkit dialog. It is not
// polkit and not the login password: `oma-gami unlock` checks it against the
// drawer's own key.
BorderSurface {
  id: card

  property var service: null
  property var fold: null
  property bool shown: false

  readonly property bool errorFlash: !!service && service.passwordError
  readonly property bool checking: !!service && service.passwordChecking
  readonly property int fieldHeight: Math.max(Style.space(42), Style.spacing.controlHeight)
  readonly property var spot: G.cardSpot(fold, width, height, Style.space(24))
  property real shakeOffset: 0

  width: Style.space(312)
  height: fieldHeight + Style.spacing.panelPadding * 2
  x: spot.x + shakeOffset
  y: spot.y
  radius: Style.cornerRadius
  color: Commons.Color.polkit.background
  borderSpec: Border.surfaceSpec("polkit", errorFlash ? "border-error" : "border",
    errorFlash ? Commons.Color.polkit.borderError : Commons.Color.polkit.border, Math.max(1, Style.space(2)), "border-alpha")
  padding: Style.spacing.panelPadding

  visible: shown || opacity > 0
  opacity: shown ? 1 : 0
  scale: shown ? 1 : 0.97
  Behavior on opacity { NumberAnimation { duration: Style.duration(card.shown ? 180 : 120); easing.type: Easing.OutCubic } }
  Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

  onShownChanged: {
    input.text = ""
    if (shown) focusTimer.restart()
  }
  onErrorFlashChanged: if (errorFlash) { input.text = ""; shake.restart() }

  Timer { id: focusTimer; interval: 16; onTriggered: input.forceActiveFocus() }

  SequentialAnimation {
    id: shake
    NumberAnimation { target: card; property: "shakeOffset"; to: -8; duration: Style.duration(35); easing.type: Easing.OutQuad }
    NumberAnimation { target: card; property: "shakeOffset"; to: 8; duration: Style.duration(50); easing.type: Easing.InOutQuad }
    NumberAnimation { target: card; property: "shakeOffset"; to: 0; duration: Style.duration(55); easing.type: Easing.OutQuad }
  }

  MouseArea { anchors.fill: parent; onClicked: input.forceActiveFocus() }

  Row {
    anchors.fill: parent
    anchors.topMargin: card.contentTopInset
    anchors.rightMargin: card.contentRightInset
    anchors.bottomMargin: card.contentBottomInset
    anchors.leftMargin: card.contentLeftInset
    spacing: Style.space(14)

    Text {
      width: Style.space(26)
      height: card.fieldHeight
      textFormat: Text.PlainText
      text: ""
      color: card.errorFlash ? Commons.Color.polkit.textError : Commons.Color.polkit.accent
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.iconLarge
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
    }

    Item {
      width: parent.width - Style.space(40)
      height: card.fieldHeight

      TextInput {
        id: input
        anchors.fill: parent
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        selectByMouse: true
        selectionColor: Util.alpha(Commons.Color.polkit.accent, 0.45)
        selectedTextColor: Commons.Color.polkit.text
        font.family: Style.font.menuFamily
        font.pixelSize: Style.font.iconLarge
        echoMode: TextInput.Password
        passwordCharacter: "•"
        color: card.errorFlash ? Commons.Color.polkit.textError : Commons.Color.polkit.text
        cursorVisible: activeFocus && !card.checking && !card.errorFlash
        readOnly: card.checking || card.errorFlash
        enabled: card.shown
        onAccepted: card.service.submitPassword(text)
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            card.service.cancelPrompt()
            event.accepted = true
          }
        }
      }

      Text {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        visible: input.text.length === 0
        textFormat: Text.PlainText
        text: !card.service ? "" : card.errorFlash ? card.service.strings.t("password.wrong")
          : card.checking ? card.service.strings.t("password.checking")
          : card.service.strings.t("password.placeholder")
        color: card.errorFlash ? Commons.Color.polkit.textError : Commons.Color.polkit.text
        opacity: card.errorFlash ? 1 : 0.36
        font.family: Style.font.menuFamily
        font.pixelSize: Style.font.iconLarge
        elide: Text.ElideRight
      }

      Rectangle {
        width: Math.max(1, Style.space(2))
        height: Style.space(24)
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        color: Commons.Color.polkit.text
        visible: input.activeFocus && input.text.length === 0 && !card.checking && !card.errorFlash
      }
    }
  }
}
