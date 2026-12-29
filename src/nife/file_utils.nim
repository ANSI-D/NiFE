## NiFE File Utilities
## 
## This module contains file system operations and utilities.

import os
import strutils
import strformat
import algorithm
import terminal
import std/tempfiles
from std/unicode import runes, toUTF8
when defined(posix):
  import std/termios
  from std/posix import Mode, Stat, chmod, lstat, S_ISLNK
import ./types
import ./terminal_input

proc getFileType*(path: string): FileType =
  ## Determine the type of a file or directory
  if symlinkExists(path):
    return ftSymlink
  elif dirExists(path):
    return ftDirectory
  elif fpUserExec in getFilePermissions(path):
    return ftExecutable
  else:
    return ftFile

proc formatFileSize*(size: int64): string =
  ## Format file size in human-readable format
  if size < 1024:
    return $size & "B"
  elif size < 1024 * 1024:
    return fmt"{size div 1024}K"
  elif size < 1024 * 1024 * 1024:
    return fmt"{size div (1024 * 1024)}M"
  else:
    return fmt"{size div (1024 * 1024 * 1024)}G"

proc getFileItems*(path: string): seq[FileItem] =
  ## Get all files and directories in the given path
  result = @[]
  
  if not dirExists(path):
    return result
  
  try:
    for kind, filePath in walkDir(path):
      let fileName = extractFilename(filePath)
      if fileName == "." or fileName == "..":
        continue
      
      # Small optimization: walkDir's kind parameter instead of calling getFileType
      let fileType = case kind
        of pcLinkToFile, pcLinkToDir: ftSymlink
        of pcFile:
          if fpUserExec in getFilePermissions(filePath):
            ftExecutable
          else:
            ftFile
        of pcDir: ftDirectory
      
      var item = FileItem(
        name: fileName,
        path: filePath,
        fileType: fileType,
        isHidden: fileName.startsWith(".")
      )
      
      try:
        let info = getFileInfo(filePath, followSymlink = false)
        item.size = info.size
      except:
        item.size = 0
      
      result.add(item)
  except:
    discard
  
  # Sort: directories first, then files, alphabetically
  result.sort do (a, b: FileItem) -> int:
    if a.fileType == ftDirectory and b.fileType != ftDirectory:
      return -1
    elif a.fileType != ftDirectory and b.fileType == ftDirectory:
      return 1
    else:
      return cmp(a.name.toLowerAscii(), b.name.toLowerAscii())

proc filterFiles*(files: seq[FileItem], query: string): seq[FileItem]

proc updatePanel*(panel: var Panel) =
  ## Update panel contents by rescanning the directory
  panel.files = getFileItems(panel.path)
  if panel.isSearchMode:
    panel.allFiles = panel.files
    panel.files = filterFiles(panel.allFiles, panel.searchQuery)
  if panel.selectedIndex >= panel.files.len:
    panel.selectedIndex = max(0, panel.files.len - 1)
  let visibleHeight = max(1, panel.height - 4)
  panel.startIndex = min(panel.startIndex, max(0, panel.files.len - visibleHeight))
  panel.startIndex = min(panel.startIndex, panel.selectedIndex)

proc refreshPanels*(fm: var FileManager) =
  ## Refresh both views, recovering if an operation removed an open directory.
  for panel in [fm.leftPanel.addr, fm.rightPanel.addr]:
    while not dirExists(panel.path):
      let parent = parentDir(panel.path)
      if parent == panel.path or parent.len == 0:
        break
      panel.path = parent
    updatePanel(panel[])

proc initPanel*(path: string, width, height: int): Panel =
  ## Initialize a new panel with the given path and dimensions
  result = Panel(
    path: path,
    selectedIndex: 0,
    startIndex: 0,
    width: width,
    height: height,
    searchQuery: "",
    isSearchMode: false
  )
  updatePanel(result)

