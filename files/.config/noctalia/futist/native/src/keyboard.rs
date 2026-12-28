//! What the K8 Pro's keys show, as pure calculation: state in, one colour per light out. The layers are
//! described in keyboard/futist-keys.py; the colours must stay the same as there (see examples/helpers.py).
use crate::conf::Mode;
use serde_json::Value;
use std::collections::{BTreeMap, HashSet};

pub const BARS: usize = 18;
type C = [f64; 3];

const WHITE: C = [255.0; 3];
const NUMBERS: [&str; 10] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"];
const GAME_MAIN: [&str; 4] = ["W", "A", "S", "D"];
const GAME_KEYS: [&str; 18] = ["Q", "E", "R", "F", "G", "Z", "X", "C", "V", "TAB", "LSFT", "LCTL", "SPC", "1", "2", "3", "4", "5"];
/// Source, its status key, its colour.
const AGENTS: [(&str, &str, C); 3] = [("claude", "INS", [235.0, 120.0, 70.0]), ("agy", "HOME", [40.0, 210.0, 190.0]), ("comfy", "PGUP", [175.0, 95.0, 255.0])];
const COMFY: C = AGENTS[2].2;
const PROGRESS: [&str; 3] = ["DEL", "END", "PGDN"];
const RIPPLE_S: f64 = 1.6;
const RIPPLE_SPEED: f64 = 13.0;
const RIPPLE_W: f64 = 1.8;

fn kind_color(kind: &str) -> Option<C> {
    match kind {
        "done" => Some([40.0, 235.0, 100.0]),
        "error" => Some([255.0, 45.0, 35.0]),
        "waiting" => Some([255.0, 165.0, 20.0]),
        _ => None,
    }
}

fn mix(a: C, b: C, t: f64) -> C {
    std::array::from_fn(|i| a[i] + (b[i] - a[i]) * t)
}

fn scale(c: C, k: f64) -> C {
    c.map(|v| v * k)
}

fn hex(s: &str) -> Option<C> {
    let n = u32::from_str_radix(s.trim_start_matches('#').get(..6)?, 16).ok()?;
    Some([(n >> 16) as f64, (n >> 8 & 255) as f64, (n & 255) as f64])
}

#[derive(Clone)]
pub struct Key {
    pub name: String,
    pub x: f64,
    pub y: f64,
    pub led: usize,
}

