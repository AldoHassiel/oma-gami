import QtQuick
import qs.Commons
import qs.Commons as Commons

// The icon (or preview) and name of one drawer item.
Item {
  id: face
  property var owner: null
  property var item: null
  readonly property string kind: item ? String(item.kind || "") : ""

  Item {
    id: iconBox
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.top: parent.top
    anchors.topMargin: Style.space(10)
    width: Style.space(52)
    height: Style.space(52)

    Image {
      id: preview
      anchors.fill: parent
      source: face.item && face.item.preview ? "file://" + encodeURI(face.item.preview) : ""
      sourceSize.width: width * 2
      sourceSize.height: height * 2
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      cache: false
      visible: status === Image.Ready
    }

    Text {
      anchors.centerIn: parent
      visible: !preview.visible
      textFormat: Text.PlainText
      text: face.owner && face.item ? face.owner.glyphFor(face.item.mime, face.item.name, face.kind) : ""
      color: face.kind === "folder" || face.kind === "up" ? Commons.Color.polkit.accent : Qt.rgba(0.82, 0.85, 0.9, 0.9)
      font.family: Style.font.family
      font.pixelSize: Style.space(40)
    }
  }

  Text {
    anchors.top: iconBox.bottom
    anchors.topMargin: Style.space(6)
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width - Style.space(10)
    textFormat: Text.PlainText
    text: !face.item ? "" : face.kind === "up" && face.owner && face.owner.service
      ? face.owner.service.strings.t("folder.up") + "\n" + String(face.item.name || "")
      : String(face.item.name || "")
    color: Qt.rgba(0.86, 0.88, 0.92, 0.92)
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
    maximumLineCount: 2
    elide: Text.ElideRight
  }
}