proc promptText(message, suffix: string, width: int): string =
  ## Keep the suffix visible and leave the last column unused to avoid wrap.
  ## A UTF-8 byte budget is conservative for wide and combining characters.
  let available = max(0, width - 1)
  if available < suffix.len:
    return suffix[0..<available]
  var safeMessage = ""
  for rune in message.runes:
    let code = int(rune)
    if code < 32 or code in 127..159:
      safeMessage.add('?')
    else:
      safeMessage.add(rune.toUTF8)
  let budget = available - suffix.len
  if safeMessage.len > budget:
    let limit = max(0, budget - 3)
    result = ""
    for rune in safeMessage.runes:
      let encoded = rune.toUTF8
      if result.len + encoded.len > limit:
        break
      result.add(encoded)
    result.add(".".repeat(min(3, budget)))
  else:
    result = safeMessage
  result.add(suffix)

proc confirmationText*(message: string, width: int): string =
  ## Format a yes/no question, shortening it to keep the choices visible.
  promptText(message, " (y/n): ", width)

proc drawPrompt(text: string, height: int) =
  ## Draw on the status line without clearing either panel.
  resetAttributes()
  setCursorPos(0, max(0, height - 1))
  eraseLine()
  setBackgroundColor(bgYellow)
  setForegroundColor(fgBlack)
  stdout.write(text)
  stdout.flushFile()

proc confirmAction*(message: string): bool =
  ## Ask on the status line without clearing either panel.
  let (width, height) = terminalSize()
  drawPrompt(confirmationText(message, width), height)
  defer:
    resetAttributes()
    stdout.flushFile()
  let response = readKey()
  return response == 'y' or response == 'Y'

proc openFile*(filePath: string) =
  ## Confirm before opening a file with the system's default application.
  if not confirmAction("Do you want to open this file: " & extractFilename(filePath) & "?"):
    return
  # A terminal viewer must finish before NiFE resumes reading and drawing.
  # Restore the terminal even if the viewer leaves its mode or cursor changed.
  when defined(posix):
    let fd = getFileHandle(stdin)
    var savedMode: Termios
    let haveMode = tcGetAttr(fd, savedMode.addr) == 0
  resetAttributes()
  eraseScreen()
  setCursorPos(0, 0)
  showCursor()
  stdout.flushFile()
  defer:
    when defined(posix):
      if haveMode:
        discard tcSetAttr(fd, TCSANOW, savedMode.addr)
    resetAttributes()
    hideCursor()
    stdout.flushFile()
  when defined(linux):
    discard execShellCmd("xdg-open " & quoteShell(filePath))
  elif defined(macosx):
    discard execShellCmd("open " & quoteShell(filePath))
  else:
    echo "File opening not supported on this platform"

proc filterFiles*(files: seq[FileItem], query: string): seq[FileItem] =
  ## Filter files based on search query (case-insensitive)
  result = @[]
  if query.len == 0:
    return files
  
  let lowerQuery = query.toLowerAscii()
  for file in files:
    if lowerQuery in file.name.toLowerAscii():
      result.add(file)

proc enterSearchMode*(panel: var Panel) =
  ## Enter search mode for the panel
  panel.isSearchMode = true
  panel.allFiles = panel.files  # Backup current files
  panel.searchQuery = ""
  panel.selectedIndex = 0
  panel.startIndex = 0

proc exitSearchMode*(panel: var Panel) =
  ## Exit search mode and restore all files
  panel.isSearchMode = false
  panel.files = panel.allFiles
  panel.searchQuery = ""
  panel.selectedIndex = 0
  panel.startIndex = 0

proc updateSearchResults*(panel: var Panel, query: string) =
  ## Update search results based on query
  panel.searchQuery = query
  if query.len == 0:
    panel.files = panel.allFiles
  else:
    panel.files = filterFiles(panel.allFiles, query)
  
  panel.selectedIndex = 0
  panel.startIndex = 0

## Navigate to the parent directory
proc goToParent*(panel: var Panel) =
  let parentPath = parentDir(panel.path)
  if parentPath != panel.path and dirExists(parentPath):
    panel.path = parentPath
    if panel.isSearchMode:
      exitSearchMode(panel)
    updatePanel(panel)
    
    
