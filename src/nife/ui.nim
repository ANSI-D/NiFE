## NiFE User Interface
## 
## This module contains all UI drawing and display functions.

import os
import strutils
import strformat
import terminal
from std/unicode import Rune, runes, toUTF8, isCombining
import ./types
import ./file_utils
import ./terminal_input

const
  # Characters that fill two terminal columns: East Asian text and emoji.
  WideRanges = [
    (0x1100, 0x115F), (0x231A, 0x231B), (0x2329, 0x232A), (0x23E9, 0x23EC),
    (0x23F0, 0x23F0), (0x23F3, 0x23F3), (0x25FD, 0x25FE), (0x2614, 0x2615),
    (0x2630, 0x2637), (0x2648, 0x2653), (0x267F, 0x267F), (0x268A, 0x268F),
    (0x2693, 0x2693), (0x26A1, 0x26A1), (0x26AA, 0x26AB), (0x26BD, 0x26BE),
    (0x26C4, 0x26C5), (0x26CE, 0x26CE), (0x26D4, 0x26D4), (0x26EA, 0x26EA),
    (0x26F2, 0x26F3), (0x26F5, 0x26F5), (0x26FA, 0x26FA), (0x26FD, 0x26FD),
    (0x2705, 0x2705), (0x270A, 0x270B), (0x2728, 0x2728), (0x274C, 0x274C),
    (0x274E, 0x274E), (0x2753, 0x2755), (0x2757, 0x2757), (0x2795, 0x2797),
    (0x27B0, 0x27B0), (0x27BF, 0x27BF), (0x2B1B, 0x2B1C), (0x2B50, 0x2B50),
    (0x2B55, 0x2B55), (0x2E80, 0x303E), (0x3041, 0x3247), (0x3250, 0xA4C6),
    (0xA960, 0xA97C), (0xAC00, 0xD7A3), (0xF900, 0xFAD9), (0xFE10, 0xFE19),
    (0xFE30, 0xFE6B), (0xFF01, 0xFF60), (0xFFE0, 0xFFE6), (0x16FE0, 0x1B2FB),
    (0x1D300, 0x1D376), (0x1F004, 0x1F004), (0x1F0CF, 0x1F0CF), (0x1F18E, 0x1F18E),
    (0x1F191, 0x1F19A), (0x1F200, 0x1F320), (0x1F32D, 0x1F335), (0x1F337, 0x1F37C),
    (0x1F37E, 0x1F393), (0x1F3A0, 0x1F3CA), (0x1F3CF, 0x1F3D3), (0x1F3E0, 0x1F3F0),
    (0x1F3F4, 0x1F3F4), (0x1F3F8, 0x1F43E), (0x1F440, 0x1F440), (0x1F442, 0x1F4FC),
    (0x1F4FF, 0x1F53D), (0x1F54B, 0x1F54E), (0x1F550, 0x1F567), (0x1F57A, 0x1F57A),
    (0x1F595, 0x1F596), (0x1F5A4, 0x1F5A4), (0x1F5FB, 0x1F64F), (0x1F680, 0x1F6C5),
    (0x1F6CC, 0x1F6CC), (0x1F6D0, 0x1F6D2), (0x1F6D5, 0x1F6DF), (0x1F6EB, 0x1F6EC),
    (0x1F6F4, 0x1F6FC), (0x1F7E0, 0x1F7F0), (0x1F90C, 0x1F93A), (0x1F93C, 0x1F945),
    (0x1F947, 0x1F9FF), (0x1FA70, 0x1FAF8), (0x20000, 0x323AF)
  ]

proc charWidth(rune: Rune): int =
  let code = int(rune)
  if code < 0x300:
    return 1
  if isCombining(rune) or code in 0x200B..0x200F or code in 0xFE00..0xFE0F:
    return 0
  for (first, last) in WideRanges:
    if code < first:
      break
    if code <= last:
      return 2
  return 1

proc displayWidth*(text: string): int =
  ## Count terminal columns, which differ from bytes for non-ASCII text.
  for rune in text.runes:
    result += charWidth(rune)

proc shorten*(text: string, width: int, keepEnd = false): string =
  ## Fit text into width columns without splitting characters, using an
  ## ellipsis only when there is room for one. Control characters become "?".
  var chars: seq[Rune]
  var total = 0
  for rune in text.runes:
    let code = int(rune)
    chars.add(if code < 32 or code in 127..159: Rune('?') else: rune)
    total += charWidth(chars[^1])
  var first = 0
  var last = chars.len
  let cut = total > width
  let dots = if cut and width > 3: "..." else: ""
  while total > max(0, width - dots.len) and cut and first < last:
    if keepEnd:
      total -= charWidth(chars[first])
      first.inc
    else:
      last.dec
      total -= charWidth(chars[last])
  # Do not start with a mark that belonged to a removed character.
  while keepEnd and cut and first < last and charWidth(chars[first]) == 0:
    first.inc
  if keepEnd:
    result = dots
  for i in first..<last:
    result.add(chars[i].toUTF8)
  if not keepEnd:
    result.add(dots)

proc fill(text: string, width: int): string =
  ## Pad with spaces up to width columns.
  text & " ".repeat(max(0, width - displayWidth(text)))

## Draw a file panel at the specified position

