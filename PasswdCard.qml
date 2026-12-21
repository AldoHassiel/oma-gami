import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Geometry.js" as G

// Changes the drawer password, in the look of the unlock card. It asks for
// the current one even with the drawer open, so nobody at an unattended
// desktop can change it and shut its owner out.
BorderSurface {
  id: card

  property var service: null
  property var fold: null
  property bool shown: false
  // Where keyboard focus goes back to when the card closes.
  property var focusReturn: null

  readonly property bool busy: !!service && service.passwdBusy
  readonly property string serverError: service ? service.passwdError : ""
  readonly property int minLength: service ? service.minPassword : 8
  readonly property int fieldHeight: Math.max(Style.space(36), Style.spacing.controlHeight)
  property real shakeOffset: 0
  // Shown only after trying to save, not while typing.
  property bool tried: false
  property bool clearing: false

  // What is wrong with the fields as they are, or "".
  readonly property string localError: {
    if (newField.text.length < minLength) return "short"
    if (newField.text === currentField.text) return "same"
    if (repeatField.text !== newField.text) return "mismatch"
    return ""
  }
  readonly property string shownError: serverError !== "" ? serverError : tried ? localError : ""
  readonly property bool canSave: !busy && currentField.text.length > 0 && localError === ""

  function t(key) { return service ? service.strings.t(key) : "" }

  function errorText(code) {
    if (code === "short") return t("passwd.short").arg(Commons.I18n.formatNumber(minLength))
    if (code === "mismatch") return t("passwd.mismatch")
    if (code === "same") return t("passwd.same")
    if (code === "wrong") return t("passwd.wrong")
    if (code === "weak") return t("passwd.weak")
    if (code === "failed") return t("passwd.failed")
    return ""
  }

  function save() {
    tried = true
    if (!canSave) { shake.restart(); return }
    service.changePassword(currentField.text, newField.text)
  }

  function cancel() {
    if (busy) return
    service.closePasswd()
  }

  width: Style.space(360)
  height: column.implicitHeight + Style.spacing.panelPadding * 2
  readonly property var spot: G.cardSpot(fold, width, height, Style.space(24))
  x: spot.x + shakeOffset
  y: spot.y
  z: 20
  radius: Style.cornerRadius
  color: Commons.Color.polkit.background
  borderSpec: Border.surfaceSpec("polkit", shownError !== "" ? "border-error" : "border",
    shownError !== "" ? Commons.Color.polkit.borderError : Commons.Color.polkit.border, Math.max(1, Style.space(2)), "border-alpha")
  padding: Style.spacing.panelPadding

  visible: shown || opacity > 0
  opacity: shown ? 1 : 0
  scale: shown ? 1 : 0.97
  Behavior on opacity { NumberAnimation { duration: Style.duration(card.shown ? 180 : 120); easing.type: Easing.OutCubic } }
  Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

  onShownChanged: {
    clearing = true
    currentField.text = ""
    newField.text = ""
    repeatField.text = ""
    tried = false
    clearing = false
    if (shown) focusTimer.restart()
    else if (focusReturn) focusReturn.forceActiveFocus()
  }
  onServerErrorChanged: {
    if (serverError === "") return
    shake.restart()
    if (serverError === "wrong") {
      clearing = true
      currentField.text = ""
      clearing = false
      currentField.forceActiveFocus()
    }
  }

  Timer { id: focusTimer; interval: 16; onTriggered: currentField.forceActiveFocus() }

  SequentialAnimation {
    id: shake
    NumberAnimation { target: card; property: "shakeOffset"; to: -8; duration: Style.duration(35); easing.type: Easing.OutQuad }
    NumberAnimation { target: card; property: "shakeOffset"; to: 8; duration: Style.duration(50); easing.type: Easing.InOutQuad }
    NumberAnimation { target: card; property: "shakeOffset"; to: 0; duration: Style.duration(55); easing.type: Easing.OutQuad }
  }

  // Clicks on the card stay on it.
  MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }

  component Field: Rectangle {
    id: box
    property alias text: input.text
    property string placeholder: ""
    property var next: null
    function forceActiveFocus() { input.forceActiveFocus() }
    width: parent.width
    height: card.fieldHeight
    radius: Style.cornerRadius
    color: Qt.rgba(1, 1, 1, 0.04)
    border.width: 1
    border.color: input.activeFocus ? Util.alpha(Commons.Color.polkit.accent, 0.7) : Util.alpha(Commons.Color.polkit.border, 0.45)

    TextInput {
      id: input
      anchors.fill: parent
      anchors.leftMargin: Style.space(12)
      anchors.rightMargin: Style.space(12)
      verticalAlignment: TextInput.AlignVCenter
      clip: true
      echoMode: TextInput.Password
      passwordCharacter: "•"
      selectByMouse: true
      selectionColor: Util.alpha(Commons.Color.polkit.accent, 0.45)
      selectedTextColor: Commons.Color.polkit.text
      color: Commons.Color.polkit.text
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.body + 2
      maximumLength: 1024
      readOnly: card.busy
      // Typing again clears what the backend said, unless the card itself
      // is emptying the field.
      onTextChanged: if (!card.clearing && card.service && card.service.passwdError !== "") card.service.passwdError = ""
      // Enter goes on to the next field, and saves from the last one.
      onAccepted: if (box.next) box.next.forceActiveFocus(); else card.save()
      Keys.onEscapePressed: function(event) { card.cancel(); event.accepted = true }
    }

    Text {
      anchors.fill: parent
      anchors.leftMargin: Style.space(12)
      verticalAlignment: Text.AlignVCenter
      visible: input.text.length === 0
      textFormat: Text.PlainText
      text: box.placeholder
      color: Commons.Color.polkit.text
      opacity: 0.36
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.body + 2
      elide: Text.ElideRight
    }
  }

  Column {
    id: column
    anchors.fill: parent
    anchors.topMargin: card.contentTopInset
    anchors.rightMargin: card.contentRightInset
    anchors.bottomMargin: card.contentBottomInset
    anchors.leftMargin: card.contentLeftInset
    spacing: Style.space(10)

    Row {
      width: parent.width
      spacing: Style.space(10)
      Text {
        textFormat: Text.PlainText
        text: "\u{F0773}"
        color: card.shownError !== "" ? Commons.Color.polkit.textError : Commons.Color.polkit.accent
        font.family: Style.font.menuFamily
        font.pixelSize: Style.font.subtitle + 4
      }
      Text {
        width: parent.width - Style.space(40)
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: card.t("passwd.title")
        color: Commons.Color.polkit.text
        font.family: Style.font.menuFamily
        font.pixelSize: Style.font.subtitle
        font.bold: true
        wrapMode: Text.WordWrap
      }
    }

    Field { id: currentField; placeholder: card.t("passwd.current"); next: newField }
    Field { id: newField; placeholder: card.t("passwd.new"); next: repeatField }
    Field { id: repeatField; placeholder: card.t("passwd.repeat"); next: null }

    Text {
      width: parent.width
      visible: text !== ""
      textFormat: Text.PlainText
      text: card.busy ? card.t("passwd.busy") : card.errorText(card.shownError)
      color: card.busy ? Commons.Color.polkit.text : Commons.Color.polkit.textError
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.body
      wrapMode: Text.WordWrap
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: card.t("passwd.warn")
      color: Commons.Color.polkit.text
      opacity: 0.6
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.WordWrap
    }

    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button {
        text: card.t("passwd.cancel")
        enabled: !card.busy
        onClicked: card.cancel()
      }
      Button {
        text: card.t("passwd.save")
        bordered: true
        enabled: !card.busy
        onClicked: card.save()
      }
    }
  }
}
