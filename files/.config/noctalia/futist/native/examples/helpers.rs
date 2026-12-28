//! Reads test cases on stdin and prints what the Rust helpers make of them (compared by helpers.py).
use futist_visuals::conf::Mode;
use futist_visuals::keyboard::{keys, Lights, Player, State, BARS};
use futist_visuals::{gamemode::is_game, keys::read_vram, signals};
use serde_json::{json, Value};

fn main() {
    let v: Value = serde_json::from_reader(std::io::stdin()).expect("json");
    let list = |k: &str| v[k].as_array().unwrap().clone();
    let mut lights = Lights::new(keys(&v["map"]), v["start"].as_f64().unwrap());
    let frames: Vec<Value> = list("steps").iter().map(|s| {
        let n = |k: &str| s[k].as_f64().unwrap();
        let bars: Vec<f64> = s["bars"].as_array().unwrap().iter().map(|b| b.as_f64().unwrap()).collect();
        let st = State {
            mode: if s["mode"] == "light" { Mode::Light } else { Mode::Dark }, palette: v["palette"].clone(), active: s["active"].as_i64().unwrap(),
            used: s["used"].as_array().unwrap().iter().map(|w| w.as_i64().unwrap()).collect(), vram: s["vram"].as_f64(), bars: <[f64; BARS]>::try_from(bars).unwrap(),
            bars_at: n("bars_at"), player: match s["player"].as_str().unwrap() { "playing" => Player::Playing, "paused" => Player::Paused, _ => Player::None },
            agents: s["agents"].clone(), events: s["events"].clone(), game: s["game"] == true,
        };
        json!(lights.frame(&st, n("dt"), n("now")).into_iter().map(|(k, c)| json!([k, c])).collect::<Vec<_>>())
    }).collect();
    println!("{}", json!({
        "frames": frames,
        "summaries": list("docs").iter().map(|d| signals::summarize(&d[0], d[1].as_f64().unwrap())).collect::<Vec<_>>(),
        "games": list("clients").iter().map(is_game).collect::<Vec<_>>(),
        "vram": list("gpu").iter().map(|t| read_vram(t.as_str().unwrap(), 1000.0)).collect::<Vec<_>>(),
        "durations": list("secs").iter().map(|t| signals::duration(t.as_f64().unwrap())).collect::<Vec<_>>(),
    }));
}
