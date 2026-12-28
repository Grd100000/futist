//! Reads {"covers": [[monitors, clients]...], "bars": [[time, 16 bytes]...]} and prints what the Rust side makes of it (check: logic.py).
use futist_visuals::{audio::Levels, hypr::touches, panel::AREA};
fn main() {
    let v: serde_json::Value = serde_json::from_reader(std::io::stdin()).expect("json");
    for c in v["covers"].as_array().unwrap() {
        println!("{}", touches(&c[0], &c[1], None, AREA));
    }
    let mut l = Levels::default();
    for b in v["bars"].as_array().unwrap() {
        let raw: Vec<u8> = b[1].as_array().unwrap().iter().map(|x| x.as_u64().unwrap() as u8).collect();
        l.feed(&raw.try_into().unwrap(), b[0].as_f64().unwrap());
        println!("{:.9} {:.9} {:.9}", l.energy, l.beat_at, l.beat_amp);
    }
}
