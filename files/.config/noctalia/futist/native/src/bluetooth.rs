//! Bluetooth pairing agent. BlueZ asks its "default agent" to confirm pairings, show PINs and authorize
//! devices; Noctalia would open its own panel for that, this one shows the question on Futist's BLUETOOTH page.
//!   question -> $XDG_RUNTIME_DIR/futist-bt-request.json, then `qs -c futist-bar ipc call bluetooth ask`
//!   answer   <- a line in the FIFO $XDG_RUNTIME_DIR/futist-bt-answer: "<id> yes" | "<id> no" | "<id> pin <digits>"
use crate::conf::runtime_dir;
use crate::sdbus::{Conn, Msg, Target};
use crate::sys::{catch_signals, detach, now, read_signals, wait};
use serde_json::{json, Value};
use std::ffi::{c_int, c_void, CStr, CString};
use std::io::Read;
use std::os::fd::AsRawFd;
use std::os::unix::fs::{FileTypeExt, OpenOptionsExt};
use std::path::PathBuf;

const PATH: &CStr = c"/dev/futist/BtAgent";
const AGENT: &CStr = c"org.bluez.Agent1";
const BLUEZ: &CStr = c"org.bluez";
const CANCELED: &CStr = c"org.bluez.Error.Canceled";
/// Seconds to answer.
const PATIENCE: f64 = 60.0;
/// Noctalia asks to be the default agent again when it starts, so this asks again too.
const AGAIN: f64 = 20.0;

struct Question {
    id: u64,
    kind: String,
    call: Msg,
    until: f64,
}

/// What handlers leave for the main loop.
#[derive(Default)]
struct Inbox {
    calls: Vec<Msg>,
    /// BlueZ appeared (true) or went away (false).
    bluez: Option<bool>,
}

unsafe extern "C" fn on_call(m: *mut c_void, data: *mut c_void, _err: *mut c_void) -> c_int {
    // SAFETY: sd-bus hands over a live message and the pointer given to serve()
    let (m, inbox) = unsafe { (Msg::keep(m), &mut *data.cast::<Inbox>()) };
    if !m.is_call_to(AGENT) {
        return 0; // sd-bus answers "unknown method"
    }
    inbox.calls.push(m);
    1
}

unsafe extern "C" fn on_owner(m: *mut c_void, data: *mut c_void, _err: *mut c_void) -> c_int {
    // SAFETY: as in on_call
    let (m, inbox) = unsafe { (Msg::keep(m), &mut *data.cast::<Inbox>()) };
    if let (Some(name), Some(_), Some(new)) = (m.string(b's'), m.string(b's'), m.string(b's')) {
        if name.as_bytes() == BLUEZ.to_bytes() {
            inbox.bluez = Some(!new.is_empty());
        }
    }
    0
}

struct Agent {
    bus: Conn,
    inbox: Box<Inbox>, // after bus: the connection's handlers point here
    questions: Vec<Question>,
    last_id: u64,
    registered: bool,
}

fn request_file() -> PathBuf {
    runtime_dir().join("futist-bt-request.json")
}

fn ask_bar(what: &str) {
    detach("qs", &["-c", "futist-bar", "ipc", "call", "bluetooth", what]);
}

fn publish(req: &Value) {
    let tmp = request_file().with_extension("json.tmp");
    if let Err(e) = std::fs::write(&tmp, req.to_string()).and_then(|_| std::fs::rename(&tmp, request_file())) {
        eprintln!("request file: {e}");
    }
    ask_bar("ask");
}

/// Take the question off the screen, if it is this one (or any, for None).
fn clear(id: Option<u64>) {
    let cur = std::fs::read(request_file()).ok().and_then(|b| serde_json::from_slice::<Value>(&b).ok()).filter(Value::is_object);
    if cur.is_some_and(|c| id.is_none() || c["id"].as_u64() == id) {
        let _ = std::fs::remove_file(request_file());
        ask_bar("cancel");
    }
}

impl Agent {
    fn register(&mut self) {
        let manager = Target { dest: BLUEZ, path: c"/org/bluez", iface: c"org.bluez.AgentManager1" };
        let res = (|| {
            if !self.registered {
                self.bus.call(manager, c"RegisterAgent", c"os", &[PATH, c"KeyboardDisplay"])?;
                self.registered = true;
                println!("registered");
            }
            self.bus.call(manager, c"RequestDefaultAgent", c"o", &[PATH])
        })();
        if let Err(e) = res {
            self.registered = e.contains("AlreadyExists");
            if !self.registered {
                println!("register failed: {e}");
            }
        }
    }

    /// Name, address and icon of a device.
    fn device(&self, path: &str) -> [String; 3] {
        let (mut alias, mut name, mut address, mut icon) = (None, None, None, None);
        let path = CString::new(path).unwrap_or_default();
        let props = Target { dest: BLUEZ, path: &path, iface: c"org.freedesktop.DBus.Properties" };
        if let Ok(m) = self.bus.call(props, c"GetAll", c"s", &[c"org.bluez.Device1"]) {
            m.dict(|key| {
                let v = m.values().pop().filter(|v| !v.is_empty());
                match key {
                    "Alias" => alias = v,
                    "Name" => name = v,
                    "Address" => address = v,
                    "Icon" => icon = v,
                    _ => {}
                }
            });
        }
        let shown = alias.or(name).or_else(|| address.clone()).unwrap_or_else(|| "?".into());
        [shown, address.unwrap_or_default(), icon.unwrap_or_default()]
    }

