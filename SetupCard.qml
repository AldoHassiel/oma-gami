import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Geometry.js" as G

// Shown in the gap when there is no drawer yet: the password is chosen in a
// terminal, where the warning that it cannot be recovered is spelled out.
BorderSurface {
  id: card

  property var service: null
  property var fold: null
  property bool shown: false
  readonly property var spot: G.cardSpot(fold, width, height, Style.space(24))

  width: Style.space(320)
  height: column.implicitHeight + Style.spacing.panelPadding * 2
  x: spot.x
  y: spot.y
  radius: Style.cornerRadius
  color: Commons.Color.polkit.background
  borderSpec: Border.surfaceSpec("polkit", "border", Commons.Color.polkit.border, Math.max(1, Style.space(2)), "border-alpha")
  padding: Style.spacing.panelPadding

  visible: shown || opacity > 0
  opacity: shown ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: Style.duration(card.shown ? 180 : 120); easing.type: Easing.OutCubic } }

  Keys.onEscapePressed: card.service.cancelPrompt()
  onShownChanged: if (shown) forceActiveFocus()

  Column {
    id: column
    anchors.fill: parent
    anchors.topMargin: card.contentTopInset
    anchors.rightMargin: card.contentRightInset
    anchors.bottomMargin: card.contentBottomInset
    anchors.leftMargin: card.contentLeftInset
    spacing: Style.space(10)

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: card.service ? card.service.strings.t("setup.title") : ""
      color: Commons.Color.polkit.text
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.subtitle
      font.bold: true
      wrapMode: Text.WordWrap
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: card.service ? card.service.strings.t("setup.body") : ""
      color: Commons.Color.polkit.text
      opacity: 0.7
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.body
      wrapMode: Text.WordWrap
    }

    Button {
      text: card.service ? card.service.strings.t("setup.button") : ""
      onClicked: card.service.openSetup()
    }
  }
}
