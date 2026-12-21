import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Geometry.js" as G
import "Layout.js" as L

// The drawer's contents in a grid from the corner outwards: folders first,
// then newest first, except what was moved by hand, which keeps its cell.
// Only cells that fit whole in the gap are shown, so a short pull shows the
// most recent items and the fully unfolded page shows them all (scrolling).
Item {
  id: grid

  property var service: null
  property var fold: null
  property string selectedId: ""
  // Where keyboard focus goes back to when the name field closes.
  property var focusReturn: null
  readonly property bool full: !!service && service.fullyOpen
  readonly property real cell: Style.space(104)
  readonly property real margin: Style.space(14)

  function glyphFor(mime, name, kind) {
    if (kind === "folder") return "\u{F024B}"
    if (kind === "up") return "\u{F005D}"
    var m = String(mime || "")
    if (m.indexOf("image/") === 0) return "\u{F021F}"
    if (m === "application/pdf") return "\u{F0226}"
    if (m.indexOf("video/") === 0) return "\u{F022B}"
    if (m.indexOf("audio/") === 0) return "\u{F0223}"
    if (m.indexOf("zip") !== -1 || m.indexOf("compressed") !== -1 || m.indexOf("tar") !== -1) return "\u{F05C4}"
    if (m.indexOf("text/") === 0 || m.indexOf("json") !== -1) return "\u{F0219}"
    return "\u{F0214}"
  }

  // Locking in the middle of something leaves nothing of it for next time.
  readonly property bool open: !!service && service.unlocked
  onOpenChanged: {
    if (open) return
    menu.visible = false
    namer.visible = false
    selectedId = ""
    if (dragId !== "") endDrag(false)
  }

  onFullChanged: if (!full) view.contentY = 0

  // Where to put a box of w × h by the point (x, y) so it stays whole in the
  // gap: towards the corner first, the way the gap opens.
  function placeBox(x, y, w, h) {
    var pad = Style.space(4)
    var tries = [[x, y - h], [x - w, y - h], [x, y], [x - w, y]]
    for (var i = 0; i < tries.length; i++) {
      var bx = Math.max(pad, Math.min(tries[i][0], width - w - pad))
      var by = Math.max(pad, Math.min(tries[i][1], height - h - pad))
      if (G.rectInGap(fold, bx, by, w, h, Style.space(4))) return { x: bx, y: by }
    }
    return {
      x: Math.max(pad, Math.min(x, width - w - pad)),
      y: Math.max(pad, Math.min(y - h, height - h - pad))
    }
  }

  // A right click on the bare part of the gap (not on a file) offers to make
  // a new file there. It sits behind the grid, so clicks on files never
  // reach it.
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.RightButton
    enabled: !!grid.service && grid.service.unlocked && grid.service.phase === "rest"
    onPressed: function(mouse) {
      if (!G.inGap(grid.fold, mouse.x, mouse.y)) { mouse.accepted = false; return }
      grid.selectedId = ""
      namer.visible = false
      menu.openAt("space", "", mouse.x, mouse.y)
    }
  }

  // ------------------------------------------------------------ the grid
  // Items sit in cells counted from the corner (Layout.js). One moved by
  // hand keeps its cell; the rest fill the free cells nearest the corner.
  readonly property real cellW: grid.cell
  readonly property real cellH: grid.cell + Style.space(8)
  readonly property int cols: Math.max(1, Math.floor(view.width / cellW))
  readonly property bool inFolder: !!service && service.currentFolder !== ""
  readonly property var liveLayout: L.arrange(service ? service.visibleItems : [], cols, inFolder ? [[0, 0]] : [])

  // What the Repeater shows. It is set rather than bound so it holds still
  // while something is being dragged: a new listing then waits for the drop.
  property var tiles: []
  property int rows: 0
  function relayout() {
    if (dragId !== "") return
    var list = []
    if (inFolder) {
      var here = service.currentFolderItem
      list.push({ item: { id: "", kind: "up", name: here ? String(here.name) : "" }, col: 0, row: 0 })
    }
    rows = liveLayout.rows
    tiles = list.concat(liveLayout.cells)
  }
  onLiveLayoutChanged: relayout()
  Component.onCompleted: relayout()

  // ------------------------------------------------------- moving by hand
  property string dragId: ""
  property var dragItem: null
  property var dragFrom: null
  property point dragPoint: Qt.point(0, 0)
  property var dropTarget: null
  // A file dragged off the gap leaves as a system drag (to Folio, a chat…).
  property bool dragOutward: false

  function cellRectInGap(col, row) {
    var p = view.mapToItem(grid, view.width - (col + 1) * cellW, row * cellH - view.contentY)
    return G.rectInGap(fold, p.x + 4, p.y + 4, cellW - 8, cellH - 8, Style.space(6))
  }

  function beginDrag(tile, p) {
    dragId = tile.itemId
    dragItem = tile.modelData.item
    dragFrom = { col: tile.modelData.col, row: tile.modelData.row }
    dragOutward = false
    namer.visible = false
    menu.visible = false
    dragTo(p)
  }

  function dragTo(p) {
    dragPoint = p
    var v = grid.mapToItem(view, p.x, p.y)
    var cell = L.cellAt(v.x, v.y + view.contentY, view.width, 0, cellW, cellH, cols)
    if (!cell || !G.inGap(fold, p.x, p.y)) { dropTarget = null; return }
    var who = L.occupant(tiles, cell.col, cell.row)
    var other = who && String(who.item.id) !== dragId ? who : null
    if (other && other.item.kind === "up") {
      var here = service.currentFolderItem
      dropTarget = { into: here ? String(here.parent || "") : "", col: cell.col, row: cell.row }
    } else if (other && other.item.kind === "folder") {
      dropTarget = { into: String(other.item.id), col: cell.col, row: cell.row }
    } else if (cellRectInGap(cell.col, cell.row)) {
      dropTarget = { col: cell.col, row: cell.row, swap: other ? String(other.item.id) : "" }
    } else {
      dropTarget = null
    }
  }

  function endDrag(apply) {
    var id = dragId, from = dragFrom, target = dropTarget
    dragId = ""
    dragItem = null
    dropTarget = null
    dragOutward = false
    // Later, so the tile that got the release is not rebuilt under its own handler.
    Qt.callLater(function() {
      if (apply && target) grid.applyDrop(id, from, target)
      grid.relayout()
    })
  }

  function applyDrop(id, from, target) {
    if (target.into !== undefined) { service.moveItems([id], target.into); return }
    if (from && from.col === target.col && from.row === target.row) return
    // Like icons on a desktop: everything stays where it is now, the item
    // takes the cell it was dropped on, and whoever was there takes its old one.
    var cells = []
    for (var i = 0; i < tiles.length; i++) {
      var t = tiles[i]
      var tid = String(t.item.id)
      if (t.item.kind === "up") continue
      if (tid === id) cells.push({ id: tid, col: target.col, row: target.row })
      else if (tid === target.swap && from) cells.push({ id: tid, col: from.col, row: from.row })
      else cells.push({ id: tid, col: t.col, row: t.row })
    }
    service.placeItems(cells)
  }

  Flickable {
    id: view
    anchors.fill: parent
    anchors.margins: grid.margin
    anchors.topMargin: grid.margin + Style.space(4)
    contentWidth: width
    contentHeight: Math.max(height, grid.rows * grid.cellH)
    interactive: grid.full && grid.dragId === ""
    boundsBehavior: Flickable.StopAtBounds
    clip: false

    // Where a dragged item will land.
    Rectangle {
      visible: !!grid.dropTarget && grid.dropTarget.into === undefined && !grid.dragOutward
      x: grid.dropTarget ? view.width - (grid.dropTarget.col + 1) * grid.cellW + Style.space(3) : 0
      y: grid.dropTarget ? grid.dropTarget.row * grid.cellH + Style.space(3) : 0
      width: grid.cellW - Style.space(6)
      height: grid.cellH - Style.space(6)
      radius: Style.cornerRadius
      color: Qt.rgba(1, 1, 1, 0.04)
      border.width: 1
      border.color: Util.alpha(Commons.Color.polkit.accent, 0.5)
    }

    Repeater {
      model: grid.tiles

      delegate: Item {
        id: tile
        required property var modelData
        width: grid.cellW
        height: grid.cellH
        x: view.width - (modelData.col + 1) * grid.cellW
        y: modelData.row * grid.cellH

        readonly property var item: modelData.item
        readonly property string itemId: String(item.id || "")
        readonly property bool isUp: item.kind === "up"
        readonly property bool isFolder: item.kind === "folder"
        readonly property bool dragged: grid.dragId !== "" && grid.dragId === itemId
        readonly property bool dropInto: !!grid.dropTarget && grid.dropTarget.into !== undefined
          && grid.dropTarget.col === modelData.col && grid.dropTarget.row === modelData.row
        // Where files from other apps dropped on this tile go.
        readonly property string folderTarget: isFolder ? itemId
          : isUp && grid.service && grid.service.currentFolderItem ? String(grid.service.currentFolderItem.parent || "") : ""
        readonly property bool inside: {
          view.contentY
          view.width
          tile.x
          tile.y
          grid.fold
          var p = tile.mapToItem(grid, 0, 0)
          return G.rectInGap(grid.fold, p.x + 4, p.y + 4, width - 8, height - 8, Style.space(6))
        }
        readonly property string filePath: grid.service && grid.service.paths[itemId] ? grid.service.paths[itemId] : ""

        visible: inside
        enabled: inside
        opacity: dragged && !grid.dragOutward ? 0.35 : 1

        function ensurePath(then) {
          if (filePath !== "") { if (then) then(filePath); return }
          grid.service.materialize(itemId, function(path) { if (then) then(path) })
        }

        Rectangle {
          anchors.fill: parent
          anchors.margins: Style.space(3)
          radius: Style.cornerRadius
          readonly property bool lit: tile.dropInto || externalDrop.containsDrag || (grid.selectedId === tile.itemId && !tile.isUp)
          color: lit ? Util.alpha(Commons.Color.polkit.accent, 0.28)
            : mouse.containsMouse && grid.dragId === "" ? Qt.rgba(1, 1, 1, 0.06) : "transparent"
          border.width: lit ? 1 : 0
          border.color: Util.alpha(Commons.Color.polkit.accent, 0.6)
        }

        TileFace {
          anchors.fill: parent
          owner: grid
          item: tile.item
        }

        // Decrypt into memory ahead of a drag out.
        Timer { id: warm; interval: 80; onTriggered: tile.ensurePath(null) }

        MouseArea {
          id: mouse
          anchors.fill: parent
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          hoverEnabled: true
          preventStealing: true
          property point pressAt: Qt.point(0, 0)
          property bool armed: false

          onContainsMouseChanged: {
            if (containsMouse && !tile.isFolder && !tile.isUp) warm.restart(); else warm.stop()
          }
          onPressed: function(m) {
            if (m.button === Qt.RightButton) {
              armed = false
              if (tile.isUp) return
              grid.selectedId = tile.itemId
              var at = tile.mapToItem(grid, m.x, m.y)
              namer.visible = false
              menu.openAt("item", tile.itemId, at.x, at.y)
              return
            }
            grid.selectedId = tile.isUp ? "" : tile.itemId
            pressAt = Qt.point(m.x, m.y)
            armed = !tile.isUp
          }
          onPositionChanged: function(m) {
            if (!pressed || !armed || grid.dragOutward) return
            var p = tile.mapToItem(grid, m.x, m.y)
            if (grid.dragId === "") {
              if (Math.hypot(m.x - pressAt.x, m.y - pressAt.y) < Style.space(6)) return
              grid.beginDrag(tile, p)
            }
            grid.dragTo(p)
            // Off the gap a file turns into a system drag, to be dropped in
            // another app; a folder just waits to come back.
            if (!tile.isFolder && !G.inGap(grid.fold, p.x, p.y) && tile.filePath !== "") {
              grid.dropTarget = null
              grid.dragOutward = true
            }
          }
          onReleased: {
            armed = false
            if (tile.dragged && !grid.dragOutward) grid.endDrag(true)
          }
          onCanceled: {
            armed = false
            if (tile.dragged && !grid.dragOutward) grid.endDrag(false)
          }
          onDoubleClicked: function(m) {
            if (m.button !== Qt.LeftButton) return
            if (tile.isUp) grid.service.leaveFolder()
            else grid.service.openItem(tile.itemId)
            grid.selectedId = ""
          }
        }

        // Files from other apps dropped on a folder (or on the way up) go in there.
        DropArea {
          id: externalDrop
          anchors.fill: parent
          enabled: (tile.isFolder || tile.isUp) && grid.dragId === ""
          onDropped: function(drop) {
            if (drop.hasUrls) grid.service.putUrls(drop.urls, tile.folderTarget)
            // As a copy: the backend deletes the original, once it is stored, and
            // the app it came from must not do it before.
            drop.accept(Qt.CopyAction)
          }
        }

        Drag.active: tile.dragged && grid.dragOutward
        Drag.dragType: Drag.Automatic
        Drag.supportedActions: Qt.CopyAction
        Drag.mimeData: ({ "text/uri-list": (tile.filePath !== "" && grid.service ? grid.service.fileUrl(tile.filePath) : "") + "\r\n" })
        Drag.onDragFinished: {
          grid.service.forgetPath(tile.itemId)
          grid.endDrag(false)
        }
      }
    }
  }

  // What follows the pointer while an item is moved.
  TileFace {
    visible: grid.dragId !== "" && !grid.dragOutward && !!grid.dragItem
    owner: grid
    item: grid.dragItem
    width: grid.cellW
    height: grid.cellH
    x: grid.dragPoint.x - width / 2
    y: grid.dragPoint.y - height / 3
    opacity: 0.85
    z: 5
  }

  Text {
    // In the middle of the screen once the page is fully unfolded; in the
    // middle of the fold while it is only partly open.
    readonly property var at: grid.full ? ({ x: grid.width / 2, y: grid.height / 2 })
      : grid.fold ? G.gapCentroid(grid.fold) : ({ x: 0, y: 0 })
    x: at.x - width / 2
    y: at.y - height / 2
    width: Style.space(grid.full ? 420 : 240)
    visible: !!grid.service && grid.service.unlocked && !grid.service.listing && grid.service.visibleItems.length === 0
    textFormat: Text.PlainText
    text: grid.service ? grid.service.strings.t("empty") : ""
    color: Qt.rgba(0.86, 0.88, 0.92, 0.5)
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.WordWrap
  }

  // ----------------------------------------------------------- context menu
  MouseArea {
    anchors.fill: parent
    visible: menu.visible || namer.visible
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onPressed: { menu.visible = false; namer.cancel() }
  }

  Rectangle {
    id: menu
    property string mode: "item"
    property string targetId: ""
    // Deleting cannot be undone, so it takes a second click.
    property bool sure: false
    property real atX: 0
    property real atY: 0
    readonly property var entries: mode === "item" ? [
        { key: "menu.open", action: "open" },
        { key: "menu.restore", action: "restore" },
        { key: "menu.delete", action: "delete" }
      ] : [
        { key: "menu.newFolder", action: "newFolder", glyph: "\u{F0257}" },
        { key: "menu.newText", action: "newText", glyph: "\u{F0219}" },
        { key: "menu.newNote", action: "newNote", glyph: "\u{F0354}" },
        { key: "menu.paste", action: "paste", glyph: "\u{F0192}" },
        { separator: true },
        { key: "menu.flapWindows", action: "flapWindows", glyph: "\u{F0132}", check: true },
        { key: "menu.passwd", action: "passwd", glyph: "\u{F0773}" }
      ]
    visible: false
    width: Style.space(mode === "item" ? 210 : 230)
    height: menuColumn.implicitHeight + Style.space(8)
    radius: Style.cornerRadius
    color: Commons.Color.polkit.background
    border.width: 1
    border.color: Util.alpha(Commons.Color.polkit.border, 0.8)

    function openAt(newMode, id, x, y) {
      mode = newMode
      targetId = id
      sure = false
      atX = x
      atY = y
      visible = true
      var at = grid.placeBox(x, y, width, height)
      menu.x = at.x
      menu.y = at.y
    }

    Column {
      id: menuColumn
      anchors.fill: parent
      anchors.margins: Style.space(4)

      Repeater {
        model: menu.entries
        delegate: Rectangle {
          required property var modelData
          width: menuColumn.width
          height: modelData.separator ? Style.space(9) : Style.space(30)
          radius: Style.cornerRadius
          color: rowHover.hovered && !modelData.separator ? Qt.rgba(1, 1, 1, 0.08) : "transparent"
          HoverHandler { id: rowHover }
          Rectangle {
            visible: !!modelData.separator
            anchors.verticalCenter: parent.verticalCenter
            x: Style.space(8)
            width: parent.width - Style.space(16)
            height: 1
            color: Util.alpha(Commons.Color.polkit.border, 0.5)
          }
          Text {
            id: rowGlyph
            visible: !!modelData.glyph
            anchors.left: parent.left
            anchors.leftMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            width: visible ? Style.space(20) : 0
            textFormat: Text.PlainText
            // A setting shows a box ticked or not.
            text: modelData.check ? (grid.service && grid.service.flapWindows ? "\u{F0132}" : "\u{F0131}")
              : modelData.glyph || ""
            color: Commons.Color.polkit.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.body + 2
          }
          Text {
            anchors.left: rowGlyph.right
            anchors.leftMargin: rowGlyph.visible ? Style.space(6) : Style.space(10)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: !grid.service || !modelData.key ? ""
              : grid.service.strings.t(modelData.action === "delete" && menu.sure ? "menu.deleteSure" : modelData.key)
            color: modelData.action === "delete" ? Commons.Color.polkit.textError : Commons.Color.polkit.text
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }
          TapHandler {
            enabled: !modelData.separator
            onTapped: {
              if (modelData.action === "delete" && !menu.sure) { menu.sure = true; return }
              var id = menu.targetId
              menu.visible = false
              var a = modelData.action
              if (a === "open") grid.service.openItem(id)
              else if (a === "restore") grid.service.restoreItem(id)
              else if (a === "delete") grid.service.deleteItem(id)
              else if (a === "newFolder") namer.ask(grid.service.strings.t("new.folder"), menu.atX, menu.atY, true)
              else if (a === "newText") namer.ask(grid.service.strings.t("new.text") + ".txt", menu.atX, menu.atY)
              else if (a === "newNote") namer.ask(grid.service.strings.t("new.note") + ".md", menu.atX, menu.atY)
              else if (a === "paste") grid.service.paste()
              else if (a === "passwd") grid.service.openPasswd()
              else if (a === "flapWindows") grid.service.setFlapWindows(!grid.service.flapWindows)
            }
          }
        }
      }
    }
  }

  // ------------------------------------------------------------ name a file
  BorderSurface {
    id: namer
    visible: false
    width: Style.space(300)
    height: nameField.implicitHeight + Style.space(24)
    radius: Style.cornerRadius
    color: Commons.Color.polkit.background
    borderSpec: Border.surfaceSpec("polkit", "border", Commons.Color.polkit.border, Math.max(1, Style.space(2)), "border-alpha")

    property bool folder: false
    function ask(name, x, y, forFolder) {
      folder = !!forFolder
      var free = grid.service.freeName(name)
      nameField.text = free
      var at = grid.placeBox(x, y, width, height)
      namer.x = at.x
      namer.y = at.y
      visible = true
      nameField.forceActiveFocus()
      var dot = free.lastIndexOf(".")
      nameField.select(0, dot > 0 && !folder ? dot : free.length)
    }
    function cancel() {
      if (!visible) return
      visible = false
      if (grid.focusReturn) grid.focusReturn.forceActiveFocus()
    }
    function accept() {
      var name = nameField.text.trim()
      if (name === "") return
      var makeFolder = folder
      cancel()
      if (makeFolder) grid.service.makeFolder(grid.service.freeName(name))
      else grid.service.createFile(grid.service.freeName(name))
    }

    TextInput {
      id: nameField
      anchors.fill: parent
      anchors.leftMargin: Style.space(12)
      anchors.rightMargin: Style.space(12)
      verticalAlignment: TextInput.AlignVCenter
      clip: true
      selectByMouse: true
      selectionColor: Util.alpha(Commons.Color.polkit.accent, 0.45)
      selectedTextColor: Commons.Color.polkit.text
      color: Commons.Color.polkit.text
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.body + 2
      maximumLength: 200
      onAccepted: namer.accept()
      Keys.onEscapePressed: function(event) { namer.cancel(); event.accepted = true }
    }
  }
}
