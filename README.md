<p>
  <img src="nife-icon.png" alt="NiFE icon" width="160">
</p>

# NiFE - Nim File Explorer

A terminal file manager for Linux and macOS, inspired by Ranger FM and written in Nim.

![NiFE showing the /sys directory in the single-panel view](screen.png)

## Features

- **Single or dual panes** — Start with one full-width panel. Press `t` to show two, navigate them independently, and switch between them with `Tab`.
- **Vim-style navigation** — Use `h`, `j`, `k`, `l`, arrow keys, and shortcuts for the first and last entries.
- **File operations** — Copy, move, and permanently delete files, directories, and symbolic links. Directories are handled recursively.
- **Permission editing** — Change a file or directory's mode by typing it in octal, such as `644` or `755`.
- **Transfer checks** — Reject transfers onto the source itself, into its own descendants, or over an ancestor containing the source. Existing destinations require confirmation before replacement.
- **Directory search** — Filter the active directory by filename with case-insensitive substring matching.
- **File opening** — Confirm before launching the system's default application. Terminal viewers take control until they exit, then NiFE restores its display and terminal settings.
- **Inline confirmations** — Opening, overwriting, and deleting use the bottom bar while the file list remains visible. Long prompts are shortened to keep the choices visible.
- **Basic text preview** — Press `Space` to preview an ordinary file inside the terminal.
- **File information** — Colored directories, executables, and symbolic links, plus file sizes. Hidden entries are included, with directories sorted first and names sorted alphabetically without regard to ASCII case.
- **Panel refresh** — Both panels refresh after file operations; `R` refreshes the active directory manually. Terminal dimensions are checked on redraw.
- **Standard library implementation** — No third-party Nim packages are required.

## Requirements

- Linux or macOS and a terminal with ANSI colors and Unicode border support.
- Nim **1.6.0 or newer**, Nimble, and a C compiler such as GCC or Clang.
- Git to clone the repository.
- `xdg-open` on Linux, or the built-in `open` command on macOS, to launch files with their default applications.

## Build and install

Clone the repository:

```bash
git clone https://github.com/ANSI-D/NiFE.git
cd NiFE
```

### Build and run locally

```bash
nimble build
./bin/nife
```

The executable is built at `bin/nife`.

### Install system-wide

```bash
nimble installGlobal
```

This builds NiFE and uses `sudo` to install it at `/usr/local/bin/nife`.
You can then run `nife` from any directory.

To remove the system-wide executable:

```bash
nimble uninstallGlobal
```

### Install for your user

To install without the package's system-wide hooks:

```bash
nimble build
mkdir -p "$HOME/.local/bin"
install -m 755 bin/nife "$HOME/.local/bin/nife"
```

Add `~/.local/bin` to your shell's `PATH` if it is not already there. Remove
`~/.local/bin/nife` to uninstall this copy.

The package's `nimble install` hook also copies the executable from
`~/.nimble/bin/nife` into `/usr/local/bin` using `sudo`. Its `nimble uninstall`
hook removes the system-wide copy. Use the manual user installation above
for an installation confined to your user account.

### Recompile after changes

For a local build, run `nimble build` again, then start `./bin/nife`.
For a system-wide installation, run `nimble installGlobal` again; it rebuilds
and replaces `/usr/local/bin/nife`. For a manual user installation, repeat
the build and `install` commands above.

## Usage

Start NiFE from the directory you want to browse:

```bash
cd ~/Documents
nife
```

NiFE starts with one panel showing the current working directory. Press `t` to
show a second panel, and `t` again to return to only the active one. The hidden
panel keeps its directory for the next time you show it. NiFE always starts in
the single-panel view.

For a local build, launch the repository's `bin/nife` executable instead. Press
`?` for help and `q` to quit when in normal mode.

### Interface example

NiFE starts in the single-panel view:

```text
┌────────────────────────────────────────────────────────────────────────────┐
│ /home/user/documents                                                       │
├────────────────────────────────────────────────────────────────────────────┤
│ backup                                                                <DIR>│
│ projects                                                              <DIR>│
│ notes.txt                                                                2K│
│ readme.md                                                                4K│
└────────────────────────────────────────────────────────────────────────────┘
File: backup | Files: 4 | Press ? for help
```

Press `t` for the two-panel view:

```text
┌─────────────────────────────────────┐┌─────────────────────────────────────┐
│ /home/user/documents                ││ /home/user/documents/projects       │
├─────────────────────────────────────┤├─────────────────────────────────────┤
│ backup                         <DIR>││ nife                           <DIR>│
│ projects                       <DIR>││ config.nim                        1K│
│ notes.txt                         2K││ main.nim                          5K│
│ readme.md                         4K││ utils.nim                         3K│
└─────────────────────────────────────┘└─────────────────────────────────────┘
File: backup | Files: 4 | Press ? for help
```

### Normal-mode keys

