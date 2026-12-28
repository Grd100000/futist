use futist_visuals::{panel, saver, sys};

fn main() {
    sys::setup_memory();
    sys::now();
    let res = match std::env::args().nth(1).as_deref() {
        Some("portrait") => panel::run(),
        Some("screensaver") => saver::run(),
        _ => Err("usage: futist-visuals portrait|screensaver".into()),
    };
    if let Err(e) = res {
        eprintln!("[futist-visuals] {e}");
        std::process::exit(1);
    }
}