## Enter the selected directory
proc enterDirectory*(panel: var Panel) =
  if panel.selectedIndex < panel.files.len:
    let selectedFile = panel.files[panel.selectedIndex]
    if dirExists(selectedFile.path):
      panel.path = selectedFile.path
      panel.selectedIndex = 0
      panel.startIndex = 0
      updatePanel(panel)

## Move selection up in the file list
proc moveUp*(panel: var Panel) =
  if panel.selectedIndex > 0:
    panel.selectedIndex.dec
    if panel.selectedIndex < panel.startIndex:
      panel.startIndex = panel.selectedIndex

## Move selection down in the file list
proc moveDown*(panel: var Panel) =
  if panel.selectedIndex < panel.files.len - 1:
    panel.selectedIndex.inc
    let visibleHeight = panel.height - 4
    if panel.selectedIndex >= panel.startIndex + visibleHeight:
      panel.startIndex = panel.selectedIndex - visibleHeight + 1

proc moveToTop*(panel: var Panel) =
  ## Move selection to the top of the file list
  panel.selectedIndex = 0
  panel.startIndex = 0

proc moveToBottom*(panel: var Panel) =
  ## Move selection to the bottom of the file list
  if panel.files.len > 0:
    panel.selectedIndex = panel.files.len - 1
    let visibleHeight = panel.height - 4
    if panel.files.len > visibleHeight:
      panel.startIndex = panel.files.len - visibleHeight
    else:
      panel.startIndex = 0

## File Operations

proc pathExists*(path: string): bool =
  ## Unlike fileExists/dirExists, also recognizes dangling symbolic links.
  symlinkExists(path) or fileExists(path) or dirExists(path)

proc entryPath(path: string): string =
  ## Resolve parent aliases without following the final symbolic link.
  let absolute = normalizedPath(absolutePath(path))
  expandFilename(parentDir(absolute)) / extractFilename(absolute)

proc isWithin(path, directory: string): bool =
  let prefix = if directory.endsWith(DirSep): directory else: directory & DirSep
  path == directory or path.startsWith(prefix)

proc validateTransfer*(srcPath, destPath: string): string =
  ## Check before asking to overwrite or changing anything on disk.
  try:
    if not pathExists(srcPath):
      return "Source no longer exists"
    let source = entryPath(srcPath)
    let destination = entryPath(destPath)
    if source == destination:
      return "Source and destination are the same"
    if fileExists(srcPath) and fileExists(destPath) and sameFile(srcPath, destPath):
      return "Source and destination refer to the same file"
    if dirExists(srcPath) and not symlinkExists(srcPath):
      if isWithin(destination, source):
        return "Cannot copy or move a directory into itself"
    if dirExists(destPath) and not symlinkExists(destPath):
      if isWithin(source, destination):
        return "Cannot replace a directory containing the source"
  except OSError as error:
    return error.msg

proc removePath(path: string) =
  if symlinkExists(path):
    removeFile(path)
  elif dirExists(path):
    removeDir(path)
  else:
    removeFile(path)

proc deleteFileOrDir*(filePath: string): FileOperationResult =
  ## Delete links themselves, never the directories they point to.
  try:
    if not pathExists(filePath):
      return (false, "File no longer exists")
    removePath(filePath)
    result = (true, "")
  except OSError as error:
    result = (false, error.msg)

proc copyPath(source, destination: string) =
  if symlinkExists(source):
    copyFile(source, destination, {cfSymlinkAsIs})
  elif dirExists(source):
    createDir(destination)
    for kind, path in walkDir(source, checkDir = true):
      copyPath(path, destination / extractFilename(path))
    setFilePermissions(destination, getFilePermissions(source))
  else:
    copyFileWithPermissions(source, destination, ignorePermissionErrors = false)

proc movePath(source, destination: string) =
  if dirExists(source) and not symlinkExists(source):
    moveDir(source, destination)
  else:
    moveFile(source, destination)

