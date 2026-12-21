// node tests/layout.test.mjs — checks the grid placement without Qt.
import fs from "node:fs"
import assert from "node:assert/strict"

const src = fs.readFileSync(new URL("../Layout.js", import.meta.url), "utf8").replace(".pragma library", "")
const L = new Function(src + "; return { arrange, cellAt, occupant }")()

const it = (id, pos) => (pos ? { id, pos } : { id })
const at = (res, id) => { const c = res.cells.find(c => c.item.id === id); return [c.col, c.row] }

// Loose items fill from the corner, row by row.
let r = L.arrange([it("a"), it("b"), it("c")], 2)
assert.deepEqual(at(r, "a"), [0, 0]); assert.deepEqual(at(r, "b"), [1, 0]); assert.deepEqual(at(r, "c"), [0, 1])
assert.equal(r.rows, 2)

// A pinned item keeps its cell, gaps and all; loose ones go around it.
r = L.arrange([it("a"), it("p", [0, 0]), it("b")], 3)
assert.deepEqual(at(r, "p"), [0, 0]); assert.deepEqual(at(r, "a"), [1, 0]); assert.deepEqual(at(r, "b"), [2, 0])
r = L.arrange([it("far", [2, 4]), it("a")], 3)
assert.deepEqual(at(r, "far"), [2, 4]); assert.deepEqual(at(r, "a"), [0, 0]); assert.equal(r.rows, 5)

// Two pins on one cell: the first keeps it, the second becomes loose.
r = L.arrange([it("x", [0, 0]), it("y", [0, 0])], 2)
assert.deepEqual(at(r, "x"), [0, 0]); assert.deepEqual(at(r, "y"), [1, 0])

// A pin beyond the columns there are now becomes loose.
r = L.arrange([it("w", [9, 0])], 3)
assert.deepEqual(at(r, "w"), [0, 0])

// Reserved cells (the way up) are skipped.
r = L.arrange([it("a")], 2, [[0, 0]])
assert.deepEqual(at(r, "a"), [1, 0])

// Hit testing from the right edge.
assert.deepEqual(L.cellAt(990, 10, 1000, 0, 100, 100, 5), { col: 0, row: 0 })
assert.deepEqual(L.cellAt(850, 250, 1000, 0, 100, 100, 5), { col: 1, row: 2 })
assert.equal(L.cellAt(1010, 10, 1000, 0, 100, 100, 5), null)
assert.equal(L.cellAt(100, 10, 1000, 0, 100, 100, 5), null, "past the last column")
assert.equal(L.occupant(r.cells, 1, 0).item.id, "a")
console.log("layout ok")
