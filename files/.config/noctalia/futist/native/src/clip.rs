//! Idle-loop clips: 1 byte of brightness and 1 accent bit per dot. The characters stay on disk and only
//! the one on screen is in memory (two during a change).
use crate::conf::portrait_dir;
use crate::rng::Rng;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

/// Frames blended across the loop seam.
const XFADE: usize = 8;

/// Dot grid of a picture: width and height in dither dots.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Grid {
    pub w: usize,
    pub h: usize,
}

impl Grid {
    pub fn dots(self) -> usize {
        self.w * self.h
    }
}

pub struct Clip {
    pub title: String,
    pub source: String,
    pub grid: Grid,
    pub loop_len: usize,
    lums: Vec<Box<[u8]>>,
    accents: Vec<Box<[u8]>>,
}

impl Clip {
    pub fn open(path: &Path, title: &str, grid: Grid) -> Result<Self, String> {
        let raw = decode(path, grid)?;
        let (lo, hi) = stretch(&raw);
        let (mut lums, mut accents) = (Vec::with_capacity(raw.len()), Vec::with_capacity(raw.len()));
        for frame in raw {
            // each colour frame is freed as soon as it is converted
            let mut lum = vec![0u8; grid.dots()].into_boxed_slice();
            let mut acc = vec![0u8; grid.dots().div_ceil(8)].into_boxed_slice();
            for (i, px) in frame.as_chunks::<3>().0.iter().enumerate() {
                let [r, g, b] = [px[0], px[1], px[2]].map(|v| v as f32 / 255.0);
                let y = r * 0.299 + g * 0.587 + b * 0.114;
                lum[i] = ((y - lo) / (hi - lo) * 255.0).clamp(0.0, 255.0) as u8;
                let (mx, mn) = (r.max(g).max(b), r.min(g).min(b));
                let sat = (mx - mn) / mx.max(1e-3);
                if sat > 0.62 && b >= r + 0.12 && b >= g && mx > 0.40 {
                    acc[i / 8] |= 0x80 >> (i % 8); // hair clip, goggles, highlights
                }
            }
            lums.push(lum);
            accents.push(acc);
        }
        Ok(Self::store(title.into(), probe_source(path), grid, lums, accents))
    }

    /// Stand-in when no clips are installed: dim, drifting grain.
    pub fn blank(grid: Grid) -> Self {
        let mut rng = Rng::Xor(7);
        let lums = (0..XFADE + 48).map(|_| (0..grid.dots()).map(|i| {
            let base = 0.10 + 0.35 * (i / grid.w) as f64 / (grid.h - 1) as f64;
            let grain = (-2.0 * (1.0 - rng.unit()).ln()).sqrt() * (std::f64::consts::TAU * rng.unit()).cos();
            ((base + 0.035 * grain).clamp(0.0, 1.0) * 255.0) as u8
        }).collect()).collect::<Vec<Box<[u8]>>>();
        let accents = vec![vec![0u8; grid.dots().div_ceil(8)].into_boxed_slice(); lums.len()];
        Self::store("NO SIGNAL".into(), "NO CLIP INSTALLED".into(), grid, lums, accents)
    }

    fn store(title: String, source: String, grid: Grid, lums: Vec<Box<[u8]>>, accents: Vec<Box<[u8]>>) -> Self {
        let loop_len = lums.len() - XFADE; // the seam crossfade shortens the loop
        Clip { title, source, grid, loop_len, lums, accents }
    }

    /// Brightness (0..1) and accent dots at a frame position, crossfading the loop seam.
    pub fn frame(&self, pos: f64, lum: &mut [f32], acc: &mut [u8]) {
        let pos = pos.rem_euclid(self.loop_len as f64);
        let i = (pos as usize).min(self.loop_len - 1);
        let f = (pos - i as f64) as f32;
        self.add_lum(i, 1.0 - f, lum, true);
        self.add_lum((i + 1) % self.loop_len, f, lum, false);
        let a = if i < XFADE && (i + 1) as f64 / (XFADE + 1) as f64 <= 0.5 { i + self.loop_len } else { i };
        for (out, bits) in acc.chunks_mut(8).zip(self.accents[a].iter()) {
            for (k, o) in out.iter_mut().enumerate() {
                *o = bits >> (7 - k) & 1;
            }
        }
    }

    /// Put (or add) frame i, weighted, into lum.
    fn add_lum(&self, i: usize, weight: f32, lum: &mut [f32], first: bool) {
        let mut put = |k: usize, v: f32| if first { lum[k] = v * weight } else { lum[k] += v * weight };
        if i < XFADE {
            // the head of the loop is blended with the tail past loop_len
            let w = (i + 1) as f32 / (XFADE + 1) as f32;
            let (tail, head) = ((1.0 - w) / 255.0, w / 255.0);
            for (k, (t, h)) in self.lums[self.loop_len + i].iter().zip(self.lums[i].iter()).enumerate() {
                put(k, *t as f32 * tail + *h as f32 * head);
            }
        } else {
            for (k, v) in self.lums[i].iter().enumerate() {
                put(k, *v as f32 * (1.0 / 255.0));
            }
        }
    }

