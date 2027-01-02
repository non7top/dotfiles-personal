---
name: wsl-launch-exe
description: Launch Windows .exe programs from WSL and wait until the user closes them, for example to inspect a window or taskbar icon. Use when asked to start, open or try a Windows app or game from WSL, or when running an .exe fails with "Permission denied".
---

# Launching Windows programs from WSL

1. Make the exe executable first. A file written by a container or script on `/mnt/<drive>` may lack the bit, and launching then fails with `Permission denied`:

   ```
   chmod +x /mnt/d/path/App.exe
   ```

2. Put the launch in a script file in the session scratchpad. `cd` to the exe's folder, start each program with `&`, then `wait`:

   ```bash
   cd /mnt/d/path || exit 1
   ./App.exe --some-arg "D:\\data" &
   sleep 5
   ./Other.exe &
   wait
   echo "all closed"
   ```

   Arguments that are paths must be Windows paths (`D:\...`), not `/mnt/d/...`.

3. Run it with `bash <script>` and `run_in_background`. The completion notice arrives when the user has closed every window.

4. Confirm they started: `ps -eo pid,etimes,args` lists each one as `/init ./App.exe ...`. That shows the process runs, not that its window looks right; ask the user for that. Read the background output too, since launch errors land there while the script still exits 0.

## Ren'Py games

- Give each test copy its own `--savedir` so the player's saves are not the target. Ren'Py may still write to `game\saves`, so ask the user to close from the main menu.
- A renamed copy needs both files: `Name.exe` and `Name.py`.
- The taskbar shows the exe's icon only when the game does not set `config.window_icon`.