proc drawPanel*(panel: Panel, x, y: int, isActive: bool) =
  let borderColor = if isActive: fgGreen else: fgWhite
  
  # Draw border
  setCursorPos(x, y)
  setForegroundColor(borderColor)
  stdout.write("┌" & "─".repeat(panel.width - 2) & "┐")
  
  # Draw path header
  setCursorPos(x, y + 1)
  let header = if panel.isSearchMode: "Search: " & panel.searchQuery else: panel.path
  # Keep the end visible: the current directory, or the text being typed.
  let pathDisplay = shorten(header, panel.width - 4, keepEnd = true)
  stdout.write("│ " & fill(pathDisplay, panel.width - 3) & "│")
  
  # Draw separator
  setCursorPos(x, y + 2)
  stdout.write("├" & "─".repeat(panel.width - 2) & "┤")
  
  # Draw files
  let visibleHeight = panel.height - 4
  for i in 0..<visibleHeight:
    let fileIndex = panel.startIndex + i
    setCursorPos(x, y + 3 + i)
    
    if fileIndex < panel.files.len:
      let file = panel.files[fileIndex]
      let isSelected = fileIndex == panel.selectedIndex and isActive
      
      # Set colors based on file type and selection
      if isSelected:
        setBackgroundColor(bgGreen)
        setForegroundColor(fgWhite)
      else:
        resetAttributes()
        case file.fileType:
        of ftDirectory:
          setForegroundColor(fgCyan)
        of ftExecutable:
          setForegroundColor(fgGreen)
        of ftSymlink:
          setForegroundColor(fgYellow)
        else:
          setForegroundColor(fgWhite)
      
      # Format file name and size
      let sizeStr = if file.fileType == ftDirectory: "<DIR>" else: formatFileSize(file.size)
      let maxNameLen = panel.width - sizeStr.len - 5
      let displayName = shorten(file.name, maxNameLen)
      
      let line = "│ " & displayName & " ".repeat(panel.width - displayWidth(displayName) - sizeStr.len - 3) & sizeStr & "│"
      stdout.write(line)
      
      # Reset colors
      resetAttributes()
      setForegroundColor(borderColor)
    else:
      stdout.write("│" & " ".repeat(panel.width - 2) & "│")
  
  # Draw bottom border
  setCursorPos(x, y + panel.height - 1)
  setForegroundColor(borderColor)
  stdout.write("└" & "─".repeat(panel.width - 2) & "┘")
  resetAttributes()

## Draw the status bar at the bottom of the screen

proc drawStatusBar*(fm: FileManager) =
  setCursorPos(0, fm.terminalHeight - 1)
  setBackgroundColor(bgWhite)
  setForegroundColor(fgBlack)
  
  var statusText = ""
  if fm.currentPanel.selectedIndex < fm.currentPanel.files.len:
    let selectedFile = fm.currentPanel.files[fm.currentPanel.selectedIndex]
    statusText = fmt"File: {selectedFile.name} | Files: {fm.currentPanel.files.len}"
  else:
    statusText = fmt"Files: {fm.currentPanel.files.len}"
  
  # Show operation mode
  case fm.operationMode:
  of omCopy:
    statusText &= " | COPY MODE"
  of omMove:
    statusText &= " | MOVE MODE"
  of omDelete:
    statusText &= " | DELETE MODE"
  else:
    discard

  if fm.currentPanel.isSearchMode:
    statusText &= " | SEARCH MODE - Type to search, ESC to exit"
  
  if fm.statusMessage.len > 0:
    statusText = fm.statusMessage & " | " & statusText
  
  statusText &= " | Press ? for help"
  
  # Leave the final column unused so drawing the footer cannot scroll the UI.
  let statusWidth = max(0, fm.terminalWidth - 1)
  stdout.write(fill(shorten(statusText, statusWidth), statusWidth))
  resetAttributes()

## Draw the entire file manager interface

proc draw*(fm: var FileManager) =
  let (width, height) = terminalSize()
  fm.terminalWidth = max(1, width)
  fm.terminalHeight = max(1, height)
  resetAttributes()
  eraseScreen()

  if fm.terminalWidth < 24 or fm.terminalHeight < 6:
    setCursorPos(0, 0)
    let message = "Terminal too small"
    stdout.write(message[0..<min(message.len, fm.terminalWidth - 1)])
    stdout.flushFile()
    return
  
  let panelWidth = if fm.dualPane: fm.terminalWidth div 2 else: fm.terminalWidth
  let panelHeight = fm.terminalHeight - 1  # Leave space for status bar
  
  # Update panel dimensions
  fm.leftPanel.width = panelWidth
  fm.leftPanel.height = panelHeight
  fm.rightPanel.width = panelWidth
  fm.rightPanel.height = panelHeight
  
  # Draw panels
  if fm.dualPane:
    let isLeftActive = fm.currentPanel == fm.leftPanel.addr
    drawPanel(fm.leftPanel, 0, 0, isLeftActive)
    drawPanel(fm.rightPanel, panelWidth, 0, not isLeftActive)
  else:
    drawPanel(fm.currentPanel[], 0, 0, true)
  
  # Draw status bar
  drawStatusBar(fm)
  stdout.flushFile()
  
  # Clear status message after displaying
  fm.statusMessage = ""

  ## Display help screen
proc showHelp*() =
  eraseScreen()
  setCursorPos(0, 0)
  echo HELP_TEXT
  echo "\nPress any key to continue..."
  discard readKey()

## Show a preview of a text file
proc showPreview*(filePath: string, termWidth, termHeight: int) =
  eraseScreen()
  setCursorPos(0, 0)
  
  echo fmt"Preview: {filePath}"
  echo "─".repeat(termWidth)
  
  if not fileExists(filePath):
    echo "File does not exist"
    echo "\nPress any key to continue..."
    discard readKey()
    return
  
  try:
    let content = readFile(filePath)
    let lines = content.splitLines()
    let maxLines = termHeight - 4
    
    for i, line in lines:
      if i >= maxLines:
        echo "... (file truncated)"
        break
      
      if line.len > termWidth:
        echo line[0..<termWidth-3] & "..."
      else:
        echo line
  except:
    echo "Cannot preview this file (binary or permission denied)"
  
  echo "\nPress any key to continue..."
  discard readKey()
