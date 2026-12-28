//! Renders the frames listed in a JSON file, for check.py to compare with the Python renderer.
use futist_visuals::clip::Clip;
use futist_visuals::conf::{host_label, Mode};
use futist_visuals::overlay::{panel, with_cairo, Info};
use futist_visuals::render::{Canvas, Renderer, Shot};
use futist_visuals::rng::Rng;
use futist_visuals::standby::{frame, Ledger};
use futist_visuals::{panel as desk, standby, sys};
use serde_json::Value;
use std::collections::HashMap;
use std::path::Path;

fn main() {
    sys::setup_memory();
    sys::setup_locale();
    let spec = std::env::args().nth(1).expect("usage: check cases.json");
    let cases: Vec<Value> = serde_json::from_slice(&std::fs::read(&spec).expect("cases")).expect("json");
    let host = host_label();
    let mut clips: HashMap<(String, bool), Clip> = HashMap::new();
    for c in &cases {
        let saver = c["kind"] == "saver";
        let grid = if saver { standby::GRID } else { desk::GRID };
        for k in ["clip", "next"] {
            if let Some(p) = c[k].as_str() {
                clips.entry((p.into(), saver)).or_insert_with(|| Clip::open(Path::new(p), c["title"].as_str().unwrap(), grid).expect("clip"));
            }
        }
    }
    for c in &cases {
        let saver = c["kind"] == "saver";
        let n = |k: &str| c[k].as_f64().unwrap_or(0.0);
        let clip = |k: &str| c[k].as_str().map(|p| &clips[&(p.to_owned(), saver)]);
        let mode = if c["mode"] == "light" { Mode::Light } else { Mode::Dark };
        let mut r = Renderer::new(if saver { standby::GRID } else { desk::GRID }, mode).expect("renderer");
        r.noise = std::fs::read(c["noise"].as_str().unwrap()).expect("noise").chunks_exact(4)
            .map(|b| f32::from_le_bytes(b.try_into().unwrap())).collect();
        r.rng = Rng::Replay(c["replay"].as_array().unwrap().iter().map(|v| v.as_f64().unwrap()).collect());
        let cur = clip("clip").expect("clip");
        let shot = Shot { clip: cur, pos: n("pos"), next: clip("next").map(|k| (k, n("next_pos"), n("trans"))), glitch: n("glitch"), flash: n("flash"), rgbsplit: n("rgbsplit") };
        let (w, h) = (n("w") as usize, n("h") as usize);
        let mut data = vec![0u8; w * h * 4];
        let mut out = Canvas { data: &mut data, w, h };
        let (title, frames) = (c["title"].as_str().unwrap(), cur.loop_len);
        let t = std::time::Instant::now();
        if saver {
            let bars: Vec<f64> = c["bars"].as_array().unwrap().iter().map(|v| v.as_f64().unwrap()).collect();
            let l = Ledger {
                fig: 3, subject: title, frame: n("pos") as usize, frames, energy: n("energy"), rate: n("rate"), loops: 3, quiet: c["idle"] == true,
                pulse: n("pulse"), bars: &bars, track: c["track"].as_str(), idle_s: 4754, clock: &sys::clock(n("epoch") as i64), t: n("t"), fade: n("fade"), host: &host,
            };
            frame(&mut r, &shot, &l, &mut out).expect("frame");
        } else {
            r.render(&shot, &mut out, 0, 0);
            let i = Info { fig: 3, subject: title, source: &cur.source, frame: n("pos") as usize, frames, energy: n("energy"), rate: n("rate"), loops: 3, idle: c["idle"] == true, pulse: n("pulse"), host: &host };
            let pal = r.pal.clone();
            with_cairo(&mut out, |cr| panel(cr, w as f64, h as f64, &pal, &i)).expect("overlay");
        }
        println!("{} {:.2}", c["out"].as_str().unwrap(), t.elapsed().as_secs_f64() * 1000.0);
        std::fs::write(c["out"].as_str().unwrap(), &data).expect("write");
    }
}
