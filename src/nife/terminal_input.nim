## Read terminal keys without discarding input already queued by the user.

when defined(posix):
  import std/[os, posix, termios]
else:
  import terminal

proc readKey*(): char =
  when defined(posix):
    let fd = getFileHandle(stdin)
    var savedMode: Termios
    if tcGetAttr(fd, savedMode.addr) != 0:
      return stdin.readChar()
    var inputMode = savedMode
    inputMode.c_lflag = inputMode.c_lflag and not Cflag(ECHO or ICANON or IEXTEN or ISIG)
    inputMode.c_iflag = inputMode.c_iflag and not Cflag(ICRNL or IXON)
    inputMode.c_cc[VMIN] = '\x01'
    inputMode.c_cc[VTIME] = '\0'
    # Unlike TCSAFLUSH (used by terminal.getch), TCSANOW preserves queued keys.
    if tcSetAttr(fd, TCSANOW, inputMode.addr) != 0:
      raiseOSError(osLastError())
    defer:
      discard tcSetAttr(fd, TCSANOW, savedMode.addr)
    while true:
      # Read one byte directly so select() can still see escape-sequence bytes.
      let count = posix.read(fd, result.addr, 1)
      if count == 1:
        return
      if count == 0:
        raise newException(EOFError, "Terminal input closed")
      if osLastError() != OSErrorCode(EINTR):
        raiseOSError(osLastError())
  else:
    result = getch()
