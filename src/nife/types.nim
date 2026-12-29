## NiFE Types and Constants
## 
## This module contains all type definitions and constants used throughout NiFE.

type
  FileType* = enum
    ftDirectory, ftFile, ftSymlink, ftExecutable
  
  OperationMode* = enum
    omNormal, omCopy, omMove, omDelete

  FileOperationResult* = tuple[success: bool, message: string]
  
  FileItem* = object
    name*: string
    path*: string
    fileType*: FileType
    size*: int64
    permissions*: string
    isHidden*: bool

  Panel* = object
    path*: string
    files*: seq[FileItem]
    allFiles*: seq[FileItem]  # Backup of all files for search
    selectedIndex*: int
    startIndex*: int
    width*: int
    height*: int
    searchQuery*: string
    isSearchMode*: bool

  FileManager* = object
    leftPanel*: Panel
    rightPanel*: Panel
    currentPanel*: ptr Panel
    dualPane*: bool       # Show both panels instead of only the active one
    terminalWidth*: int
    terminalHeight*: int
    statusMessage*: string
    operationMode*: OperationMode
    sourceFile*: string  # For copy/move operations
    searchQuery*: string  # Current search query
    pendingKey*: char     # Buffered key from escape sequences

const
  VERSION* = "0.1.0"
  HELP_TEXT* = """
NiFE - Nim File Explorer v""" & VERSION & """

Keybindings:
  h, Left Arrow   - Move to parent directory
  l, Right Arrow  - Enter directory / Open file
  j, Down Arrow   - Move down
  k, Up Arrow     - Move up
  t               - Toggle one or two panels
  Tab             - Switch between panels (two-panel view)
  g               - Go to top
  G               - Go to bottom
  R               - Refresh current directory
  q               - Quit
  ?               - Show this help
  Enter           - Open file with default application
  Space           - Preview file content

Opening files asks for confirmation; press y to open, any other key to cancel.

File Operations:
  c               - Copy file/directory
  x               - Cut (move) file/directory
  v               - Paste file/directory
  d               - Permanently delete file/directory (asks for confirmation)
  p               - Edit permissions (octal, e.g. 644 or 755)
  /               - Search files
  Escape          - Cancel operation / Exit search

Select with c/x, navigate or switch panels, then paste with v.
Overwriting requires confirmation; directories are handled recursively.
Symbolic links are handled as links, without changing their targets.
"""
