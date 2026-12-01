import std/[os, strutils, tempfiles, unittest]
from std/posix import geteuid, Uid
from std/unicode import validateUtf8
import ../src/nife as app
import ../src/nife/[file_utils, types]

suite "file operations":
  setup:
    let root = createTempDir("nife-tests-", "")
    let source = root / "source"
    let destination = root / "destination"
    createDir(source)
    createDir(destination)

  teardown:
    removeDir(root)

  test "manager initialization binds the active panel to the caller's storage":
    var fm: FileManager
    initFileManager(fm)
    check fm.currentPanel == fm.leftPanel.addr
    check fm.currentPanel.path == getCurrentDir()

  test "copy a file with spaces and preserve executable permissions":
    let path = source / "my script"
    writeFile(path, "echo hello\n")
    setFilePermissions(path, {fpUserRead, fpUserWrite, fpUserExec})
    check copyFileOrDir(path, destination / "my script").success
    check readFile(destination / "my script") == "echo hello\n"
    check readFile(path) == "echo hello\n"
    check getFilePermissions(destination / "my script") == getFilePermissions(path)

  test "copy directories recursively including empty directories and links":
    createDir(source / "nested" / "empty")
    writeFile(source / "nested" / "file", "contents")
    createSymlink("file", source / "nested" / "link")
    createSymlink("missing", source / "dangling")
    let outcome = copyFileOrDir(source, destination / "tree")
    check outcome.success
    check readFile(destination / "tree" / "nested" / "file") == "contents"
    check dirExists(destination / "tree" / "nested" / "empty")
    check expandSymlink(destination / "tree" / "nested" / "link") == "file"
    check expandSymlink(destination / "tree" / "dangling") == "missing"

  test "move files and nonempty directories":
    writeFile(source / "file", "data")
    check moveFileOrDir(source / "file", destination / "file").success
    check not fileExists(source / "file")
    check readFile(destination / "file") == "data"
    createDir(source / "nested")
    writeFile(source / "nested" / "child", "child")
    check moveFileOrDir(source / "nested", destination / "nested").success
    check not dirExists(source / "nested")
    check readFile(destination / "nested" / "child") == "child"

  test "existing entries require explicit overwrite and directories are replaced":
    writeFile(source / "file", "new")
    writeFile(destination / "file", "old")
    check not copyFileOrDir(source / "file", destination / "file").success
    check readFile(destination / "file") == "old"
    check copyFileOrDir(source / "file", destination / "file", overwrite = true).success
    check readFile(destination / "file") == "new"
    createDir(source / "tree")
    createDir(destination / "tree")
    writeFile(source / "tree" / "new", "new")
    writeFile(destination / "tree" / "old", "old")
    check moveFileOrDir(source / "tree", destination / "tree", overwrite = true).success
    check not dirExists(source / "tree")
    check fileExists(destination / "tree" / "new")
    check not fileExists(destination / "tree" / "old")

  test "copy and move onto the same path never delete the source":
    writeFile(source / "file", "keep")
    for overwrite in [false, true]:
      check not copyFileOrDir(source / "file", source / "file", overwrite).success
      check not moveFileOrDir(source / "file", source / "." / "file", overwrite).success
    check readFile(source / "file") == "keep"
    check not copyFileOrDir(source, source, overwrite = true).success
    check fileExists(source / "file")

  test "reject aliases, hard links, descendants and ancestors before overwriting":
    writeFile(source / "file", "keep")
    createSymlink(source, root / "alias")
    check not copyFileOrDir(source / "file", root / "alias" / "file", true).success
    createHardlink(source / "file", destination / "hardlink")
    check not copyFileOrDir(source / "file", destination / "hardlink", true).success
    createDir(source / "child")
    createSymlink(source / "child", root / "child-alias")
    check not copyFileOrDir(source, source / "copy").success
    check not moveFileOrDir(source, root / "child-alias" / "copy").success
    check not copyFileOrDir(source / "child", source, true).success
    check readFile(source / "file") == "keep"
    # A sibling with a shared name prefix is a valid destination.
    check copyFileOrDir(source, root / "source-copy").success

  test "missing source and invalid destination report errors without modifying data":
    writeFile(destination / "file", "keep")
    let missing = moveFileOrDir(source / "missing", destination / "file", true)
    check not missing.success
    check missing.message.len > 0
    check readFile(destination / "file") == "keep"
    writeFile(source / "file", "source")
    check not copyFileOrDir(source / "file", root / "absent" / "file").success
    check readFile(source / "file") == "source"
    check not deleteFileOrDir(source / "missing").success

  test "a failed recursive copy preserves the existing destination":
    if geteuid() == Uid(0):
      skip() # Root can read directories regardless of their mode bits.
    else:
      createDir(source / "tree" / "blocked")
      createDir(destination / "tree")
      writeFile(destination / "tree" / "keep", "keep")
      setFilePermissions(source / "tree" / "blocked", {})
      try:
        let outcome = copyFileOrDir(source / "tree", destination / "tree", true)
        check not outcome.success
        check outcome.message.len > 0
        check readFile(destination / "tree" / "keep") == "keep"
        for kind, path in walkDir(destination):
          check not extractFilename(path).startsWith(".nife-")
      finally:
        setFilePermissions(source / "tree" / "blocked", {fpUserRead, fpUserWrite, fpUserExec})

  test "copy and move symbolic links themselves, including dangling links":
    writeFile(source / "target", "untouched")
    createSymlink(source / "target", source / "link")
    check copyFileOrDir(source / "link", destination / "link").success
    check symlinkExists(destination / "link")
    check expandSymlink(destination / "link") == source / "target"
    createSymlink("missing", source / "dangling")
    check moveFileOrDir(source / "dangling", destination / "dangling").success
    check not symlinkExists(source / "dangling")
    check expandSymlink(destination / "dangling") == "missing"
    check readFile(source / "target") == "untouched"

  test "overwriting destination links leaves their targets intact":
    writeFile(source / "file", "new")
    writeFile(destination / "target", "keep")
    createSymlink("target", destination / "link")
    check copyFileOrDir(source / "file", destination / "link", true).success
    check not symlinkExists(destination / "link")
    check readFile(destination / "link") == "new"
    check readFile(destination / "target") == "keep"
    createSymlink("missing", destination / "dangling")
    check not copyFileOrDir(source / "file", destination / "dangling").success
    check copyFileOrDir(source / "file", destination / "dangling", true).success

  test "recursive delete removes links without traversing their targets":
    writeFile(destination / "keep", "keep")
    createSymlink(destination, source / "directory-link")
    createSymlink("missing", source / "dangling")
    check getFileType(source / "directory-link") == ftSymlink
    check deleteFileOrDir(source / "directory-link").success
    check fileExists(destination / "keep")
    check deleteFileOrDir(source).success
    check not dirExists(source)
    check readFile(destination / "keep") == "keep"

  test "directory links remain navigable while being displayed as links":
    writeFile(destination / "file", "contents")
    createSymlink(destination, source / "link")
    var panel = initPanel(source, 40, 20)
    check panel.files[0].fileType == ftSymlink
    enterDirectory(panel)
    check panel.path == source / "link"
    check panel.files.len == 1
    check panel.files[0].name == "file"

  test "panel refresh clamps selection and updates filtered listings":
    for index in 0..9:
      writeFile(source / $index, "data")
    var panel = initPanel(source, 40, 8)
    moveToBottom(panel)
    for index in 1..9:
      removeFile(source / $index)
    updatePanel(panel)
    check panel.selectedIndex == 0
    check panel.startIndex == 0
    enterSearchMode(panel)
    updateSearchResults(panel, "new")
    writeFile(source / "new-file", "new")
    updatePanel(panel)
    check panel.files.len == 1
    check panel.files[0].name == "new-file"
    exitSearchMode(panel)
    check panel.files.len == 2

  test "copy and move keybindings refresh both panels and clear pending state":
    writeFile(source / "file", "data")
    var fm = FileManager(leftPanel: initPanel(source, 40, 20),
                         rightPanel: initPanel(destination, 40, 20))
    fm.currentPanel = fm.leftPanel.addr
    fm.pendingKey = 'c'
    check processInput(fm)
    check fm.operationMode == omCopy
    fm.pendingKey = 'v'
    check processInput(fm)
    check "same" in fm.statusMessage
    check fm.operationMode == omCopy
    check readFile(source / "file") == "data"
    fm.pendingKey = '\t'
    check processInput(fm)
    fm.pendingKey = 'v'
    check processInput(fm)
    check fm.operationMode == omNormal
    check fm.sourceFile == ""
    check fm.leftPanel.files.len == 1
    check fm.rightPanel.files.len == 1
    check readFile(destination / "file") == "data"
    fm.currentPanel = fm.leftPanel.addr
    fm.pendingKey = 'x'
    check processInput(fm)
    removeFile(destination / "file")
    fm.currentPanel = fm.rightPanel.addr
    fm.pendingKey = 'v'
    check processInput(fm)
    check fm.leftPanel.files.len == 0
    check fm.rightPanel.files.len == 1
    check fm.operationMode == omNormal

  test "refresh panels recovers when another panel's directory was moved":
    createDir(source / "nested")
    var fm = FileManager(leftPanel: initPanel(source, 40, 20),
                         rightPanel: initPanel(source / "nested", 40, 20))
    fm.currentPanel = fm.leftPanel.addr
    check moveFileOrDir(source / "nested", destination / "nested").success
    refreshPanels(fm)
    check fm.rightPanel.path == source
    check fm.rightPanel.files.len == 0

suite "confirmation text":
  test "short prompts retain the full question and choices":
    check confirmationText("Open notes.txt?", 80) == "Open notes.txt? (y/n): "

  test "long and Unicode prompts fit without splitting UTF-8 or hiding choices":
    for message in ["a".repeat(200), "資料📄".repeat(40)]:
      let prompt = confirmationText(message, 40)
      check prompt.len < 40
      check prompt.endsWith("... (y/n): ")
      check validateUtf8(prompt) == -1

  test "filenames cannot inject newlines or terminal control sequences":
    let prompt = confirmationText("Open line\nwith\ttabs\x1b[2J?", 80)
    check '\n' notin prompt
    check '\t' notin prompt
    check '\x1b' notin prompt
    check prompt.endsWith(" (y/n): ")

  test "very narrow terminals never overflow":
    for width in 0..12:
      check confirmationText("Open file?", width).len <= max(0, width - 1)
