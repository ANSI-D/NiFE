## NiFE - Nim File Explorer
## 
## A minimal terminal file manager inspired by Ranger FM
## Main application logic and entry point

import os
import terminal
when defined(posix):
  import posix
import nife/types
import nife/file_utils
import nife/ui
import nife/terminal_input

## Initialize the file manager (with default settings, might create a config file later)
proc initFileManager*(fm: var FileManager) =
  
  let (termWidth, termHeight) = terminalSize()
  let currentDir = getCurrentDir()
  let panelWidth = termWidth div 2
  let panelHeight = termHeight - 1
  
  fm = FileManager(
    leftPanel: initPanel(currentDir, panelWidth, panelHeight),
    rightPanel: initPanel(currentDir, panelWidth, panelHeight),
    terminalWidth: termWidth,
    terminalHeight: termHeight,
    statusMessage: "",
    operationMode: omNormal,
    sourceFile: "",
    searchQuery: "",
    pendingKey: '\0'
  )
  
  # Bind only after the manager is in its final location. Returning an object
  # containing a pointer to its own panel would leave a dangling pointer.
  fm.currentPanel = fm.leftPanel.addr

  ## Process the user input. Return false if it quits
proc inputAvailable(): bool =
  when defined(posix):
    var readSet: TFdSet
    FD_ZERO(readSet)
    FD_SET(STDIN_FILENO, readSet)
    var timeout: Timeval
    timeout.tv_sec = Time(0)
    timeout.tv_usec = Suseconds(0)
    let ready = select(STDIN_FILENO + 1, readSet.addr, nil, nil, timeout.addr)
    if ready > 0 and FD_ISSET(STDIN_FILENO, readSet) != 0:
      return true
  return false

