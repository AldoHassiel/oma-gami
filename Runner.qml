import QtQuick
import Quickshell.Io

// One run of the oma-gami CLI. Calls back once with the exit code and both
// streams, after the process has exited and its output has been read.
Process {
  id: proc

  property var callback: null
  property string input: ""
  property bool hasInput: false
  property int exitCode: -1
  property bool exitedFlag: false
  property bool outDone: false
  property bool errDone: false

  stdinEnabled: hasInput
  stdout: StdioCollector { id: out; onStreamFinished: { proc.outDone = true; proc.finish() } }
  stderr: StdioCollector { id: err; onStreamFinished: { proc.errDone = true; proc.finish() } }

  onStarted: {
    if (hasInput) {
      write(input)
      input = ""
      stdinEnabled = false
    }
  }
  onExited: function(code) {
    exitCode = code
    exitedFlag = true
    finish()
  }

  function finish() {
    if (!exitedFlag || !outDone || !errDone) return
    var cb = callback
    callback = null
    if (cb) cb(exitCode, out.text, err.text)
    proc.destroy()
  }
}
