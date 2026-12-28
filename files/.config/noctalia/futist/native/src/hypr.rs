//! Hyprland over its own sockets: is the panel covered, is the monitor on, did windows move.
use crate::conf::runtime_dir;
use serde_json::Value;
use std::io::{ErrorKind, Read, Write};
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::Duration;

fn dir() -> Option<PathBuf> {
    Some(runtime_dir().join("hypr").join(std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").filter(|s| !s.is_empty())?))
}

/// Ask Hyprland like `hyprctl -j <what>`.
pub fn ask(what: &str) -> Option<Value> {
    let mut s = UnixStream::connect(dir()?.join(".socket.sock")).ok()?;
    s.set_read_timeout(Some(Duration::from_secs(2))).ok()?;
    s.write_all(format!("j/{what}").as_bytes()).ok()?;
    let mut buf = Vec::new();
    s.read_to_end(&mut buf).ok()?;
    serde_json::from_slice(&buf).ok()
}

pub fn monitor_on() -> bool {
    match ask("monitors") {
        Some(Value::Array(m)) => m.iter().any(|m| m["dpmsStatus"].as_bool().unwrap_or(true)),
        _ => true,
    }
}

/// Does a visible window touch this area (x, y, w, h on the monitor)?
pub fn covered(monitor: Option<&str>, area: [i64; 4]) -> bool {
    match (ask("monitors"), ask("clients")) {
        (Some(m), Some(c)) => touches(&m, &c, monitor, area),
        _ => false,
    }
}

pub fn touches(monitors: &Value, clients: &Value, monitor: Option<&str>, [x, y, w, h]: [i64; 4]) -> bool {
    let (Some(mons), Some(clients)) = (monitors.as_array(), clients.as_array()) else { return false };
    let Some(mon) = mons.iter().find(|m| monitor.is_none() || m["name"].as_str() == monitor) else { return false };
    let visible = [mon["activeWorkspace"]["id"].as_i64(), mon["specialWorkspace"]["id"].as_i64().or(Some(0))];
    let (x0, y0) = (mon["x"].as_i64().unwrap_or(0) + x, mon["y"].as_i64().unwrap_or(0) + y);
    clients.iter().any(|c| {
        let n = |k: &str, i: usize| c[k][i].as_i64().unwrap_or(0);
        c["mapped"].as_bool().unwrap_or(true) && !c["hidden"].as_bool().unwrap_or(false)
            && visible.contains(&c["workspace"]["id"].as_i64())
            && n("at", 0) < x0 + w && n("at", 0) + n("size", 0) > x0
            && n("at", 1) < y0 + h && n("at", 1) + n("size", 1) > y0
    })
}

/// Hyprland's event stream, reduced to "the window layout may have changed".
#[derive(Default)]
pub struct Events {
    sock: Option<UnixStream>,
    part: Vec<u8>,
}

impl Events {
    pub fn fd(&self) -> Option<RawFd> {
        self.sock.as_ref().map(|s| s.as_raw_fd())
    }

    /// (Re)connect if needed; called every few seconds. True when newly connected.
    pub fn connect(&mut self) -> bool {
        let fresh = self.sock.is_none();
        if fresh {
            self.sock = dir().and_then(|d| UnixStream::connect(d.join(".socket2.sock")).ok());
            self.part.clear();
            if let Some(s) = &self.sock {
                let _ = s.set_nonblocking(true);
            }
        }
        fresh && self.sock.is_some()
    }

    /// Something happened that may have moved, opened or closed a window.
    pub fn changed(&mut self) -> bool {
        const KEYS: [&str; 10] = ["workspace", "openwindow", "closewindow", "movewindow", "changefloatingmode",
                                  "fullscreen", "activewindowv2", "activespecial", "focusedmon", "minimized"];
        self.any(|name| KEYS.contains(&name))
    }

    /// Take in what has arrived; did any event's name match?
    pub fn any(&mut self, wanted: impl Fn(&str) -> bool) -> bool {
        let Some(s) = self.sock.as_mut() else { return false };
        let mut buf = [0u8; 4096];
        loop {
            match s.read(&mut buf) {
                Ok(0) => break self.sock = None,
                Ok(n) => self.part.extend_from_slice(&buf[..n]),
                Err(e) if e.kind() == ErrorKind::Interrupted => {}
                Err(e) if e.kind() == ErrorKind::WouldBlock => break,
                Err(_) => break self.sock = None,
            }
        }
        let end = self.part.iter().rposition(|b| *b == b'\n').map_or(0, |i| i + 1);
        let lines: Vec<u8> = self.part.drain(..end).collect();
        lines.split(|b| *b == b'\n').any(|l| {
            let name = &l[..l.windows(2).position(|w| w == b">>").unwrap_or(l.len())];
            !name.is_empty() && std::str::from_utf8(name).is_ok_and(&wanted)
        })
    }
}
