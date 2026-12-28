//! The shared state file for Claude, Antigravity and ComfyUI, $XDG_RUNTIME_DIR/futist-signals.json.
//! Same format, lock and rules as signals/futist_signals.py, which the agent hooks use on the same file.
use crate::conf::runtime_dir;
use crate::sys::{detach, wall};
use serde_json::{json, Value};
use std::os::fd::AsRawFd;
use std::path::PathBuf;

/// Finished and failed stay lit this long, seconds.
const FRESH: f64 = 180.0;
/// A working session with no news for this long counts as gone.
const STALE: f64 = 30.0 * 60.0;
/// Sessions nobody has heard of for this long are forgotten.
const FORGET: f64 = 6.0 * 3600.0;

pub fn file() -> PathBuf {
    runtime_dir().join("futist-signals.json")
}

fn num(v: &Value) -> f64 {
    v.as_f64().unwrap_or(0.0)
}

fn or(v: &Value, default: Value) -> Value {
    if v.is_null() { default } else { v.clone() }
}

/// What the lights and the bar show for each source.
pub fn summarize(d: &Value, now: f64) -> Value {
    let mut out = json!({});
    for src in ["claude", "agy"] {
        let (mut work, mut wait, mut last) = (0, 0, None::<&Value>);
        for s in d["agents"][src].as_object().into_iter().flat_map(|m| m.values()) {
            let age = now - num(&s["updated"]);
            match s["state"].as_str().unwrap_or("") {
                "working" if age < STALE => work += 1,
                "waiting" if age < STALE => wait += 1,
                "done" | "error" if age < FRESH && last.is_none_or(|l| num(&s["updated"]) > num(&l["updated"])) => last = Some(s),
                _ => {}
            }
        }
        out[src] = match last {
            _ if wait > 0 => json!({"state": "waiting", "count": wait, "working": work}),
            _ if work > 0 => json!({"state": "working", "count": work}),
            Some(l) => json!({"state": l["state"], "since": l["updated"], "label": or(&l["label"], "".into())}),
            None => json!({"state": "idle"}),
        };
    }
    let c = &d["comfy"];
    let mut state = c["state"].as_str().unwrap_or("idle");
    if matches!(state, "done" | "error") && now - num(&c["updated"]) > FRESH {
        state = "idle";
    }
    out["comfy"] = json!({"state": state, "progress": c["progress"], "step": or(&c["step"], "".into()), "queue": or(&c["queue"], 0.into()),
                          "since": or(&c["updated"], 0.into()), "label": or(&c["label"], "".into())});
    out
}

/// Change the state under the lock and save it in one step.
pub fn update(f: impl FnOnce(&mut Value)) -> std::io::Result<()> {
    let path = file();
    let lock = std::fs::File::options().append(true).create(true).open(path.with_extension("json.lock"))?;
    if unsafe { libc::flock(lock.as_raw_fd(), libc::LOCK_EX) } != 0 {
        return Err(std::io::Error::last_os_error());
    }
    let mut d = std::fs::read(&path).ok().and_then(|b| serde_json::from_slice::<Value>(&b).ok()).filter(Value::is_object).unwrap_or_else(|| json!({}));
    f(&mut d);
    let now = wall();
    for src in ["claude", "agy"] {
        if !d["agents"][src].is_object() {
            d["agents"][src] = json!({});
        }
        if let Some(m) = d["agents"][src].as_object_mut() {
            m.retain(|_, s| now - num(&s["updated"]) <= FORGET);
        }
    }
    let events = d["events"].as_array().map_or(&[][..], |e| &e[e.len().saturating_sub(20)..]).to_vec();
    d["events"] = events.into();
    d["summary"] = summarize(&d, now);
    d["t"] = now.into();
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, d.to_string())?;
    std::fs::rename(&tmp, &path)
} // closing the file releases the lock

pub fn add_event(d: &mut Value, src: &str, kind: &str, label: &str) {
    let e = json!({"src": src, "kind": kind, "t": wall(), "label": label});
    match d["events"].as_array_mut() {
        Some(list) => list.push(e),
        None => d["events"] = json!([e]),
    }
}

pub fn duration(s: f64) -> String {
    match s as u64 {
        s @ ..60 => format!("{s}s"),
        s @ 60..3600 => format!("{}m{:02}s", s / 60, s % 60),
        s => format!("{}h{:02}m", s / 3600, s % 3600 / 60),
    }
}

pub fn notify(title: &str, body: &str, icon: Option<&str>, urgency: &str) {
    let same = format!("string:x-canonical-private-synchronous:futist-{title}"); // replaces the last one with this title
    let mut args = vec!["-a", "Futist", "-u", urgency, "-h", &same];
    if let Some(i) = icon {
        args.extend(["-i", i]);
    }
    args.extend([title, body]);
    detach("notify-send", &args);
}
