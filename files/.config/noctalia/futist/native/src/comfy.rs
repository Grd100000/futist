//! Watches ComfyUI: progress over its websocket, the queue every two seconds, a notification with a
//! thumbnail when a render ends. Only reads; never submits or cancels anything.
use crate::conf::home;
use crate::signals::{add_event, duration, notify, update};
use crate::sys::{output, release_memory, wall};
use serde_json::{json, Map, Value};
use std::io::{BufRead, BufReader, Error, Read, Result, Write};
use std::net::TcpStream;
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread::sleep;
use std::time::Duration;

#[derive(Clone)]
struct Run {
    id: String,
    started: f64,
    nodes: usize,
    label: String,
}

#[derive(Default)]
struct State {
    running: Vec<Run>,
    queue: usize,
    progress: Option<f64>,
    step: String,
    last_write: f64,
}

#[derive(Clone)]
struct Watch {
    port: u16,
    state: Arc<Mutex<State>>,
}

fn bad(what: &str) -> Error {
    Error::other(what.to_owned())
}

/// Python's idea of true, for fields that may be missing or of any type.
fn truthy(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64() != Some(0.0),
        Value::String(s) => !s.is_empty(),
        Value::Array(a) => !a.is_empty(),
        Value::Object(o) => !o.is_empty(),
    }
}

fn encode(s: &str, safe: &str) -> String {
    s.bytes().map(|b| match b {
        b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'_' | b'.' | b'-' | b'~' => (b as char).to_string(),
        _ if safe.as_bytes().contains(&b) => (b as char).to_string(),
        _ => format!("%{b:02X}"),
    }).collect()
}

/// Read one line and the headers of an HTTP answer; returns the first line and the headers in lower case.
fn head(r: &mut impl BufRead) -> Result<(String, Vec<String>)> {
    let mut line = || -> Result<String> {
        let mut s = String::new();
        r.take(16 * 1024).read_line(&mut s)?;
        Ok(s.trim_end().to_owned())
    };
    let first = line()?;
    let mut headers = Vec::new();
    loop {
        let h = line()?;
        if h.is_empty() {
            return Ok((first, headers));
        }
        headers.push(h.to_ascii_lowercase());
    }
}

impl Watch {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn connect(&self) -> Result<TcpStream> {
        TcpStream::connect_timeout(&([127, 0, 0, 1], self.port).into(), Duration::from_secs(3))
    }

    fn get(&self, path: &str) -> Result<Value> {
        let mut s = self.connect()?;
        s.set_read_timeout(Some(Duration::from_secs(3)))?;
        write!(s, "GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nConnection: close\r\nAccept-Encoding: identity\r\n\r\n", self.port)?;
        let mut r = BufReader::new(s);
        let (first, headers) = head(&mut r)?;
        if first.split(' ').nth(1) != Some("200") {
            return Err(bad(&first));
        }
        let mut body = Vec::new();
        if headers.iter().any(|h| h.starts_with("transfer-encoding:") && h.contains("chunked")) {
            loop {
                let mut size = String::new();
                r.read_line(&mut size)?;
                let n = u64::from_str_radix(size.split(';').next().unwrap_or("").trim(), 16).map_err(|_| bad("chunk size"))?;
                if n == 0 {
                    break;
                }
                if (&mut r).take(n).read_to_end(&mut body)? as u64 != n {
                    return Err(bad("answer cut short"));
                }
                r.read_line(&mut String::new())?;
            }
        } else if let Some(n) = headers.iter().find_map(|h| h.strip_prefix("content-length:")?.trim().parse::<u64>().ok()) {
            if r.take(n).read_to_end(&mut body)? as u64 != n {
                return Err(bad("answer cut short"));
            }
        } else {
            r.read_to_end(&mut body)?;
        }
        Ok(serde_json::from_slice(&body)?)
    }

    fn write(&self, force: bool) {
        let now = wall();
        let (first, comfy, queue) = {
            let mut s = self.lock();
            if !force && now - s.last_write < 0.5 {
                return;
            }
            s.last_write = now;
            let first = s.running.iter().min_by(|a, b| a.started.total_cmp(&b.started)).cloned();
            (first, json!({"state": "working", "progress": s.progress, "step": s.step, "queue": s.queue}), s.queue)
        };
        let res = update(|d| {
            if let Some(run) = first {
                let mut c = comfy;
                (c["started"], c["updated"], c["label"]) = (run.started.into(), now.into(), run.label.into());
                d["comfy"] = c;
            } else if d["comfy"]["state"] == "working" {
                let c = &mut d["comfy"];
                (c["state"], c["progress"], c["step"], c["queue"], c["updated"]) = ("idle".into(), Value::Null, "".into(), queue.into(), now.into());
            }
        });
        if let Err(e) = res {
            eprintln!("state file: {e}");
        }
    }

