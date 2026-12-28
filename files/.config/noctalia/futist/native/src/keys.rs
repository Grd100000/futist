//! Keyboard lighting service for the Keychron K8 Pro with the Orbit firmware: gathers the state, draws at
//! 30 frames a second and sends changes over raw HID. Gives the keyboard back when another effect is picked
//! with the light keys, and takes over again when the Futist effect is selected. SIGUSR1 re-reads the colours.
use crate::audio::Cava;
use crate::bus::Bus;
use crate::conf::{home, palette_file, palette_stamp, runtime_dir, Mode};
use crate::gamemode::flag;
use crate::hypr::{ask, Events};
use crate::keyboard::{keys, Frame, Key, Lights, Player, State, BARS};
use crate::signals;
use crate::sys::{background, catch_signals, now, read_signals, theme_mode, wait, wall};
use serde_json::Value;
use std::fs::File;
use std::io::{Error, Read, Result, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::path::PathBuf;
use std::sync::mpsc::{channel, Receiver};

const FPS: f64 = 30.0;

/// The keyboard's raw HID interface (vendor 3434, product 0281, usage page FF60).
struct Keyboard {
    dev: File,
    /// The firmware shows our colours.
    active: bool,
    lights: Vec<[u8; 3]>,
    host_effect: u8,
}

fn find() -> Option<PathBuf> {
    if let Some(p) = std::env::var_os("FUTIST_HIDRAW") {
        return Some(p.into()); // set by tests
    }
    std::fs::read_dir("/sys/class/hidraw").ok()?.flatten().find_map(|e| {
        let dir = e.path().join("device");
        let ours = std::fs::read_to_string(dir.join("uevent")).ok()?.to_uppercase().contains("HID_ID=0003:00003434:00000281");
        let raw = std::fs::read(dir.join("report_descriptor")).ok()?.starts_with(&[0x06, 0x60, 0xff]);
        (ours && raw).then(|| PathBuf::from("/dev").join(e.file_name()))
    })
}

impl Keyboard {
    fn open() -> Result<Self> {
        let path = find().ok_or_else(|| Error::other("K8 Pro raw HID interface not found (is it plugged in by cable?)"))?;
        let dev = File::options().read(true).write(true).custom_flags(libc::O_NONBLOCK | libc::O_NOCTTY).open(path)?;
        let mut kb = Keyboard { dev, active: false, lights: Vec::new(), host_effect: 0 };
        let info = kb.command(5, &[])?;
        if info[3] != 1 {
            return Err(Error::other(format!("keyboard is not running the Orbit firmware (protocol {})", info[3])));
        }
        kb.lights = vec![[0; 3]; info[4] as usize];
        kb.grab()?;
        kb.host_effect = kb.effect()?;
        Ok(kb)
    }

    fn send(&mut self, data: &[u8]) -> Result<()> {
        let mut pkt = [0u8; 33]; // report number 0, then 32 bytes
        pkt[1..=data.len()].copy_from_slice(data);
        self.dev.write_all(&pkt)
    }

    /// Read until our answer arrives. Other programs on the same interface (the VIA app) see each other's
    /// answers, so those are skipped.
    fn reply(&mut self, start: [u8; 3]) -> Result<[u8; 32]> {
        let end = now() + 0.3;
        while now() < end {
            wait([Some(self.dev.as_raw_fd())], end);
            let mut r = [0u8; 32];
            match self.dev.read(&mut r) {
                Ok(32) if r.starts_with(&start) => return Ok(r),
                Ok(n) if n > 0 && r[0] == 0xff && start[0] == 7 => return Err(Error::other("keyboard does not answer Orbit commands")),
                Ok(0) => return Err(Error::other("keyboard is gone")),
                Err(e) if !matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::Interrupted) => return Err(e),
                _ => {}
            }
        }
        Err(Error::other("no reply from keyboard"))
    }

    fn command(&mut self, c: u8, args: &[u8]) -> Result<[u8; 32]> {
        self.send(&[&[7, 0, c], args].concat())?;
        let r = self.reply([7, 0, c])?;
        self.active = r[31] != 0;
        Ok(r)
    }

    /// Current RGB effect number (VIA channel 3).
    fn effect(&mut self) -> Result<u8> {
        self.send(&[8, 3, 2])?;
        Ok(self.reply([8, 3, 2])?[3])
    }

    fn grab(&mut self) -> Result<()> {
        self.command(2, &[]).map(drop)
    }

    fn show(&mut self, f: &Frame) -> Result<()> {
        for (led, col) in f {
            if let Some(l) = self.lights.get_mut(*led) {
                *l = *col;
            }
        }
        for start in (0..self.lights.len()).step_by(8) {
            let part = &self.lights[start..self.lights.len().min(start + 8)];
            let args = [&[start as u8, part.len() as u8], part.as_flattened()].concat();
            self.command(1, &args)?;
        }
        Ok(())
    }
}

