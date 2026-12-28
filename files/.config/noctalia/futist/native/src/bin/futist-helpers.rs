use futist_visuals::{bluetooth, comfy, gamemode, keys, sys};

fn main() {
    sys::setup_memory();
    sys::now();
    let res = match std::env::args().nth(1).as_deref() {
        Some("keys") => keys::run(),
        Some("bluetooth") => bluetooth::run(),
        Some("gamemode") => gamemode::run(),
        Some("comfy") => comfy::run(),
        _ => Err("usage: futist-helpers keys|bluetooth|gamemode|comfy".into()),
    };
    if let Err(e) = res {
        eprintln!("[futist-helpers] {e}");
        std::process::exit(1);
    }
}