    /// A render has left the queue: find out how it went, record it and tell the user.
    fn finish(&self, run: &Run) {
        let h = match self.get(&format!("/history/{}", encode(&run.id, "/"))) {
            Ok(mut h) => h[&run.id].take(),
            Err(e) => {
                eprintln!("history: {e}");
                Value::Null
            }
        };
        let st = &h["status"];
        let mut ok = st["status_str"].as_str().unwrap_or("success") == "success" && (st["completed"].is_null() || truthy(&st["completed"]));
        let mut err = String::new();
        for m in st["messages"].as_array().into_iter().flatten() {
            let what = m[0].as_str().unwrap_or("");
            if matches!(what, "execution_error" | "execution_interrupted") {
                ok = false;
                err = m[1]["exception_message"].as_str().unwrap_or("").to_owned();
                if err.is_empty() && what == "execution_interrupted" {
                    err = "interrupted".into();
                }
            }
        }
        let outs: Vec<&Value> = h["outputs"].as_object().into_iter().flat_map(Map::values)
            .flat_map(|node| node.as_object().into_iter().flat_map(Map::values))
            .flat_map(|list| list.as_array().into_iter().flatten())
            .filter(|o| truthy(&o["filename"])).collect();
        let took = wall() - run.started;
        let kind = if ok { "done" } else { "error" };
        let queue = self.lock().queue;
        let res = update(|d| {
            d["comfy"] = json!({"state": kind, "progress": null, "step": "", "queue": queue, "started": run.started, "updated": wall(),
                                "label": run.label, "outputs": outs.len()});
            add_event(d, "comfy", kind, &run.label);
        });
        if let Err(e) = res {
            eprintln!("state file: {e}");
        }
        if ok {
            let body = format!("{} — {} output{} after {}", run.label, outs.len(), if outs.len() == 1 { "" } else { "s" }, duration(took));
            notify("ComfyUI · done", &body, self.thumbnail(outs).as_deref(), "normal");
        } else {
            let why: String = if err.is_empty() { "error" } else { err.trim() }.chars().take(160).collect();
            notify("ComfyUI · failed", &format!("{} — {why}", run.label), None, "critical");
        }
    }

    /// A small picture of the first output that can be read, saved outputs before previews.
    fn thumbnail(&self, mut outs: Vec<&Value>) -> Option<String> {
        outs.sort_by_key(|o| o["type"] != "output");
        let dir = home().join(".cache/futist-signals");
        let dst = dir.join("comfy-last.png").to_string_lossy().into_owned();
        let _ = std::fs::create_dir_all(&dir);
        outs.into_iter().find_map(|o| {
            let name = o["filename"].as_str()?;
            let q = |s: &str| encode(s, "").replace("%20", "+");
            let url = format!("http://127.0.0.1:{}/view?filename={}&subfolder={}&type={}", self.port, q(name),
                              q(o["subfolder"].as_str().unwrap_or("")), q(o["type"].as_str().unwrap_or("output")));
            let ext = name.rsplit('.').next().unwrap_or("").to_lowercase();
            let mut args = vec!["-v", "error", "-nostdin", "-y"];
            match ext.as_str() {
                "png" | "jpg" | "jpeg" | "webp" => {}
                "mp4" | "webm" | "mov" | "gif" | "mkv" => args.extend(["-ss", "0.5"]),
                _ => return None,
            }
            args.extend(["-i", &url, "-vf", "scale=256:-2", "-frames:v", "1", &dst]);
            if output("ffmpeg", &args, 20).is_none() {
                eprintln!("thumbnail: ffmpeg could not read {name}");
                return None;
            }
            Some(dst.clone())
        })
    }

