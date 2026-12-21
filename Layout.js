.pragma library

// Grid placement of the drawer's items, like icons on a desktop.
//
// Cells are counted from the top-right corner: col 0 is the rightmost
// column, row 0 the top row. An item moved by hand keeps its cell ("pos" in
// its metadata); the others fill the free cells nearest the corner, row by
// row, in the order given (folders first, then newest first), so a short
// pull still shows the newest items.
//
// reserved: cells taken before anything else ([[col, row], …]), such as the
// way back up inside a folder.

function key(col, row) { return col + "," + row }

function arrange(items, cols, reserved) {
  cols = Math.max(1, Math.floor(cols))
  var taken = ({})
  var placed = []
  var rows = 0
  var res = reserved || []
  for (var r = 0; r < res.length; r++) {
    taken[key(res[r][0], res[r][1])] = true
    rows = Math.max(rows, res[r][1] + 1)
  }
  var loose = []
  for (var i = 0; i < items.length; i++) {
    var it = items[i]
    var pos = it && it.pos
    var ok = pos && pos.length === 2 && pos[0] >= 0 && pos[1] >= 0 && pos[0] < cols
      && Math.floor(pos[0]) === pos[0] && Math.floor(pos[1]) === pos[1]
    if (ok && !taken[key(pos[0], pos[1])]) {
      taken[key(pos[0], pos[1])] = true
      placed.push({ item: it, col: pos[0], row: pos[1] })
      rows = Math.max(rows, pos[1] + 1)
    } else {
      loose.push(it)
    }
  }
  var cell = 0
  for (var j = 0; j < loose.length; j++) {
    while (taken[key(cell % cols, Math.floor(cell / cols))]) cell++
    var c = cell % cols, rr = Math.floor(cell / cols)
    taken[key(c, rr)] = true
    placed.push({ item: loose[j], col: c, row: rr })
    rows = Math.max(rows, rr + 1)
    cell++
  }
  return { cells: placed, rows: rows }
}

// The cell under a point, given the grid's right edge, top, and cell size.
function cellAt(x, y, right, top, cellW, cellH, cols) {
  var col = Math.floor((right - x) / cellW)
  var row = Math.floor((y - top) / cellH)
  if (col < 0 || row < 0 || col >= cols) return null
  return { col: col, row: row }
}

// Who sits in a cell, or null.
function occupant(cells, col, row) {
  for (var i = 0; i < cells.length; i++)
    if (cells[i].col === col && cells[i].row === row) return cells[i]
  return null
}
