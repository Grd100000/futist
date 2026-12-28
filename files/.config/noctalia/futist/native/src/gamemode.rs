//! Game mode: on while a game window is open (class steam_app_* / gamescope, or content type "game"), or by
//! hand with SUPER+SHIFT+G (SIGUSR1) until the next game opens or closes. While on: Do Not Disturb, no
//! screensaver, and the keyboard's game layout through the flag file $XDG_RUNTIME_DIR/futist-game.
use crate::conf::runtime_dir;
use crate::hypr::{ask, Events};
use crate::sys::{catch_signals, now, output, read_signals, wait, wall};
use serde_json::Value;
use std::path::PathBuf;

pub fn flag() -> PathBuf {
    runtime_dir().join("futist-game")
}

/// Futist's notification service lives in the bar.
fn bar(args: &[&str]) -> String {
    let all = [&["-c", "futist-bar", "ipc", "call", "notify"], args].concat();
    output("qs", &all, 3).unwrap_or_default().trim().to_lowercase()
}

pub fn is_game(c: &Value) -> bool {
    let class = c["class"].as_str().unwrap_or("");
    class.starts_with("steam_app") || class == "gamescope" || c["contentType"] == "game"
}

fn game_running() -> bool {
    ask("clients").is_some_and(|c| c.as_array().is_some_and(|c| c.iter().any(is_game)))
}

#[derive(Default)]
struct GameMode {
    on: bool,
    /// Forced on or off by hand.
    manual: Option<bool>,
    auto: bool,
    /// Do Not Disturb was on before.
    quiet_before: bool,
}

impl GameMode {
    fn evaluate(&mut self) {
        let auto = game_running();
        if auto != self.auto {
            self.auto = auto;
            self.manual = None; // a game opening or closing takes over again
        }
        self.set(self.manual.unwrap_or(auto));
    }

    fn toggle(&mut self) {
        self.manual = Some(!self.on);
        self.set(!self.on);
    }

    fn set(&mut self, on: bool) {
        if on == self.on {
            return;
        }
        self.on = on;
        if on {
            if let Err(e) = std::fs::write(flag(), wall().to_string()) {
                eprintln!("flag file: {e}");
            }
            self.quiet_before = matches!(bar(&["dndStatus"]).as_str(), "on" | "true" | "enabled" | "1");
            output("notify-send", &["-a", "Futist", "-t", "4000", "Game mode", "on: Do Not Disturb, no screensaver, game keyboard"], 3);
            std::thread::sleep(std::time::Duration::from_millis(300)); // let it show before silence starts
            bar(&["setDnd", "true"]);
            output("noctalia", &["msg", "caffeine-enable"], 3);
        } else {
            let _ = std::fs::remove_file(flag());
            output("noctalia", &["msg", "caffeine-disable"], 3);
            bar(&["setDnd", if self.quiet_before { "true" } else { "false" }]);
        }
        eprintln!("game mode {}", if on { "on" } else { "off" });
    }
}

pub fn run() -> Result<(), String> {
    let signals = catch_signals(&[libc::SIGTERM, libc::SIGINT, libc::SIGUSR1]);
    let _ = std::fs::remove_file(flag());
    let (mut g, mut events, mut retry) = (GameMode::default(), Events::default(), now());
    loop {
        let connected = events.fd().is_some();
        wait([Some(signals), events.fd()], if connected { f64::INFINITY } else { retry });
        for s in read_signals(signals) {
            if s != libc::SIGUSR1 {
                g.set(false);
                return Ok(());
            }
            g.toggle();
        }
        if connected {
            if events.any(|n| ["openwindow", "closewindow", "movewindow", "windowtitle"].iter().any(|w| n.starts_with(w))) {
                g.evaluate();
            }
        } else if now() >= retry {
            retry = now() + 3.0;
            events.connect();
            g.evaluate(); // after connecting, so no window slips in between
        }
    }
}