/// The lit keys of orbit-ledmap.json.
pub fn keys(map: &Value) -> Vec<Key> {
    map.as_array().into_iter().flatten().filter_map(|k| Some(Key {
        name: k["name"].as_str()?.into(), x: k["x"].as_f64()?, y: k["y"].as_f64()?, led: k["led"].as_u64()? as usize,
    })).collect()
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Player {
    Playing,
    Paused,
    None,
}

/// Everything the lights depend on.
pub struct State {
    pub mode: Mode,
    pub palette: Value,
    pub active: i64,
    pub used: HashSet<i64>,
    /// Share of the NVIDIA card's memory in use, if known.
    pub vram: Option<f64>,
    pub bars: [f64; BARS],
    /// When the bars came in (1970 seconds).
    pub bars_at: f64,
    pub player: Player,
    /// "summary" and "events" of futist-signals.json.
    pub agents: Value,
    pub events: Value,
    pub game: bool,
}

struct Colours {
    acc: C,
    base: C,
    ramp: [C; 6],
    peak: C,
    mid: C,
    warm: C,
    hot: C,
}

impl Colours {
    fn of(st: &State) -> Self {
        let p = &st.palette[if st.mode == Mode::Light { "light" } else { "dark" }];
        let get = |v: &Value, d: &str| v.as_str().and_then(hex).or_else(|| hex(d)).unwrap_or(WHITE);
        let (acc, sec, ter) = (get(&p["primary"], "#7088ff"), get(&p["secondary"], "#7fa2cc"), get(&p["tertiary"], "#a9cbe6"));
        let warm = p["warm"].as_str().filter(|s| !s.is_empty()).or(p["terminal"]["normal"]["yellow"].as_str()).unwrap_or("#d6b46a");
        Colours {
            acc,
            // idle glow: a clear tint in dark mode; soft, pale and brighter in light mode
            base: if st.mode == Mode::Dark { scale(acc, 0.34) } else { scale(mix(ter, WHITE, 0.35), 0.70) },
            // music: one colour per row, bottom (ctrl) to top (F row)
            ramp: [scale(acc, 0.75), acc, mix(acc, sec, 0.5), sec, ter, mix(ter, WHITE, 0.55)],
            peak: mix(ter, WHITE, 0.8),
            mid: sec,
            warm: hex(warm).unwrap_or(WHITE),
            hot: get(&p["error"], "#e06a62"),
        }
    }
}

struct Ripple {
    at: f64,
    x: f64,
    y: f64,
    color: C,
}

/// Colour per light number.
pub type Frame = BTreeMap<usize, [u8; 3]>;

pub struct Lights {
    keys: Vec<Key>,
    /// Positions in `keys`: F1..F12 left to right, number row, agents, progress, Play/Pause.
    f_keys: Vec<usize>,
    numbers: Vec<(i64, usize)>,
    agents: Vec<(&'static str, C, usize)>,
    progress: Vec<usize>,
    play: Option<usize>,
    music: f64,
    bass: f64,
    bars: [f64; BARS],
    peaks: [f64; BARS],
    vram: f64,
    off: f64,
    seen: f64,
    ripples: Vec<Ripple>,
}

impl Lights {
    /// `now` in 1970 seconds; events before it are not replayed.
    pub fn new(keys: Vec<Key>, now: f64) -> Self {
        // the last of two keys with one name, like the Python version
        let find = |n: &str| keys.iter().rposition(|k| k.name == n);
        let mut f_keys: Vec<usize> = (0..keys.len()).filter(|i| (1..=12).any(|n| keys[*i].name == format!("F{n}"))).collect();
        f_keys.sort_by(|a, b| keys[*a].x.total_cmp(&keys[*b].x));
        let numbers = NUMBERS.iter().enumerate()
            .filter_map(|(i, n)| Some((i as i64 + 1, keys.iter().rposition(|k| k.y == 1.25 && k.name == *n)?))).collect();
        Lights {
            f_keys, numbers,
            agents: AGENTS.iter().filter_map(|(src, key, col)| Some((*src, *col, find(key)?))).collect(),
            progress: PROGRESS.iter().filter_map(|n| find(n)).collect(),
            play: keys.iter().position(|k| k.name == "MPLY"),
            keys, music: 0.0, bass: 0.0, bars: [0.0; BARS], peaks: [0.0; BARS], vram: 0.0, off: 0.0, seen: now, ripples: Vec::new(),
        }
    }

    pub fn frame(&mut self, st: &State, dt: f64, now: f64) -> Frame {
        let c = Colours::of(st);
        // a paused player fades the Play/Pause key out
        let paused = st.player == Player::Paused;
        self.off += (if paused { 1.0 } else { 0.0 } - self.off) * (5.0 * dt).min(1.0);

        let fresh = now - st.bars_at < 0.5;
        let loud = if fresh { st.bars.iter().copied().fold(0.0, f64::max) } else { 0.0 };
        let target = if loud > 0.03 && !paused && !st.game { 1.0 } else { 0.0 };
        let rate = if target > self.music { 6.0 } else { 1.2 }; // snap in, ease out
        self.music += (target - self.music) * (rate * dt).min(1.0);
        for (i, (bar, peak)) in self.bars.iter_mut().zip(&mut self.peaks).enumerate() {
            let v = if fresh { st.bars[i] } else { 0.0 }.powf(0.6); // lift quiet bands so bars stand taller
            *bar = if v > *bar { v } else { *bar + (v - *bar) * (5.0 * dt).min(1.0) };
            *peak = bar.max(*peak - 0.8 * dt);
        }
        let bass = ((self.bars[0] + self.bars[1] + self.bars[2]) / 3.0).powf(1.5);
        self.bass = if bass > self.bass { bass } else { self.bass + (bass - self.bass) * (8.0 * dt).min(1.0) };

        let music_bg = scale(c.acc, 0.10 + 0.55 * self.bass); // flashes with the kick
        let mut out: Vec<C> = self.keys.iter().map(|k| {
            if self.music <= 0.01 {
                return c.base;
            }
            let level = (5.25 - k.y).round_ties_even().clamp(0.0, 5.0); // ctrl row 0 .. F row 5
            let b = ((k.x / 18.25 * BARS as f64) as usize).min(BARS - 1);
            let lit = (self.bars[b] * 6.3 - level).clamp(0.0, 1.0);
            let mut col = mix(music_bg, c.ramp[level as usize], lit);
            let peak = self.peaks[b] * 6.3;
            if self.peaks[b] > 0.08 && level <= peak && peak < level + 1.0 && lit < 1.0 {
                col = mix(col, c.peak, 0.85); // falling peak marker
            }
            mix(c.base, col, self.music)
        }).collect();

        // workspaces on the number row, always at full strength
        if !st.game {
            for (ws, k) in &self.numbers {
                if *ws == st.active {
                    out[*k] = mix(c.acc, c.peak, 0.55);
                } else if st.used.contains(ws) {
                    out[*k] = c.acc;
                }
            }
        }

        // VRAM meter on F1..F12; music only fills the unused part of the row
        if let Some(v) = st.vram {
            self.vram += (v - self.vram) * (3.0 * dt).min(1.0);
            let fill = self.vram * self.f_keys.len() as f64;
            let tint = if self.vram < 0.60 { c.mid } else if self.vram < 0.85 { c.warm } else { c.hot };
            for (i, k) in self.f_keys.iter().enumerate() {
                let amount = (fill - i as f64).clamp(0.0, 1.0);
                if amount > 0.0 {
                    out[*k] = mix(out[*k], tint, amount);
                }
            }
        }

        if st.game {
            for (k, col) in self.keys.iter().zip(&mut out) {
                let n = k.name.as_str();
                if GAME_MAIN.contains(&n) {
                    *col = mix(c.acc, WHITE, 0.45);
                } else if GAME_KEYS.contains(&n) {
                    *col = scale(c.acc, 0.85);
                } else if n == "ESC" {
                    *col = c.warm;
                }
            }
        }
        self.agents_layer(st, &mut out, now);

        if let Some(k) = self.play {
            out[k] = scale(out[k], 1.0 - self.off);
        }
        self.keys.iter().zip(out).map(|(k, col)| (k.led, col.map(|v| v as u8))).collect()
    }

    fn agents_layer(&mut self, st: &State, out: &mut [C], now: f64) {
        use std::f64::consts::PI;
        for (src, color, k) in &self.agents {
            let state = st.agents[src]["state"].as_str().unwrap_or("idle");
            out[*k] = match state {
                "working" => {
                    let breath = 0.5 + 0.5 * (now * PI * if *src == "comfy" { 0.6 } else { 0.9 }).sin();
                    scale(*color, 0.70 + 0.30 * breath)
                }
                "waiting" => scale([255.0, 165.0, 20.0], 0.60 + 0.40 * (now * PI * 1.3).sin().abs()),
                _ => match kind_color(state) {
                    Some(c) => c,
                    None => continue,
                },
            };
        }
        // ComfyUI progress on Del / End / PgDn; a running dot until there is any
        let comfy = &st.agents["comfy"];
        if comfy["state"] == "working" {
            let n = self.progress.len();
            for (i, k) in self.progress.iter().enumerate() {
                let lit = match comfy["progress"].as_f64() {
                    None => ((now * 3.0) as u64 as usize % n == i) as u8 as f64,
                    Some(p) => (p * n as f64 - i as f64).clamp(0.0, 1.0),
                };
                out[*k] = mix(scale(COMFY, 0.25), COMFY, lit);
            }
        }
        // one ripple per new finished / failed / waiting event, from that source's key
        for e in st.events.as_array().into_iter().flatten() {
            let t = e["t"].as_f64().unwrap_or(0.0);
            if t > self.seen {
                self.seen = t;
                let from = self.agents.iter().find(|a| e["src"] == a.0);
                if let (Some(a), Some(color), false) = (from, e["kind"].as_str().and_then(kind_color), st.game) {
                    let k = &self.keys[a.2];
                    self.ripples.push(Ripple { at: now, x: k.x + 0.5, y: k.y + 0.5, color });
                }
            }
        }
        self.ripples.retain(|r| now - r.at < RIPPLE_S);
        for r in &self.ripples {
            let age = now - r.at;
            let (radius, fade) = (age * RIPPLE_SPEED, 1.0 - age / RIPPLE_S);
            for (k, col) in self.keys.iter().zip(out.iter_mut()) {
                let d = (k.x + 0.5 - r.x).hypot((k.y + 0.5 - r.y) * 1.15);
                let ring = 1.0 - (d - radius).abs() / RIPPLE_W;
                if ring > 0.0 {
                    *col = mix(*col, r.color, ring * fade);
                }
            }
        }
    }
}