    fn call(&mut self, m: Msg) {
        let kind = m.member();
        match kind.as_str() {
            "Release" => return m.reply(),
            "Cancel" => {
                self.questions.drain(..).for_each(|q| q.call.reply_error(CANCELED, c"canceled"));
                clear(None);
                return m.reply();
            }
            "RequestPinCode" | "DisplayPinCode" | "RequestPasskey" | "DisplayPasskey" | "RequestConfirmation" | "RequestAuthorization" | "AuthorizeService" => {}
            _ => return m.reply_error(c"org.freedesktop.DBus.Error.UnknownMethod", c"unknown method"),
        }
        let Some(path) = m.string(b'o') else {
            return m.reply_error(c"org.freedesktop.DBus.Error.InvalidArgs", c"no device");
        };
        let extra = match kind.as_str() {
            "DisplayPinCode" => m.string(b's').map(|s| ("code", s)),
            "AuthorizeService" => m.string(b's').map(|s| ("uuid", s)),
            "DisplayPasskey" | "RequestConfirmation" => m.u32().map(|n| ("code", format!("{n:06}"))),
            _ => None,
        };
        let [name, address, icon] = self.device(&path);
        self.last_id += 1;
        let id = self.last_id;
        let mut req = json!({"id": id, "kind": kind, "device": path, "name": name, "address": address, "icon": icon});
        if let Some((k, v)) = extra {
            req[k] = v.into();
        }
        publish(&req);
        if kind.starts_with("Display") {
            return m.reply(); // nothing to answer: the bar just shows the code
        }
        println!("asked {kind} {name} {address}");
        self.questions.push(Question { id, kind, call: m, until: now() + PATIENCE });
    }

    fn answer(&mut self, line: &str) {
        let mut parts = line.split_whitespace();
        let (Some(id), Some(word), pin) = (parts.next().and_then(|i| i.parse::<u64>().ok()), parts.next(), parts.next()) else { return };
        let Some(i) = self.questions.iter().position(|q| q.id == id) else { return };
        let q = self.questions.remove(i);
        clear(Some(id));
        match q.kind.as_str() {
            _ if matches!(word, "no" | "reject") => q.call.reply_error(c"org.bluez.Error.Rejected", c"rejected"),
            "RequestPinCode" => q.call.reply_string(&CString::new(pin.unwrap_or("0000")).unwrap_or_default()),
            "RequestPasskey" => q.call.reply_u32(pin.and_then(|p| p.parse().ok()).unwrap_or(0)),
            _ => q.call.reply(),
        }
        println!("answered {} {word}", q.kind);
    }

    /// Handle everything that has arrived; calls made meanwhile can bring in more.
    fn work(&mut self) -> bool {
        loop {
            if !self.bus.process() {
                return false;
            }
            let (calls, bluez) = (std::mem::take(&mut self.inbox.calls), self.inbox.bluez.take());
            if calls.is_empty() && bluez.is_none() {
                self.bus.flush();
                return true;
            }
            match bluez {
                Some(true) => {
                    self.registered = false;
                    self.register();
                }
                Some(false) => self.registered = false,
                None => {}
            }
            calls.into_iter().for_each(|m| self.call(m));
        }
    }
}

pub fn run() -> Result<(), String> {
    let signals = catch_signals(&[libc::SIGTERM, libc::SIGINT]);
    let bus = Conn::open(true, 3.0).ok_or("no system bus")?;
    let mut inbox = Box::<Inbox>::default();
    let data: *mut c_void = (&mut *inbox as *mut Inbox).cast();
    // SAFETY: Agent drops the connection before the inbox, and a box does not move its contents
    let ready = unsafe {
        bus.serve(PATH, on_call, data)
            && bus.on_signal(Some(c"org.freedesktop.DBus"), c"/org/freedesktop/DBus", c"org.freedesktop.DBus", c"NameOwnerChanged", on_owner, data)
    };
    if !ready {
        return Err("could not set up the agent on the system bus".into());
    }
    let mut a = Agent { bus, inbox, questions: Vec::new(), last_id: 0, registered: false };

    let path = runtime_dir().join("futist-bt-answer");
    if std::fs::metadata(&path).is_ok_and(|m| !m.file_type().is_fifo()) {
        let _ = std::fs::remove_file(&path);
    }
    let name = CString::new(path.as_os_str().as_encoded_bytes()).map_err(|_| "bad runtime folder")?;
    unsafe { libc::mkfifo(name.as_ptr(), 0o600) }; // fine if it is already there
    let mut answers = std::fs::File::options().read(true).write(true).custom_flags(libc::O_NONBLOCK).open(&path)
        .map_err(|e| format!("{}: {e}", path.display()))?;
    clear(None);

    let mut again = now();
    loop {
        if now() >= again {
            again = now() + AGAIN;
            a.register();
        }
        let t = now();
        for q in a.questions.extract_if(.., |q| q.until <= t) {
            q.call.reply_error(CANCELED, c"no answer");
            clear(Some(q.id));
        }
        if !a.work() {
            return Err("the system bus went away".into());
        }
        let until = a.questions.iter().map(|q| q.until).fold(again, f64::min);
        wait([Some(signals), Some(a.bus.fd()), Some(answers.as_raw_fd())], until);
        if !read_signals(signals).is_empty() {
            return Ok(());
        }
        let mut buf = [0u8; 4096];
        if let Ok(n) = answers.read(&mut buf) {
            String::from_utf8_lossy(&buf[..n]).lines().for_each(|l| a.answer(l));
        }
    }
}