    /// Look at the queue: learn new renders, notice finished ones.
    fn poll(&self) -> Result<()> {
        let q = self.get("/queue")?;
        let now = wall();
        let mut seen = Vec::new();
        for item in q["queue_running"].as_array().into_iter().flatten() {
            let (id, graph) = (item[1].as_str().ok_or_else(|| bad("queue: no id"))?, item[2].as_object().ok_or_else(|| bad("queue: no graph"))?);
            let label = graph.values().find_map(|n| n["inputs"]["filename_prefix"].as_str().filter(|p| !p.is_empty()))
                .map_or("render", |p| p.rsplit('/').next().unwrap_or(p));
            seen.push(Run { id: id.into(), started: now, nodes: graph.len(), label: label.into() });
        }
        let gone: Vec<Run> = {
            let mut s = self.lock();
            s.queue = q["queue_pending"].as_array().map_or(0, Vec::len);
            let (kept, gone) = std::mem::take(&mut s.running).into_iter().partition(|r| seen.iter().any(|n| n.id == r.id));
            s.running = kept;
            for n in seen {
                if s.running.iter().all(|r| r.id != n.id) {
                    s.running.push(n);
                }
            }
            if s.running.is_empty() {
                (s.progress, s.step) = (None, String::new());
            }
            gone
        };
        for run in &gone {
            self.finish(run);
        }
        self.write(!gone.is_empty());
        if !gone.is_empty() {
            release_memory();
        }
        Ok(())
    }

    /// Follow the websocket until it closes; progress goes to every client.
    fn listen(&self) -> Result<()> {
        let mut s = self.connect()?;
        // The key only has to look random to the server; nothing secret passes here.
        write!(s, "GET /ws?clientId=futist-watch HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\
                   Sec-WebSocket-Key: ZnV0aXN0LXdhdGNoLWtleQ==\r\nSec-WebSocket-Version: 13\r\n\r\n", self.port)?;
        s.set_read_timeout(Some(Duration::from_secs(5)))?;
        let mut r = BufReader::new(s);
        if !head(&mut r)?.0.contains("101") {
            return Err(bad("no websocket upgrade"));
        }
        r.get_ref().set_read_timeout(None)?;
        loop {
            let mut h = [0u8; 2];
            r.read_exact(&mut h)?;
            let len = match h[1] & 127 {
                126 => {
                    let mut b = [0u8; 2];
                    r.read_exact(&mut b)?;
                    u16::from_be_bytes(b) as u64
                }
                127 => {
                    let mut b = [0u8; 8];
                    r.read_exact(&mut b)?;
                    u64::from_be_bytes(b)
                }
                n => n as u64,
            };
            if h[0] & 15 != 1 {
                if h[0] & 15 == 8 {
                    return Err(bad("closed"));
                }
                std::io::copy(&mut (&mut r).take(len), &mut std::io::sink())?; // previews and pings: skipped
                continue;
            }
            let mut data = Vec::new();
            if (&mut r).take(len).read_to_end(&mut data)? as u64 != len {
                return Err(bad("closed"));
            }
            self.message(&serde_json::from_slice(&data)?);
        }
    }

    fn message(&self, m: &Value) {
        if m["type"] != "progress_state" {
            return;
        }
        let d = &m["data"];
        let nodes: Vec<&Value> = d["nodes"].as_object().into_iter().flat_map(Map::values).collect();
        {
            let mut s = self.lock();
            let known = s.running.iter().find(|r| d["prompt_id"] == r.id.as_str()).map_or(0, |r| r.nodes);
            let total = if known > 0 { known } else { nodes.len().max(1) };
            let done = nodes.iter().filter(|n| n["state"] == "finished").count();
            let step = nodes.iter().rev().find(|n| n["state"] == "running" && n["max"].as_f64().unwrap_or(0.0) > 1.0);
            (s.progress, s.step) = match step {
                Some(n) => {
                    let (v, max) = (n["value"].as_f64().unwrap_or(0.0), n["max"].as_f64().unwrap_or(1.0));
                    (Some(v / max), format!("{}/{}", v as i64, max as i64))
                }
                None => (Some((done as f64 / total as f64).min(1.0)), format!("node {done}/{total}")),
            };
        }
        self.write(false);
    }
}

pub fn run() -> std::result::Result<(), String> {
    let port = std::env::var("FUTIST_COMFY_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(8188); // set by tests
    let w = Watch { port, state: Arc::default() };
    let ws = w.clone();
    std::thread::Builder::new().stack_size(256 * 1024).spawn(move || loop {
        let _ = ws.listen(); // ComfyUI is often not running; try again quietly
        sleep(Duration::from_secs(10));
    }).map_err(|e| format!("thread: {e}"))?;
    loop {
        if w.poll().is_ok() {
            sleep(Duration::from_secs(2));
        } else {
            w.lock().running.clear();
            w.write(true); // also lets old "done" lights go out
            sleep(Duration::from_secs(10));
        }
    }
}