fn key_map() -> Result<Vec<Key>> {
    let path = home().join("src/k8pro-firmware/orbit-ledmap.json");
    let map: Value = serde_json::from_slice(&std::fs::read(&path).map_err(|e| {
        Error::other(format!("{}: {e} (make it with: python3 ~/src/k8pro-firmware/orbitkb.py map)", path.display()))
    })?)?;
    Ok(keys(&map))
}

/// VRAM use 0..1 from the line the bar publishes (time,load,temperature,used,total); None if missing or old.
pub fn read_vram(text: &str, now: f64) -> Option<f64> {
    let v: Vec<f64> = text.trim().split(',').map(|x| x.trim().parse().ok()).collect::<Option<_>>()?;
    let [t, _, _, used, total] = v[..] else { return None };
    (total != 0.0 && (now - t).abs() < 10.0).then(|| used / total)
}

/// Follow the players on a thread of their own, since a stuck player can take half a second to answer.
fn watch_players() -> Receiver<Player> {
    let (tx, rx) = channel();
    let run = std::thread::Builder::new().stack_size(256 * 1024).spawn(move || {
        let mut last = None;
        loop {
            let Some(mut bus) = Bus::open() else {
                std::thread::sleep(std::time::Duration::from_secs(3));
                continue;
            };
            bus.watch();
            // ask when a player says something changed, and once a second for those that don't
            while let Some(states) = bus.states() {
                let has = |s: &str| states.iter().any(|x| x == s);
                let p = if has("Playing") { Player::Playing } else if has("Paused") { Player::Paused } else { Player::None };
                if last != Some(p) && tx.send(p).is_err() {
                    return;
                }
                last = Some(p);
                let end = now() + 1.0;
                loop {
                    match bus.news() {
                        Some(false) if now() < end => wait([Some(bus.fd())], end),
                        _ => break,
                    }
                }
            }
        }
    });
    if let Err(e) = run {
        eprintln!("players: {e}");
    }
    rx
}

fn workspaces(st: &mut State) {
    if let (Some(all), Some(act)) = (ask("workspaces"), ask("activeworkspace")) {
        st.used = all.as_array().into_iter().flatten().filter(|w| w["windows"].as_i64().unwrap_or(0) > 0).filter_map(|w| w["id"].as_i64()).collect();
        st.active = act["id"].as_i64().unwrap_or(1);
    }
}

fn palette() -> Option<Value> {
    serde_json::from_slice(&std::fs::read(palette_file()).ok()?).ok()
}

/// Everything but the keyboard itself: inputs that keep the state up to date.
struct Inputs {
    cava: Cava,
    events: Events,
    players: Receiver<Player>,
    theme: Option<Receiver<Option<Mode>>>,
    palette_at: Option<std::time::SystemTime>,
    signals_at: Option<std::time::SystemTime>,
    next: [f64; 4],
}

