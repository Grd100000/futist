//! Paths, the machine label from futist.toml, and the colours of the active scheme.
use serde_json::Value;
use std::path::PathBuf;
use std::time::SystemTime;

pub fn home() -> PathBuf {
    PathBuf::from(std::env::var_os("HOME").unwrap_or_default())
}

pub fn runtime_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR").map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", unsafe { libc::getuid() })))
}

pub fn portrait_dir() -> PathBuf {
    home().join(".config/noctalia/futist/portrait")
}

/// The screensaver's pid file; the desktop panel pauses while it exists.
pub fn saver_pid() -> PathBuf {
    runtime_dir().join("futist-screensaver.pid")
}

/// identity.host from futist.toml in capitals, or the machine's own name.
pub fn host_label() -> String {
    let set = std::fs::read_to_string(home().join(".config/futist/futist.toml")).ok()
        .and_then(|s| s.parse::<toml::Table>().ok())
        .and_then(|t| t.get("identity")?.get("host")?.as_str().map(str::to_owned))
        .filter(|h| !h.is_empty());
    let name = set.or_else(|| std::fs::read_to_string("/proc/sys/kernel/hostname").ok().map(|s| s.trim().to_owned()));
    name.filter(|h| !h.is_empty()).unwrap_or_else(|| "FUTIST".into()).to_uppercase()
}

/// The active Noctalia scheme as resolved by colors/resolve.py; Futist.json only before that first runs.
pub fn palette_file() -> PathBuf {
    let live = home().join(".local/state/futist/palette.json");
    if live.exists() { live } else { home().join(".config/noctalia/palettes/Futist.json") }
}

pub fn palette_stamp() -> Option<SystemTime> {
    std::fs::metadata(palette_file()).and_then(|m| m.modified()).ok()
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode {
    Dark,
    Light,
}

pub type Rgb = [f64; 3];

#[derive(Clone)]
pub struct Palette {
    pub lut: [[u8; 3]; 5],
    pub gamma: f32,
    pub accent_u8: [u8; 3],
    pub face: Rgb,
    pub line: Rgb,
    pub ink: Rgb,
    pub ink2: Rgb,
    pub accent: Rgb,
    pub on_accent: Rgb,
}

fn mix(a: [f32; 3], b: [f32; 3], t: f32) -> [f32; 3] {
    std::array::from_fn(|i| a[i] * (1.0 - t) + b[i] * t)
}

fn unit(c: [f32; 3]) -> Rgb {
    c.map(|v| (v / 255.0) as f64)
}

fn bytes(c: [f32; 3]) -> [u8; 3] {
    c.map(|v| v.clamp(0.0, 255.0) as u8)
}

impl Palette {
    pub fn load(mode: Mode) -> Result<Self, String> {
        let path = palette_file();
        let text = std::fs::read_to_string(&path).map_err(|e| format!("{}: {e}", path.display()))?;
        let all: Value = serde_json::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))?;
        let c = &all[if mode == Mode::Light { "light" } else { "dark" }];
        let hex = |s: &str| -> Option<[f32; 3]> {
            let n = u32::from_str_radix(s.trim_start_matches('#').get(..6)?, 16).ok()?;
            Some([(n >> 16) as f32, (n >> 8 & 255) as f32, (n & 255) as f32])
        };
        let get = |k: &str| c[k].as_str().and_then(hex).ok_or_else(|| format!("{}: no colour {k}", path.display()));
        let (ink, ink2) = (get("on_surface")?, get("on_surface_variant")?);
        let (sec, ter, prim) = (get("secondary")?, get("tertiary")?, get("primary")?);
        let (face, tones, gamma);
        if mode == Mode::Light {
            face = get("surface_container")?;
            tones = [ink, mix(sec, ink, 0.55), sec, mix(face, ter, 0.55), face];
            gamma = 0.95;
        } else {
            face = get("panel").unwrap_or([18.0, 20.0, 25.0]); // same panel face the wallpaper uses in dark mode
            tones = [face, mix(face, sec, 0.22), mix(face, sec, 0.48), sec, mix(sec, ink, 0.38)];
            gamma = 1.35;
        }
        Ok(Palette {
            lut: tones.map(bytes),
            gamma,
            accent_u8: bytes(prim),
            face: unit(face),
            line: unit(get("outline_variant")?),
            ink: unit(ink),
            ink2: unit(ink2),
            accent: unit(prim),
            on_accent: unit(get("on_primary")?),
        })
    }
}