proc processInput*(fm: var FileManager): bool =
  var ch: char
  if fm.pendingKey != '\0':
    ch = fm.pendingKey
    fm.pendingKey = '\0'
  else:
    ch = readKey()
  
  # Clear any previous status message
  fm.statusMessage = ""
  
  # Handle search input first (if in search mode)
  if fm.currentPanel.isSearchMode:
    case ch:
    of '\x1b': # Escape - could be exit or arrow keys
      # For simplicity, just exit search mode on escape
      exitSearchMode(fm.currentPanel[])
      fm.searchQuery = ""
      fm.statusMessage = "Search cancelled"
      return true
    of '\b', '\x7f': # Backspace
      if fm.searchQuery.len > 0:
        fm.searchQuery = fm.searchQuery[0..^2]
        updateSearchResults(fm.currentPanel[], fm.searchQuery)
      return true
    of '\r', '\n': # Enter - open selected file/directory
      if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
        let selectedFile = fm.currentPanel.files[fm.currentPanel.selectedIndex]
        if dirExists(selectedFile.path):
          # Store the selected file path before exiting search mode
          let targetPath = selectedFile.path
          exitSearchMode(fm.currentPanel[])
          fm.searchQuery = ""
          # Manually navigate to the selected directory
          fm.currentPanel.path = targetPath
          fm.currentPanel.selectedIndex = 0
          fm.currentPanel.startIndex = 0
          updatePanel(fm.currentPanel[])
        else:
          openFile(selectedFile.path)
      return true
    of 'j':
      moveDown(fm.currentPanel[])
      return true
    of 'k':
      moveUp(fm.currentPanel[])
      return true
    of 'l': # Right arrow alternative - open file/directory
      if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
        let selectedFile = fm.currentPanel.files[fm.currentPanel.selectedIndex]
        if dirExists(selectedFile.path):
          # Store the selected file path before exiting search mode
          let targetPath = selectedFile.path
          exitSearchMode(fm.currentPanel[])
          fm.searchQuery = ""
          # Manually navigate to the selected directory
          fm.currentPanel.path = targetPath
          fm.currentPanel.selectedIndex = 0
          fm.currentPanel.startIndex = 0
          updatePanel(fm.currentPanel[])
        else:
          openFile(selectedFile.path)
      return true
    of 'h': # Left arrow alternative - go to parent
      exitSearchMode(fm.currentPanel[])
      fm.searchQuery = ""
      goToParent(fm.currentPanel[])
      return true
    else:
      # Add character to search query if it's printable
      if ch >= ' ' and ch <= '~':
        fm.searchQuery.add(ch)
        updateSearchResults(fm.currentPanel[], fm.searchQuery)
      return true
  
  # Normal mode input handling
  case ch:
  of 'q':
    return false
  of 'h':
    goToParent(fm.currentPanel[])
  of 'l', '\r', '\n':
    if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
      let file = fm.currentPanel.files[fm.currentPanel.selectedIndex]
      if dirExists(file.path):
        enterDirectory(fm.currentPanel[])
      else:
        openFile(file.path)
  of '\x1b': # Escape sequence (arrow keys) or cancel operation
    var handledEscape = false
    for attempt in 0..2:
      if inputAvailable():
        let nextCh = readKey()
        if nextCh == '[':
          handledEscape = true
          let arrowKey = readKey()
          case arrowKey:
          of 'A': # Up arrow
            moveUp(fm.currentPanel[])
          of 'B': # Down arrow
            moveDown(fm.currentPanel[])
          of 'C': # Right arrow
            if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
              let file = fm.currentPanel.files[fm.currentPanel.selectedIndex]
              if dirExists(file.path):
                enterDirectory(fm.currentPanel[])
              else:
                openFile(file.path)
          of 'D': # Left arrow
            goToParent(fm.currentPanel[])
          else:
            discard
        else:
          fm.pendingKey = nextCh
        break
      else:
        sleep(1)
    if not handledEscape:
      if fm.operationMode != omNormal:
        fm.operationMode = omNormal
        fm.sourceFile = ""
        fm.statusMessage = "Operation cancelled"
  of 'j':
    moveDown(fm.currentPanel[])
  of 'k':
    moveUp(fm.currentPanel[])
  of 'g':
    moveToTop(fm.currentPanel[])
  of 'G':
    moveToBottom(fm.currentPanel[])
  of '\t': # Tab
    if not fm.dualPane:
      fm.statusMessage = "Press t to show two panels"
    elif fm.currentPanel == fm.leftPanel.addr:
      fm.currentPanel = fm.rightPanel.addr
    else:
      fm.currentPanel = fm.leftPanel.addr
  of 't': # Toggle single/dual panel view
    fm.dualPane = not fm.dualPane
  of 'R':
    updatePanel(fm.currentPanel[])
    fm.statusMessage = "Directory refreshed"
  of '?':
    showHelp()
  of ' ': # Space for preview
    if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
      let file = fm.currentPanel.files[fm.currentPanel.selectedIndex]
      if file.fileType == ftFile:
        showPreview(file.path, fm.terminalWidth, fm.terminalHeight)
  of 'c': # Copy file
    if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
      let file = fm.currentPanel.files[fm.currentPanel.selectedIndex]
      fm.operationMode = omCopy
      fm.sourceFile = file.path
      fm.statusMessage = "Copy mode: " & file.name & " (press 'v' to paste, ESC to cancel)"
  of 'x': # Cut/move file
    if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
      let file = fm.currentPanel.files[fm.currentPanel.selectedIndex]
      fm.operationMode = omMove
      fm.sourceFile = file.path
      fm.statusMessage = "Move mode: " & file.name & " (press 'v' to paste, ESC to cancel)"
  of 'v': # Paste file
    if fm.operationMode in [omCopy, omMove] and fm.sourceFile.len > 0:
      let fileName = extractFilename(fm.sourceFile)
      let destPath = fm.currentPanel.path / fileName
      
      let problem = validateTransfer(fm.sourceFile, destPath)
      if problem.len > 0:
        fm.statusMessage = problem
        return true

      let overwrite = pathExists(destPath)
      if overwrite:
        if not confirmAction("Replace " & destPath & "? Existing contents will be deleted."):
          fm.statusMessage = "Operation cancelled"
          return true
      
      var outcome: FileOperationResult
      if fm.operationMode == omCopy:
        outcome = copyFileOrDir(fm.sourceFile, destPath, overwrite)
        if outcome.success:
          fm.statusMessage = "Copied: " & fileName
      else: # omMove
        outcome = moveFileOrDir(fm.sourceFile, destPath, overwrite)
        if outcome.success:
          fm.statusMessage = "Moved: " & fileName
      
      if not outcome.success:
        fm.statusMessage = "Operation failed: " & outcome.message
      else:
        fm.operationMode = omNormal
        fm.sourceFile = ""
      
      refreshPanels(fm)
  of 'd': # Delete file
    if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
      let file = fm.currentPanel.files[fm.currentPanel.selectedIndex]
      if confirmAction("Permanently delete " & file.name & "? Directories are deleted recursively."):
        let outcome = deleteFileOrDir(file.path)
        if outcome.success:
          fm.statusMessage = "Deleted: " & file.name
          if fm.sourceFile.len > 0 and not pathExists(fm.sourceFile):
            fm.operationMode = omNormal
            fm.sourceFile = ""
        else:
          fm.statusMessage = "Delete failed: " & outcome.message
        refreshPanels(fm)
      else:
        fm.statusMessage = "Delete cancelled"
  of 'p': # Edit permissions
    if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
      let file = fm.currentPanel.files[fm.currentPanel.selectedIndex]
      try:
        let octal = promptMode(file.name, getMode(file.path))
        if octal.len == 0:
          fm.statusMessage = "Permission change cancelled"
        else:
          let outcome = setMode(file.path, octal)
          if outcome.success:
            fm.statusMessage = "Permissions: " & formatMode(getMode(file.path))
          else:
            fm.statusMessage = "Permission change failed: " & outcome.message
          refreshPanels(fm)
      except OSError as error:
        fm.statusMessage = "Cannot edit permissions: " & error.msg
  of '/': # Search
    if not fm.currentPanel.isSearchMode:
      enterSearchMode(fm.currentPanel[])
      fm.searchQuery = ""
      fm.statusMessage = "Search mode: Type to search, ESC to exit"
  else:
    discard
  
  return true

  # Entry point

proc main() =
  hideCursor()
  defer: showCursor()
  
  var fm: FileManager
  initFileManager(fm)
  
  while true:
    draw(fm)
    if not processInput(fm):
      break
  
  eraseScreen()
  setCursorPos(0, 0)
  echo "Exited NiFE"

when isMainModule:
  main()
