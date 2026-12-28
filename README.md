# Futist

A Hyprland desktop that looks like an instrument panel: slanted HUD panels, a ledger-style top bar,
24 colour themes, matching wallpapers, lock screen, launcher, control center and on-screen displays.
Built on [Hyprland](https://hypr.land), [Quickshell](https://quickshell.org) and
[Noctalia](https://github.com/noctalia-dev/noctalia-shell).

## Install

```sh
git clone https://github.com/Grd100000/futist.git ~/src/futist
~/src/futist/install.sh
```

`install.sh` opens a setup wizard. It:

1. checks what's missing and gives you one command to install it (Arch-based systems; others get the list),
2. asks your name, machine label, apps, NVIDIA readouts and colour scheme,
3. moves any config it would replace to `~/.local/share/futist/backup-<date>/`,
4. copies Futist into your home folder and turns on its services.

Nothing changes until you press **INSTALL**, and nothing needs your password. Afterwards log out
and pick **Hyprland (uwsm-managed)** at the login screen. The installer needs `quickshell` and
`python3` to start; everything else it checks for you.

Without a desktop session: `python3 installer/futist-install.py --help`.

## Change things later

Everything you chose lives in `~/.config/futist/futist.toml`. Change it with the **SETTINGS** panel
(**SUPER + ,**, the SETTINGS link in CONTROL, or "Futist Settings" in the launcher). Each change
applies at once. Editing the file by hand works too: run `futist-conf apply` afterwards.

| Keys | What |
| --- | --- |
| SUPER + Space | launcher (apps, `=` calculator, `/emo` emoji, `/clip` clipboard) |
| SUPER + X | CONTROL: Wi-Fi, Bluetooth, audio, notifications, toggles |
| SUPER + , | SETTINGS |
| SUPER + CTRL + T | THEMES |
| SUPER + Tab | window switcher |
| SUPER + L | lock |
| SUPER + ALT + C | session menu |
| SUPER + Return / E / W | terminal / files / browser (from SETTINGS → APPS) |
| Print | region screenshot |

Click CPU, RAM, GPU or VRAM in the bar to see what's using it.

## Good to know

- Laid out for **1920 × 1080**. Other resolutions work, but the wallpaper frames and desktop
  widgets keep their 1080p positions.
- **GPU readouts** are for NVIDIA cards (via `nvidia-smi`); without one those cells are hidden.
- The **portrait panel** plays looping character clips on the desktop. Clips aren't included: put
  your own 560 × 760 MP4 loops in `~/.config/noctalia/futist/portrait/`, list them in `roster.json`
  there, and turn PORTRAIT PANEL on in SETTINGS → FEATURES. To record which tool made a clip, tag it:
  `ffmpeg -i in.mp4 -c copy -metadata comment="<tool> · idle loop" out.mp4`.
- **Lighter programs:** with Rust installed (`sudo pacman -S --needed rust`), run `futist-build` once. The
  portrait and screensaver then look the same but use about a quarter of the memory and a fifth of the CPU,
  and the background helpers (Bluetooth pairing, game mode, ComfyUI watcher) shrink from about 35 MB
  together to about 2 MB. Without it the Python versions run.
- **Optional extras** (need your password, run them yourself): the Limine boot menu theme
  (`sudo ~/.config/noctalia/futist/boot/limine/install.sh`) and the Futist login screen for greetd
  (`sudo ~/.config/noctalia/futist/greeter/install.sh`; it keeps your old greetd config and
  `greeter/uninstall.sh` puts it back). After a theme change, `futist-greeter-sync` updates the login
  screen's look. If the Futist login screen fails to start, it falls back to Noctalia's; a text
  login is always on Ctrl+Alt+F2.

## Uninstall

Turn the services off, then put your backup back:

```sh
systemctl --user disable --now futist-bar futist-clipboard futist-portrait futist-gamemode
cp -a ~/.local/share/futist/backup-<date>/. ~/
```

## License

MIT. See [LICENSE](LICENSE).