    pub fn bytes(&self) -> usize {
        self.lums.iter().chain(&self.accents).map(|b| b.len()).sum()
    }
}

fn decode(path: &Path, grid: Grid) -> Result<Vec<Box<[u8]>>, String> {
    let mut p = Command::new("ffmpeg").args(["-v", "error", "-nostdin", "-i"]).arg(path)
        .args(["-vf", &format!("scale={}:{}:flags=area", grid.w, grid.h), "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
        .stdin(Stdio::null()).stdout(Stdio::piped()).spawn().map_err(|e| format!("ffmpeg: {e}"))?;
    let mut out = p.stdout.take().expect("piped");
    let mut raw = Vec::new();
    loop {
        let mut frame = vec![0u8; grid.dots() * 3].into_boxed_slice();
        if out.read_exact(&mut frame).is_err() {
            break;
        }
        raw.push(frame);
    }
    drop(out);
    let ok = p.wait().map(|s| s.success()).unwrap_or(false);
    if !ok || raw.len() <= XFADE {
        return Err(format!("could not decode {} ({} frames)", path.display(), raw.len()));
    }
    Ok(raw)
}

/// The 1.5 % and 99.5 % brightness of the whole clip, from an exact histogram (contrast stretch).
fn stretch(raw: &[Box<[u8]>]) -> (f32, f32) {
    let mut cum = vec![0u64; 255_001];
    for px in raw.iter().flat_map(|f| f.chunks_exact(3)) {
        cum[px[0] as usize * 299 + px[1] as usize * 587 + px[2] as usize * 114] += 1;
    }
    for i in 1..cum.len() {
        cum[i] += cum[i - 1];
    }
    let last = cum[cum.len() - 1] - 1;
    let pct = |q: f64| {
        let x = last as f64 * q / 100.0;
        let i = x as u64;
        let at = |n: u64| cum.partition_point(|&c| c <= n) as f64;
        let (a, b) = (at(i), at((i + 1).min(last)));
        ((a + (b - a) * (x - i as f64)) / 255_000.0) as f32
    };
    let (lo, hi) = (pct(1.5), pct(99.5));
    (lo, if hi > lo { hi } else { lo + 1e-3 })
}

/// The SOURCE caption: the file's `comment` tag, else codec, size and frame rate.
fn probe_source(path: &Path) -> String {
    let out = Command::new("ffprobe")
        .args(["-v", "error", "-select_streams", "v:0", "-show_entries",
               "format_tags=comment:stream=codec_name,width,height,r_frame_rate", "-of", "json"])
        .arg(path).stdin(Stdio::null()).stderr(Stdio::null()).output();
    let Some(info) = out.ok().filter(|o| o.status.success())
        .and_then(|o| serde_json::from_slice::<serde_json::Value>(&o.stdout).ok()) else { return "UNKNOWN".into() };
    if let Some(tag) = info["format"]["tags"]["comment"].as_str().map(str::trim).filter(|t| !t.is_empty()) {
        return tag.to_uppercase().chars().take(34).collect();
    }
    let s = &info["streams"][0];
    let codec = match s["codec_name"].as_str().unwrap_or("?") {
        "h264" => "H.264".into(),
        "hevc" => "H.265".into(),
        other => other.to_uppercase(),
    };
    let (num, den) = s["r_frame_rate"].as_str().and_then(|r| r.split_once('/')).unwrap_or(("0", "1"));
    let (num, den) = (num.parse::<f64>().unwrap_or(0.0), den.parse::<f64>().unwrap_or(1.0));
    let fps = if den > 0.0 { (num / den * 100.0).round() / 100.0 } else { 0.0 };
    format!("{codec} · {}X{} · {fps} FPS", s["width"].as_u64().unwrap_or(0), s["height"].as_u64().unwrap_or(0))
}

pub struct Entry {
    pub title: String,
    pub path: PathBuf,
}

/// The characters in roster.json whose clip is on disk.
pub fn roster() -> Vec<Entry> {
    let dir = portrait_dir();
    let list = std::fs::read(dir.join("roster.json")).ok()
        .and_then(|b| serde_json::from_slice::<Vec<serde_json::Value>>(&b).ok()).unwrap_or_default();
    list.iter().filter_map(|e| {
        let path = dir.join(e["clip"].as_str()?);
        let title = e["name"].as_str().or(e["key"].as_str())?.to_owned();
        path.is_file().then_some(Entry { title, path })
    }).collect()
}
