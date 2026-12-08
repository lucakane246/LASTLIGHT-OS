# LASTLIGHT OS controls

Up and Down wrap through the directory. Enter opens the selected tile. F2 opens the Console command prompt from the directory. Esc returns from the current screen. Shift+Esc returns directly to the directory.

| Module | Controls |
| --- | --- |
| Library | Use arrows and Enter to browse folders and open results. Use slash for title-prefix search and W for a word anywhere in a title. N/P, PgDn/PgUp or Right/Left change pages. Tab goes to the library root. Esc goes up or leaves results. |
| Document | N/P or Right/Left changes pages, R goes to the start, slash finds text from the current page. Esc goes back to results. |
| Image | Images open in grayscale. World maps open at full extent. Arrows pan, plus/minus zoom, D jumps to detail, R fits the entire map, and A toggles the ASCII crop. On world maps, G accepts signed latitude and longitude in degrees. |
| Files | Browse the FAT32 volume with arrows and Enter. Valid long filenames are shown. Esc goes to the parent folder or exits at the root. R refreshes. O opens the Notes folder from the root on a full card. |
| Notes | Open a note with 1–8 or start a separate note with Ctrl+N. Type to edit in place. Use arrows, Home/End, Enter, Backspace and Delete. Ctrl+S saves. Esc asks before discarding an edited draft. |
| System | Reports the running hardware profile, video controller and USB keyboard state, and the UART overflow counter. Opening the page or pressing R rereads the SD card and its archive inventory. |

In the command prompt, type `help` to list commands. Use `pwd`, `ls`, `cd DIR`, `cd ..` and `cat FILE.TXT` on FAT32. Use `library`, `notes`, `status`, `mount`, `clear`, `calc`, and `convert` for board operations. The prompt has its own commands and runs directly on the board's RV32I firmware.

The Console accepts expressions such as `calc sqrt(2)` and conversions such as `convert 72 km/h m/s`.

## Card and board I/O

For a normal FAT32 card without the archive partition, Library uses regular root-level ASCII TXT files with distinct 8.3 names. Notes then provides one temporary RAM entry. Use `shared/lastlight-sd.zip` for this mode.

The board accepts a USB boot keyboard or UART at 115200 8N1. UART control bytes are hexadecimal 80–83 for Up, Down, Left, Right, and 84 for F2. Enter is 0D, Escape is 1B, Backspace is 08, and Delete is 7F. The monochrome board console uses a 108×36 visible viewport in the native 1024×600 raster. The sunrise and map browser use a separate grayscale graphics area. The sunrise plays once at power-on before the directory opens.