proc transferPath(source, destination: string, move, overwrite: bool): FileOperationResult =
  let problem = validateTransfer(source, destination)
  if problem.len > 0:
    return (false, problem)
  if pathExists(destination) and not overwrite:
    return (false, "Destination already exists")
  try:
    if move and not pathExists(destination):
      movePath(source, destination)
    else:
      # Finish copying before replacing an existing destination. A failed copy
      # leaves the source and the previous destination intact.
      let staging = createTempDir(".nife-", "", parentDir(destination))
      try:
        let stagedPath = staging / "item"
        copyPath(source, stagedPath)
        if pathExists(destination):
          if not overwrite:
            return (false, "Destination already exists")
          removePath(destination)
        movePath(stagedPath, destination)
        if move:
          removePath(source)
      finally:
        removeDir(staging)
    result = (true, "")
  except OSError as error:
    result = (false, error.msg)

proc copyFileOrDir*(srcPath, destPath: string, overwrite = false): FileOperationResult =
  transferPath(srcPath, destPath, move = false, overwrite = overwrite)

proc moveFileOrDir*(srcPath, destPath: string, overwrite = false): FileOperationResult =
  transferPath(srcPath, destPath, move = true, overwrite = overwrite)

## Permission editing

proc formatMode*(mode: int): string =
  ## Format permission bits like "rwxr-xr-x 755", including special bits.
  var symbols = "rwxrwxrwx"
  for i in 0..8:
    if (mode and (1 shl (8 - i))) == 0:
      symbols[i] = '-'
  for (bit, index, letter) in [(0o4000, 2, 's'), (0o2000, 5, 's'), (0o1000, 8, 't')]:
    if (mode and bit) != 0:
      symbols[index] = if symbols[index] == 'x': letter else: letter.toUpperAscii()
  symbols & " " & toOct(mode, if mode > 0o777: 4 else: 3)

proc getMode*(path: string): int =
  ## Read all permission bits. Links are rejected because chmod follows them.
  when defined(posix):
    var info: Stat
    if lstat(path.cstring, info) != 0:
      raiseOSError(osLastError())
    if S_ISLNK(info.st_mode):
      raise newException(OSError, "Symbolic links have no permissions of their own")
    result = int(info.st_mode) and 0o7777
  else:
    raise newException(OSError, "Permission editing is not supported on this platform")

proc setMode*(path, octal: string): FileOperationResult =
  ## Apply three or four octal digits. Three digits keep the special bits.
  if octal.len notin 3..4 or not octal.allCharsInSet({'0'..'7'}):
    return (false, "Mode must be three or four octal digits")
  try:
    let current = getMode(path)
    when defined(posix):
      var mode = parseOctInt(octal)
      if octal.len == 3:
        mode = mode or (current and 0o7000)
      if chmod(path.cstring, Mode(mode)) != 0:
        raiseOSError(osLastError())
    result = (true, "")
  except OSError as error:
    result = (false, error.msg)

proc promptMode*(name: string, current: int): string =
  ## Read an octal mode on the status line. An empty result means cancelled.
  defer:
    resetAttributes()
    stdout.flushFile()
  while true:
    let (width, height) = terminalSize()
    var suffix = " [" & formatMode(current) & "] New mode: " & result & "_"
    if suffix.len >= width:
      suffix = " Mode: " & result & "_"
    drawPrompt(promptText("Permissions: " & name, suffix, width), height)
    let ch = readKey()
    case ch
    of '0'..'7':
      if result.len < 4:
        result.add(ch)
    of '\b', '\x7f':
      if result.len > 0:
        result.setLen(result.len - 1)
    of '\r', '\n':
      if result.len in [0, 3, 4]:
        return
    of '\x1b', '\x03':
      return ""
    else:
      discard

proc getUserInput*(prompt: string): string =
  ## Get user input with a prompt
  eraseScreen()
  setCursorPos(0, 0)
  stdout.write(prompt & ": ")
  stdout.flushFile()
  return readLine(stdin)