| Key | Action |
|-----|--------|
| `h`, `←` | Go to the parent directory |
| `l`, `→`, `Enter` | Enter the selected directory, or confirm opening the selected file |
| `j`, `↓` | Move down |
| `k`, `↑` | Move up |
| `t` | Toggle between one and two panels |
| `Tab` | Switch panels in the two-panel view |
| `g` | Select the first entry |
| `G` | Select the last entry |
| `R` | Refresh the active directory |
| `/` | Enter search mode |
| `Space` | Preview the selected ordinary file |
| `c` | Select the current entry to copy |
| `x` | Select the current entry to move |
| `v` | Paste into the active panel's directory |
| `d` | Confirm permanently deleting the selected entry |
| `p` | Edit the selected entry's permissions |
| `Esc` | Cancel the pending copy or move |
| `?` | Show help |
| `q` | Quit |

### Opening files and confirmations

Opening a file displays a prompt such as:

```text
Do you want to open this file: notes.txt? (y/n):
```

Press `y` or `Y` to confirm. Any other key, including `n`, `Enter`, or `Esc`,
cancels. The same confirmation rules apply to overwriting and deleting.
Directory navigation does not require confirmation.

The prompt occupies the bottom bar without clearing the file list. After you
approve opening a file, NiFE waits for the launcher to return. If it runs a
terminal viewer, exit that viewer to return to NiFE. Desktop applications may
continue running after their launcher returns.

### Copying, moving, and deleting

1. Select an entry and press `c` to copy it or `x` to move it.
2. Navigate to the destination directory, or use the other panel (`t` to show it, `Tab` to switch).
3. Press `v` to paste using the source entry's name.
4. If that name already exists, confirm replacement. Existing directories are replaced, including their contents; they are not merged.

A successful paste clears the pending operation and refreshes both panels.
A failed transfer or declined overwrite keeps the source selected for retry;
press `Esc` to cancel the pending operation.

Select an entry and press `d` to delete it after confirmation. **Deletion is
permanent**; directories and their contents are removed recursively rather
than moved to a trash folder.

Symbolic links, including dangling links, are copied, moved, or deleted as
links without modifying their targets. Links to directories remain navigable.
Recursive copies preserve file and directory permission bits. Operations
report filesystem errors in the bottom bar and respect your user's permissions.

### Editing permissions

Select a file or directory and press `p`. The bottom bar shows its current
permissions and asks for a new octal mode:

```text
Permissions: script.sh [rw-r--r-- 644] New mode: 755_
```

Type three or four octal digits and press `Enter` to apply them. `Esc`, or
`Enter` with nothing typed, cancels. Three digits leave the setuid, setgid, and
sticky bits unchanged; use four digits to set or clear them, such as `0755`.

Changes apply only to the selected entry, not to a directory's contents.
Symbolic links are rejected, because changing their mode would change the
target instead.

### Searching

Press `/` to filter filenames in the active directory as you type. Matching
is by case-insensitive substring; search does not recurse into subdirectories.

| Key in search mode | Action |
|--------------------|--------|
| Printable ASCII characters, except `h`, `j`, `k`, `l` | Add to the query |
| `Backspace` | Remove the last query character |
| `j`, `k` | Move down or up through matches |
| `l`, `Enter` | Enter the selected directory, or confirm opening the selected file |
| `h` | Leave search mode and go to the parent directory |
| `Esc` | Leave search mode and restore the full listing |

The `h`, `j`, `k`, and `l` keys are reserved for navigation even while searching,
so they cannot currently be typed into a query. Arrow keys are not supported
in search mode. Exit search before using normal-mode actions such as file
operations, changing the panel view, switching panels, preview, or quitting.

### Preview and current limits

`Space` previews ordinary files and waits for a key before returning to the
file list. Lines and the visible content are shortened to fit the terminal.
Executable entries and symbolic links are currently excluded from preview.

Preview is basic text output: there is no image preview or binary-safe renderer,
and the file is read into memory. File operations act on one selected entry at
a time. A dedicated rename command is not implemented.

For directories with many entries, scanning may take longer. Use `R` to
rescan changes made outside NiFE. After resizing the terminal, the next redraw
uses the new dimensions.

## Project structure

| File | Purpose |
|------|---------|
| [src/nife.nim](src/nife.nim) | Manager initialization, input handling, and application loop |
| [src/nife/types.nim](src/nife/types.nim) | File, panel, and manager types; built-in help |
| [src/nife/file_utils.nim](src/nife/file_utils.nim) | Directory listings, navigation, search, file operations, confirmations, and file launching |
| [src/nife/ui.nim](src/nife/ui.nim) | Panels, status bar, redraws, help, and text preview |
| [src/nife/terminal_input.nim](src/nife/terminal_input.nim) | Terminal key reading and input-mode restoration without discarding queued keys |
| [nife.nimble](nife.nimble) | Package metadata, build settings, and install hooks |

## Roadmap

- [x] Copy, move, and delete files and directories
- [x] Search the current directory
- [x] Confirm opening, overwriting, and deleting in the bottom bar
- [x] Restore the terminal after external viewers exit
- [ ] Image previews and better handling of binary files
- [x] File permission editing

## License

NiFE is licensed under the [GNU General Public License v3](LICENSE).