impl Inputs {
    fn update(&mut self, st: &mut State) {
        self.cava.read(|raw| {
            st.bars = std::array::from_fn(|i| raw[i] as f64 / 255.0);
            st.bars_at = wall();
        });
        const WATCH: [&str; 7] = ["workspace", "focusedmon", "createworkspace", "destroyworkspace", "openwindow", "closewindow", "movewindow"];
        if self.events.any(|n| WATCH.iter().any(|w| n.starts_with(w))) {
            workspaces(st);
        }
        if let Some(p) = self.players.try_iter().last() {
            st.player = p;
        }
        if let Some(m) = self.theme.as_ref().and_then(|t| t.try_recv().ok()) {
            self.theme = None;
            st.mode = m.unwrap_or(st.mode);
            let stamp = palette_stamp();
            if stamp != self.palette_at {
                if let Some(p) = palette() {
                    (st.palette, self.palette_at) = (p, stamp);
                }
            }
        }
        let t = now();
        let mut due = |i: usize, every: f64| {
            let d = t >= self.next[i];
            if d {
                self.next[i] = t + every;
            }
            d
        };
        let (quick, vram, link, colours) = (due(0, 0.3), due(1, 2.0), due(2, 3.0), due(3, 15.0));
        if quick {
            st.game = flag().exists();
            let stamp = std::fs::metadata(signals::file()).and_then(|m| m.modified()).ok();
            if stamp.is_some() && stamp != self.signals_at {
                if let Some(mut d) = std::fs::read(signals::file()).ok().and_then(|b| serde_json::from_slice::<Value>(&b).ok()) {
                    (st.agents, st.events, self.signals_at) = (d["summary"].take(), d["events"].take(), stamp);
                }
            }
        }
        if vram {
            st.vram = std::fs::read_to_string(runtime_dir().join("futist-gpu")).ok().and_then(|s| read_vram(&s, wall()));
        }
        if link && self.events.connect() {
            workspaces(st);
        }
        if colours {
            self.recolour();
        }
    }

    fn recolour(&mut self) {
        self.theme = Some(background(theme_mode));
    }
}

pub fn run() -> std::result::Result<(), String> {
    let signals = catch_signals(&[libc::SIGTERM, libc::SIGINT, libc::SIGUSR1]);
    let first = palette();
    let mut st = State {
        mode: theme_mode().unwrap_or(Mode::Dark), palette: first.clone().unwrap_or(Value::Null), active: 1, used: Default::default(), vram: None,
        bars: [0.0; BARS], bars_at: 0.0, player: Player::None, agents: Value::Null, events: Value::Null, game: false,
    };
    let mut inputs = Inputs {
        cava: Cava::new(home().join(".config/noctalia/futist/keyboard/cava.conf"), BARS), events: Events::default(), players: watch_players(),
        theme: None, palette_at: first.and_then(|_| palette_stamp()), signals_at: None, next: [0.0, 0.0, 0.0, now() + 15.0],
    };
    let mut kb: Option<(Keyboard, Lights)> = None;
    let mut sent: Option<Frame> = None;
    let mut trouble = String::new();
    let (mut last, mut last_push, mut next_check, mut next_frame) = (now(), 0.0, 0.0, now());

    loop {
        // wait for the next frame, taking in whatever arrives meanwhile
        loop {
            inputs.update(&mut st);
            for s in read_signals(signals) {
                if s == libc::SIGUSR1 {
                    inputs.recolour();
                    continue;
                }
                if let Some((mut k, _)) = kb {
                    let _ = k.command(3, &[]); // back to the normal effect
                }
                eprintln!("stopped");
                return Ok(());
            }
            if now() >= next_frame {
                break;
            }
            wait([Some(signals), inputs.cava.fd(), inputs.events.fd()], next_frame);
        }
        let t = now();
        let dt = t - last;
        last = t;
        next_frame = t + 1.0 / FPS;

        let res = (|| -> Result<()> {
            if kb.is_none() {
                let k = Keyboard::open()?;
                eprintln!("keyboard connected; host effect {}", k.host_effect);
                trouble.clear();
                kb = Some((k, Lights::new(key_map()?, wall())));
                sent = None;
            }
            let Some((k, lights)) = &mut kb else { return Ok(()) };
            if !k.active {
                // another effect was picked; take over again once the Futist effect is selected
                next_frame = t + 0.2;
                if t >= next_check {
                    next_check = t + 1.0;
                    if k.effect()? == k.host_effect {
                        k.grab()?;
                        sent = None;
                        eprintln!("Futist effect selected again; taking over");
                    }
                }
                return Ok(());
            }
            let f = lights.frame(&st, dt, wall());
            if sent.as_ref() != Some(&f) {
                k.show(&f)?;
                (sent, last_push) = (Some(f), t);
            } else if t - last_push > 1.0 {
                k.command(7, &[])?; // still here
                last_push = t;
            }
            if !k.active {
                eprintln!("another effect was chosen; pausing");
            }
            Ok(())
        })();
        if let Err(e) = res {
            if e.to_string() != trouble {
                trouble = e.to_string();
                eprintln!("keyboard: {trouble}"); // once, not every three seconds
            }
            kb = None;
            next_frame = now() + 3.0;
        }
    }
}
